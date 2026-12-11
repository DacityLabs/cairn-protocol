// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue, MockAggregatorV3} from "./mocks/Mocks.sol";

contract CairnVaultTest is Test {
    MockUSDC internal usdc;
    MockAggregatorV3 internal oracle;
    ChainlinkPegGuard internal pegGuard;
    CairnVault internal vault;
    CairnFeeSplitter internal feeSplitter;

    MockYieldVenue internal venueAave;
    MockYieldVenue internal venueMorpho;
    MockYieldVenue internal venueFluid;
    MockYieldVenue internal venueComp;

    ERC4626Adapter internal adapterAave;
    ERC4626Adapter internal adapterMorpho;
    ERC4626Adapter internal adapterFluid;
    ERC4626Adapter internal adapterComp;

    address internal admin = makeAddr("timelockAdmin");
    address internal guardian = makeAddr("guardianMultisig");
    address internal allocator = makeAddr("keeperBot");
    address internal founderTreasury = makeAddr("founderSafe");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal attacker = makeAddr("attacker");

    uint256 internal constant INITIAL_CAP = 50_000_000e6; // $50M cap
    uint16 internal constant PERF_FEE_BPS = 800; // 8.00% HWM fee

    function setUp() public {
        vm.warp(1_765_000_000);
        usdc = new MockUSDC();
        oracle = new MockAggregatorV3();
        pegGuard = new ChainlinkPegGuard(address(oracle), address(0), 98_500_000, 101_500_000, 3_600, 0);

        vault = new CairnVault(
            IERC20(address(usdc)),
            "Cairn Contagion-Isolated USDC",
            "crnUSDC",
            admin,
            guardian,
            allocator,
            founderTreasury, // temporarily founderTreasury before wiring feeSplitter
            address(pegGuard),
            PERF_FEE_BPS,
            INITIAL_CAP
        );

        feeSplitter = new CairnFeeSplitter(address(vault), admin, founderTreasury);

        venueAave = new MockYieldVenue(IERC20(address(usdc)), "Mock Aave USDC", "maUSDC");
        venueMorpho = new MockYieldVenue(IERC20(address(usdc)), "Mock Morpho Prime", "mmUSDC");
        venueFluid = new MockYieldVenue(IERC20(address(usdc)), "Mock Fluid fUSDC", "mfUSDC");
        venueComp = new MockYieldVenue(IERC20(address(usdc)), "Mock Compound Comet", "mcUSDC");

        adapterAave = new ERC4626Adapter(address(vault), address(usdc), address(venueAave), "Aave V3");
        adapterMorpho = new ERC4626Adapter(address(vault), address(usdc), address(venueMorpho), "Morpho Prime");
        adapterFluid = new ERC4626Adapter(address(vault), address(usdc), address(venueFluid), "Fluid fUSDC");
        adapterComp = new ERC4626Adapter(address(vault), address(usdc), address(venueComp), "Compound V3");

        vm.startPrank(admin);
        vault.setFeeRecipient(address(feeSplitter));
        vault.addAdapter(address(adapterAave), 3_500, true);    // 35% cap, Tier-1 Liquid Anchor
        vault.addAdapter(address(adapterMorpho), 4_000, false); // 40% cap, Credit Core
        vault.addAdapter(address(adapterFluid), 3_000, false);  // 30% cap, Fluid Lending
        vault.addAdapter(address(adapterComp), 2_500, true);    // 25% cap, Tier-1 Liquid Backup
        vm.stopPrank();

        usdc.mint(alice, 1_000_000e6);
        usdc.mint(bob, 1_000_000e6);
        usdc.mint(attacker, 1_000_000e6);
    }

    function _deposit(address user, uint256 amt) internal returns (uint256 shares) {
        vm.startPrank(user);
        usdc.approve(address(vault), amt);
        shares = vault.deposit(amt, user);
        vm.stopPrank();
    }

    function _deployBalanced(uint256 totalAmt) internal {
        // 25% Aave (Tier-1), 35% Morpho, 25% Fluid, 10% Comp (Tier-1), 5% idle
        // Tier-1 Liquid = 25% + 10% + 5% = 40% >= 20% floor; all within caps
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](4);
        pushes[0] = CairnVault.AllocationDelta(address(adapterAave), (totalAmt * 25) / 100);
        pushes[1] = CairnVault.AllocationDelta(address(adapterMorpho), (totalAmt * 35) / 100);
        pushes[2] = CairnVault.AllocationDelta(address(adapterFluid), (totalAmt * 25) / 100);
        pushes[3] = CairnVault.AllocationDelta(address(adapterComp), (totalAmt * 10) / 100);

        vm.prank(allocator);
        vault.rebalance(pulls, pushes);
    }

    // -------------------------------------------------------------------------
    // 1. Core ERC-4626 Deposit, Rebalance, Yield Accrual & Exact HWM Fee Tests
    // -------------------------------------------------------------------------

    function test_DepositRebalanceYieldHwmFeeAndFullRedeem() public {
        uint256 dep = 100_000e6;
        uint256 previewSh = vault.previewDeposit(dep);
        uint256 shares = _deposit(alice, dep);
        assertEq(shares, previewSh, "previewDeposit must match deposit exactly");
        assertEq(vault.sharePrice(), 1e18);
        assertEq(vault.highWaterMark(), 1e18);

        _deployBalanced(dep);
        assertEq(vault.totalAssets(), dep);
        assertEq(adapterAave.totalAssets(), 25_000e6);
        assertEq(adapterMorpho.totalAssets(), 35_000e6);
        assertEq(adapterFluid.totalAssets(), 25_000e6);
        assertEq(adapterComp.totalAssets(), 10_000e6);
        assertEq(vault.idleAssets(), 5_000e6);

        // Simulate $10,000 organic yield (10% gain) in Morpho
        venueMorpho.accrueYield(10_000e6);
        assertApproxEqAbs(vault.totalAssets(), 110_000e6, 2);

        // Check previewRedeem accurately reflects pending 8% HWM fee ($800 fee -> Alice nets $109,200)
        uint256 previewOut = vault.previewRedeem(shares);
        assertApproxEqAbs(previewOut, 109_200e6, 2, "Alice should net 92% of profit");

        // Crystallize fee
        (uint256 expFeeSh, uint256 expFeeAssets) = vault.previewPendingFee();
        assertApproxEqAbs(expFeeAssets, 800e6, 2);
        uint256 mintedFee = vault.accruePerformanceFee();
        assertEq(mintedFee, expFeeSh);
        assertEq(vault.balanceOf(address(feeSplitter)), mintedFee);

        // Calling accruePerformanceFee again immediately must mint ZERO (no double-charging!)
        assertEq(vault.accruePerformanceFee(), 0, "Zero double-accrual allowed");

        // Founder distributes fees via CairnFeeSplitter
        uint256 founderAssets = feeSplitter.distributeAssets();
        assertApproxEqAbs(founderAssets, 800e6, 2, "Founder Treasury should receive 8% of profit");
        assertEq(usdc.balanceOf(founderTreasury), founderAssets);

        // Alice redeems 100% of her shares
        vm.prank(alice);
        uint256 aliceOut = vault.redeem(shares, alice, alice);
        assertApproxEqAbs(aliceOut, 109_200e6, 2);
        assertEq(vault.totalSupply(), 0);
        assertEq(vault.highWaterMark(), 1e18, "HWM resets cleanly when vault empties");
    }

    function test_HwmZeroFeeDuringDrawdownAndRecovery() public {
        _deposit(alice, 100_000e6);
        _deployBalanced(100_000e6);

        // Gain $10k -> fee accrued -> new HWM ~ 1.092e18
        venueMorpho.accrueYield(10_000e6);
        vault.accruePerformanceFee();
        uint256 hwmAfterGain = vault.highWaterMark();
        uint256 feeTotal1 = vault.totalFeeSharesMinted();
        assertGt(hwmAfterGain, 1.09e18);

        // Simulate $5k loss on Fluid (drawdown below HWM)
        venueFluid.simulateLoss(5_000e6);
        assertEq(vault.accruePerformanceFee(), 0, "No fee on drawdown");

        // Partial recovery of $4k (still below HWM!) -> MUST charge ZERO fee!
        venueMorpho.accrueYield(4_000e6);
        assertEq(vault.accruePerformanceFee(), 0, "No fee during recovery below HWM");
        assertEq(vault.totalFeeSharesMinted(), feeTotal1);

        // Additional $2k gain (+$1k genuine NEW profit above prior HWM) -> charges 8% ONLY on the $1k!
        venueMorpho.accrueYield(2_000e6);
        uint256 extraFeeShares = vault.accruePerformanceFee();
        assertGt(extraFeeShares, 0);
        uint256 extraFeeVal = vault.convertToAssets(extraFeeShares);
        assertApproxEqAbs(extraFeeVal, 80e6, 5, "Fee must be 8% ONLY on $1,000 net new profit");
    }

    // -------------------------------------------------------------------------
    // 2. Security: ERC-4626 Inflation / First-Depositor Donation Attack Defense
    // -------------------------------------------------------------------------

    function test_InflationAndPreDepositDonationAttackNeutralized() public {
        // Case A: Attacker donates 100,000 USDC directly to empty vault BEFORE Alice deposits
        vm.prank(attacker);
        usdc.transfer(address(vault), 100_000e6);

        // Alice deposits 100,000 USDC
        uint256 aliceShares = _deposit(alice, 100_000e6);
        assertGt(aliceShares, 0);

        // CRITICAL: Pre-deposit donation must NOT trigger a spurious HWM fee on Alice's principal!
        assertEq(vault.accruePerformanceFee(), 0, "No spurious fee after pre-deposit donation");

        // Alice immediately redeems -> virtual shares absorb half of attacker's $100k donation,
        // meaning attacker permanently burned $100,000 while Alice retains >99.9999% of principal
        vm.prank(alice);
        uint256 redeemed = vault.redeem(aliceShares, alice, alice);
        assertGe(redeemed, 99_999e6, "Virtual shares defense protects >99.999% of Alice principal");
        assertEq(usdc.balanceOf(attacker), 900_000e6, "Attacker permanently lost $100k donation");

        // Case B: Classic 1-wei share + huge donation front-run attack on a fresh empty vault
        CairnVault freshVault = new CairnVault(
            IERC20(address(usdc)),
            "Fresh Cairn USDC",
            "fcrnUSDC",
            admin,
            guardian,
            allocator,
            founderTreasury,
            address(pegGuard),
            PERF_FEE_BPS,
            INITIAL_CAP
        );
        vm.startPrank(attacker);
        usdc.approve(address(freshVault), 1);
        freshVault.deposit(1, attacker);
        usdc.transfer(address(freshVault), 100_000e6);
        vm.stopPrank();

        // Bob deposits 100,000 USDC
        vm.startPrank(bob);
        usdc.approve(address(freshVault), 100_000e6);
        uint256 bobShares = freshVault.deposit(100_000e6, bob);
        assertGt(bobShares, 0);
        uint256 bobOut = freshVault.redeem(bobShares, bob, bob);
        vm.stopPrank();
        // With _decimalsOffset = 6, Bob's rounding loss is negligible (<0.01% vs 50% without offset)
        assertGe(bobOut, 99_990e6, "Virtual shares offset must prevent inflation theft");
    }

    // -------------------------------------------------------------------------
    // 3. Risk Guardrails: Exposure Caps, Liquidity Floor, Cooldown, Slippage
    // -------------------------------------------------------------------------

    function test_RebalanceEnforcesHardPerAdapterCap() public {
        _deposit(alice, 100_000e6);

        // Morpho cap is 40% ($40k). Attempting to push $45k must revert!
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](1);
        pushes[0] = CairnVault.AllocationDelta(address(adapterMorpho), 45_000e6);

        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(CairnVault.AdapterCapExceeded.selector, address(adapterMorpho), 45_000e6, 40_000e6)
        );
        vault.rebalance(pulls, pushes);
    }

    function test_RebalanceEnforcesTier1LiquidityFloor() public {
        _deposit(alice, 100_000e6);

        // Tier-1 floor is 20%. Try pushing 40% Morpho + 30% Fluid + 20% non-tier1 -> wait:
        // Pushing 40% Morpho + 30% Fluid leaves 30% idle (passes).
        // Let's raise Tier-1 floor to 40% via admin, then try pushing 40% Morpho + 30% Fluid (leaves only 30% Tier-1 -> REVERTS!)
        vm.prank(admin);
        vault.setRiskParams(4_000, 50, 10, 1 hours);

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(adapterMorpho), 40_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(adapterFluid), 30_000e6);

        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(CairnVault.LiquidityFloorBreached.selector, 30_000e6, 40_000e6)
        );
        vault.rebalance(pulls, pushes);
    }

    function test_RebalanceEnforcesCooldownAndSlippageGuard() public {
        _deposit(alice, 100_000e6);
        _deployBalanced(100_000e6);

        // Immediate second rebalance reverts due to 1-hour cooldown
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](1);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](0);
        pulls[0] = CairnVault.AllocationDelta(address(adapterFluid), 1_000e6);

        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(CairnVault.RebalanceCooldownActive.selector, block.timestamp + 1 hours)
        );
        vault.rebalance(pulls, pushes);

        // Warp past cooldown, refresh oracle, and inject 3% slippage into Fluid ($150 loss > 10 bps = $100!)
        vm.warp(block.timestamp + 1 hours + 1);
        oracle.setPrice(100_000_000);
        venueFluid.setSimulatedSlippageBps(300);

        CairnVault.AllocationDelta[] memory pulls2 = new CairnVault.AllocationDelta[](1);
        CairnVault.AllocationDelta[] memory pushes2 = new CairnVault.AllocationDelta[](1);
        pulls2[0] = CairnVault.AllocationDelta(address(adapterAave), 10_000e6);
        pushes2[0] = CairnVault.AllocationDelta(address(adapterFluid), 5_000e6);

        vm.prank(allocator);
        vm.expectRevert(); // RebalanceSlippageExceeded
        vault.rebalance(pulls2, pushes2);
    }

    // -------------------------------------------------------------------------
    // 4. Stress Scenarios: April 2026 Liquidity Freeze, Bad Debt, Depeg, Stale Oracle
    // -------------------------------------------------------------------------

    function test_April2026LiquidityFreezeWithdrawalWaterfall() public {
        uint256 dep = 100_000e6;
        _deposit(alice, dep);
        _deployBalanced(dep); // 5k idle, 25k Aave(T1), 10k Comp(T1), 35k Morpho, 25k Fluid

        // Freeze 100% of Morpho ($35k completely locked at 100% utilization!)
        venueMorpho.setLockedLiquidity(35_000e6);

        // maxWithdraw must honestly reflect 65% instant exit capacity ($65,000)
        assertEq(vault.maxWithdraw(alice), 65_000e6, "65% must remain instantly withdrawable despite 100% Morpho freeze");

        // Alice atomically withdraws $65,000 via deterministic waterfall (Idle -> Aave T1 -> Comp T1 -> Fluid)
        vm.prank(alice);
        vault.withdraw(65_000e6, alice, alice);
        assertEq(usdc.balanceOf(alice), 965_000e6);
        assertEq(vault.idleAssets(), 0);
        assertEq(adapterAave.totalAssets(), 0);
        assertEq(adapterComp.totalAssets(), 0);
        assertEq(adapterFluid.totalAssets(), 0);
        assertEq(adapterMorpho.totalAssets(), 35_000e6);

        // Once Morpho utilization normalizes, Alice exits remaining $35,000 cleanly!
        venueMorpho.setLockedLiquidity(0);
        uint256 remShares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 rest = vault.redeem(remShares, alice, alice);
        assertApproxEqAbs(rest, 35_000e6, 2);
    }

    function test_AdapterLossCircuitBreakerHaltsDepositsToImpairedVenue() public {
        _deposit(alice, 100_000e6);
        _deployBalanced(100_000e6); // Fluid has $25k

        // Simulate 2% bad-debt loss on Fluid ($500 loss > 0.50% maxAdapterLossBps)
        venueFluid.simulateLoss(500e6);

        vm.warp(block.timestamp + 2 hours);
        oracle.setPrice(100_000_000);

        // Keeper tries to push $2,000 more into impaired Fluid -> MUST REVERT!
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](1);
        pushes[0] = CairnVault.AllocationDelta(address(adapterFluid), 2_000e6);

        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(
                CairnVault.AdapterLossCircuitBreaker.selector,
                address(adapterFluid),
                24_500e6,
                25_000e6
            )
        );
        vault.rebalance(pulls, pushes);
    }

    function test_ChainlinkDepegAndStaleOracleFailClosedWhileWithdrawalsStayOpen() public {
        uint256 shares = _deposit(alice, 50_000e6);
        _deployBalanced(50_000e6);

        // 1. Depeg USDC to $0.97 (below $0.985 lower bound)
        oracle.setPrice(97_000_000);
        assertEq(vault.maxDeposit(bob), 0);

        vm.startPrank(bob);
        usdc.approve(address(vault), 10_000e6);
        vm.expectRevert();
        vault.deposit(10_000e6, bob);
        vm.stopPrank();

        // CRITICAL: Alice can STILL redeem her shares during depeg!
        vm.prank(alice);
        uint256 out1 = vault.redeem(shares / 2, alice, alice);
        assertApproxEqAbs(out1, 25_000e6, 2);

        // 2. Oracle goes stale (>3600s old)
        oracle.setPrice(100_000_000);
        vm.warp(block.timestamp + 3_601);
        assertEq(vault.maxDeposit(bob), 0);

        // Alice can STILL redeem remaining shares even during stale oracle!
        uint256 remShares2 = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 out2 = vault.redeem(remShares2, alice, alice);
        assertApproxEqAbs(out2, 25_000e6, 2);
    }

    // -------------------------------------------------------------------------
    // 5. Governance, Guardian Risk-Reduction & Zero Founder Custody Proofs
    // -------------------------------------------------------------------------

    function test_GuardianCanOnlyReduceRiskNeverExtractPrincipalOrRaiseCaps() public {
        _deposit(alice, 100_000e6);
        _deployBalanced(100_000e6);

        // Guardian CANNOT raise cap
        vm.prank(guardian);
        vm.expectRevert(
            abi.encodeWithSelector(CairnVault.AdapterCapMustDecrease.selector, 3_000, 3_500)
        );
        vault.reduceAdapterCap(address(adapterFluid), 3_500);

        // Guardian CAN instantly zero cap and recall all funds back into VAULT (not guardian!)
        vm.prank(guardian);
        uint256 recalled = vault.emergencyRecallFromAdapter(address(adapterFluid));
        assertEq(recalled, 25_000e6);
        assertEq(usdc.balanceOf(guardian), 0, "Guardian must NEVER receive recalled assets");
        assertEq(vault.idleAssets(), 30_000e6, "Recalled assets stay 100% inside Vault");

        // Guardian pauses deposits; withdrawals stay open; guardian CANNOT unpause (requires Timelock admin)
        vm.prank(guardian);
        vault.pauseDeposits();
        assertTrue(vault.depositsPaused());
        assertEq(vault.maxDeposit(bob), 0);

        vm.prank(guardian);
        vm.expectRevert();
        vault.unpauseDeposits();

        // Alice can withdraw 100% while deposits are paused!
        uint256 aliceBal = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 out = vault.redeem(aliceBal, alice, alice);
        assertApproxEqAbs(out, 100_000e6, 2);
    }

    function test_ZeroFounderCustodyAdminCannotRescuePrincipalOrExceedHardCeilings() public {
        _deposit(alice, 50_000e6);

        // Admin CANNOT rescue USDC
        vm.prank(admin);
        vm.expectRevert(CairnVault.ProtectedAsset.selector);
        vault.rescueStrayToken(address(usdc), founderTreasury);

        // Admin CANNOT raise fee above 15% immutable ceiling
        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(CairnVault.PerformanceFeeTooHigh.selector, 1_501, 1_500)
        );
        vault.setPerformanceFeeBps(1_501);

        // Admin CANNOT raise adapter cap above 50% immutable ceiling
        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(CairnVault.AdapterCapTooHigh.selector, 5_001, 5_000)
        );
        vault.setAdapterCap(address(adapterMorpho), 5_001);

        // Unauthorized caller CANNOT call adapter directly
        vm.prank(admin);
        vm.expectRevert();
        adapterAave.emergencyWithdraw();
    }

    function test_DepositCapEnforced() public {
        vm.prank(admin);
        vault.setDepositCap(50_000e6);

        _deposit(alice, 50_000e6);
        assertEq(vault.maxDeposit(bob), 0);

        vm.startPrank(bob);
        usdc.approve(address(vault), 1e6);
        vm.expectRevert();
        vault.deposit(1e6, bob);
        vm.stopPrank();
    }
}
