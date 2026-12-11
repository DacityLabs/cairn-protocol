// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {MockUSDC, MockYieldVenue} from "./mocks/Mocks.sol";

contract CairnFeeSplitterAndTimelockTest is Test {
    MockUSDC internal usdc;
    TimelockController internal timelock;
    CairnVault internal vault;
    CairnFeeSplitter internal splitter;
    MockYieldVenue internal venue;
    ERC4626Adapter internal adapter;

    address internal founderSafe = makeAddr("founderMultisig");
    address internal guardian = makeAddr("guardian");
    address internal keeper = makeAddr("keeper");
    address internal partnerWallet = makeAddr("walletPartner");
    address internal partnerDao = makeAddr("daoAggregator");
    address internal user = makeAddr("depositor");

    uint256 internal constant TIMELOCK_DELAY = 48 hours;

    function setUp() public {
        vm.warp(1_765_000_000);
        usdc = new MockUSDC();

        address[] memory proposers = new address[](1);
        proposers[0] = founderSafe;
        address[] memory executors = new address[](1);
        executors[0] = founderSafe;

        timelock = new TimelockController(TIMELOCK_DELAY, proposers, executors, address(0));

        vault = new CairnVault(
            IERC20(address(usdc)),
            "Cairn USDC",
            "crnUSDC",
            address(timelock),
            guardian,
            keeper,
            founderSafe,
            address(0),
            800,
            10_000_000e6
        );

        splitter = new CairnFeeSplitter(address(vault), address(timelock), founderSafe);
        venue = new MockYieldVenue(IERC20(address(usdc)), "Mock Venue", "mV");
        adapter = new ERC4626Adapter(address(vault), address(usdc), address(venue), "Mock Venue");

        // Schedule and execute initial setup via 48h TimelockController!
        _timelockExec(address(vault), abi.encodeCall(vault.setFeeRecipient, (address(splitter))));
        _timelockExec(address(vault), abi.encodeCall(vault.addAdapter, (address(adapter), 5_000, true)));

        usdc.mint(user, 500_000e6);
    }

    function _timelockExec(address target, bytes memory data) internal {
        bytes32 salt = keccak256(abi.encode(target, data, block.timestamp));
        vm.prank(founderSafe);
        timelock.schedule(target, 0, data, bytes32(0), salt, TIMELOCK_DELAY);
        vm.warp(block.timestamp + TIMELOCK_DELAY + 1);
        vm.prank(founderSafe);
        timelock.execute(target, 0, data, bytes32(0), salt);
    }

    function test_TimelockEnforces48HourDelayOnGovernanceChanges() public {
        bytes memory data = abi.encodeCall(vault.setPerformanceFeeBps, (1_000));
        bytes32 salt = keccak256("fee-bump");

        vm.prank(founderSafe);
        timelock.schedule(address(vault), 0, data, bytes32(0), salt, TIMELOCK_DELAY);

        // Attempting early execution after 24h must revert!
        vm.warp(block.timestamp + 24 hours);
        vm.prank(founderSafe);
        vm.expectRevert();
        timelock.execute(address(vault), 0, data, bytes32(0), salt);

        // After 48h delay, execution succeeds cleanly
        vm.warp(block.timestamp + 24 hours + 1);
        vm.prank(founderSafe);
        timelock.execute(address(vault), 0, data, bytes32(0), salt);
        assertEq(vault.performanceFeeBps(), 1_000);
    }

    function test_MultiPartnerRevenueDistributionAndFloorEnforcement() public {
        // Attempt setting partners > 50% (reducing founder below 50% floor) -> REVERT
        address[] memory badRecip = new address[](1);
        uint16[] memory badBps = new uint16[](1);
        string[] memory badLbl = new string[](1);
        badRecip[0] = partnerWallet;
        badBps[0] = 5_001;
        badLbl[0] = "Too Greedy";

        vm.prank(address(timelock));
        vm.expectRevert(abi.encodeWithSelector(CairnFeeSplitter.FounderShareBelowFloor.selector, 4_999));
        splitter.configureSplit(badRecip, badBps, badLbl);

        // Configure legitimate 80% Founder / 12% Wallet / 8% DAO split via 48h Timelock
        address[] memory recips = new address[](2);
        uint16[] memory bps = new uint16[](2);
        string[] memory lbls = new string[](2);
        recips[0] = partnerWallet;
        recips[1] = partnerDao;
        bps[0] = 1_200;
        bps[1] = 800;
        lbls[0] = "Smart Wallet Integrator";
        lbls[1] = "DAO Treasury Portal";

        _timelockExec(address(splitter), abi.encodeCall(splitter.configureSplit, (recips, bps, lbls)));
        assertEq(splitter.founderShareBps(), 8_000);

        // User deposits $200k, keeper allocates 50% ($100k) to venue, venue earns $10k profit
        vm.startPrank(user);
        usdc.approve(address(vault), 200_000e6);
        vault.deposit(200_000e6, user);
        vm.stopPrank();

        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](1);
        pushes[0] = CairnVault.AllocationDelta(address(adapter), 100_000e6);
        vm.prank(keeper);
        vault.rebalance(pulls, pushes);

        venue.accrueYield(10_000e6); // $10,000 profit -> 8% fee = $800
        vault.accruePerformanceFee();

        // Distribute as liquid USDC (permissionless!)
        uint256 distributed = splitter.distributeAssets();
        assertApproxEqAbs(distributed, 800e6, 2);

        // Verify exact 80% / 12% / 8% split ($640 / $96 / $64) with zero stranded dust
        assertApproxEqAbs(usdc.balanceOf(founderSafe), 640e6, 2);
        assertApproxEqAbs(usdc.balanceOf(partnerWallet), 96e6, 2);
        assertApproxEqAbs(usdc.balanceOf(partnerDao), 64e6, 2);
        assertEq(usdc.balanceOf(address(splitter)), 0);
        assertEq(vault.balanceOf(address(splitter)), 0);
    }
}
