// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue} from "./mocks/Mocks.sol";

/// @notice Expanded stateful fuzzing handler (ADV-08 remediation):
///         exercises deposit, mint, withdraw, redeem, organic yield, simulated losses,
///         quarantine/liftQuarantine lifecycle, constrained rebalance, and CairnFeeSplitter distribution.
contract CairnVaultHandler is Test {
    MockUSDC public usdc;
    CairnVault public vault;
    CairnFeeSplitter public splitter;
    MockYieldVenue public v1;
    MockYieldVenue public v2;
    ERC4626Adapter public a1;
    ERC4626Adapter public a2;

    address public admin;
    address public allocator;
    address public guardian;
    address[] public actors;

    uint256 public ghostTotalDeposited;
    uint256 public ghostTotalWithdrawn;
    uint256 public ghostTotalYieldAdded;
    uint256 public ghostTotalLossInjected;
    uint256 public ghostPrevHwm;

    constructor(
        MockUSDC _usdc,
        CairnVault _vault,
        CairnFeeSplitter _splitter,
        MockYieldVenue _v1,
        MockYieldVenue _v2,
        ERC4626Adapter _a1,
        ERC4626Adapter _a2,
        address _admin,
        address _allocator,
        address _guardian
    ) {
        usdc = _usdc;
        vault = _vault;
        splitter = _splitter;
        v1 = _v1;
        v2 = _v2;
        a1 = _a1;
        a2 = _a2;
        admin = _admin;
        allocator = _allocator;
        guardian = _guardian;
        ghostPrevHwm = vault.highWaterMark();

        actors.push(makeAddr("actor1"));
        actors.push(makeAddr("actor2"));
        actors.push(makeAddr("actor3"));
    }

    function deposit(uint256 actorSeed, uint256 amount) external {
        address actor = actors[actorSeed % actors.length];
        amount = bound(amount, 10e6, 2_000_000e6);
        if (vault.maxDeposit(actor) < amount) return;

        usdc.mint(actor, amount);
        vm.startPrank(actor);
        usdc.approve(address(vault), amount);
        vault.deposit(amount, actor);
        vm.stopPrank();

        ghostTotalDeposited += amount;
        if (vault.highWaterMark() > ghostPrevHwm) {
            ghostPrevHwm = vault.highWaterMark();
        }
    }

    function mintShares(uint256 actorSeed, uint256 assetsTarget) external {
        address actor = actors[actorSeed % actors.length];
        assetsTarget = bound(assetsTarget, 10e6, 1_000_000e6);
        if (vault.maxDeposit(actor) < assetsTarget) return;

        uint256 shares = vault.previewDeposit(assetsTarget);
        if (shares == 0 || shares > vault.maxMint(actor)) return;

        uint256 needed = vault.previewMint(shares);
        usdc.mint(actor, needed);
        vm.startPrank(actor);
        usdc.approve(address(vault), needed);
        uint256 pulled = vault.mint(shares, actor);
        vm.stopPrank();

        ghostTotalDeposited += pulled;
        if (vault.highWaterMark() > ghostPrevHwm) {
            ghostPrevHwm = vault.highWaterMark();
        }
    }

    function withdrawAssets(uint256 actorSeed, uint256 fracBps) external {
        address actor = actors[actorSeed % actors.length];
        uint256 maxW = vault.maxWithdraw(actor);
        if (maxW < 1e6) return;

        fracBps = bound(fracBps, 100, 10_000);
        uint256 amt = (maxW * fracBps) / 10_000;
        if (amt == 0) return;

        vm.prank(actor);
        vault.withdraw(amt, actor, actor);
        ghostTotalWithdrawn += amt;

        if (vault.totalSupply() == 0) {
            ghostPrevHwm = vault.highWaterMark();
        }
    }

    function redeem(uint256 actorSeed, uint256 shareFracBps) external {
        address actor = actors[actorSeed % actors.length];
        uint256 maxSh = vault.maxRedeem(actor);
        if (maxSh == 0) return;

        shareFracBps = bound(shareFracBps, 100, 10_000);
        uint256 shares = (maxSh * shareFracBps) / 10_000;
        if (shares == 0) return;

        vm.prank(actor);
        uint256 assets = vault.redeem(shares, actor, actor);
        ghostTotalWithdrawn += assets;

        if (vault.totalSupply() == 0) {
            ghostPrevHwm = vault.highWaterMark();
        }
    }

    function accrueOrganicYield(uint256 venueSeed, uint256 yieldBps) external {
        MockYieldVenue target = (venueSeed % 2 == 0) ? v1 : v2;
        uint256 tvl = target.totalAssets();
        if (tvl < 100e6) return;
        yieldBps = bound(yieldBps, 1, 200);
        uint256 y = (tvl * yieldBps) / 10_000;
        if (y == 0) return;

        target.accrueYield(y);
        ghostTotalYieldAdded += y;
    }

    function simulateMinorLossAndRecover(uint256 lossBps) external {
        // Exercises small bad-debt / drawdown paths + quarantine + recovery without losing global accounting conservation
        uint256 tvl2 = v2.totalAssets();
        if (tvl2 < 10_000e6 || vault.quarantinedCount() > 0) return;
        lossBps = bound(lossBps, 60, 500); // 0.60% - 5.00% loss > 0.50% breaker
        uint256 loss = (tvl2 * lossBps) / 10_000;
        if (loss == 0) return;

        v2.simulateLoss(loss);
        ghostTotalLossInjected += loss;

        // Quarantine then recover via governance so inflows & accounting stay clean
        vm.prank(guardian);
        vault.quarantineAdapter(address(a2));

        // Verify zero fee accruable while quarantined (ADV-03)
        require(vault.accruePerformanceFee() == 0, "FEE_DURING_QUARANTINE");

        vm.startPrank(admin);
        vault.liftQuarantine(address(a2));
        vault.setAdapterCap(address(a2), 4_000);
        vault.unpauseDeposits();
        vm.stopPrank();

        if (vault.highWaterMark() > ghostPrevHwm) {
            ghostPrevHwm = vault.highWaterMark();
        }
    }

    function rebalanceToCaps(uint256 w1Bps, uint256 w2Bps) external {
        if (vault.depositsPaused() || vault.quarantinedCount() > 0) return;
        uint256 tot = vault.totalAssets();
        if (tot < 1_000e6) return;

        vm.warp(block.timestamp + 2 hours);
        w1Bps = bound(w1Bps, 0, 3_500);
        w2Bps = bound(w2Bps, 0, 3_500);

        uint256 t1 = (tot * w1Bps) / 10_000;
        uint256 t2 = (tot * w2Bps) / 10_000;
        uint256 c1 = a1.totalAssets();
        uint256 c2 = a2.totalAssets();

        uint256 pullCount = (c1 > t1 ? 1 : 0) + (c2 > t2 ? 1 : 0);
        uint256 pushCount = (t1 > c1 ? 1 : 0) + (t2 > c2 ? 1 : 0);
        if (pullCount == 0 && pushCount == 0) return;

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](pullCount);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](pushCount);

        uint256 pi = 0;
        uint256 qi = 0;
        if (c1 > t1) pulls[pi++] = CairnVault.AllocationDelta(address(a1), c1 - t1);
        if (c2 > t2) pulls[pi++] = CairnVault.AllocationDelta(address(a2), c2 - t2);
        if (t1 > c1) pushes[qi++] = CairnVault.AllocationDelta(address(a1), t1 - c1);
        if (t2 > c2) pushes[qi++] = CairnVault.AllocationDelta(address(a2), t2 - c2);

        vm.prank(allocator);
        try vault.rebalance(pulls, pushes) {} catch {}
    }

    function accrueAndDistributeFees() external {
        vault.accruePerformanceFee();
        if (vault.totalSupply() > 0 && vault.highWaterMark() > ghostPrevHwm) {
            ghostPrevHwm = vault.highWaterMark();
        }
        try splitter.distributeAssets() returns (uint256 dist) {
            ghostTotalWithdrawn += dist;
        } catch {}
    }
}

