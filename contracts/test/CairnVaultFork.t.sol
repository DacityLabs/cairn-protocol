// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {AaveV3Adapter} from "../src/adapters/AaveV3Adapter.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {CompoundV3Adapter} from "../src/adapters/CompoundV3Adapter.sol";

/// @title CairnVaultBaseMainnetForkTest
/// @notice End-to-end LIVE BASE MAINNET FORK integration tests against REAL deployed protocols:
///         - Circle USDC (Base):               0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
///         - Aave V3 Pool (Base):              0xA238Dd80C259a72e81d7e4664a9801593F98d1c5
///         - Fluid Lending fUSDC (Base):       0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169
///         - Compound V3 Comet (Base):         0xb125E6687d4313864e53df431d5425969c15Eb2F
///         - Morpho Spark USDC Vault (Base):   0x7BfA7C4f149E7415b73bdeDfe609237e29CBF34A
///         - Chainlink USDC/USD (Base):        0x7e860098F58bBFC8648a4311b374B1D669a2bc6B
///         - Chainlink Base L2 Sequencer Feed: 0xBCF85224fc0756B9Fa45aA7892530B47e10b6433
contract CairnVaultBaseMainnetForkTest is Test {
    address internal constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address internal constant BASE_AAVE_POOL = 0xA238Dd80C259a72e81d7e4664a9801593F98d1c5;
    address internal constant BASE_FLUID_FUSDC = 0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169;
    address internal constant BASE_COMPOUND_COMET = 0xb125E6687d4313864e53df431d5425969c15Eb2F;
    address internal constant BASE_MORPHO_GTUSDCP = 0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61;
    address internal constant BASE_CHAINLINK_USDC_USD = 0x7e860098F58bBFC8648a4311b374B1D669a2bc6B;
    address internal constant BASE_SEQUENCER_FEED = 0xBCF85224fc0756B9Fa45aA7892530B47e10b6433;
    address internal constant BASE_USDC_WHALE = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;

    CairnVault internal vault;
    CairnFeeSplitter internal splitter;
    ChainlinkPegGuard internal pegGuard;
    AaveV3Adapter internal aaveAdapter;
    ERC4626Adapter internal fluidAdapter;
    CompoundV3Adapter internal compAdapter;
    ERC4626Adapter internal morphoAdapter;

    address internal admin = makeAddr("baseTimelock");
    address internal guardian = makeAddr("baseGuardian");
    address internal keeper = makeAddr("baseKeeper");
    address internal founderSafe = makeAddr("founderTreasurySafe");
    address internal depositor = makeAddr("baseWhaleDepositor");

    function setUp() public {
        if (block.chainid != 8453) return;

        pegGuard = new ChainlinkPegGuard(
            BASE_CHAINLINK_USDC_USD,
            BASE_SEQUENCER_FEED,
            98_500_000,  // $0.985
            101_500_000, // $1.015
            90_000,      // 25h buffer for Base 24h heartbeat (M-01)
            3_600        // 1h Base L2 Sequencer recovery grace period (H-02)
        );

        vault = new CairnVault(
            IERC20(BASE_USDC),
            "Cairn Contagion-Isolated USDC",
            "crnUSDC",
            admin,
            guardian,
            keeper,
            founderSafe,
            address(pegGuard),
            800,           // 8.00% HWM performance fee
            25_000_000e6   // $25M cap
        );

        splitter = new CairnFeeSplitter(address(vault), admin, founderSafe);

        vm.prank(admin);
        vault.setFeeRecipient(address(splitter));
    }

    function _fundAndSeed(uint256 depositAmt) internal returns (uint256 shares) {
        vm.prank(BASE_USDC_WHALE);
        require(IERC20(BASE_USDC).transfer(depositor, depositAmt + 100e6), "whale transfer failed");

        vm.startPrank(depositor);
        IERC20(BASE_USDC).approve(address(vault), depositAmt + 100e6);
        vault.deposit(100e6, address(0xdead));
        shares = vault.deposit(depositAmt, depositor);
        vm.stopPrank();
    }

    /// @notice Verifies live Base Mainnet Chainlink USDC/USD + L2 Sequencer + Aave V3 + Compound V3 + 30d real interest + HWM fee + exit.
    function testFork_BaseMainnetLiveTier1AaveAndCompound() public {
        if (block.chainid != 8453) {
            vm.skip(true);
            return;
        }

        aaveAdapter = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_POOL, "Aave V3 Base USDC");
        compAdapter = new CompoundV3Adapter(address(vault), BASE_USDC, BASE_COMPOUND_COMET, "Compound V3 Comet");

        vm.startPrank(admin);
        vault.addAdapter(address(aaveAdapter), 3_500, true);
        vault.addAdapter(address(compAdapter), 2_500, true);
        vm.stopPrank();

        (bool healthy, int256 price, uint256 updatedAt) = pegGuard.isPegHealthy();
        console2.log("Base Chainlink USDC/USD:", uint256(price), "updatedAt:", updatedAt);
        assertTrue(healthy, "Live Base Chainlink USDC/USD + Sequencer must be healthy");

        uint256 depositAmt = 100_000e6;
        uint256 shares = _fundAndSeed(depositAmt);

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(aaveAdapter), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(compAdapter), 20_000e6);

        vm.prank(keeper);
        vault.rebalance(pulls, pushes);

        console2.log("Aave V3 live assets    :", aaveAdapter.totalAssets(), "APY bps:", aaveAdapter.estimatedApyBps());
        console2.log("Compound V3 live assets:", compAdapter.totalAssets(), "APY bps:", compAdapter.estimatedApyBps());
        assertApproxEqAbs(vault.totalAssets(), depositAmt + 100e6, 20);

        vm.warp(block.timestamp + 30 days);

        uint256 assetsAfter30d = vault.totalAssets();
        uint256 profit30d = assetsAfter30d - (depositAmt + 100e6);
        console2.log("30-Day Real Tier-1 Gross Profit (micro-USDC):", profit30d);
        assertGt(profit30d, 50e6, "Real 30d interest accrued on live Aave V3 + Compound V3");

        uint256 feeShares = vault.accruePerformanceFee();
        assertGt(feeShares, 0);

        uint256 founderUsdc = splitter.distributeAssets();
        console2.log("Founder Treasury Realized 30d Fee (micro-USDC):", founderUsdc);
        assertGt(founderUsdc, 4e6);
        assertEq(IERC20(BASE_USDC).balanceOf(founderSafe), founderUsdc);

        vm.prank(depositor);
        uint256 redeemed = vault.redeem(shares, depositor, depositor);
        console2.log("Depositor Net Redeemed (micro-USDC):", redeemed);
        assertGt(redeemed, depositAmt + 45e6);
    }

    /// @notice Verifies live Base Mainnet Fluid Lending fUSDC + Tier-1 Aave V3 real deposit, 30d accrual, HWM fee & exit.
    function testFork_BaseMainnetLiveFluidAndAave() public {
        if (block.chainid != 8453) {
            vm.skip(true);
            return;
        }

        aaveAdapter = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_POOL, "Aave V3 Base USDC");
        fluidAdapter = new ERC4626Adapter(address(vault), BASE_USDC, BASE_FLUID_FUSDC, "Fluid Lending fUSDC");

        vm.startPrank(admin);
        vault.addAdapter(address(aaveAdapter), 3_500, true);
        vault.addAdapter(address(fluidAdapter), 3_500, false);
        vm.stopPrank();

        uint256 depositAmt = 100_000e6;
        uint256 shares = _fundAndSeed(depositAmt);

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(aaveAdapter), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(fluidAdapter), 30_000e6);

        vm.prank(keeper);
        vault.rebalance(pulls, pushes);

        console2.log("Aave V3 live assets:", aaveAdapter.totalAssets());
        console2.log("Fluid fUSDC assets :", fluidAdapter.totalAssets());
        assertApproxEqAbs(vault.totalAssets(), depositAmt + 100e6, 20);

        vm.warp(block.timestamp + 30 days);

        uint256 profit30d = vault.totalAssets() - (depositAmt + 100e6);
        console2.log("30-Day Real Aave+Fluid Gross Profit (micro-USDC):", profit30d);
        assertGt(profit30d, 100e6);

        vault.accruePerformanceFee();
        uint256 founderUsdc = splitter.distributeAssets();
        console2.log("Founder Treasury 30d Fee (micro-USDC):", founderUsdc);
        assertGt(founderUsdc, 7e6);

        vm.prank(depositor);
        uint256 redeemed = vault.redeem(shares, depositor, depositor);
        console2.log("Depositor Net Redeemed (micro-USDC):", redeemed);
        assertGt(redeemed, depositAmt + 90e6);
    }

    /// @notice Verifies live Base Mainnet Morpho Gauntlet Prime (gtUSDCp) + Tier-1 Aave V3 + Fluid + Compound 4-protocol lifecycle!
    function testFork_BaseMainnetLiveFourProtocolLifecycle() public {
        if (block.chainid != 8453) {
            vm.skip(true);
            return;
        }

        aaveAdapter = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_POOL, "Aave V3 Base USDC");
        fluidAdapter = new ERC4626Adapter(address(vault), BASE_USDC, BASE_FLUID_FUSDC, "Fluid Lending fUSDC");
        compAdapter = new CompoundV3Adapter(address(vault), BASE_USDC, BASE_COMPOUND_COMET, "Compound V3 Comet");
        morphoAdapter = new ERC4626Adapter(address(vault), BASE_USDC, BASE_MORPHO_GTUSDCP, "Morpho Gauntlet Prime");

        vm.startPrank(admin);
        vault.addAdapter(address(aaveAdapter), 3_500, true);
        vault.addAdapter(address(fluidAdapter), 3_500, false);
        vault.addAdapter(address(compAdapter), 2_500, true);
        vault.addAdapter(address(morphoAdapter), 4_000, false);
        vm.stopPrank();

        uint256 depositAmt = 100_000e6;
        uint256 shares = _fundAndSeed(depositAmt);

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](4);
        pushes[0] = CairnVault.AllocationDelta(address(aaveAdapter), 25_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(morphoAdapter), 30_000e6);
        pushes[2] = CairnVault.AllocationDelta(address(fluidAdapter), 30_000e6);
        pushes[3] = CairnVault.AllocationDelta(address(compAdapter), 10_000e6);

        vm.prank(keeper);
        vault.rebalance(pulls, pushes);

        console2.log("=== LIVE BASE MAINNET 4-PROTOCOL ALLOCATION ===");
        console2.log("Aave V3 assets      :", aaveAdapter.totalAssets(), "APY bps:", aaveAdapter.estimatedApyBps());
        console2.log("Morpho Prime assets :", morphoAdapter.totalAssets());
        console2.log("Fluid fUSDC assets  :", fluidAdapter.totalAssets());
        console2.log("Compound V3 assets  :", compAdapter.totalAssets(), "APY bps:", compAdapter.estimatedApyBps());
        console2.log("Tier-1 Liquid Floor :", vault.tier1LiquidAssets());

        assertApproxEqAbs(vault.totalAssets(), depositAmt + 100e6, 25);
        assertGe(vault.tier1LiquidAssets(), 35_000e6);

        vm.warp(block.timestamp + 30 days);

        uint256 assetsAfter30d = vault.totalAssets();
        console2.log("30-Day 4-Protocol Gross Profit (micro-USDC):", assetsAfter30d - (depositAmt + 100e6));
        assertGt(assetsAfter30d, depositAmt + 100e6 + 150e6);

        uint256 feeShares = vault.accruePerformanceFee();
        assertGt(feeShares, 0);

        uint256 founderUsdc = splitter.distributeAssets();
        console2.log("Founder Treasury Realized 30d Fee (micro-USDC):", founderUsdc);
        assertGt(founderUsdc, 10e6);
        assertEq(IERC20(BASE_USDC).balanceOf(founderSafe), founderUsdc);

        vm.prank(depositor);
        uint256 redeemed = vault.redeem(shares, depositor, depositor);
        console2.log("Depositor Net Redeemed (micro-USDC):", redeemed);
        assertGt(redeemed, depositAmt + 130e6);
        assertEq(IERC20(BASE_USDC).balanceOf(depositor), redeemed);
    }
}
