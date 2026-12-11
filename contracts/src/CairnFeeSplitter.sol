// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface ICairnVaultFeeAccrual {
    function accruePerformanceFee() external returns (uint256);
}

/// @title CairnFeeSplitter
/// @notice Transparent, automated on-chain revenue distributor routing protocol performance fees
///         between the founder-controlled Treasury Multisig and optional B2B distribution partners.
/// @dev Remediates:
///      - H-04: Enforces minimum distribution thresholds (<= 0.01% rounding bound) preventing dust-griefing.
///      - M-02: Graceful fallback to claimable balances if any partner transfer reverts (e.g. USDC blacklist).
///      - M-04: Adds `rescueStrayToken()` protecting vault shares & underlying asset.
///      - M-06: Rejects self/treasury duplicate partners and flushes/guards split changes.
///      - M-07 & L-07: Accrues vault fees first and guards `previewRedeem(toRedeem) > 0`.
contract CairnFeeSplitter is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;
    uint256 public constant MIN_FOUNDER_SHARE_BPS = 5_000; // Founder treasury always >= 50% of protocol fees
    uint256 public constant MAX_PARTNERS = 10;

    /// @notice Minimum distribution thresholds bounding per-call truncation error strictly < 0.01% (H-04).
    uint256 public constant MIN_DISTRIBUTE_ASSETS = 10_000;          // $0.01 USDC (6 decimals)
    uint256 public constant MIN_DISTRIBUTE_SHARES = 10_000 * 1e6;    // 0.01 crnUSDC (12 decimals)

    struct Partner {
        address recipient;
        uint16 shareBps;
        string label;
    }

    IERC4626 public immutable vault;
    IERC20 public immutable underlyingAsset;

    address public founderTreasury;
    uint16 public founderShareBps;
    Partner[] private _partners;

    uint256 public totalSharesDistributed;
    uint256 public totalAssetsDistributed;
    uint256 public founderSharesReceived;
    uint256 public founderAssetsReceived;
    mapping(address => uint256) public partnerSharesReceived;
    mapping(address => uint256) public partnerAssetsReceived;

    /// @notice Fallback pull balances for partners whose direct push transfer failed (e.g. blacklisted address, M-02).
    mapping(address => uint256) public claimableShares;
    mapping(address => uint256) public claimableAssets;
    uint256 public totalClaimableShares;
    uint256 public totalClaimableAssets;

    event FounderTreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event SplitConfigured(uint16 founderShareBps, uint256 partnerCount);
    event FeeSharesDistributed(uint256 totalShares, uint256 founderShares, uint256 partnerShares);
    event FeeAssetsDistributed(uint256 totalAssets, uint256 founderAssets, uint256 partnerAssets);
    event PartnerPayoutDeferred(address indexed token, address indexed partner, uint256 amount);
    event DeferredPayoutClaimed(address indexed token, address indexed partner, address indexed to, uint256 amount);

    error ZeroAddress();
    error InvalidRecipient(address recipient);
    error InvalidSplitTotal(uint256 totalBps);
    error FounderShareBelowFloor(uint256 shareBps);
    error TooManyPartners(uint256 count);
    error DuplicatePartner(address recipient);
    error ZeroSharePartner(address recipient);
    error BelowMinimumThreshold(uint256 available, uint256 minimum);
    error PendingFeesMustBeDistributedFirst();
    error NothingToClaim();
    error ProtectedToken(address token);

    constructor(address _vault, address _admin, address _founderTreasury) {
        if (_vault == address(0) || _admin == address(0) || _founderTreasury == address(0)) {
            revert ZeroAddress();
        }
        vault = IERC4626(_vault);
        underlyingAsset = IERC20(IERC4626(_vault).asset());
        founderTreasury = _founderTreasury;
        founderShareBps = uint16(BPS);

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
    }

    /// @notice Updates the founder treasury multisig address (timelock-governed; prevents partner collision M-06).
    function setFounderTreasury(address newTreasury) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newTreasury == address(0)) revert ZeroAddress();
        if (newTreasury == address(this)) revert InvalidRecipient(newTreasury);
        uint256 len = _partners.length;
        for (uint256 i = 0; i < len; ++i) {
            if (_partners[i].recipient == newTreasury) revert DuplicatePartner(newTreasury);
        }
        address old = founderTreasury;
        founderTreasury = newTreasury;
        emit FounderTreasuryUpdated(old, newTreasury);
    }

    /// @notice Configures revenue split between founder treasury and B2B distribution partners.
    /// @dev Requires pending undistributed fees above threshold to be flushed first (M-06).
    function configureSplit(
        address[] calldata recipients,
        uint16[] calldata sharesBps,
        string[] calldata labels
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        uint256 undistShares = vault.balanceOf(address(this)) - totalClaimableShares;
        uint256 undistAssets = underlyingAsset.balanceOf(address(this)) - totalClaimableAssets;
        if (undistShares >= MIN_DISTRIBUTE_SHARES || undistAssets >= MIN_DISTRIBUTE_ASSETS) {
            revert PendingFeesMustBeDistributedFirst();
        }

        uint256 len = recipients.length;
        if (len != sharesBps.length || len != labels.length) revert InvalidSplitTotal(0);
        if (len > MAX_PARTNERS) revert TooManyPartners(len);

        delete _partners;

        uint256 partnerSum = 0;
        for (uint256 i = 0; i < len; ++i) {
            address r = recipients[i];
            uint16 bps = sharesBps[i];
            if (r == address(0)) revert ZeroAddress();
            if (r == address(this)) revert InvalidRecipient(r);
            if (r == founderTreasury) revert DuplicatePartner(r);
            if (bps == 0) revert ZeroSharePartner(r);

            for (uint256 j = 0; j < i; ++j) {
                if (recipients[j] == r) revert DuplicatePartner(r);
            }

            partnerSum += bps;
            _partners.push(Partner({recipient: r, shareBps: bps, label: labels[i]}));
        }

        if (partnerSum > BPS - MIN_FOUNDER_SHARE_BPS) {
            revert FounderShareBelowFloor(BPS > partnerSum ? BPS - partnerSum : 0);
        }

        founderShareBps = uint16(BPS - partnerSum);
        emit SplitConfigured(founderShareBps, len);
    }

    /// @notice Permissionlessly accrues and distributes vault fee shares (`crnUSDC`) to treasury & partners.
    function distributeShares() external nonReentrant returns (uint256 distributed) {
        // Accrue any newly earned HWM fees first (L-07)
        try ICairnVaultFeeAccrual(address(vault)).accruePerformanceFee() {} catch {}

        distributed = vault.balanceOf(address(this)) - totalClaimableShares;
        if (distributed < MIN_DISTRIBUTE_SHARES) {
            revert BelowMinimumThreshold(distributed, MIN_DISTRIBUTE_SHARES);
        }

        IERC20 shareToken = IERC20(address(vault));
        uint256 partnerTotal = 0;
        uint256 len = _partners.length;

        for (uint256 i = 0; i < len; ++i) {
            Partner memory p = _partners[i];
            uint256 pAmount = (distributed * p.shareBps) / BPS;
            if (pAmount > 0) {
                partnerTotal += pAmount;
                partnerSharesReceived[p.recipient] += pAmount;
                if (!_tryTransfer(shareToken, p.recipient, pAmount)) {
                    claimableShares[p.recipient] += pAmount;
                    totalClaimableShares += pAmount;
                    emit PartnerPayoutDeferred(address(shareToken), p.recipient, pAmount);
                }
            }
        }

        uint256 founderAmount = distributed - partnerTotal;
        founderSharesReceived += founderAmount;
        totalSharesDistributed += distributed;
        shareToken.safeTransfer(founderTreasury, founderAmount);

        emit FeeSharesDistributed(distributed, founderAmount, partnerTotal);
    }

    /// @notice Permissionlessly accrues, redeems fee shares into liquid USDC, and distributes safely.
    function distributeAssets() external nonReentrant returns (uint256 assetsDistributed) {
        // Accrue any newly earned HWM fees first (L-07)
        try ICairnVaultFeeAccrual(address(vault)).accruePerformanceFee() {} catch {}

        uint256 freeShares = vault.balanceOf(address(this)) - totalClaimableShares;
        uint256 redeemable = vault.maxRedeem(address(this));
        uint256 toRedeem = freeShares < redeemable ? freeShares : redeemable;

        // Guard M-07: never burn shares that preview to 0 assets
        if (toRedeem > 0 && vault.previewRedeem(toRedeem) > 0) {
            uint256 redeemed = vault.redeem(toRedeem, address(this), address(this));
            if (redeemed == 0 && underlyingAsset.balanceOf(address(this)) <= totalClaimableAssets) {
                revert BelowMinimumThreshold(0, MIN_DISTRIBUTE_ASSETS);
            }
        }

        assetsDistributed = underlyingAsset.balanceOf(address(this)) - totalClaimableAssets;
        if (assetsDistributed < MIN_DISTRIBUTE_ASSETS) {
            revert BelowMinimumThreshold(assetsDistributed, MIN_DISTRIBUTE_ASSETS);
        }

        uint256 partnerTotal = 0;
        uint256 len = _partners.length;

        for (uint256 i = 0; i < len; ++i) {
            Partner memory p = _partners[i];
            uint256 pAmount = (assetsDistributed * p.shareBps) / BPS;
            if (pAmount > 0) {
                partnerTotal += pAmount;
                partnerAssetsReceived[p.recipient] += pAmount;
                if (!_tryTransfer(underlyingAsset, p.recipient, pAmount)) {
                    claimableAssets[p.recipient] += pAmount;
                    totalClaimableAssets += pAmount;
                    emit PartnerPayoutDeferred(address(underlyingAsset), p.recipient, pAmount);
                }
            }
        }

        uint256 founderAmount = assetsDistributed - partnerTotal;
        founderAssetsReceived += founderAmount;
        totalAssetsDistributed += assetsDistributed;
        underlyingAsset.safeTransfer(founderTreasury, founderAmount);

        emit FeeAssetsDistributed(assetsDistributed, founderAmount, partnerTotal);
    }

    /// @notice Allows a partner whose push transfer was deferred to claim funds to an alternate address (M-02).
    function claimDeferredAssets(address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        uint256 amt = claimableAssets[msg.sender];
        if (amt == 0) revert NothingToClaim();
        claimableAssets[msg.sender] = 0;
        totalClaimableAssets -= amt;
        underlyingAsset.safeTransfer(to, amt);
        emit DeferredPayoutClaimed(address(underlyingAsset), msg.sender, to, amt);
    }

    /// @notice Allows a partner whose share push was deferred to claim shares to an alternate address (M-02).
    function claimDeferredShares(address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        uint256 amt = claimableShares[msg.sender];
        if (amt == 0) revert NothingToClaim();
        claimableShares[msg.sender] = 0;
        totalClaimableShares -= amt;
        IERC20(address(vault)).safeTransfer(to, amt);
        emit DeferredPayoutClaimed(address(vault), msg.sender, to, amt);
    }

    /// @notice Rescues stray non-core ERC-20 tokens sent accidentally to CairnFeeSplitter (M-04).
    function rescueStrayToken(address token, address to) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (to == address(0)) revert ZeroAddress();
        if (token == address(vault) || token == address(underlyingAsset)) revert ProtectedToken(token);
        uint256 bal = IERC20(token).balanceOf(address(this));
        if (bal > 0) {
            IERC20(token).safeTransfer(to, bal);
        }
    }

    function getPartners() external view returns (Partner[] memory) {
        return _partners;
    }

    function pendingFees() external view returns (uint256 pendingShares, uint256 pendingAssets) {
        pendingShares = vault.balanceOf(address(this)) - totalClaimableShares;
        pendingAssets = pendingShares > 0 ? vault.previewRedeem(pendingShares) : 0;
    }

    /// @dev Best-effort ERC-20 transfer that catches reverts (e.g. USDC blacklist) without DoS-ing other recipients.
    function _tryTransfer(IERC20 token, address to, uint256 amount) internal returns (bool) {
        (bool ok, bytes memory ret) = address(token).call(
            abi.encodeCall(IERC20.transfer, (to, amount))
        );
        return ok && (ret.length == 0 || abi.decode(ret, (bool)));
    }
}
