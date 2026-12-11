// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue, MockAggregatorV3} from "./mocks/Mocks.sol";

/// @title CairnAccountingAuditTest
/// @notice Exact wei-by-wei forensic reconciliation of the reported $50,000 deposit / $6,000 yield /
///         $479.999998 fee / $50,919.693435 redemption discrepancy + ERC-4626 preview parity audit.
contract CairnAccountingAuditTest is Test {
    address constant DEAD = address(0x000000000000000000000000000000000000dEaD);

    MockUSDC usdc;
    CairnVault vault;
    CairnFeeSplitter splitter;
    ERC4626Adapter aAave;
    ERC4626Adapter aMorpho;
    ERC4626Adapter aFluid;
    ERC4626Adapter aComp;

    address deployer = address(0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266);
    address user1 = address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8);
    address founderTreasury = makeAddr("founderTreasury");

    function _deployFresh(bool seedDeployer250k) internal {
        vm.warp(1_797_000_000);
        usdc = new MockUSDC();
        MockAggregatorV3 priceFeed = new MockAggregatorV3();
        MockAggregatorV3 seqFeed = new MockAggregatorV3();
        priceFeed.setPrice(100_000_000);
        seqFeed.setRoundData(1, 0, block.timestamp - 7200, 1);

        ChainlinkPegGuard pegGuard = new ChainlinkPegGuard(
            address(priceFeed), address(seqFeed), 98_500_000, 101_500_000, 90_000, 3_600
        );

        vault = new CairnVault(
            IERC20(address(usdc)), "Cairn USDC", "crnUSDC",
            deployer, deployer, deployer, founderTreasury, address(pegGuard), 800, 10_000_000e6
        );
        splitter = new CairnFeeSplitter(address(vault), deployer, founderTreasury);

        MockYieldVenue vAave = new MockYieldVenue(IERC20(address(usdc)), "Aave", "aUSDC");
        MockYieldVenue vMorpho = new MockYieldVenue(IERC20(address(usdc)), "Morpho", "mUSDC");
        MockYieldVenue vFluid = new MockYieldVenue(IERC20(address(usdc)), "Fluid", "fUSDC");
        MockYieldVenue vComp = new MockYieldVenue(IERC20(address(usdc)), "Comp", "cUSDC");

        aAave = new ERC4626Adapter(address(vault), address(usdc), address(vAave), "Aave V3");
        aMorpho = new ERC4626Adapter(address(vault), address(usdc), address(vMorpho), "Morpho Prime");
        aFluid = new ERC4626Adapter(address(vault), address(usdc), address(vFluid), "Fluid fUSDC");
        aComp = new ERC4626Adapter(address(vault), address(usdc), address(vComp), "Compound V3");

        vm.startPrank(deployer);
        vault.setFeeRecipient(address(splitter));
        vault.addAdapter(address(aAave), 3_500, true);
        vault.addAdapter(address(aMorpho), 4_000, false);
        vault.addAdapter(address(aFluid), 3_000, false);
        vault.addAdapter(address(aComp), 2_500, true);

        usdc.mint(deployer, 500_000e6);
        usdc.approve(address(vault), 250_100e6);
        vault.deposit(100e6, DEAD);
        if (seedDeployer250k) {
            vault.deposit(250_000e6, deployer);
            CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
            CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](4);
            pushes[0] = CairnVault.AllocationDelta(address(aAave), 62_500e6);
            pushes[1] = CairnVault.AllocationDelta(address(aMorpho), 87_500e6);
            pushes[2] = CairnVault.AllocationDelta(address(aFluid), 62_500e6);
            pushes[3] = CairnVault.AllocationDelta(address(aComp), 25_000e6);
            vault.rebalance(pulls, pushes);
        }
        vm.stopPrank();
    }

    /// @notice Exact forensic reproduction of the reported $50,000 -> $50,919.693435 scenario.
    function test_ForensicReconciliation_ExactDiscrepancyTrace() public {
        _deployFresh(true);

        uint256 deadShares = vault.balanceOf(DEAD);
        uint256 deployerShares = vault.balanceOf(deployer);
        assertEq(deadShares, 100e12, "Dead seed shares");
        assertEq(deployerShares, 250_000e12, "Pre-existing deployer shares");
        assertEq(vault.totalAssets(), 250_100e6, "Pre-existing TVL before User1");

        // Step 1: User1 deposits $50,000 USDC
        usdc.mint(user1, 50_000e6);
        vm.startPrank(user1);
        usdc.approve(address(vault), 50_000e6);
        uint256 user1Shares = vault.deposit(50_000e6, user1);
        vm.stopPrank();
        assertEq(user1Shares, 50_000e12, "User1 minted exact 1:1 shares");
        assertEq(vault.totalAssets(), 300_100e6, "Total TVL = $300,100");

        // Step 2: $6,000 organic yield accrues to the $300,100 pool
        usdc.mint(address(vault), 6_000e6);
        assertEq(vault.totalAssets(), 306_100e6, "Total assets with $6k yield = $306,100");

        // Step 3: Permissionless fee accrual & USDC distribution to founderTreasury
        vm.prank(user1);
        uint256 founderFeeUsdc = splitter.distributeAssets();

        // Step 4: User1 redeems 100% of shares
        vm.prank(user1);
        uint256 user1Redeemed = vault.redeem(user1Shares, user1, user1);

        // Step 5: Deployer redeems 100% of shares to verify ZERO stranded/missing funds!
        vm.prank(deployer);
        uint256 deployerRedeemed = vault.redeem(deployerShares, deployer, deployer);

        // Remaining value belongs strictly to 0xdead ($100 seed + its pro-rata 0.03332% yield + rounding dust)
        uint256 remainingDeadVal = vault.totalAssets();
        uint256 totalAccountedOut = founderFeeUsdc + user1Redeemed + deployerRedeemed + remainingDeadVal;

        console2.log("=== EXACT WEI-BY-WEI RECONCILIATION (micro-USDC = 1e-6) ===");
        console2.log("Total Inflows (100 + 250,000 + 50,000 + 6,000):", uint256(306_100e6));
        console2.log("Founder Treasury 8% HWM Fee                  :", founderFeeUsdc);
        console2.log("User #1 Redeemed (16.6611% of pool)          :", user1Redeemed);
        console2.log("Deployer Redeemed (83.3056% of pool)         :", deployerRedeemed);
        console2.log("Remaining 0xdead Seed + Yield + Dust         :", remainingDeadVal);
        console2.log("SUM OF ALL OUTFLOWS + REMAINING              :", totalAccountedOut);
        console2.log("UNACCOUNTED WEI DELTA                        :", uint256(306_100e6) - totalAccountedOut);

        // Exact reproduction of prior reported values to the micro-USDC!
        assertEq(founderFeeUsdc, 479_999_998, "Exact 8% fee reproduction ($479.999998)");
        assertEq(user1Redeemed, 50_919_693_435, "Exact User1 redemption reproduction ($50,919.693435)");
        assertEq(totalAccountedOut, 306_100e6, "ZERO WEI UNACCOUNTED - 100% conservation");
    }

    /// @notice Clean single-user scenario ($100 dead seed + $50k User1 ONLY + $6k yield) -> ~$55,508.98!
    function test_ForensicReconciliation_CleanSingleDepositor50k() public {
        _deployFresh(false); // Only $100 dead seed!

        usdc.mint(user1, 50_000e6);
        vm.startPrank(user1);
        usdc.approve(address(vault), 50_000e6);
        uint256 user1Shares = vault.deposit(50_000e6, user1);
        vm.stopPrank();

        usdc.mint(address(vault), 6_000e6);
        vm.prank(user1);
        uint256 founderFee = splitter.distributeAssets();

        vm.prank(user1);
        uint256 user1Redeemed = vault.redeem(user1Shares, user1, user1);
        uint256 deadRemaining = vault.totalAssets();

        console2.log("=== CLEAN SINGLE-DEPOSITOR ($100 dead + $50k user + $6k yield) ===");
        console2.log("Founder Fee ($480 expected)       :", founderFee);
        console2.log("User1 Redeemed (~$55,508.98)      :", user1Redeemed);
        console2.log("0xdead Seed + Pro-Rata (~$111.02) :", deadRemaining);
        assertEq(founderFee + user1Redeemed + deadRemaining, 56_100e6, "Exact 0-wei conservation");
        // $100 / $50,100 = 0.1996% of net $5,520 = $11.017964 stays with 0xdead!
        assertApproxEqAbs(user1Redeemed, 55_508_982_035, 10, "Exact single-user net redemption");
    }
}
