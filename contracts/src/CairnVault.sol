// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {IYieldAdapter} from "./interfaces/IYieldAdapter.sol";
import {IPegGuard} from "./interfaces/IPegGuard.sol";
import {BaseAdapter} from "./adapters/BaseAdapter.sol";

/// @title CairnVault
/// @notice Contagion-isolated, non-custodial, multi-venue ERC-4626 stablecoin yield vault.
/// @dev Audit-Hardened v1.1 — Remediates all Critical, High, and Medium findings:
///      - C-01: Virtual-offset-consistent HWM share price & dilution math (immune to 1-wei mint(1) griefing).
///      - C-02: Guardian `quarantineAdapter()` (atomically pauses inflows & marks impaired venue to withdrawable
///              value, preventing asymmetric bank runs & vault bricks) + Timelocked `forceRemoveAdapter()`.
///      - H-01: Defensive `try/catch` in withdrawal waterfall & liquidity queries so paused/reverting adapters
///              never DoS withdrawals from healthy venues.
///      - H-03: Monotonic push watermark, proportional pull scaling, and 10-wei dust tolerance on loss breaker.
///      - H-05: Allows pull-only crisis de-risking even when depositsPaused, peg tripped, or Tier-1 below floor.
///      - M-03/M-04/M-05/M-07: Dust-sweeping `removeAdapter()`, `rescueAdapterToken()`, duplicate/wash rebalance
///              rejection, post-rebalance cap validation against `totalAfter`, and non-zero redeem asset guard.
contract CairnVault is ERC4626, AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using Math for uint256;

    // -------------------------------------------------------------------------
    // Constants & Roles
    // -------------------------------------------------------------------------

    bytes32 public constant ALLOCATOR_ROLE = keccak256("ALLOCATOR_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    uint256 public constant BPS = 10_000;
    uint256 public constant PRICE_SCALE = 1e18;
    uint8 private constant VIRTUAL_DECIMALS_OFFSET = 6;
    uint256 private constant VIRTUAL_SHARES = 10 ** VIRTUAL_DECIMALS_OFFSET;
    uint256 public constant LOSS_DUST_TOLERANCE = 10; // 10 wei USDC ($0.00001) rounding tolerance (H-03)

    /// @notice Immutable protocol safety ceilings (cannot be raised even by governance).
    uint16 public constant MAX_PERFORMANCE_FEE_BPS = 1_500; // 15.00% hard cap
    uint16 public constant MAX_ADAPTER_CAP_BPS = 5_000;     // 50.00% max single-protocol exposure
    uint16 public constant MAX_SLIPPAGE_BPS = 100;          // 1.00% max rebalance slippage ceiling
    uint16 public constant MAX_DAILY_SLIPPAGE_BPS = 25;     // 0.25% max cumulative 24h rebalance slippage (ADV-07)
    uint256 public constant MIN_REBALANCE_INTERVAL_FLOOR = 5 minutes; // L-05 anti-churn floor
    uint256 public constant MAX_ADAPTERS = 10;              // Bounded loop ceiling against gas DoS

    // -------------------------------------------------------------------------
    // Types
    // -------------------------------------------------------------------------

    struct AdapterConfig {
        bool exists;
        bool active;
        bool isTier1Liquid;
        bool quarantined; // C-02: marks impaired/reverting venue to withdrawable value only
        uint16 maxAllocationBps;
        uint256 lastRecordedAssets;
    }

    struct AllocationDelta {
        address adapter;
        uint256 amount;
    }

    struct AdapterSnapshot {
        address adapter;
        string protocolName;
        bool active;
        bool isTier1Liquid;
        bool quarantined;
        uint16 maxAllocationBps;
        uint256 totalAssets;
        uint256 maxWithdraw;
        uint256 estimatedApyBps;
        uint256 lastRecordedAssets;
    }

    // -------------------------------------------------------------------------
    // State Variables
    // -------------------------------------------------------------------------

    address[] private _adapters;
    mapping(address => AdapterConfig) public adapterConfigs;

    address public feeRecipient;
    uint16 public performanceFeeBps;
    uint256 public highWaterMark;
    uint256 public totalFeeSharesMinted;
    uint256 public totalFeeAssetsAccrued;

    IPegGuard public pegGuard;
    uint256 public depositCap;
    uint16 public minLiquidTierBps;        // Default 2000 (20.00% yield-bearing Tier-1 liquidity floor)
    uint16 public maxAdapterLossBps;       // Default 50 (0.50% drop trips deposit circuit breaker)
    uint16 public maxRebalanceSlippageBps; // Default 10 (0.10% max value drift per rebalance)
    uint256 public minRebalanceInterval;   // Default 1 hours cooldown between keeper rebalances
    uint256 public lastRebalanceAt;
    uint256 public quarantinedCount;       // ADV-03: freezes performance fee accrual during active quarantine
    uint256 public dailySlippageWindowStart; // ADV-07: rolling 24h cumulative slippage window start
    uint256 public dailySlippageUsedBps;   // ADV-07: rolling 24h cumulative slippage consumed
    bool public depositsPaused;

    // -------------------------------------------------------------------------
    // Events
    // -------------------------------------------------------------------------

    event AdapterAdded(address indexed adapter, uint16 maxAllocationBps, bool isTier1Liquid);
    event AdapterCapUpdated(address indexed adapter, uint16 oldCapBps, uint16 newCapBps);
    event AdapterStatusUpdated(address indexed adapter, bool active, bool isTier1Liquid);
    event AdapterQuarantined(address indexed adapter, bool quarantined, address indexed caller);
    event AdapterRemoved(address indexed adapter, bool forced);
    event Rebalanced(
        address indexed caller,
        uint256 totalAssetsBefore,
        uint256 totalAssetsAfter,
        uint256 tier1LiquidAfter
    );
    event EmergencyRecalled(address indexed adapter, uint256 recoveredAssets, address indexed guardian);
    event PerformanceFeeAccrued(
        address indexed feeRecipient,
        uint256 feeAssets,
        uint256 feeShares,
        uint256 newHighWaterMark
    );
    event PerformanceFeeUpdated(uint16 oldFeeBps, uint16 newFeeBps);
    event FeeRecipientUpdated(address indexed oldRecipient, address indexed newRecipient);
    event DepositCapUpdated(uint256 oldCap, uint256 newCap);
    event RiskParamsUpdated(
        uint16 minLiquidTierBps,
        uint16 maxAdapterLossBps,
        uint16 maxRebalanceSlippageBps,
        uint256 minRebalanceInterval
    );
    event PegGuardUpdated(address indexed oldGuard, address indexed newGuard);
    event DepositsPausedUpdated(bool paused, address indexed caller);
    event AdapterAccountingReset(address indexed adapter, uint256 oldRecorded, uint256 newRecorded);
    event SharePriceSnapshot(uint256 indexed timestamp, uint256 sharePrice, uint256 totalAssets, uint256 totalSupply);

    // -------------------------------------------------------------------------
    // Errors
    // -------------------------------------------------------------------------

    error ZeroAddress();
    error ZeroAmount();
    error ZeroShares();
    error EmptyRebalance();
    error DuplicateAdapterInRebalance(address adapter);
    error DepositsArePaused();
    error PerformanceFeeTooHigh(uint16 requested, uint16 maxAllowed);
    error AdapterCapTooHigh(uint16 requested, uint16 maxAllowed);
    error AdapterCapMustDecrease(uint16 currentCap, uint16 requested);
    error MaxAdaptersReached();
    error AdapterAlreadyRegistered(address adapter);
    error AdapterNotRegistered(address adapter);
    error AdapterNotActive(address adapter);
    error AdapterMustBeDeactivated(address adapter);
    error AdapterIsQuarantined(address adapter);
    error AdapterStillHasAssets(address adapter, uint256 assets);
    error AdapterMismatch(address adapter);
    error InvalidRiskParameter();
    error RebalanceCooldownActive(uint256 nextAllowedAt);
    error AdapterCapExceeded(address adapter, uint256 adapterAssets, uint256 capAssets);
    error AdapterLossCircuitBreaker(address adapter, uint256 currentAssets, uint256 recordedAssets);
    error LiquidityFloorBreached(uint256 availableTier1, uint256 requiredTier1);
    error RebalanceSlippageExceeded(uint256 beforeAssets, uint256 afterAssets);
    error DailySlippageBudgetExceeded(uint256 usedBps, uint256 maxBps);
    error InsufficientLiquidity(uint256 requested, uint256 available);
    error ProtectedAsset();

    // -------------------------------------------------------------------------
    // Constructor
    // -------------------------------------------------------------------------

    constructor(
        IERC20 _asset,
        string memory _name,
        string memory _symbol,
        address _admin,
        address _guardian,
        address _allocator,
        address _feeRecipient,
        address _pegGuard,
        uint16 _performanceFeeBps,
        uint256 _depositCap
    ) ERC20(_name, _symbol) ERC4626(_asset) {
        if (
            address(_asset) == address(0) ||
            _admin == address(0) ||
            _guardian == address(0) ||
            _allocator == address(0) ||
            _feeRecipient == address(0)
        ) revert ZeroAddress();
        if (_performanceFeeBps > MAX_PERFORMANCE_FEE_BPS) {
            revert PerformanceFeeTooHigh(_performanceFeeBps, MAX_PERFORMANCE_FEE_BPS);
        }

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(GUARDIAN_ROLE, _guardian);
        _grantRole(ALLOCATOR_ROLE, _allocator);

        feeRecipient = _feeRecipient;
        performanceFeeBps = _performanceFeeBps;
        highWaterMark = PRICE_SCALE;
        pegGuard = IPegGuard(_pegGuard);
        depositCap = _depositCap;

        minLiquidTierBps = 2_000;      // 20.00% Tier-1 instant liquidity floor
        maxAdapterLossBps = 50;        // 0.50% max drop before adapter deposit circuit breaker trips
        maxRebalanceSlippageBps = 10;  // 0.10% max round-trip value drift per rebalance
        minRebalanceInterval = 1 hours;
    }

    // -------------------------------------------------------------------------
    // ERC-4626 Core Overrides & Virtual Shares Protection
    // -------------------------------------------------------------------------

    function _decimalsOffset() internal pure override returns (uint8) {
        return VIRTUAL_DECIMALS_OFFSET;
    }

    /// @notice Total underlying assets managed by CairnVault.
    /// @dev Quarantined adapters (C-02) are valued strictly at `min(totalAssets, maxWithdraw)` inside
    ///      `try/catch` so bad debt or reverting venues cannot trigger asymmetric bank runs or brick exits.
    function totalAssets() public view override returns (uint256 total) {
        total = IERC20(asset()).balanceOf(address(this));
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len; ++i) {
            address a = _adapters[i];
            if (adapterConfigs[a].quarantined) {
                total += _quarantinedAdapterValue(a);
            } else {
                total += IYieldAdapter(a).totalAssets();
            }
        }
    }

    function idleAssets() public view returns (uint256) {
        return IERC20(asset()).balanceOf(address(this));
    }

    /// @notice Total underlying assets immediately withdrawable across idle + all adapters (H-01 fail-safe).
    function totalLiquidAssets() public view returns (uint256 liquid) {
        liquid = IERC20(asset()).balanceOf(address(this));
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len; ++i) {
            try IYieldAdapter(_adapters[i]).maxWithdraw() returns (uint256 avail) {
                liquid += avail;
            } catch {}
        }
    }

    /// @notice Total Tier-1 instant-liquidity assets (idle + Tier-1 withdrawable balance, H-01 fail-safe).
    function tier1LiquidAssets() public view returns (uint256 liquid) {
        liquid = IERC20(asset()).balanceOf(address(this));
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len; ++i) {
            address a = _adapters[i];
            if (adapterConfigs[a].isTier1Liquid) {
                try IYieldAdapter(a).maxWithdraw() returns (uint256 avail) {
                    liquid += avail;
                } catch {}
            }
        }
    }

    /// @notice Virtual-offset-consistent ERC-4626 share price scaled to 1e18 (C-01).
    function sharePrice() public view returns (uint256) {
        uint256 supply = totalSupply();
        if (supply == 0) return PRICE_SCALE;
        uint256 pending = _pendingFeeShares();
        return _computeSharePrice(totalAssets(), supply + pending);
    }

    function maxDeposit(address) public view override returns (uint256) {
        if (depositsPaused) return 0;
        if (!_isPegHealthy()) return 0;
        if (!_checkAdaptersHealthyForInflow(false)) return 0;
        uint256 currentAssets = totalAssets();
        if (currentAssets >= depositCap) return 0;
        return depositCap - currentAssets;
    }

    function maxMint(address receiver) public view override returns (uint256) {
        uint256 maxAssets = maxDeposit(receiver);
        if (maxAssets == 0) return 0;
        return _convertToShares(maxAssets, Math.Rounding.Floor);
    }

    /// @dev Withdrawals are NEVER blocked by depositsPaused or pegGuard; bounded only by liquid capacity.
    function maxWithdraw(address owner) public view override returns (uint256) {
        uint256 ownerAssets = _convertToAssets(balanceOf(owner), Math.Rounding.Floor);
        return Math.min(ownerAssets, totalLiquidAssets());
    }

    /// @dev Redemptions are NEVER blocked by depositsPaused or pegGuard; bounded only by liquid capacity.
    function maxRedeem(address owner) public view override returns (uint256) {
        uint256 ownerShares = balanceOf(owner);
        uint256 liquid = totalLiquidAssets();
        if (liquid >= totalAssets()) return ownerShares;
        uint256 liquidShares = _convertToShares(liquid, Math.Rounding.Floor);
        return Math.min(ownerShares, liquidShares);
    }

    function _convertToShares(uint256 assets, Math.Rounding rounding)
        internal
        view
        override
        returns (uint256)
    {
        return assets.mulDiv(
            totalSupply() + _pendingFeeShares() + VIRTUAL_SHARES,
            totalAssets() + 1,
            rounding
        );
    }

    function _convertToAssets(uint256 shares, Math.Rounding rounding)
        internal
        view
        override
        returns (uint256)
    {
        return shares.mulDiv(
            totalAssets() + 1,
            totalSupply() + _pendingFeeShares() + VIRTUAL_SHARES,
            rounding
        );
    }

    function deposit(uint256 assets, address receiver)
        public
        override
        nonReentrant
        returns (uint256 shares)
    {
        if (depositsPaused) revert DepositsArePaused();
        if (address(pegGuard) != address(0)) pegGuard.checkPeg();
        _checkAdaptersHealthyForInflow(true);

        uint256 supplyBefore = totalSupply();
        _accruePerformanceFee();

        shares = super.deposit(assets, receiver);
        if (assets > 0 && shares == 0) revert ZeroShares();

        if (supplyBefore == 0 && totalSupply() > 0) {
            highWaterMark = _computeSharePrice(totalAssets(), totalSupply());
        }
        _emitSharePriceSnapshot();
    }

    function mint(uint256 shares, address receiver)
        public
        override
        nonReentrant
        returns (uint256 assets)
    {
        if (depositsPaused) revert DepositsArePaused();
        if (address(pegGuard) != address(0)) pegGuard.checkPeg();
        _checkAdaptersHealthyForInflow(true);

        uint256 supplyBefore = totalSupply();
        _accruePerformanceFee();

        assets = super.mint(shares, receiver);

        if (supplyBefore == 0 && totalSupply() > 0) {
            highWaterMark = _computeSharePrice(totalAssets(), totalSupply());
        }
        _emitSharePriceSnapshot();
    }

    function withdraw(uint256 assets, address receiver, address owner)
        public
        override
        nonReentrant
        returns (uint256 shares)
    {
        _accruePerformanceFee();
        shares = super.withdraw(assets, receiver, owner);
        if (totalSupply() == 0) {
            highWaterMark = PRICE_SCALE;
        }
        _emitSharePriceSnapshot();
    }

    function redeem(uint256 shares, address receiver, address owner)
        public
        override
        nonReentrant
        returns (uint256 assets)
    {
        _accruePerformanceFee();
        assets = super.redeem(shares, receiver, owner);
        if (shares > 0 && assets == 0) revert ZeroAmount(); // M-07: never burn shares for 0 USDC
        if (totalSupply() == 0) {
            highWaterMark = PRICE_SCALE;
        }
        _emitSharePriceSnapshot();
    }

    /// @dev Deterministic Liquidity Waterfall with fail-safe try/catch (H-01):
    ///      Idle -> Tier-1 Liquid Anchors -> Remaining Adapters.
    function _withdraw(
        address caller,
        address receiver,
        address owner,
        uint256 assets,
        uint256 shares
    ) internal override {
        uint256 idle = IERC20(asset()).balanceOf(address(this));
        if (idle < assets) {
            uint256 remaining = assets - idle;
            remaining = _pullFromAdapters(remaining, true);
            if (remaining > 0) {
                remaining = _pullFromAdapters(remaining, false);
            }
            uint256 postIdle = IERC20(asset()).balanceOf(address(this));
            if (postIdle < assets) {
                revert InsufficientLiquidity(assets, postIdle);
            }
        }
        super._withdraw(caller, receiver, owner, assets, shares);
    }

    function _pullFromAdapters(uint256 needed, bool tier1Only) internal returns (uint256 remaining) {
        remaining = needed;
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len && remaining > 0; ++i) {
            address a = _adapters[i];
            AdapterConfig storage cfg = adapterConfigs[a];
            if (cfg.isTier1Liquid != tier1Only) continue;

            uint256 available;
            try IYieldAdapter(a).maxWithdraw() returns (uint256 avail) {
                available = avail;
            } catch {
                continue;
            }
            if (available == 0) continue;

            uint256 preAssets;
            try IYieldAdapter(a).totalAssets() returns (uint256 ta) {
                preAssets = ta;
            } catch {
                preAssets = available;
            }

            uint256 toPull = remaining < available ? remaining : available;
            try IYieldAdapter(a).withdraw(toPull) returns (uint256 pulled) {
                if (pulled > 0) {
                    _updateWatermarkAfterPull(cfg, preAssets, pulled);
                    remaining = remaining > pulled ? remaining - pulled : 0;
                }
            } catch {
                continue;
            }
        }
    }

    // -------------------------------------------------------------------------
    // High-Water-Mark Performance Fee Accrual (C-01 Virtual-Offset Consistent)
    // -------------------------------------------------------------------------

    function accruePerformanceFee() external nonReentrant returns (uint256 feeShares) {
        return _accruePerformanceFee();
    }

    function previewPendingFee() external view returns (uint256 feeShares, uint256 feeAssets) {
        (feeShares, feeAssets) = _calcPendingFee();
    }

    function _pendingFeeShares() internal view returns (uint256 feeShares) {
        (feeShares, ) = _calcPendingFee();
    }

    /// @dev Uses virtual-offset-consistent share price `(A + 1) / (S + 1e6)` so `deposit()` and `mint()`
    ///      are mathematically HWM-neutral even at tiny supply (completely eliminates C-01).
    ///      Freezes fee accrual while any adapter is quarantined so forfeited principal is never taxed (ADV-03).
    function _calcPendingFee() internal view returns (uint256 feeShares, uint256 feeAssets) {
        uint256 supply = totalSupply();
        if (supply == 0 || performanceFeeBps == 0 || quarantinedCount > 0) return (0, 0);

        uint256 assetsNow = totalAssets();
        if (assetsNow == 0) return (0, 0);

        uint256 currentPrice = _computeSharePrice(assetsNow, supply);
        if (currentPrice <= highWaterMark) return (0, 0);

        uint256 effectiveSupply = supply + VIRTUAL_SHARES;
        uint256 effectiveAssets = assetsNow + 1;

        uint256 profitAssets = assetsNow.mulDiv(currentPrice - highWaterMark, currentPrice, Math.Rounding.Floor);
        feeAssets = profitAssets.mulDiv(performanceFeeBps, BPS, Math.Rounding.Floor);
        if (feeAssets == 0 || feeAssets >= effectiveAssets) return (0, 0);

        feeShares = feeAssets.mulDiv(effectiveSupply, effectiveAssets - feeAssets, Math.Rounding.Floor);
    }

    function _accruePerformanceFee() internal returns (uint256 feeShares) {
        uint256 feeAssets;
        (feeShares, feeAssets) = _calcPendingFee();
        if (feeShares == 0) return 0;

        uint256 assetsNow = totalAssets();
        _mint(feeRecipient, feeShares);

        uint256 newHwm = _computeSharePrice(assetsNow, totalSupply());
        if (newHwm > highWaterMark) {
            highWaterMark = newHwm;
        }
        totalFeeSharesMinted += feeShares;
        totalFeeAssetsAccrued += feeAssets;

        emit PerformanceFeeAccrued(feeRecipient, feeAssets, feeShares, highWaterMark);
        _emitSharePriceSnapshot();
    }

    function _computeSharePrice(uint256 assetsAmount, uint256 supplyAmount) internal pure returns (uint256) {
        return (assetsAmount + 1).mulDiv(
            PRICE_SCALE * VIRTUAL_SHARES,
            supplyAmount + VIRTUAL_SHARES,
            Math.Rounding.Floor
        );
    }

    // -------------------------------------------------------------------------
    // Constrained Autonomous Rebalancing (ALLOCATOR_ROLE)
    // -------------------------------------------------------------------------

    /// @notice Reallocates capital across whitelisted adapters strictly within on-chain risk constraints.
    /// @dev Remediates H-03 (monotonic watermark + dust tolerance), H-05 (pull-only crisis de-risking),
    ///      M-05 (rejects empty/duplicate/wash entries & checks caps against totalAfter), ADV-06 (fail-safe pull),
    ///      ADV-07 (24h rolling slippage cap), and CEI ordering.
    function rebalance(
        AllocationDelta[] calldata pulls,
        AllocationDelta[] calldata pushes
    ) external nonReentrant onlyRole(ALLOCATOR_ROLE) {
        if (pulls.length == 0 && pushes.length == 0) revert EmptyRebalance();

        // H-05: Allow pull-only crisis liquidity recovery even during pause or peg excursion
        if (pushes.length > 0) {
            if (depositsPaused) revert DepositsArePaused();
            if (address(pegGuard) != address(0)) pegGuard.checkPeg();
        }
        if (lastRebalanceAt != 0 && block.timestamp < lastRebalanceAt + minRebalanceInterval) {
            revert RebalanceCooldownActive(lastRebalanceAt + minRebalanceInterval);
        }

        // M-05: Prevent duplicate or wash (pull+push same adapter) entries
        _validateNoDuplicates(pulls, pushes);

        // CEI: Stamp cooldown before external adapter interactions
        lastRebalanceAt = block.timestamp;

        _accruePerformanceFee();
        uint256 totalBefore = totalAssets();
        uint256 tier1Before = tier1LiquidAssets();

        // 1. Execute pulls back to Vault idle balance (ADV-06: try/catch totalAssets for crisis recovery)
        for (uint256 i = 0; i < pulls.length; ++i) {
            address a = pulls[i].adapter;
            uint256 amt = pulls[i].amount;
            AdapterConfig storage cfg = adapterConfigs[a];
            if (!cfg.exists) revert AdapterNotRegistered(a);
            if (amt == 0) revert ZeroAmount();

            uint256 preAssets;
            try IYieldAdapter(a).totalAssets() returns (uint256 ta) {
                preAssets = ta;
            } catch {
                preAssets = amt;
            }
            uint256 pulled = IYieldAdapter(a).withdraw(amt);
            _updateWatermarkAfterPull(cfg, preAssets, pulled);
        }

        // 2. Execute pushes into active, healthy, non-quarantined adapters
        for (uint256 i = 0; i < pushes.length; ++i) {
            address a = pushes[i].adapter;
            uint256 amt = pushes[i].amount;
            AdapterConfig storage cfg = adapterConfigs[a];
            if (!cfg.exists) revert AdapterNotRegistered(a);
            if (cfg.quarantined) revert AdapterIsQuarantined(a);
            if (!cfg.active) revert AdapterNotActive(a);
            if (amt == 0) revert ZeroAmount();

            // H-03: Loss circuit breaker with 10-wei dust tolerance
            uint256 prePushAssets = IYieldAdapter(a).totalAssets();
            if (cfg.lastRecordedAssets > LOSS_DUST_TOLERANCE) {
                uint256 minHealthy = cfg.lastRecordedAssets.mulDiv(BPS - maxAdapterLossBps, BPS, Math.Rounding.Floor);
                if (prePushAssets < minHealthy) {
                    revert AdapterLossCircuitBreaker(a, prePushAssets, cfg.lastRecordedAssets);
                }
            }

            IERC20(asset()).forceApprove(a, amt);
            uint256 deposited = IYieldAdapter(a).deposit(amt);
            IERC20(asset()).forceApprove(a, 0);
            if (deposited == 0) revert ZeroAmount();

            // H-03: Never ratchet watermark downward on slow bleed
            uint256 postPushAssets = IYieldAdapter(a).totalAssets();
            uint256 expectedFloor = cfg.lastRecordedAssets + deposited;
            cfg.lastRecordedAssets = postPushAssets > expectedFloor ? postPushAssets : expectedFloor;
        }

        // 3. Validate post-rebalance invariants against `totalAfter` (M-05 & ADV-07)
        uint256 totalAfter = totalAssets();
        uint256 minTotalAfter = totalBefore.mulDiv(BPS - maxRebalanceSlippageBps, BPS, Math.Rounding.Floor);
        if (totalAfter < minTotalAfter) {
            revert RebalanceSlippageExceeded(totalBefore, totalAfter);
        }
        // ADV-07: Enforce rolling 24h cumulative slippage budget against compromised-keeper churn
        if (totalAfter < totalBefore && totalBefore > 0) {
            uint256 lossBps = (totalBefore - totalAfter).mulDiv(BPS, totalBefore, Math.Rounding.Ceil);
            if (block.timestamp >= dailySlippageWindowStart + 1 days) {
                dailySlippageWindowStart = block.timestamp;
                dailySlippageUsedBps = lossBps;
            } else {
                dailySlippageUsedBps += lossBps;
            }
            if (dailySlippageUsedBps > MAX_DAILY_SLIPPAGE_BPS) {
                revert DailySlippageBudgetExceeded(dailySlippageUsedBps, MAX_DAILY_SLIPPAGE_BPS);
            }
        }

        for (uint256 i = 0; i < pushes.length; ++i) {
            address a = pushes[i].adapter;
            uint256 adapterBal = IYieldAdapter(a).totalAssets();
            uint256 maxAllowed = totalAfter.mulDiv(adapterConfigs[a].maxAllocationBps, BPS, Math.Rounding.Floor);
            if (adapterBal > maxAllowed) {
                revert AdapterCapExceeded(a, adapterBal, maxAllowed);
            }
        }

        uint256 tier1After = tier1LiquidAssets();
        uint256 minTier1Required = totalAfter.mulDiv(minLiquidTierBps, BPS, Math.Rounding.Floor);
        if (tier1After < minTier1Required) {
            // H-05: Permit strictly liquidity-improving pull-only de-risking when already below floor
            if (pushes.length > 0 || tier1After <= tier1Before) {
                revert LiquidityFloorBreached(tier1After, minTier1Required);
            }
        }

        emit Rebalanced(msg.sender, totalBefore, totalAfter, tier1After);
        _emitSharePriceSnapshot();
    }

    /// @notice Ratchets an adapter's watermark upward after organic yield accrual (ADV-02: restricted to Allocator/Guardian).
    function syncAdapterHighWater(address adapter) external {
        if (!hasRole(ALLOCATOR_ROLE, msg.sender) && !hasRole(GUARDIAN_ROLE, msg.sender)) {
            _checkRole(ALLOCATOR_ROLE);
        }
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        uint256 cur = IYieldAdapter(adapter).totalAssets();
        if (cur > cfg.lastRecordedAssets) {
            cfg.lastRecordedAssets = cur;
        }
    }

    // -------------------------------------------------------------------------
    // Fast-Response Risk-Reduction Emergency Controls (GUARDIAN_ROLE)
    // -------------------------------------------------------------------------

    /// @notice Immediately pauses new deposits & push-rebalances. User withdrawals remain 100% open.
    function pauseDeposits() external onlyRole(GUARDIAN_ROLE) {
        depositsPaused = true;
        emit DepositsPausedUpdated(true, msg.sender);
    }

    /// @notice Immediately reduces (never raises!) an adapter's allocation cap.
    function reduceAdapterCap(address adapter, uint16 newLowerCapBps) external onlyRole(GUARDIAN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        if (newLowerCapBps >= cfg.maxAllocationBps) {
            revert AdapterCapMustDecrease(cfg.maxAllocationBps, newLowerCapBps);
        }
        uint16 oldCap = cfg.maxAllocationBps;
        cfg.maxAllocationBps = newLowerCapBps;
        if (newLowerCapBps == 0) {
            cfg.active = false;
            emit AdapterStatusUpdated(adapter, false, cfg.isTier1Liquid);
        }
        emit AdapterCapUpdated(adapter, oldCap, newLowerCapBps);
    }

    /// @notice Immediately recalls withdrawable funds from a threatened adapter back into Vault idle balance.
    function emergencyRecallFromAdapter(address adapter)
        external
        nonReentrant
        onlyRole(GUARDIAN_ROLE)
        returns (uint256 recovered)
    {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);

        uint16 oldCap = cfg.maxAllocationBps;
        cfg.active = false;
        cfg.maxAllocationBps = 0;

        uint256 preAssets;
        try IYieldAdapter(adapter).totalAssets() returns (uint256 ta) {
            preAssets = ta;
        } catch {}

        recovered = IYieldAdapter(adapter).emergencyWithdraw();
        _updateWatermarkAfterPull(cfg, preAssets, recovered);

        if (oldCap > 0) emit AdapterCapUpdated(adapter, oldCap, 0);
        emit AdapterStatusUpdated(adapter, false, cfg.isTier1Liquid);
        emit EmergencyRecalled(adapter, recovered, msg.sender);
    }

    /// @notice Quarantines a confirmed bad-debt or reverting adapter (C-02 & ADV-03).
    /// @dev Atomically pauses deposits, zeros adapter cap, freezes performance fees while quarantined,
    ///      and marks adapter valuation strictly to withdrawable liquidity to prevent asymmetric bank runs.
    function quarantineAdapter(address adapter) external onlyRole(GUARDIAN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);

        uint16 oldCap = cfg.maxAllocationBps;
        cfg.active = false;
        cfg.maxAllocationBps = 0;
        if (!cfg.quarantined) {
            cfg.quarantined = true;
            ++quarantinedCount;
        }
        depositsPaused = true;

        if (oldCap > 0) emit AdapterCapUpdated(adapter, oldCap, 0);
        emit AdapterStatusUpdated(adapter, false, cfg.isTier1Liquid);
        emit AdapterQuarantined(adapter, true, msg.sender);
        emit DepositsPausedUpdated(true, msg.sender);
    }

    // -------------------------------------------------------------------------
    // Timelocked Governance Controls (DEFAULT_ADMIN_ROLE -> 48h TimelockController)
    // -------------------------------------------------------------------------

    function addAdapter(
        address adapter,
        uint16 maxAllocationBps,
        bool isTier1Liquid
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (adapter == address(0)) revert ZeroAddress();
        if (_adapters.length >= MAX_ADAPTERS) revert MaxAdaptersReached();
        if (adapterConfigs[adapter].exists) revert AdapterAlreadyRegistered(adapter);
        if (maxAllocationBps > MAX_ADAPTER_CAP_BPS) {
            revert AdapterCapTooHigh(maxAllocationBps, MAX_ADAPTER_CAP_BPS);
        }
        if (
            IYieldAdapter(adapter).asset() != asset() ||
            IYieldAdapter(adapter).vault() != address(this)
        ) revert AdapterMismatch(adapter);

        _adapters.push(adapter);
        adapterConfigs[adapter] = AdapterConfig({
            exists: true,
            active: maxAllocationBps > 0,
            isTier1Liquid: isTier1Liquid,
            quarantined: false,
            maxAllocationBps: maxAllocationBps,
            lastRecordedAssets: IYieldAdapter(adapter).totalAssets()
        });

        emit AdapterAdded(adapter, maxAllocationBps, isTier1Liquid);
    }

    function setAdapterCap(address adapter, uint16 newCapBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        if (cfg.quarantined && newCapBps > 0) revert AdapterIsQuarantined(adapter);
        if (newCapBps > MAX_ADAPTER_CAP_BPS) revert AdapterCapTooHigh(newCapBps, MAX_ADAPTER_CAP_BPS);
        uint16 oldCap = cfg.maxAllocationBps;
        cfg.maxAllocationBps = newCapBps;
        cfg.active = newCapBps > 0;
        emit AdapterCapUpdated(adapter, oldCap, newCapBps);
        emit AdapterStatusUpdated(adapter, cfg.active, cfg.isTier1Liquid);
    }

    function setAdapterTier1Status(address adapter, bool isTier1Liquid)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        cfg.isTier1Liquid = isTier1Liquid;
        emit AdapterStatusUpdated(adapter, cfg.active, isTier1Liquid);
    }

    /// @notice Lifts quarantine after governance confirms an external venue has recovered (timelocked).
    /// @dev ADV-03: Ratchets highWaterMark to post-recovery share price so recovered principal is never taxed as profit.
    function liftQuarantine(address adapter) external onlyRole(DEFAULT_ADMIN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        if (cfg.quarantined) {
            cfg.quarantined = false;
            --quarantinedCount;
        }
        cfg.lastRecordedAssets = IYieldAdapter(adapter).totalAssets();
        if (quarantinedCount == 0 && totalSupply() > 0) {
            uint256 postPrice = _computeSharePrice(totalAssets(), totalSupply());
            if (postPrice > highWaterMark) {
                highWaterMark = postPrice;
            }
        }
        emit AdapterQuarantined(adapter, false, msg.sender);
    }

    /// @notice Removes a deactivated adapter after sweeping any residual dust (M-03).
    function removeAdapter(address adapter) external nonReentrant onlyRole(DEFAULT_ADMIN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        if (cfg.active) revert AdapterMustBeDeactivated(adapter);

        // Best-effort sweep defeats 1-wei front-running DoS (M-03)
        try IYieldAdapter(adapter).emergencyWithdraw() {} catch {}

        uint256 bal = IYieldAdapter(adapter).totalAssets();
        if (bal > LOSS_DUST_TOLERANCE) revert AdapterStillHasAssets(adapter, bal);

        _removeAdapterUnchecked(adapter, false);
    }

    /// @notice Force-removes and writes off a permanently dead or reverting adapter (C-02, timelocked).
    function forceRemoveAdapter(address adapter) external nonReentrant onlyRole(DEFAULT_ADMIN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        if (cfg.active) revert AdapterMustBeDeactivated(adapter);

        try IYieldAdapter(adapter).emergencyWithdraw() {} catch {}
        _removeAdapterUnchecked(adapter, true);
    }

    function resetAdapterAccounting(address adapter) external onlyRole(DEFAULT_ADMIN_ROLE) {
        AdapterConfig storage cfg = adapterConfigs[adapter];
        if (!cfg.exists) revert AdapterNotRegistered(adapter);
        uint256 oldVal = cfg.lastRecordedAssets;
        uint256 curVal = IYieldAdapter(adapter).totalAssets();
        cfg.lastRecordedAssets = curVal;
        emit AdapterAccountingReset(adapter, oldVal, curVal);
    }

    function setPerformanceFeeBps(uint16 newFeeBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newFeeBps > MAX_PERFORMANCE_FEE_BPS) {
            revert PerformanceFeeTooHigh(newFeeBps, MAX_PERFORMANCE_FEE_BPS);
        }
        _accruePerformanceFee();
        uint16 old = performanceFeeBps;
        performanceFeeBps = newFeeBps;
        emit PerformanceFeeUpdated(old, newFeeBps);
    }

    function setFeeRecipient(address newRecipient) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newRecipient == address(0)) revert ZeroAddress();
        _accruePerformanceFee();
        address old = feeRecipient;
        feeRecipient = newRecipient;
        emit FeeRecipientUpdated(old, newRecipient);
    }

    function setDepositCap(uint256 newDepositCap) external onlyRole(DEFAULT_ADMIN_ROLE) {
        uint256 old = depositCap;
        depositCap = newDepositCap;
        emit DepositCapUpdated(old, newDepositCap);
    }

    function setRiskParams(
        uint16 _minLiquidTierBps,
        uint16 _maxAdapterLossBps,
        uint16 _maxRebalanceSlippageBps,
        uint256 _minRebalanceInterval
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (_minLiquidTierBps > BPS) revert InvalidRiskParameter();
        if (_maxAdapterLossBps == 0 || _maxAdapterLossBps > 1_000) revert InvalidRiskParameter();
        if (_maxRebalanceSlippageBps > MAX_SLIPPAGE_BPS) revert InvalidRiskParameter();
        if (_minRebalanceInterval < MIN_REBALANCE_INTERVAL_FLOOR || _minRebalanceInterval > 7 days) {
            revert InvalidRiskParameter();
        }

        minLiquidTierBps = _minLiquidTierBps;
        maxAdapterLossBps = _maxAdapterLossBps;
        maxRebalanceSlippageBps = _maxRebalanceSlippageBps;
        minRebalanceInterval = _minRebalanceInterval;

        emit RiskParamsUpdated(
            _minLiquidTierBps,
            _maxAdapterLossBps,
            _maxRebalanceSlippageBps,
            _minRebalanceInterval
        );
    }

    function setPegGuard(address newGuard) external onlyRole(DEFAULT_ADMIN_ROLE) {
        address old = address(pegGuard);
        pegGuard = IPegGuard(newGuard);
        emit PegGuardUpdated(old, newGuard);
    }

    function unpauseDeposits() external onlyRole(DEFAULT_ADMIN_ROLE) {
        depositsPaused = false;
        emit DepositsPausedUpdated(false, msg.sender);
    }

    /// @notice Rescues stray non-asset tokens sent directly to CairnVault (forbids asset & vault share).
    function rescueStrayToken(address token, address to) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (to == address(0)) revert ZeroAddress();
        if (token == asset() || token == address(this)) revert ProtectedAsset();
        uint256 bal = IERC20(token).balanceOf(address(this));
        if (bal > 0) {
            IERC20(token).safeTransfer(to, bal);
        }
    }

    /// @notice Rescues stray/reward tokens (e.g. COMP, MORPHO, FLUID) from a registered adapter (M-04).
    /// @dev Underlying asset and receipt tokens remain permanently protected inside BaseAdapter.
    function rescueAdapterToken(address adapter, address token, address to)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        if (!adapterConfigs[adapter].exists) revert AdapterNotRegistered(adapter);
        BaseAdapter(adapter).rescueToken(token, to);
    }

    // -------------------------------------------------------------------------
    // Public Transparency & Independent Verification Views
    // -------------------------------------------------------------------------

    function getAdapters() external view returns (address[] memory) {
        return _adapters;
    }

    function getPortfolioSnapshot() external view returns (AdapterSnapshot[] memory snapshots) {
        uint256 len = _adapters.length;
        snapshots = new AdapterSnapshot[](len);
        for (uint256 i = 0; i < len; ++i) {
            address a = _adapters[i];
            AdapterConfig memory cfg = adapterConfigs[a];
            IYieldAdapter adapter = IYieldAdapter(a);

            uint256 ta;
            uint256 mw;
            uint256 apy;
            try adapter.totalAssets() returns (uint256 v) { ta = v; } catch {}
            try adapter.maxWithdraw() returns (uint256 v) { mw = v; } catch {}
            try adapter.estimatedApyBps() returns (uint256 v) { apy = v; } catch {}

            snapshots[i] = AdapterSnapshot({
                adapter: a,
                protocolName: adapter.protocolName(),
                active: cfg.active,
                isTier1Liquid: cfg.isTier1Liquid,
                quarantined: cfg.quarantined,
                maxAllocationBps: cfg.maxAllocationBps,
                totalAssets: cfg.quarantined ? Math.min(ta, mw) : ta,
                maxWithdraw: mw,
                estimatedApyBps: apy,
                lastRecordedAssets: cfg.lastRecordedAssets
            });
        }
    }

    function estimatedVaultApyBps() external view returns (uint256 grossApyBps, uint256 netApyBps) {
        uint256 total = IERC20(asset()).balanceOf(address(this));
        uint256 weightedSum = 0;
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len; ++i) {
            address a = _adapters[i];
            AdapterConfig memory cfg = adapterConfigs[a];
            uint256 bal = cfg.quarantined ? _quarantinedAdapterValue(a) : IYieldAdapter(a).totalAssets();
            total += bal;
            if (bal > 0 && !cfg.quarantined) {
                try IYieldAdapter(a).estimatedApyBps() returns (uint256 apy) {
                    weightedSum += bal * apy;
                } catch {}
            }
        }
        if (total == 0) return (0, 0);
        grossApyBps = weightedSum / total;
        netApyBps = grossApyBps.mulDiv(BPS - performanceFeeBps, BPS, Math.Rounding.Floor);
    }

    // -------------------------------------------------------------------------
    // Internal Helpers
    // -------------------------------------------------------------------------

    function _quarantinedAdapterValue(address adapter) internal view returns (uint256) {
        uint256 ta;
        uint256 mw;
        try IYieldAdapter(adapter).totalAssets() returns (uint256 v) { ta = v; } catch { return 0; }
        try IYieldAdapter(adapter).maxWithdraw() returns (uint256 v) { mw = v; } catch { return 0; }
        return Math.min(ta, mw);
    }

    function _updateWatermarkAfterPull(
        AdapterConfig storage cfg,
        uint256 preAssets,
        uint256 pulled
    ) internal {
        if (pulled == 0) return;
        if (preAssets <= pulled) {
            cfg.lastRecordedAssets = 0;
            return;
        }
        // H-03: Scale baseline proportionally against pre-pull assets so unrecorded yield never zeroes it out
        uint256 baseline = preAssets > cfg.lastRecordedAssets ? preAssets : cfg.lastRecordedAssets;
        cfg.lastRecordedAssets = baseline.mulDiv(preAssets - pulled, preAssets, Math.Rounding.Floor);
    }

    function _validateNoDuplicates(
        AllocationDelta[] calldata pulls,
        AllocationDelta[] calldata pushes
    ) internal pure {
        uint256 pullLen = pulls.length;
        uint256 pushLen = pushes.length;

        for (uint256 i = 0; i < pullLen; ++i) {
            address a = pulls[i].adapter;
            for (uint256 j = i + 1; j < pullLen; ++j) {
                if (pulls[j].adapter == a) revert DuplicateAdapterInRebalance(a);
            }
            for (uint256 k = 0; k < pushLen; ++k) {
                if (pushes[k].adapter == a) revert DuplicateAdapterInRebalance(a);
            }
        }
        for (uint256 i = 0; i < pushLen; ++i) {
            address a = pushes[i].adapter;
            for (uint256 j = i + 1; j < pushLen; ++j) {
                if (pushes[j].adapter == a) revert DuplicateAdapterInRebalance(a);
            }
        }
    }

    function _removeAdapterUnchecked(address adapter, bool forced) internal {
        if (adapterConfigs[adapter].quarantined && quarantinedCount > 0) {
            --quarantinedCount;
        }
        delete adapterConfigs[adapter];
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len; ++i) {
            if (_adapters[i] == adapter) {
                _adapters[i] = _adapters[len - 1];
                _adapters.pop();
                break;
            }
        }
        emit AdapterRemoved(adapter, forced);
    }

    /// @dev ADV-01: Halts new user deposits/mints whenever any non-quarantined adapter breaches `maxAdapterLossBps`.
    function _checkAdaptersHealthyForInflow(bool revertOnFail) internal view returns (bool) {
        uint256 len = _adapters.length;
        for (uint256 i = 0; i < len; ++i) {
            address a = _adapters[i];
            AdapterConfig storage cfg = adapterConfigs[a];
            if (cfg.quarantined || cfg.lastRecordedAssets <= LOSS_DUST_TOLERANCE) continue;
            uint256 cur;
            try IYieldAdapter(a).totalAssets() returns (uint256 v) {
                cur = v;
            } catch {
                if (revertOnFail) revert AdapterLossCircuitBreaker(a, 0, cfg.lastRecordedAssets);
                return false;
            }
            uint256 minHealthy = cfg.lastRecordedAssets.mulDiv(BPS - maxAdapterLossBps, BPS, Math.Rounding.Floor);
            if (cur < minHealthy) {
                if (revertOnFail) revert AdapterLossCircuitBreaker(a, cur, cfg.lastRecordedAssets);
                return false;
            }
        }
        return true;
    }

    function _emitSharePriceSnapshot() internal {
        uint256 s = totalSupply();
        uint256 a = totalAssets();
        emit SharePriceSnapshot(block.timestamp, s == 0 ? PRICE_SCALE : _computeSharePrice(a, s), a, s);
    }

    function _isPegHealthy() internal view returns (bool) {
        if (address(pegGuard) == address(0)) return true;
        (bool healthy, , ) = pegGuard.isPegHealthy();
        return healthy;
    }
}
