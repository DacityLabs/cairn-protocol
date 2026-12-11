// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {CairnVault} from "../src/CairnVault.sol";
import {CairnFeeSplitter} from "../src/CairnFeeSplitter.sol";
import {ChainlinkPegGuard} from "../src/ChainlinkPegGuard.sol";
import {ERC4626Adapter} from "../src/adapters/ERC4626Adapter.sol";
import {IYieldAdapter} from "../src/interfaces/IYieldAdapter.sol";
import {MockUSDC, MockYieldVenue, MockAggregatorV3} from "./mocks/Mocks.sol";

/// @notice Malicious/broken adapter that reverts on withdraw and/or totalAssets to test C-02 and H-01.
contract RevertingAdapter is IYieldAdapter {
    address public immutable override vault;
    address public immutable override asset;
    bool public revertOnWithdraw;
    bool public revertOnTotalAssets;
    uint256 public fakeBookAssets;

    constructor(address _vault, address _asset) {
        vault = _vault;
        asset = _asset;
    }

    function setFaults(bool _revWithdraw, bool _revTotal, uint256 _fakeBook) external {
        revertOnWithdraw = _revWithdraw;
        revertOnTotalAssets = _revTotal;
        fakeBookAssets = _fakeBook;
    }

    function protocolName() external pure override returns (string memory) { return "FaultyVenue"; }
    function totalAssets() external view override returns (uint256) {
        if (revertOnTotalAssets) revert("EXTERNAL_PROTOCOL_BRICKED");
        return fakeBookAssets + IERC20(asset).balanceOf(address(this));
    }
    function maxWithdraw() external view override returns (uint256) {
        if (revertOnWithdraw) revert("PAUSED_VENUE");
        return IERC20(asset).balanceOf(address(this));
    }
    function estimatedApyBps() external pure override returns (uint256) { return 500; }
    function deposit(uint256 assets) external override returns (uint256) {
        require(IERC20(asset).transferFrom(msg.sender, address(this), assets));
        return assets;
    }
    function withdraw(uint256 assets) external override returns (uint256) {
        if (revertOnWithdraw) revert("PAUSED_VENUE");
        uint256 bal = IERC20(asset).balanceOf(address(this));
        uint256 out = assets < bal ? assets : bal;
        require(IERC20(asset).transfer(vault, out));
        return out;
    }
    function emergencyWithdraw() external override returns (uint256) {
        if (revertOnWithdraw) revert("PAUSED_VENUE");
        uint256 bal = IERC20(asset).balanceOf(address(this));
        if (bal > 0) require(IERC20(asset).transfer(vault, bal));
        return bal;
    }
}

/// @notice Blacklistable USDC token simulating Circle USDC blacklist for M-02 regression test.
contract BlacklistableUSDC is MockUSDC {
    mapping(address => bool) public blacklisted;
    function setBlacklisted(address who, bool status) external { blacklisted[who] = status; }
    function _update(address from, address to, uint256 value) internal override {
        require(!blacklisted[from] && !blacklisted[to], "USDC_BLACKLISTED");
        super._update(from, to, value);
    }
}

