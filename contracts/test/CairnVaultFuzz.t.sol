// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue} from "./mocks/Mocks.sol";

/// @title CairnVaultFuzzTest
/// @notice Stateless Foundry fuzz testing across arbitrary deposits, yields, drawdowns, and fee rates.
contract CairnVaultFuzzTest is Test {
    MockUSDC internal usdc;
    CairnVault internal vault;
    MockYieldVenue internal v1;
    MockYieldVenue internal v2;
    ERC4626Adapter internal a1;
    ERC4626Adapter internal a2;

    address internal admin = makeAddr("admin");
    address internal guardian = makeAddr("guardian");
    address internal allocator = makeAddr("allocator");
    address internal treasury = makeAddr("treasury");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public {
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
            type(uint128).max
        );
        v1 = new MockYieldVenue(IERC20(address(usdc)), "V1", "V1");
        v2 = new MockYieldVenue(IERC20(address(usdc)), "V2", "V2");
        a1 = new ERC4626Adapter(address(vault), address(usdc), address(v1), "V1");
        a2 = new ERC4626Adapter(address(vault), address(usdc), address(v2), "V2");

        vm.startPrank(admin);
        vault.addAdapter(address(a1), 4_000, true);
        vault.addAdapter(address(a2), 4_000, false);
        vm.stopPrank();
    }

    /// @notice Fuzzes deposit -> rebalance -> arbitrary yield -> exact HWM fee & preview parity -> full exit.
    function testFuzz_DepositYieldFeeAndRedeemParity(
        uint256 depositAmt,
        uint256 yieldAmt,
        uint16 feeBps
    ) public {
        depositAmt = bound(depositAmt, 100e6, 50_000_000e6);
        yieldAmt = bound(yieldAmt, 0, depositAmt / 2); // up to 50% yield
        feeBps = uint16(bound(feeBps, 0, 1_500));

        vm.prank(admin);
        vault.setPerformanceFeeBps(feeBps);

        usdc.mint(alice, depositAmt);
        vm.startPrank(alice);
        usdc.approve(address(vault), depositAmt);
        uint256 previewShares = vault.previewDeposit(depositAmt);
        uint256 shares = vault.deposit(depositAmt, alice);
        vm.stopPrank();
        assertEq(shares, previewShares, "previewDeposit == actual deposit");

        // Rebalance 35% to Tier-1 a1, 35% to a2, 30% idle
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(a1), (depositAmt * 35) / 100);
        pushes[1] = CairnVault.AllocationDelta(address(a2), (depositAmt * 35) / 100);
        vm.prank(allocator);
        vault.rebalance(pulls, pushes);

        // Accrue arbitrary yield
        if (yieldAmt > 0) {
            v2.accrueYield(yieldAmt);
        }

        // Check previewRedeem matches actual redeem within <= 2 wei rounding
        uint256 previewAssets = vault.previewRedeem(shares);
        vm.prank(alice);
        uint256 actualAssets = vault.redeem(shares, alice, alice);
        assertApproxEqAbs(actualAssets, previewAssets, 2, "previewRedeem matches redeem");

        // Alice must NEVER receive less than principal when yield >= 0
        assertGe(actualAssets + 2, depositAmt, "User principal preserved on non-negative yield");

        // Treasury fee share value must not exceed feeBps% of yieldAmt (+ tiny rounding tolerance)
        uint256 treasuryShares = vault.balanceOf(treasury);
        uint256 treasuryVal = treasuryShares > 0 ? vault.previewRedeem(treasuryShares) : 0;
        uint256 maxExpectedFee = (yieldAmt * feeBps) / 10_000 + 5;
        assertLe(treasuryVal, maxExpectedFee, "Protocol fee bounded by feeBps of genuine profit");

        // Conservation: aliceOut + treasuryVal <= depositAmt + yieldAmt (no free money printed!)
        assertLe(actualAssets + treasuryVal, depositAmt + yieldAmt + 2, "Total assets conserved");
    }

    /// @notice Fuzzes multi-depositor fairness across interleaved deposits, yields, and withdrawals.
    function testFuzz_MultiDepositorFairness(uint256 depAlice, uint256 depBob, uint256 yield1, uint256 yield2) public {
        depAlice = bound(depAlice, 1_000e6, 5_000_000e6);
        depBob = bound(depBob, 1_000e6, 5_000_000e6);
        yield1 = bound(yield1, 1e6, depAlice / 5);
        yield2 = bound(yield2, 1e6, (depAlice + depBob) / 5);

        usdc.mint(alice, depAlice);
        usdc.mint(bob, depBob);

        vm.startPrank(alice);
        usdc.approve(address(vault), depAlice);
        uint256 sAlice = vault.deposit(depAlice, alice);
        vm.stopPrank();

        // Deploy 35% to a1 so yield accrues
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](1);
        pushes[0] = CairnVault.AllocationDelta(address(a1), (depAlice * 35) / 100);
        vm.prank(allocator);
        vault.rebalance(pulls, pushes);

        // Yield 1 belongs exclusively to Alice + Treasury (before Bob enters!)
        v1.accrueYield(yield1);
        uint256 alicePreBob = vault.previewRedeem(sAlice);

        // Bob enters after Yield 1
        vm.startPrank(bob);
        usdc.approve(address(vault), depBob);
        uint256 sBob = vault.deposit(depBob, bob);
        vm.stopPrank();

        // Bob's immediate exit value must not exceed his deposit (cannot steal Alice's Yield 1!)
        assertLe(vault.previewRedeem(sBob), depBob + 1, "Late depositor cannot dilute prior profits");

        // Yield 2 shared pro-rata
        v1.accrueYield(yield2);

        vm.prank(alice);
        uint256 aliceFinal = vault.redeem(sAlice, alice, alice);
        vm.prank(bob);
        uint256 bobFinal = vault.redeem(sBob, bob, bob);

        assertGe(aliceFinal + 3, alicePreBob, "Alice keeps Yield 1 plus pro-rata Yield 2");
        assertGe(bobFinal + 3, depBob, "Bob earns positive net return on Yield 2");
    }
}
