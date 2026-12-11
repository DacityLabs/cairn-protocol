// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";
import {BaseAdapter} from "./BaseAdapter.sol";

/// @title ERC4626Adapter
/// @notice Production non-custodial adapter for any ERC-4626 compliant lending venue
///         (e.g., Morpho Gauntlet USDC Prime, Fluid fUSDC, Spark USDC Vault, Sky sUSDS).
/// @dev Remediates H-01 (uses redeem() on full exits to avoid 1-wei MetaMorpho/Fluid revert),
///      L-01 (previewRedeem in totalAssets + minted > 0 check), and Slither arbitrary-send/unused-return.
contract ERC4626Adapter is BaseAdapter {
    using SafeERC20 for IERC20;

    uint256 private constant SECONDS_PER_YEAR = 365 days;
    uint256 private constant MIN_RATE_WINDOW = 1 hours;
    uint256 private constant MAX_ESTIMATED_APY_BPS = 5_000; // 50% sanity cap

    IERC4626 public immutable targetVault;
    uint256 public immutable unitShares;

    uint256 public lastShareRate;
    uint256 public lastRateTimestamp;
    uint256 public cachedApyBps;

    error AssetMismatch(address expected, address actual);
    error ZeroSharesMinted();

    constructor(
        address _vault,
        address _asset,
        address _targetVault,
        string memory name_
    ) BaseAdapter(_vault, _asset, name_) {
        if (_targetVault == address(0)) revert ZeroAddress();
        address targetAsset = IERC4626(_targetVault).asset();
        if (targetAsset != _asset) revert AssetMismatch(_asset, targetAsset);

        targetVault = IERC4626(_targetVault);
        uint8 dec = IERC4626(_targetVault).decimals();
        unitShares = 10 ** dec;

        lastShareRate = _currentShareRate();
        lastRateTimestamp = block.timestamp;
    }

    /// @inheritdoc IYieldAdapter
    function totalAssets() public view override returns (uint256) {
        uint256 shares = targetVault.balanceOf(address(this));
        uint256 deployed = shares > 0 ? targetVault.previewRedeem(shares) : 0;
        return deployed + IERC20(asset).balanceOf(address(this));
    }

    /// @inheritdoc IYieldAdapter
    function maxWithdraw() public view override returns (uint256) {
        uint256 shares = targetVault.balanceOf(address(this));
        uint256 maxRed = Math.min(shares, targetVault.maxRedeem(address(this)));
        uint256 redeemableAssets = maxRed > 0 ? targetVault.previewRedeem(maxRed) : 0;
        uint256 vaultMaxW = targetVault.maxWithdraw(address(this));
        return Math.min(vaultMaxW, redeemableAssets) + IERC20(asset).balanceOf(address(this));
    }

    /// @inheritdoc IYieldAdapter
    function estimatedApyBps() external view override returns (uint256) {
        uint256 elapsed = block.timestamp - lastRateTimestamp;
        if (elapsed >= MIN_RATE_WINDOW && lastShareRate > 0) {
            uint256 cur = _currentShareRate();
            if (cur > lastShareRate) {
                uint256 bps = Math.mulDiv(
                    cur - lastShareRate,
                    SECONDS_PER_YEAR * 10_000,
                    lastShareRate * elapsed
                );
                return bps > MAX_ESTIMATED_APY_BPS ? MAX_ESTIMATED_APY_BPS : bps;
            }
            // ADV-04: Avoid flashing 0 bps across short 1h rounding/lumpy-rebase intervals; require >=24h flat
            return elapsed >= 1 days ? 0 : cachedApyBps;
        }
        return cachedApyBps;
    }

    /// @notice Refreshes the observed on-chain share-rate checkpoint (vault-restricted, ADV-04).
    function refreshRateCheckpoint() external onlyVault {
        _refreshRateCheckpoint();
    }

    function _refreshRateCheckpoint() internal {
        uint256 elapsed = block.timestamp - lastRateTimestamp;
        if (elapsed < MIN_RATE_WINDOW) return;

        uint256 cur = _currentShareRate();
        if (cur == 0) return;
        if (lastShareRate > 0 && cur > lastShareRate) {
            uint256 bps = Math.mulDiv(
                cur - lastShareRate,
                SECONDS_PER_YEAR * 10_000,
                lastShareRate * elapsed
            );
            cachedApyBps = bps > MAX_ESTIMATED_APY_BPS ? MAX_ESTIMATED_APY_BPS : bps;
            lastShareRate = cur;
            lastRateTimestamp = block.timestamp;
        } else if (elapsed >= 1 days) {
            cachedApyBps = 0;
            lastShareRate = cur;
            lastRateTimestamp = block.timestamp;
        }
    }

    /// @inheritdoc IYieldAdapter
    function deposit(uint256 assets) external override onlyVault returns (uint256 deposited) {
        if (assets == 0) revert ZeroAmount();
        _refreshRateCheckpoint();

        IERC20(asset).safeTransferFrom(msg.sender, address(this), assets);
        IERC20(asset).forceApprove(address(targetVault), assets);

        uint256 balBefore = IERC20(asset).balanceOf(address(this));
        uint256 minted = targetVault.deposit(assets, address(this));
        if (minted == 0) revert ZeroSharesMinted();
        uint256 balAfter = IERC20(asset).balanceOf(address(this));

        IERC20(asset).forceApprove(address(targetVault), 0);
        deposited = balBefore - balAfter;
    }

    /// @inheritdoc IYieldAdapter
    function withdraw(uint256 assets) external override onlyVault returns (uint256 withdrawn) {
        if (assets == 0) revert ZeroAmount();
        _refreshRateCheckpoint();

        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (localIdle >= assets) {
            IERC20(asset).safeTransfer(vault, assets);
            return assets;
        }

        uint256 needed = assets - localIdle;
        uint256 available = targetVault.maxWithdraw(address(this));

        uint256 vaultBalBefore = IERC20(asset).balanceOf(vault);
        if (available > 0) {
            if (needed >= available) {
                // Use redeem() on full/max exit to avoid 1-wei MetaMorpho/Fluid withdraw() rounding reverts (H-01)
                uint256 shares = targetVault.balanceOf(address(this));
                uint256 maxRed = targetVault.maxRedeem(address(this));
                uint256 toRedeem = Math.min(shares, maxRed);
                if (toRedeem > 0) {
                    uint256 outAssets = targetVault.redeem(toRedeem, vault, address(this));
                    if (outAssets == 0 && localIdle == 0) return 0;
                }
            } else {
                uint256 burned = targetVault.withdraw(needed, vault, address(this));
                if (burned == 0 && localIdle == 0) return 0;
            }
        }
        if (localIdle > 0) {
            IERC20(asset).safeTransfer(vault, localIdle);
        }
        withdrawn = IERC20(asset).balanceOf(vault) - vaultBalBefore;
    }

    /// @inheritdoc IYieldAdapter
    function emergencyWithdraw() external override onlyVault returns (uint256 withdrawn) {
        uint256 vaultBalBefore = IERC20(asset).balanceOf(vault);
        uint256 shares = targetVault.balanceOf(address(this));
        uint256 maxRedeemable = targetVault.maxRedeem(address(this));
        uint256 toRedeem = Math.min(shares, maxRedeemable);

        if (toRedeem > 0) {
            uint256 outAssets = targetVault.redeem(toRedeem, vault, address(this));
            if (outAssets == 0 && IERC20(asset).balanceOf(address(this)) == 0) return 0;
        }
        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (localIdle > 0) {
            IERC20(asset).safeTransfer(vault, localIdle);
        }
        withdrawn = IERC20(asset).balanceOf(vault) - vaultBalBefore;
    }

    function _currentShareRate() internal view returns (uint256) {
        uint256 sampleShares = unitShares * 1e6;
        try targetVault.convertToAssets(sampleShares) returns (uint256 assetsOut) {
            return Math.mulDiv(assetsOut, 1e30, sampleShares);
        } catch {
            return 0;
        }
    }

    function _isProtectedToken(address token) internal view override returns (bool) {
        return token == address(targetVault);
    }
}