/// @title CairnSecurityRegressionsTest
/// @notice Dedicated PoC regression tests verifying EVERY Critical, High, and Medium audit remediation.
contract CairnSecurityRegressionsTest is Test {
    BlacklistableUSDC internal usdc;
    MockAggregatorV3 internal priceFeed;
    MockAggregatorV3 internal seqFeed;
    ChainlinkPegGuard internal pegGuard;
    CairnVault internal vault;
    CairnFeeSplitter internal splitter;

    MockYieldVenue internal v1;
    MockYieldVenue internal v2;
    ERC4626Adapter internal a1;
    ERC4626Adapter internal a2;
    RevertingAdapter internal badAdapter;

    address internal admin = makeAddr("timelock");
    address internal guardian = makeAddr("guardian");
    address internal keeper = makeAddr("keeper");
    address internal founderSafe = makeAddr("founderSafe");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal attacker = makeAddr("attacker");
    address internal partner = makeAddr("partner");

    function setUp() public {
        vm.warp(1_765_000_000);
        usdc = new BlacklistableUSDC();
        priceFeed = new MockAggregatorV3();
        seqFeed = new MockAggregatorV3();
        // Sequencer UP (answer == 0) since 2 hours ago (> 1h grace period)
        seqFeed.setRoundData(1, 0, block.timestamp - 2 hours, 1);

        // M-01: 90_000s (25h) staleness buffer > 86_400s Base heartbeat
        pegGuard = new ChainlinkPegGuard(
            address(priceFeed),
            address(seqFeed),
            98_500_000,
            101_500_000,
            90_000,
            3_600
        );

        vault = new CairnVault(
            IERC20(address(usdc)),
            "Cairn USDC",
            "crnUSDC",
            admin,
            guardian,
            keeper,
            founderSafe,
            address(pegGuard),
            800,
            500_000_000e6
        );

        splitter = new CairnFeeSplitter(address(vault), admin, founderSafe);
        v1 = new MockYieldVenue(IERC20(address(usdc)), "V1", "V1");
        v2 = new MockYieldVenue(IERC20(address(usdc)), "V2", "V2");
        a1 = new ERC4626Adapter(address(vault), address(usdc), address(v1), "Aave T1");
        a2 = new ERC4626Adapter(address(vault), address(usdc), address(v2), "Morpho Core");
        badAdapter = new RevertingAdapter(address(vault), address(usdc));

        vm.startPrank(admin);
        vault.setFeeRecipient(address(splitter));
        vault.addAdapter(address(a1), 4_000, true);
        vault.addAdapter(address(a2), 4_000, false);
        vault.addAdapter(address(badAdapter), 3_000, true);
        vm.stopPrank();
    }

    /// @notice REGRESSION C-01: 1-wei `mint(1)` attack MUST NOT corrupt highWaterMark or disable fee revenue!
    function test_Regression_C01_OneWeiMintCannotDestroyProtocolRevenue() public {
        // Attacker tries C-01 exploit: vault.mint(1, attacker) costing 1 wei USDC ($0.000001)
        usdc.mint(attacker, 10e6);
        vm.startPrank(attacker);
        usdc.approve(address(vault), 10e6);
        vault.mint(1, attacker);
        vm.stopPrank();

        // Legitimate LP deposits $100,000,000 USDC
        uint256 hugeDeposit = 100_000_000e6;
        usdc.mint(alice, hugeDeposit);
        vm.startPrank(alice);
        usdc.approve(address(vault), hugeDeposit);
        vault.deposit(hugeDeposit, alice);
        vm.stopPrank();

        // Vault earns $1,000,000 (1% organic yield)
        usdc.mint(address(vault), 1_000_000e6);

        // CRITICAL PROOF: Performance fee MUST STILL collect ~$80,000 (8% of $1M), NOT $0!
        uint256 feeShares = vault.accruePerformanceFee();
        assertGt(feeShares, 0, "C-01: Fee collection must NOT be disabled by 1-wei mint attack");
        uint256 feeAssets = vault.convertToAssets(feeShares);
        assertApproxEqAbs(feeAssets, 80_000e6, 5e6, "C-01: Protocol collects full 8% fee on $1M yield");
    }

    /// @notice REGRESSION C-02: Bad-debt quarantine prevents asymmetric bank run & unbricks reverting venues!
    function test_Regression_C02_BadDebtQuarantineAndForceRemoveUnbricksVault() public {
        usdc.mint(alice, 50_000e6);
        usdc.mint(bob, 50_000e6);
        vm.startPrank(alice); usdc.approve(address(vault), 50_000e6); uint256 sAlice = vault.deposit(50_000e6, alice); vm.stopPrank();
        vm.startPrank(bob);   usdc.approve(address(vault), 50_000e6); uint256 sBob = vault.deposit(50_000e6, bob); vm.stopPrank();

        // Deploy $40k to a1, $30k to a2, $30k to badAdapter
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](3);
        pushes[0] = CairnVault.AllocationDelta(address(a1), 40_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(a2), 30_000e6);
        pushes[2] = CairnVault.AllocationDelta(address(badAdapter), 30_000e6);
        vm.prank(keeper);
        vault.rebalance(pulls, pushes);

        // Catastrophic exploit: badAdapter bricks AND reverts on BOTH totalAssets() and withdraw()!
        badAdapter.setFaults(true, true, 0);

        // Guardian immediately quarantines badAdapter -> atomically pauses deposits & writes valuation to 0
        vm.prank(guardian);
        vault.quarantineAdapter(address(badAdapter));
        assertTrue(vault.depositsPaused(), "Quarantine must atomically pause new inflows");
        assertEq(vault.totalAssets(), 70_000e6, "Bad debt written down pro-rata immediately");

        // Alice (50% holder) redeems -> receives EXACTLY 50% of healthy funds ($35k), NOT $50k stolen from Bob!
        vm.prank(alice);
        uint256 aliceOut = vault.redeem(sAlice, alice, alice);
        assertApproxEqAbs(aliceOut, 35_000e6, 2, "C-02: Alice takes fair 50% pro-rata share ($35k)");

        // Bob (50% holder) redeems -> ALSO receives EXACTLY $35k (zero bank-run extraction!)
        vm.prank(bob);
        uint256 bobOut = vault.redeem(sBob, bob, bob);
        assertApproxEqAbs(bobOut, 35_000e6, 2, "C-02: Bob protected from bank run ($35k)");

        // Governance force-removes the permanently bricked adapter cleanly!
        vm.prank(admin);
        vault.forceRemoveAdapter(address(badAdapter));
        assertEq(vault.getAdapters().length, 2);
    }

    /// @notice REGRESSION H-01: Paused Tier-1 venue reverting on withdraw MUST NOT DoS withdrawals from healthy venues!
    function test_Regression_H01_PausedRevertingTier1AdapterDoesNotDoSWithdrawals() public {
        usdc.mint(alice, 100_000e6);
        vm.startPrank(alice); usdc.approve(address(vault), 100_000e6); vault.deposit(100_000e6, alice); vm.stopPrank();

        // Deploy $30k to badAdapter (Tier-1) and $40k to a1 (Tier-1) and $30k to a2
        CairnVault.AllocationDelta[] memory pulls = new CairnVault.AllocationDelta[](0);
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](3);
        pushes[0] = CairnVault.AllocationDelta(address(badAdapter), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(a1), 40_000e6);
        pushes[2] = CairnVault.AllocationDelta(address(a2), 30_000e6);
        vm.prank(keeper);
        vault.rebalance(pulls, pushes);

        // badAdapter pauses withdrawals (reverts on maxWithdraw & withdraw) while reporting totalAssets
        badAdapter.setFaults(true, false, 0);

        // Even WITHOUT guardian intervention, Alice can immediately withdraw $70k from healthy a1 + a2!
        assertEq(vault.totalLiquidAssets(), 70_000e6);
        vm.prank(alice);
        vault.withdraw(70_000e6, alice, alice);
        assertEq(usdc.balanceOf(alice), 70_000e6, "H-01: Healthy venues seamlessly serve withdrawals");
    }

    /// @notice REGRESSION H-02 & M-01: Base L2 Sequencer downtime & grace period fail-closed + 25h heartbeat works!
    function test_Regression_H02_M01_SequencerFeedAnd25hHeartbeat() public {
        // Healthy 24.5h-old Base USDC/USD feed (88,200s <= 90,000s) MUST PASS (fixes M-01!)
        vm.warp(block.timestamp + 88_200);
        (bool ok, , ) = pegGuard.isPegHealthy();
        assertTrue(ok, "M-01: 24.5h age within 25h buffer must be healthy");

        // Sequencer goes DOWN (answer == 1) -> deposits fail-closed!
        seqFeed.setRoundData(2, 1, block.timestamp, 2);
        priceFeed.setPrice(100_000_000);
        (bool okDown, , ) = pegGuard.isPegHealthy();
        assertFalse(okDown, "H-02: Sequencer DOWN must trip pegGuard");

        // Sequencer restarts (answer == 0, startedAt = now) -> MUST stay blocked during 1h grace period!
        seqFeed.setRoundData(3, 0, block.timestamp, 3);
        (bool okGrace, , ) = pegGuard.isPegHealthy();
        assertFalse(okGrace, "H-02: Grace period must remain fail-closed");

        // After 1h + 1s grace period expires -> healthy again!
        vm.warp(block.timestamp + 3_601);
        priceFeed.setPrice(100_000_000);
        (bool okRecovered, , ) = pegGuard.isPegHealthy();
        assertTrue(okRecovered, "H-02: Healthy after grace period");
    }

    /// @notice REGRESSION H-03 & H-05 & M-05: Slow-bleed watermark bypass blocked, pull-only crisis de-risk works, wash rebalance rejected!
    function test_Regression_H03_H05_M05_WatermarkSlowBleedCrisisPullAndWashCheck() public {
        usdc.mint(alice, 100_000e6);
        vm.startPrank(alice); usdc.approve(address(vault), 100_000e6); vault.deposit(100_000e6, alice); vm.stopPrank();

        // M-05: Empty rebalance reverts
        CairnVault.AllocationDelta[] memory empty = new CairnVault.AllocationDelta[](0);
        vm.prank(keeper);
        vm.expectRevert(CairnVault.EmptyRebalance.selector);
        vault.rebalance(empty, empty);

        // Deploy $30k to a1 (T1) and $30k to a2
        CairnVault.AllocationDelta[] memory pushes = new CairnVault.AllocationDelta[](2);
        pushes[0] = CairnVault.AllocationDelta(address(a1), 30_000e6);
        pushes[1] = CairnVault.AllocationDelta(address(a2), 30_000e6);
        vm.prank(keeper);
        vault.rebalance(empty, pushes);

        // M-05: Wash rebalance (pull + push same adapter) reverts
        vm.warp(block.timestamp + 2 hours);
        priceFeed.setPrice(100_000_000);
        CairnVault.AllocationDelta[] memory washPull = new CairnVault.AllocationDelta[](1);
        CairnVault.AllocationDelta[] memory washPush = new CairnVault.AllocationDelta[](1);
        washPull[0] = CairnVault.AllocationDelta(address(a2), 1_000e6);
        washPush[0] = CairnVault.AllocationDelta(address(a2), 1_000e6);
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(CairnVault.DuplicateAdapterInRebalance.selector, address(a2)));
        vault.rebalance(washPull, washPush);

        // H-03: Slow-bleed test — lose 0.30% ($90) twice = 0.60% total (> 0.50% maxAdapterLossBps)
        v2.simulateLoss(90e6); // 0.30% < 0.50% -> push $1k succeeds, watermark MUST NOT drop!
        CairnVault.AllocationDelta[] memory p1 = new CairnVault.AllocationDelta[](1);
        p1[0] = CairnVault.AllocationDelta(address(a2), 1_000e6);
        vm.prank(keeper);
        vault.rebalance(empty, p1);
        // Watermark must be >= 30,000 + 1,000 = 31,000 (NOT reset down to 30,910!)
        (, , , , , uint256 rec) = vault.adapterConfigs(address(a2));
        assertGe(rec, 31_000e6, "H-03: Push must never lower watermark on slow bleed");

        // Second 0.30% loss ($93) -> cumulative loss > 0.50% -> next push MUST REVERT!
        v2.simulateLoss(93e6);
        vm.warp(block.timestamp + 2 hours);
        priceFeed.setPrice(100_000_000);
        vm.prank(keeper);
        vm.expectRevert(); // AdapterLossCircuitBreaker!
        vault.rebalance(empty, p1);

        // H-05: Even while deposits are PAUSED and peg is DEPEGGED, pull-only crisis recovery succeeds!
        vm.prank(guardian);
        vault.pauseDeposits();
        priceFeed.setPrice(95_000_000); // depegged!
        CairnVault.AllocationDelta[] memory crisisPull = new CairnVault.AllocationDelta[](1);
        crisisPull[0] = CairnVault.AllocationDelta(address(a2), 10_000e6);
        vm.prank(keeper);
        vault.rebalance(crisisPull, empty);
        assertGe(vault.idleAssets(), 49_000e6, "H-05: Pull-only crisis de-risking succeeded while paused & depegged");
    }

    /// @notice REGRESSION H-04 & M-02 & M-03 & M-07: FeeSplitter dust floor, blacklisted partner fallback, dust removal, 0-asset redeem!
    function test_Regression_H04_M02_M03_M07_SplitterAndDustDefenses() public {
        // Configure 80% Founder / 20% Partner
        address[] memory recips = new address[](1);
        uint16[] memory bps = new uint16[](1);
        string[] memory lbls = new string[](1);
        recips[0] = partner;
        bps[0] = 2_000;
        lbls[0] = "Partner";
        vm.prank(admin);
        splitter.configureSplit(recips, bps, lbls);

        usdc.mint(alice, 100_000e6);
        vm.startPrank(alice); usdc.approve(address(vault), 100_000e6); vault.deposit(100_000e6, alice); vm.stopPrank();

        // M-07: Redeeming dust shares worth 0 USDC must revert
        vm.prank(alice);
        vm.expectRevert(CairnVault.ZeroAmount.selector);
        vault.redeem(100, alice, alice);

        // H-04: Micro-accrual below $0.01 threshold cannot be dust-distributed to cheat partner
        usdc.mint(address(vault), 5_000); // $0.005 profit -> $0.0004 fee < $0.01 min threshold
        vm.expectRevert(); // BelowMinimumThreshold
        splitter.distributeAssets();

        // M-02: Partner gets USDC-blacklisted -> distributeAssets MUST STILL pay founderSafe & defer partner claim!
        usdc.mint(address(vault), 10_000e6); // $10k profit -> $800 fee ($640 founder, $160 partner)
        usdc.setBlacklisted(partner, true);

        // Total profit = 10,000.005 USDC -> 8% fee = 800.0004 USDC ($640.00032 founder, $160.00008 partner)
        uint256 dist = splitter.distributeAssets();
        assertApproxEqAbs(dist, 800_000_400, 5);
        assertApproxEqAbs(usdc.balanceOf(founderSafe), 640_000_320, 5, "M-02: Founder still paid despite blacklisted partner");
        assertApproxEqAbs(splitter.claimableAssets(partner), 160_000_080, 5, "M-02: Partner share preserved as deferred claim");

        // Partner claims deferred payout to clean alternate wallet!
        address cleanWallet = makeAddr("partnerCleanWallet");
        vm.prank(partner);
        splitter.claimDeferredAssets(cleanWallet);
        assertApproxEqAbs(usdc.balanceOf(cleanWallet), 160_000_080, 5, "M-02: Partner recovered deferred claim");

        // M-03: 1-wei dust front-run into deactivated adapter cannot block removeAdapter()
        vm.prank(admin);
        vault.setAdapterCap(address(a2), 0);
        usdc.mint(address(a2), 1); // attacker front-runs 1 wei USDC
        vm.prank(admin);
        vault.removeAdapter(address(a2)); // sweeps dust & removes cleanly!
        assertEq(vault.getAdapters().length, 2);
    }
}
