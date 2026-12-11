// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IComet} from "../interfaces/IComet.sol";
import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";
import {BaseAdapter} from "./BaseAdapter.sol";

/// @title CompoundV3Adapter
/// @notice Production non-custodial adapter for Compound V3 (Comet) USDC markets on Base & Ethereum.
/// @dev Remediates H-01 (checks comet.isWithdrawPaused()), I-04 (direct withdrawTo vault),
///      and Slither arbitrary-send-erc20 (uses msg.sender).
contract CompoundV3Adapter is BaseAdapter {
    using SafeERC20 for IERC20;

    uint256 private constant SECONDS_PER_YEAR = 365 days;
    uint256 private constant RATE_SCALE_TO_BPS = 1e14; // 1e18 / 1e4

    IComet public immutable comet;

    error BaseTokenMismatch(address expected, address actual);

    constructor(
        address _vault,
        address _asset,
        address _comet,
        string memory name_
    ) BaseAdapter(_vault, _asset, name_) {
        if (_comet == address(0)) revert ZeroAddress();
        address cometBase = IComet(_comet).baseToken();
        if (cometBase != _asset) revert BaseTokenMismatch(_asset, cometBase);

        comet = IComet(_comet);
    }

    /// @inheritdoc IYieldAdapter
    function totalAssets() public view override returns (uint256) {
        return comet.balanceOf(address(this)) + IERC20(asset).balanceOf(address(this));
    }

    /// @inheritdoc IYieldAdapter
    function maxWithdraw() public view override returns (uint256) {
        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (comet.isWithdrawPaused()) return localIdle;

        uint256 supplied = comet.balanceOf(address(this));
        uint256 cometLiquidity = IERC20(asset).balanceOf(address(comet));
        return Math.min(supplied, cometLiquidity) + localIdle;
    }

    /// @inheritdoc IYieldAdapter
    function estimatedApyBps() external view override returns (uint256) {
        uint256 util = comet.getUtilization();
        uint256 ratePerSec = uint256(comet.getSupplyRate(util));
        return (ratePerSec * SECONDS_PER_YEAR) / RATE_SCALE_TO_BPS;
    }

    /// @inheritdoc IYieldAdapter
    function deposit(uint256 assets) external override onlyVault returns (uint256 deposited) {
        if (assets == 0) revert ZeroAmount();
        IERC20(asset).safeTransferFrom(msg.sender, address(this), assets);
        IERC20(asset).forceApprove(address(comet), assets);

        uint256 balBefore = IERC20(asset).balanceOf(address(this));
        comet.supply(asset, assets);
        uint256 balAfter = IERC20(asset).balanceOf(address(this));

        IERC20(asset).forceApprove(address(comet), 0);
        deposited = balBefore - balAfter;
    }

    /// @inheritdoc IYieldAdapter
    function withdraw(uint256 assets) external override onlyVault returns (uint256 withdrawn) {
        if (assets == 0) revert ZeroAmount();

        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (localIdle >= assets) {
            IERC20(asset).safeTransfer(vault, assets);
            return assets;
        }

        uint256 vaultBalBefore = IERC20(asset).balanceOf(vault);
        if (!comet.isWithdrawPaused()) {
            uint256 needed = assets - localIdle;
            uint256 supplied = comet.balanceOf(address(this));
            uint256 cometLiquidity = IERC20(asset).balanceOf(address(comet));
            uint256 toPull = Math.min(needed, Math.min(supplied, cometLiquidity));

            if (toPull > 0) {
                comet.withdrawTo(vault, asset, toPull);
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
        if (!comet.isWithdrawPaused()) {
            uint256 supplied = comet.balanceOf(address(this));
            uint256 cometLiquidity = IERC20(asset).balanceOf(address(comet));
            uint256 toPull = Math.min(supplied, cometLiquidity);

            if (toPull > 0) {
                comet.withdrawTo(vault, asset, toPull);
            }
        }

        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (localIdle > 0) {
            IERC20(asset).safeTransfer(vault, localIdle);
        }
        withdrawn = IERC20(asset).balanceOf(vault) - vaultBalBefore;
    }

    function _isProtectedToken(address token) internal view override returns (bool) {
        return token == address(comet);
    }
}
