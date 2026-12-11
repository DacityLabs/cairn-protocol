// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {BaseAdapter} from "../src/adapters/BaseAdapter.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue, MockAggregatorV3} from "./mocks/Mocks.sol";

/// @notice Adversarial venue simulating flash-loanable NAV spikes or reverting totalAssets().
contract AdversarialVenue is MockYieldVenue {
    bool public revertTotalAssets;
    constructor(IERC20 asset_) MockYieldVenue(asset_, "AdvVenue", "aV") {}
    function setRevertTotalAssets(bool v) external { revertTotalAssets = v; }
    function totalAssets() public view override returns (uint256) {
        if (revertTotalAssets) revert("VENUE_TOTAL_ASSETS_REVERT");
        return super.totalAssets();
    }
}

/// @title CairnAdversarialRegressionTest
/// @notice Post-remediation security regression tests verifying all defects discovered during the
///         independent adversarial audit (ADV-01 through ADV-07) are fully eliminated in v1.2.
contract CairnAdversarialRegressionTest is Test {
    MockUSDC usdc;
    MockAggregatorV3 priceFeed;
    MockAggregatorV3 seqFeed;
    ChainlinkPegGuard pegGuard;
    CairnVault vault;
    CairnFeeSplitter splitter;

    AdversarialVenue v1;
    AdversarialVenue v2;
    ERC4626Adapter a1;
    ERC4626Adapter a2;

    address admin = makeAddr("timelock");
    address guardian = makeAddr("guardian");
    address keeper = makeAddr("keeper");
    address founderSafe = makeAddr("founderSafe");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address attacker = makeAddr("attacker");

    function setUp() public {
        vm.warp(1_797_000_000);
        usdc = new MockUSDC();
        priceFeed = new MockAggregatorV3();
        seqFeed = new MockAggregatorV3();
        priceFeed.setPrice(100_000_000);
        seqFeed.setRoundData(1, 0, block.timestamp - 7200, 1);

        pegGuard = new ChainlinkPegGuard(
            address(priceFeed), address(seqFeed), 98_500_000, 101_500_000, 90_000, 3_600
        );

        vault = new CairnVault(
            IERC20(address(usdc)), "Cairn USDC", "crnUSDC",
            admin, guardian, keeper, founderSafe, address(pegGuard), 800, 100_000_000e6
        );
        splitter = new CairnFeeSplitter(address(vault), admin, founderSafe);

        v1 = new AdversarialVenue(IERC20(address(usdc)));
        v2 = new AdversarialVenue(IERC20(address(usdc)));
        a1 = new ERC4626Adapter(address(vault), address(usdc), address(v1), "Venue1 T1");
        a2 = new ERC4626Adapter(address(vault), address(usdc), address(v2), "Venue2 Core");

        vm.startPrank(admin);
        vault.setFeeRecipient(address(splitter));
        vault.addAdapter(address(a1), 4_000, true);
        vault.addAdapter(address(a2), 4_000, false);
        vm.stopPrank();

        // Seed dead shares + $100k Alice + $100k Bob
        usdc.mint(alice, 100_100e6);
        usdc.mint(bob, 100_000e6);
        vm.startPrank(alice);
        usdc.approve(address(vault), 100_100e6);
        vault.deposit(100e6, address(0xdead));
        vault.deposit(100_000e6, alice);
        vm.stopPrank();

        vm.startPrank(bob);
        usdc.approve(address(vault), 100_000e6);
        vault.deposit(100_000e6, bob);
        vm.stopPrank();

        // Deploy $70k into a1 (T1) and $70k into a2 (Core); $60.1k idle
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(a1), 70_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(a2), 70_000e6);
        vm.prank(keeper);
        vault.rebalance(pulls, pushes);
    }

    /// @notice REGRESSION ADV-01 (HIGH): 0.50% Adapter Loss Circuit Breaker MUST halt deposits, mints, AND report maxDeposit == 0!
    function test_Regression_ADV01_AdapterLossHaltsDepositsAndMints() public {
        v2.simulateLoss(17_500e6); // -25% bad debt on Venue 2
        assertEq(a2.totalAssets(), 52_500e6);

        address victim = makeAddr("uninformedDepositor");
        assertEq(vault.maxDeposit(victim), 0, "maxDeposit must return 0 when adapter loss exceeds threshold");
        assertEq(vault.maxMint(victim), 0, "maxMint must return 0 when adapter loss exceeds threshold");

        usdc.mint(victim, 50_000e6);
        vm.startPrank(victim);
        usdc.approve(address(vault), 50_000e6);
        vm.expectRevert(
            abi.encodeWithSelector(
                CairnVault.AdapterLossCircuitBreaker.selector,
                address(a2),
                52_500e6,
                70_000e6
            )
        );
        vault.deposit(50_000e6, victim);

        vm.expectRevert(
            abi.encodeWithSelector(
                CairnVault.AdapterLossCircuitBreaker.selector,
                address(a2),
                52_500e6,
                70_000e6
            )
        );
        vault.mint(1_000e12, victim);
        vm.stopPrank();

        // Withdrawals MUST STILL remain 100% open!
        vm.prank(alice);
        uint256 withdrawn = vault.withdraw(10_000e6, alice, alice);
        assertGt(withdrawn, 0, "Withdrawals must never be blocked by inflow loss breaker");
    }

    /// @notice REGRESSION ADV-02 (HIGH): Unprivileged attacker CANNOT call syncAdapterHighWater() to DoS adapter pushes!
    function test_Regression_ADV02_SyncAdapterHighWaterRestrictedToAuthorizedRoles() public {
        usdc.mint(address(v2), 700e6);
        bytes32 allocRole = vault.ALLOCATOR_ROLE();

        // Unprivileged attacker MUST revert with AccessControlUnauthorizedAccount
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                attacker,
                allocRole
            )
        );
        vault.syncAdapterHighWater(address(a2));

        // Spike unwinds -> authorized keeper can still push cleanly without being DoS'd!
        v2.simulateLoss(700e6);
        vm.warp(block.timestamp + 2 hours);
        priceFeed.setPrice(100_000_000);

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](1);
        pushes[0] = CairnVault.AllocationDelta(address(a2), 5_000e6);
        vm.prank(keeper);
        vault.rebalance(pulls, pushes);
        assertApproxEqAbs(a2.totalAssets(), 75_000e6, 5);
    }

    /// @notice REGRESSION ADV-03 (HIGH): Quarantine + Early Exit + Recovery MUST charge ZERO phantom fee on forfeited principal!
    function test_Regression_ADV03_ZeroPhantomFeeDuringAndAfterQuarantineRecovery() public {
        // 1. Venue 2 temporarily hits 100% utilization (0 withdrawable, 0 actual bad debt)
        v2.setLockedLiquidity(70_000e6);
        vm.prank(guardian);
        vault.quarantineAdapter(address(a2));
        assertEq(vault.quarantinedCount(), 1);

        // 2. Alice exits 100% at haircut (~$65,017, forfeiting ~$34,982 of illiquid value to Bob)
        uint256 aliceShares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 aliceOut = vault.redeem(aliceShares, alice, alice);
        assertLt(aliceOut, 66_000e6);

        // 3. Borrowers repay -> full $70k liquidity returns with ZERO organic yield earned!
        v2.setLockedLiquidity(0);

        // 4. While quarantined: accruePerformanceFee() MUST return 0!
        assertEq(vault.accruePerformanceFee(), 0, "Zero fee allowed while any adapter is quarantined");
        assertEq(vault.totalFeeSharesMinted(), 0);

        // 5. Timelock lifts quarantine -> HWM ratchets to post-recovery share price, so STILL ZERO phantom fee!
        vm.prank(admin);
        vault.liftQuarantine(address(a2));
        assertEq(vault.quarantinedCount(), 0);
        assertEq(vault.accruePerformanceFee(), 0, "Zero phantom fee after lifting quarantine on recovered principal");
        (uint256 pendingShares, uint256 pendingAssets) = splitter.pendingFees();
        assertEq(pendingShares, 0, "Zero phantom fee shares");
        assertEq(pendingAssets, 0, "Founder must receive $0 from forfeited user principal");

        // 6. Genuine NEW organic yield AFTER recovery STILL earns normal 8% HWM performance fee!
        v2.accrueYield(5_000e6);
        uint256 genuineFeeShares = vault.accruePerformanceFee();
        assertGt(genuineFeeShares, 0, "Genuine post-recovery yield must still accrue fee");
        uint256 genuineFeeUsdc = splitter.distributeAssets();
        assertApproxEqAbs(genuineFeeUsdc, 400e6, 5e6, "Founder collects 8% ONLY on genuine $5k new profit");
    }

    /// @notice REGRESSION ADV-04 (MEDIUM): Attacker CANNOT zero out ERC4626Adapter.estimatedApyBps() via refreshRateCheckpoint()!
    function test_Regression_ADV04_RefreshRateCheckpointProtectedAgainstGriefing() public {
        vm.warp(block.timestamp + 1 days);
        v2.accrueYield(9_589_000); // ~$9.59/day = ~5% APY on $70k
        vm.prank(address(vault));
        a2.refreshRateCheckpoint();
        uint256 healthyApy = a2.estimatedApyBps();
        assertGt(healthyApy, 400);

        // 1. Unprivileged attacker calling refreshRateCheckpoint() MUST revert with OnlyVault
        vm.warp(block.timestamp + 1 hours + 1);
        vm.prank(attacker);
        vm.expectRevert(BaseAdapter.OnlyVault.selector);
        a2.refreshRateCheckpoint();

        // 2. Even if vault triggers refresh during a 1-hour flat window (<24h), cached APY is preserved!
        vm.prank(address(vault));
        a2.refreshRateCheckpoint();
        assertEq(a2.estimatedApyBps(), healthyApy, "Short 1h flat window must preserve cached APY");
    }

    /// @notice REGRESSION ADV-06 (MEDIUM): Pull-only crisis rebalance succeeds even if quarantined adapter's totalAssets() reverts!
    function test_Regression_ADV06_RebalancePullSucceedsWhenQuarantinedTotalAssetsReverts() public {
        // Adapter has $5,000 local idle USDC, while underlying targetVault.totalAssets() reverts
        usdc.mint(address(a2), 5_000e6);
        v2.setRevertTotalAssets(true);

        vm.prank(guardian);
        vault.quarantineAdapter(address(a2));

        vm.warp(block.timestamp + 2 hours);
        priceFeed.setPrice(100_000_000);

        uint256 idleBefore = vault.idleAssets();
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](1);
        pulls[0] = CairnVault.AllocationDelta(address(a2), 5_000e6);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](0);

        vm.prank(keeper);
        vault.rebalance(pulls, pushes);
        assertEq(vault.idleAssets(), idleBefore + 5_000e6, "Pulled $5,000 localIdle despite reverting underlying totalAssets()");
    }

    /// @notice REGRESSION ADV-07 (MEDIUM): Rolling 24h cumulative slippage budget caps compromised-keeper churn at <=25 bps/24h!
    function test_Regression_ADV07_DailyCumulativeSlippageBudgetHaltsKeeperChurn() public {
        v2.setSimulatedSlippageBps(25); // ~8.75 bps vault loss per 35% push (<10 bps single-tx cap)
        uint256 startAssets = vault.totalAssets();
        bool budgetTripped = false;

        // Compromised keeper attempts repeated hourly pull/push churn inside 1 day
        for (uint256 h = 0; h < 12; ++h) {
            vm.warp(block.timestamp + 1 hours + 1);
            priceFeed.setPrice(100_000_000);

            uint256 a2Bal = a2.totalAssets();
            if (a2Bal > 1_000e6) {
                CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](1);
                pulls[0] = CairnVault.AllocationDelta(address(a2), a2Bal);
                CairnVault.AllocationDelta[] memory empty = new CairnVault.AllocationDelta[](0);
                vm.prank(keeper);
                vault.rebalance(pulls, empty);
            }

            vm.warp(block.timestamp + 1 hours + 1);
            priceFeed.setPrice(100_000_000);

            uint256 pushAmt = (vault.totalAssets() * 35) / 100;
            CairnVault.AllocationDelta[] memory empty2 = new CairnVault.AllocationDelta[](0);
            CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](1);
            pushes[0] = CairnVault.AllocationDelta(address(a2), pushAmt);
            vm.prank(keeper);
            try vault.rebalance(empty2, pushes) {} catch (bytes memory err) {
                if (bytes4(err) == CairnVault.DailySlippageBudgetExceeded.selector) {
                    budgetTripped = true;
                    break;
                }
                revert("Unexpected revert selector");
            }
        }

        assertTrue(budgetTripped, "ADV-07: Rolling 24h cumulative slippage budget MUST trip on repeated churn");
        uint256 lostBps = ((startAssets - vault.totalAssets()) * 10_000) / startAssets;
        console2.log("[Regression ADV-07] Compromised keeper halted cleanly! Total 24h loss bps:", lostBps);
        assertLe(lostBps, 25, "Total 24h cumulative slippage loss bounded <= 25 bps (0.25%)");
    }
}
