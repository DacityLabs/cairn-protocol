// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue, MockAggregatorV3} from "../test/mocks/Mocks.sol";

/// @title DeployTestnet
/// @notice End-to-end deployment script for Local Anvil (31337) and Base Sepolia Testnet (84532).
contract DeployTestnet is Script {
    address public constant DEAD_ADDRESS = 0x000000000000000000000000000000000000dEaD;

    struct DeployedStack {
        MockUSDC usdc;
        TimelockController timelock;
        ChainlinkPegGuard pegGuard;
        CairnVault vault;
        CairnFeeSplitter splitter;
        address aAave;
        address aMorpho;
        address aFluid;
        address aComp;
    }

    function run() external {
        uint256 deployerKey = vm.envOr(
            "DEPLOYER_PRIVATE_KEY",
            uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80)
        );
        address deployer = vm.addr(deployerKey);
        address founderSafe = vm.envOr("FOUNDER_TREASURY_SAFE", deployer);
        address guardianSafe = vm.envOr("GUARDIAN_SAFE", deployer);
        address keeperAddr = vm.envOr("KEEPER_ADDRESS", deployer);

        vm.startBroadcast(deployerKey);

        DeployedStack memory s = _deployCore(deployer, founderSafe, guardianSafe, keeperAddr);
        _deployAdaptersAndSeed(s, deployer);

        s.vault.grantRole(s.vault.DEFAULT_ADMIN_ROLE(), address(s.timelock));
        s.vault.renounceRole(s.vault.DEFAULT_ADMIN_ROLE(), deployer);

        vm.stopBroadcast();

        console2.log("=== CAIRN TESTNET / LOCAL DEPLOYMENT COMPLETE ===");
        console2.log("Chain ID          :", block.chainid);
        console2.log("USDC              :", address(s.usdc));
        console2.log("TimelockController:", address(s.timelock));
        console2.log("ChainlinkPegGuard :", address(s.pegGuard));
        console2.log("CairnVault        :", address(s.vault));
        console2.log("CairnFeeSplitter  :", address(s.splitter));
        console2.log("Adapter Aave V3   :", s.aAave);
        console2.log("Adapter Morpho    :", s.aMorpho);
        console2.log("Adapter Fluid     :", s.aFluid);
        console2.log("Adapter Compound  :", s.aComp);
        console2.log("Vault TVL (USDC)  :", s.vault.totalAssets());
        console2.log("Tier-1 Liquid     :", s.vault.tier1LiquidAssets());
    }

    function _deployCore(
        address deployer,
        address founderSafe,
        address guardianSafe,
        address keeperAddr
    ) internal returns (DeployedStack memory s) {
        s.usdc = new MockUSDC();
        MockAggregatorV3 priceFeed = new MockAggregatorV3();
        MockAggregatorV3 seqFeed = new MockAggregatorV3();
        priceFeed.setPrice(100_000_000);
        uint256 seqStart = block.timestamp > 7200 ? block.timestamp - 7200 : 1;
        seqFeed.setRoundData(1, 0, seqStart, 1);

        address[] memory proposers = new address[](1);
        proposers[0] = founderSafe;
        address[] memory executors = new address[](1);
        executors[0] = founderSafe;
        s.timelock = new TimelockController(1 hours, proposers, executors, address(0));

        uint256 grace = block.timestamp > 7200 ? 3_600 : 1;
        s.pegGuard = new ChainlinkPegGuard(
            address(priceFeed),
            address(seqFeed),
            98_500_000,
            101_500_000,
            90_000,
            grace
        );

        s.vault = new CairnVault(
            IERC20(address(s.usdc)),
            "Cairn Contagion-Isolated USDC (Testnet)",
            "crnUSDC",
            deployer,
            guardianSafe,
            keeperAddr,
            founderSafe,
            address(s.pegGuard),
            800,
            10_000_000e6
        );

        s.splitter = new CairnFeeSplitter(address(s.vault), address(s.timelock), founderSafe);
        s.vault.setFeeRecipient(address(s.splitter));
    }

    function _deployAdaptersAndSeed(DeployedStack memory s, address deployer) internal {
        MockYieldVenue vAave = new MockYieldVenue(IERC20(address(s.usdc)), "Aave V3 Base USDC (Sim)", "aBasUSDC");
        MockYieldVenue vMorpho = new MockYieldVenue(IERC20(address(s.usdc)), "Morpho Gauntlet Prime (Sim)", "gtUSDCp");
        MockYieldVenue vFluid = new MockYieldVenue(IERC20(address(s.usdc)), "Fluid Lending fUSDC (Sim)", "fUSDC");
        MockYieldVenue vComp = new MockYieldVenue(IERC20(address(s.usdc)), "Compound V3 Comet (Sim)", "cUSDCv3");

        s.aAave = address(new ERC4626Adapter(address(s.vault), address(s.usdc), address(vAave), "Aave V3 Base USDC"));
        s.aMorpho = address(new ERC4626Adapter(address(s.vault), address(s.usdc), address(vMorpho), "Morpho Gauntlet Prime"));
        s.aFluid = address(new ERC4626Adapter(address(s.vault), address(s.usdc), address(vFluid), "Fluid Lending fUSDC"));
        s.aComp = address(new ERC4626Adapter(address(s.vault), address(s.usdc), address(vComp), "Compound V3 Comet"));

        s.vault.addAdapter(s.aAave, 3_500, true);
        s.vault.addAdapter(s.aMorpho, 4_000, false);
        s.vault.addAdapter(s.aFluid, 3_000, false);
        s.vault.addAdapter(s.aComp, 2_500, true);

        s.usdc.mint(deployer, 500_000e6);
        s.usdc.approve(address(s.vault), 250_100e6);
        s.vault.deposit(100e6, DEAD_ADDRESS);
        s.vault.deposit(250_000e6, deployer);

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](4);
        pushes[0] = CairnVault.AllocationDelta(s.aAave, 62_500e6);
        pushes[1] = CairnVault.AllocationDelta(s.aMorpho, 87_500e6);
        pushes[2] = CairnVault.AllocationDelta(s.aFluid, 62_500e6);
        pushes[3] = CairnVault.AllocationDelta(s.aComp, 25_000e6);
        s.vault.rebalance(pulls, pushes);
    }
}
