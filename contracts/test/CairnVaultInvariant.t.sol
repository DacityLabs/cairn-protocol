// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue} from "./mocks/Mocks.sol";

/// @notice Stateful fuzzing handler executing randomized user deposits, withdrawals, yields, losses, and rebalances.
contract CairnVaultHandler is Test {
    MockUSDC public usdc;
    CairnVault public vault;
    MockYieldVenue public v1;
    MockYieldVenue public v2;
    ERC4626Adapter public a1;
    ERC4626Adapter public a2;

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
        MockYieldVenue _v1,
        MockYieldVenue _v2,
        ERC4626Adapter _a1,
        ERC4626Adapter _a2,
        address _allocator,
        address _guardian
    ) {
        usdc = _usdc;
        vault = _vault;
        v1 = _v1;
        v2 = _v2;
        a1 = _a1;
        a2 = _a2;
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
        if (vault.depositsPaused() || vault.maxDeposit(actor) < amount) return;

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
        yieldBps = bound(yieldBps, 1, 200); // 0.01% to 2.00% organic interest step
        uint256 y = (tvl * yieldBps) / 10_000;
        if (y == 0) return;

        target.accrueYield(y);
        ghostTotalYieldAdded += y;
    }

    function rebalanceToCaps(uint256 w1Bps, uint256 w2Bps) external {
        if (vault.depositsPaused()) return;
        uint256 tot = vault.totalAssets();
        if (tot < 1_000e6) return;

        vm.warp(block.timestamp + 2 hours);
        // Keep weights inside valid [0, 35%] so tier-1 floor (>=20% incl. idle) holds
        w1Bps = bound(w1Bps, 0, 3_500);
        w2Bps = bound(w2Bps, 0, 3_500);

        uint256 t1 = (tot * w1Bps) / 10_000;
        uint256 t2 = (tot * w2Bps) / 10_000;
        uint256 c1 = a1.totalAssets();
        uint256 c2 = a2.totalAssets();

        // Pull from whichever adapter is above target; push to whichever is below target
        CairnVault.AllocationDelta[] memory pulls;
        CairnVault.AllocationDelta[] memory pushes;

        uint256 pullCount = (c1 > t1 ? 1 : 0) + (c2 > t2 ? 1 : 0);
        uint256 pushCount = (t1 > c1 ? 1 : 0) + (t2 > c2 ? 1 : 0);
        if (pullCount == 0 && pushCount == 0) return;

        pulls = new CairnVault.AllocationDelta[](pullCount);
        pushes = new CairnVault.AllocationDelta[](pushCount);

        uint256 pi = 0;
        uint256 qi = 0;
        if (c1 > t1) pulls[pi++] = CairnVault.AllocationDelta(address(a1), c1 - t1);
        if (c2 > t2) pulls[pi++] = CairnVault.AllocationDelta(address(a2), c2 - t2);
        if (t1 > c1) pushes[qi++] = CairnVault.AllocationDelta(address(a1), t1 - c1);
        if (t2 > c2) pushes[qi++] = CairnVault.AllocationDelta(address(a2), t2 - c2);

        vm.prank(allocator);
        try vault.rebalance(pulls, pushes) {} catch {}
    }

    function accrueFee() external {
        vault.accruePerformanceFee();
        if (vault.totalSupply() > 0 && vault.highWaterMark() > ghostPrevHwm) {
            ghostPrevHwm = vault.highWaterMark();
        }
    }
}

/// @title CairnVaultInvariantTest
/// @notice Stateful invariant test suite checking protocol-wide conservation, caps, solvency, and HWM monotonicity.
contract CairnVaultInvariantTest is Test {
    MockUSDC internal usdc;
    CairnVault internal vault;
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
        v1 = new MockYieldVenue(IERC20(address(usdc)), "V1", "V1");
        v2 = new MockYieldVenue(IERC20(address(usdc)), "V2", "V2");
        a1 = new ERC4626Adapter(address(vault), address(usdc), address(v1), "Aave T1");
        a2 = new ERC4626Adapter(address(vault), address(usdc), address(v2), "Morpho Core");

        vm.startPrank(admin);
        vault.addAdapter(address(a1), 4_000, true);
        vault.addAdapter(address(a2), 4_000, false);
        vm.stopPrank();

        handler = new CairnVaultHandler(usdc, vault, v1, v2, a1, a2, allocator, guardian);
        targetContract(address(handler));
    }

    /// @notice INV-1: Accounting Conservation — totalAssets() always equals idle + sum(adapters).
    function invariant_TotalAssetsAccountingConservation() public view {
        uint256 sum = vault.idleAssets() + a1.totalAssets() + a2.totalAssets();
        assertEq(vault.totalAssets(), sum, "totalAssets conservation violated");
    }

    /// @notice INV-2: Solvency — Total assets held match net inflows + yield - outflows.
    function invariant_GlobalAssetConservation() public view {
        uint256 expected = handler.ghostTotalDeposited() + handler.ghostTotalYieldAdded()
            - handler.ghostTotalWithdrawn() - handler.ghostTotalLossInjected();
        assertApproxEqAbs(vault.totalAssets(), expected, 50, "Global USDC conservation violated");
    }

    /// @notice INV-3: Immutable Ceilings — Fee <= 15%, Adapter caps <= 50%.
    function invariant_ImmutableSafetyCeilings() public view {
        assertLe(vault.performanceFeeBps(), vault.MAX_PERFORMANCE_FEE_BPS());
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
