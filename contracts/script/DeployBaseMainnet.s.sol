// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {AaveV3Adapter} from "../src/adapters/AaveV3Adapter.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {CompoundV3Adapter} from "../src/adapters/CompoundV3Adapter.sol";

/// @title DeployBaseMainnet
/// @notice Production deployment & dry-run script for Cairn Protocol on Base Mainnet (Chain ID 8453).
/// @dev SAFETY GATE: Never execute with `--broadcast` until:
///      1. Independent human smart contract audit is completed and remediated;
///      2. Australian legal counsel (AFSL / DAF Act 2026 / HCA 21 / AUSTRAC) clearance is obtained;
///      3. Founder explicitly authorizes signing and verifies FOUNDER_TREASURY_SAFE & GUARDIAN_SAFE.
contract DeployBaseMainnet is Script {
    // Verified live Base Mainnet contract addresses (on-chain verified Dec 11, 2026)
    address public constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address public constant BASE_AAVE_V3_POOL = 0xA238Dd80C259a72e81d7e4664a9801593F98d1c5;
    address public constant BASE_MORPHO_GTUSDCP = 0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61;
    address public constant BASE_FLUID_FUSDC = 0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169;
    address public constant BASE_COMPOUND_COMET = 0xb125E6687d4313864e53df431d5425969c15Eb2F;
    address public constant BASE_CHAINLINK_USDC_USD = 0x7e860098F58bBFC8648a4311b374B1D669a2bc6B;
    address public constant BASE_SEQUENCER_FEED = 0xBCF85224fc0756B9Fa45aA7892530B47e10b6433;
    address public constant DEAD_ADDRESS = 0x000000000000000000000000000000000000dEaD;

    // Guarded Launch Production Parameters
    uint256 public constant TIMELOCK_DELAY = 48 hours;
    uint16 public constant PERFORMANCE_FEE_BPS = 800;       // 8.00% HWM performance fee
    uint256 public constant STAGE1_DEPOSIT_CAP = 250_000e6; // $250,000 Stage-1 guarded TVL cap
    uint256 public constant DEAD_SEED_AMOUNT = 100e6;       // $100 USDC permanent dead shares anchor (I-05)

    function run() external {
        address founderSafe = vm.envAddress("FOUNDER_TREASURY_SAFE");
        address guardianSafe = vm.envAddress("GUARDIAN_SAFE");
        address keeperAddr = vm.envAddress("KEEPER_ADDRESS");

        require(founderSafe != address(0) && guardianSafe != address(0) && keeperAddr != address(0), "ZERO_ROLE");

        vm.startBroadcast();
        address deployer = msg.sender;

        // 1. Deploy 48-hour TimelockController owned by Founder Safe Multisig
        address[] memory proposers = new address[](1);
        proposers[0] = founderSafe;
        address[] memory executors = new address[](1);
        executors[0] = founderSafe;
        TimelockController timelock = new TimelockController(TIMELOCK_DELAY, proposers, executors, address(0));

        // 2. Deploy Immutable ChainlinkPegGuard (25h heartbeat buffer + Base L2 Sequencer 1h grace period)
        ChainlinkPegGuard pegGuard = new ChainlinkPegGuard(
            BASE_CHAINLINK_USDC_USD,
            BASE_SEQUENCER_FEED,
            98_500_000,   // $0.985 lower peg bound
            101_500_000,  // $1.015 upper peg bound
            90_000,       // 25h staleness buffer for 24h Base USDC/USD heartbeat
            3_600         // 1h Base L2 Sequencer recovery grace period
        );

        // 3. Deploy CairnVault (deployer temporarily admin ONLY for atomic setup, then revoked below!)
        CairnVault vault = new CairnVault(
            IERC20(BASE_USDC),
            "Cairn Contagion-Isolated USDC",
            "crnUSDC",
            deployer,
            guardianSafe,
            keeperAddr,
            founderSafe,
            address(pegGuard),
            PERFORMANCE_FEE_BPS,
            STAGE1_DEPOSIT_CAP
        );

        // 4. Deploy CairnFeeSplitter governed strictly by 48h TimelockController
        CairnFeeSplitter feeSplitter = new CairnFeeSplitter(
            address(vault),
            address(timelock),
            founderSafe
        );
        vault.setFeeRecipient(address(feeSplitter));

        // 5. Deploy 4 Production Zero-Middleman Adapters
        AaveV3Adapter aaveAdapter = new AaveV3Adapter(address(vault), BASE_USDC, BASE_AAVE_V3_POOL, "Aave V3 Base USDC");
        ERC4626Adapter morphoAdapter = new ERC4626Adapter(address(vault), BASE_USDC, BASE_MORPHO_GTUSDCP, "Morpho Gauntlet Prime");
        ERC4626Adapter fluidAdapter = new ERC4626Adapter(address(vault), BASE_USDC, BASE_FLUID_FUSDC, "Fluid Lending fUSDC");
        CompoundV3Adapter compAdapter = new CompoundV3Adapter(address(vault), BASE_USDC, BASE_COMPOUND_COMET, "Compound V3 Comet");

        // 6. Register Adapters with Hard Contagion Caps (all <= 50% immutable ceiling)
        vault.addAdapter(address(aaveAdapter), 3_500, true);    // 35% cap, Tier-1 Instant Liquidity Anchor
        vault.addAdapter(address(morphoAdapter), 4_000, false); // 40% cap, Zero-Fee Morpho Prime Credit Core
        vault.addAdapter(address(fluidAdapter), 3_000, false);  // 30% cap, Fluid Lending High-Efficiency Core
        vault.addAdapter(address(compAdapter), 2_500, true);    // 25% cap, Tier-1 Independent Codebase Backup

        // 7. Atomic Dead-Share Seed Deposit ($100 USDC burned to 0x...dEaD) anchoring HWM = 1.000000e18 permanently (ADV-05)
        if (!vm.envOr("ALLOW_UNSEEDED_DRY_RUN", false)) {
            require(
                IERC20(BASE_USDC).balanceOf(deployer) >= DEAD_SEED_AMOUNT,
                "INSUFFICIENT_DEAD_SEED_USDC"
            );
            IERC20(BASE_USDC).approve(address(vault), DEAD_SEED_AMOUNT);
            vault.deposit(DEAD_SEED_AMOUNT, DEAD_ADDRESS);
        }

        // 8. Transfer Governance Exclusively to 48h TimelockController and Renounce Deployer Admin!
        vault.grantRole(vault.DEFAULT_ADMIN_ROLE(), address(timelock));
        vault.renounceRole(vault.DEFAULT_ADMIN_ROLE(), deployer);

        vm.stopBroadcast();

        console2.log("=== CAIRN PROTOCOL BASE MAINNET DEPLOYMENT SUMMARY ===");
        console2.log("TimelockController (48h):", address(timelock));
        console2.log("ChainlinkPegGuard       :", address(pegGuard));
        console2.log("CairnVault (crnUSDC)    :", address(vault));
        console2.log("CairnFeeSplitter        :", address(feeSplitter));
        console2.log("AaveV3Adapter           :", address(aaveAdapter));
        console2.log("ERC4626Adapter (Morpho) :", address(morphoAdapter));
        console2.log("ERC4626Adapter (Fluid)  :", address(fluidAdapter));
        console2.log("CompoundV3Adapter       :", address(compAdapter));
        console2.log("Founder Treasury Safe   :", founderSafe);
        console2.log("Guardian Safe           :", guardianSafe);
        console2.log("Constrained Keeper      :", keeperAddr);
    }
}