/// @title CairnVaultInvariantTest
/// @notice Expanded stateful invariant suite verifying conservation, caps, solvency, fee-splitter integrity, and HWM monotonicity.
contract CairnVaultInvariantTest is Test {
    MockUSDC internal usdc;
    CairnVault internal vault;
    CairnFeeSplitter internal splitter;
    MockYieldVenue internal v1;
    MockYieldVenue internal v2;
    ERC4626Adapter internal a1;
    ERC4626Adapter internal a2;
    CairnVaultHandler internal handler;

    address internal admin = makeAddr("admin");
    address internal guardian = makeAddr("guardian");
    address internal allocator = makeAddr("allocator");
    address internal treasury = makeAddr("treasury");

    function setUp() public {
        vm.warp(1_765_000_000);
        usdc = new MockUSDC();
        vault = new CairnVault(
            IERC20(address(usdc)),
            "Cairn USDC",
            "crnUSDC",
            admin,
            guardian,
            allocator,
            treasury,
            address(0),
            800,
            100_000_000e6
        );
        splitter = new CairnFeeSplitter(address(vault), admin, treasury);
        v1 = new MockYieldVenue(IERC20(address(usdc)), "V1", "V1");
        v2 = new MockYieldVenue(IERC20(address(usdc)), "V2", "V2");
        a1 = new ERC4626Adapter(address(vault), address(usdc), address(v1), "Aave T1");
        a2 = new ERC4626Adapter(address(vault), address(usdc), address(v2), "Morpho Core");

        vm.startPrank(admin);
        vault.setFeeRecipient(address(splitter));
        vault.addAdapter(address(a1), 4_000, true);
        vault.addAdapter(address(a2), 4_000, false);
        vm.stopPrank();

        handler = new CairnVaultHandler(usdc, vault, splitter, v1, v2, a1, a2, admin, allocator, guardian);
        targetContract(address(handler));
    }

    /// @notice INV-1: Accounting Conservation — totalAssets() always equals idle + sum(adapters).
    function invariant_TotalAssetsAccountingConservation() public view {
        uint256 sum = vault.idleAssets() + a1.totalAssets() + a2.totalAssets();
        assertEq(vault.totalAssets(), sum, "totalAssets conservation violated");
    }

    /// @notice INV-2: Solvency — Total assets held match net inflows + yield - outflows - losses.
    function invariant_GlobalAssetConservation() public view {
        uint256 expected = handler.ghostTotalDeposited() + handler.ghostTotalYieldAdded()
            - handler.ghostTotalWithdrawn() - handler.ghostTotalLossInjected();
        assertApproxEqAbs(vault.totalAssets(), expected, 50, "Global USDC conservation violated");
    }

    /// @notice INV-3: Immutable Ceilings — Fee <= 15%, Adapter caps <= 50%, Founder floor >= 50%.
    function invariant_ImmutableSafetyCeilings() public view {
        assertLe(vault.performanceFeeBps(), vault.MAX_PERFORMANCE_FEE_BPS());
        assertGe(splitter.founderShareBps(), splitter.MIN_FOUNDER_SHARE_BPS());
        (, , , , uint16 cap1, ) = vault.adapterConfigs(address(a1));
        (, , , , uint16 cap2, ) = vault.adapterConfigs(address(a2));
        assertLe(cap1, vault.MAX_ADAPTER_CAP_BPS());
        assertLe(cap2, vault.MAX_ADAPTER_CAP_BPS());
    }

    /// @notice INV-4: Non-Custodial Principal Safety — Admin, Guardian, and Keeper NEVER hold user USDC.
    function invariant_ZeroNonCustodialLeakageToOperators() public view {
        assertEq(usdc.balanceOf(admin), 0, "Admin must hold 0 USDC");
        assertEq(usdc.balanceOf(guardian), 0, "Guardian must hold 0 USDC");
        assertEq(usdc.balanceOf(allocator), 0, "Keeper must hold 0 USDC");
    }

    /// @notice INV-5: HWM Monotonicity while funded — highWaterMark never drops while shares exist.
    function invariant_HighWaterMarkMonotonicWhileFunded() public view {
        if (vault.totalSupply() > 0) {
            assertGe(vault.highWaterMark(), handler.ghostPrevHwm(), "HWM regressed while funded");
        }
    }
}
