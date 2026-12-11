// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {AaveV3Adapter} from "../src/adapters/AaveV3Adapter.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {CompoundV3Adapter} from "../src/adapters/CompoundV3Adapter.sol";

/// @notice Live Base Mainnet Fork E2E Simulation Script (read-only simulation, never broadcast).
contract SimulateBaseMainnetLifecycle is Script {
    address constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address constant BASE_AAVE_POOL = 0xA238Dd80C259a72e81d7e4664a9801593F98d1c5;
    address constant BASE_COMPOUND_COMET = 0xb125E6687d4313864e53df431d5425969c15Eb2F;
    address constant BASE_FLUID_FUSDC = 0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169;
    address constant BASE_MORPHO_GTUSDCP = 0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61;
    address constant BASE_CHAINLINK_USDC_USD = 0x7e860098F58bBFC8648a4311b374B1D669a2bc6B;
    address constant BASE_SEQUENCER_FEED = 0xBCF85224fc0756B9Fa45aA7892530B47e10b6433;
    address constant BASE_USDC_WHALE = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant ADMIN = address(0xAD001);
    address constant FOUNDER_SAFE = address(0xF00D1);
    address constant DEPOSITOR = address(0xD3905);

    CairnVault internal vault;
    CairnFeeSplitter internal splitter;
    AaveV3Adapter internal aave;
    CompoundV3Adapter internal comp;
    ERC4626Adapter internal fluid;
    ERC4626Adapter internal morpho;

    function runTier1() external {
        require(block.chainid == 8453, "Must fork Base Mainnet");
        _deployBaseCore();
        aave = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_POOL, "Aave V3 Base");
        comp = new CompoundV3Adapter(address(vault), BASE_USDC, BASE_COMPOUND_COMET, "Compound V3");
        vm.startPrank(ADMIN);
        vault.addAdapter(address(aave), 3_500, true);
        vault.addAdapter(address(comp), 2_500, true);
        vm.stopPrank();

        uint256 shares = _fundAndDeposit(100_000e6);
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(aave), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(comp), 20_000e6);
        vm.prank(ADMIN);
        vault.rebalance(pulls, pushes);

        console2.log("[Tier-1] Aave V3 assets:", aave.totalAssets(), "APY bps:", aave.estimatedApyBps());
        console2.log("[Tier-1] Compound V3   :", comp.totalAssets(), "APY bps:", comp.estimatedApyBps());
        _warpAccrueAndExit(100_000e6, shares, 50e6);
    }

    function runFluidAndAave() external {
        require(block.chainid == 8453, "Must fork Base Mainnet");
        _deployBaseCore();
        aave = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_POOL, "Aave V3 Base");
        fluid = new ERC4626Adapter(address(vault), BASE_USDC, BASE_FLUID_FUSDC, "Fluid fUSDC");
        vm.startPrank(ADMIN);
        vault.addAdapter(address(aave), 3_500, true);
        vault.addAdapter(address(fluid), 3_500, false);
        vm.stopPrank();

        uint256 shares = _fundAndDeposit(100_000e6);
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(aave), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(fluid), 30_000e6);
        vm.prank(ADMIN);
        vault.rebalance(pulls, pushes);

        console2.log("[Fluid+Aave] Aave V3 assets:", aave.totalAssets());
        console2.log("[Fluid+Aave] Fluid fUSDC   :", fluid.totalAssets());
        _warpAccrueAndExit(100_000e6, shares, 100e6);
    }

    function runMorphoAndAave() external {
        require(block.chainid == 8453, "Must fork Base Mainnet");
        _deployBaseCore();
        aave = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_POOL, "Aave V3 Base");
        morpho = new ERC4626Adapter(address(vault), BASE_USDC, BASE_MORPHO_GTUSDCP, "Morpho Prime");
        vm.startPrank(ADMIN);
        vault.addAdapter(address(aave), 3_500, true);
        vault.addAdapter(address(morpho), 4_000, false);
        vm.stopPrank();

        uint256 shares = _fundAndDeposit(100_000e6);
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(aave), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(morpho), 35_000e6);
        vm.prank(ADMIN);
        vault.rebalance(pulls, pushes);

        console2.log("[Morpho+Aave] Aave V3 assets:", aave.totalAssets());
        console2.log("[Morpho+Aave] Morpho Prime  :", morpho.totalAssets());
        _warpAccrueAndExit(100_000e6, shares, 80e6);
    }

    function _deployBaseCore() internal {
        ChainlinkPegGuard pegGuard = new ChainlinkPegGuard(
            BASE_CHAINLINK_USDC_USD, BASE_SEQUENCER_FEED, 98_500_000, 101_500_000, 90_000, 3_600
        );
        (bool healthy, int256 price, uint256 updatedAt) = pegGuard.isPegHealthy();
        console2.log("Chainlink USDC/USD:", uint256(price), "updatedAt:", updatedAt);
        require(healthy, "Peg unhealthy");

        vault = new CairnVault(
            IERC20(BASE_USDC), "Cairn USDC", "crnUSDC",
            ADMIN, ADMIN, ADMIN, FOUNDER_SAFE, address(pegGuard), 800, 25_000_000e6
        );
        splitter = new CairnFeeSplitter(address(vault), ADMIN, FOUNDER_SAFE);
        vm.prank(ADMIN);
        vault.setFeeRecipient(address(splitter));
    }

    function _fundAndDeposit(uint256 depositAmt) internal returns (uint256 shares) {
        vm.prank(BASE_USDC_WHALE);
        require(IERC20(BASE_USDC).transfer(DEPOSITOR, depositAmt + 100e6), "whale transfer");
        vm.startPrank(DEPOSITOR);
        IERC20(BASE_USDC).approve(address(vault), depositAmt + 100e6);
        vault.deposit(100e6, address(0xdead));
        shares = vault.deposit(depositAmt, DEPOSITOR);
        vm.stopPrank();
    }

    function _warpAccrueAndExit(uint256 depositAmt, uint256 shares, uint256 minProfit) internal {
        vm.warp(block.timestamp + 30 days);

        uint256 profit30d = vault.totalAssets() - (depositAmt + 100e6);
        console2.log("30-Day Real Gross Profit (micro-USDC):", profit30d);
        require(profit30d >= minProfit, "Low real 30d profit");

        vault.accruePerformanceFee();
        uint256 founderUsdc = splitter.distributeAssets();
        console2.log("Founder Safe 8% HWM Fee (micro-USDC) :", founderUsdc);
        require(founderUsdc > 0 && IERC20(BASE_USDC).balanceOf(FOUNDER_SAFE) == founderUsdc, "Fee mismatch");

        vm.prank(DEPOSITOR);
        uint256 redeemed = vault.redeem(shares, DEPOSITOR, DEPOSITOR);
        console2.log("Depositor Net Redeemed (micro-USDC)  :", redeemed);
        require(redeemed > depositAmt, "No net profit");
    }
}
