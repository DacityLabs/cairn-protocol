// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IAaveV3Pool} from "../interfaces/IAaveV3Pool.sol";
import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";
import {BaseAdapter} from "./BaseAdapter.sol";

/// @title AaveV3Adapter
/// @notice Production non-custodial adapter for Aave V3 Pool (Tier-1 Liquidity Anchor on Base & Ethereum).
/// @dev Remediates H-01 (checks Aave V3 IS_ACTIVE & IS_PAUSED reserve configuration bits),
///      L-02 (uses type(uint256).max on full exits to avoid 1-wei dust), and Slither arbitrary-send/unused-return.
contract AaveV3Adapter is BaseAdapter {
    using SafeERC20 for IERC20;

    uint256 private constant RAY_TO_BPS = 1e23; // 1e27 (ray) / 1e4 (bps)
    uint256 private constant AAVE_IS_ACTIVE_MASK = 1 << 56;
    uint256 private constant AAVE_IS_PAUSED_MASK = 1 << 60;

    IAaveV3Pool public immutable pool;
    IERC20 public immutable aToken;

    error InvalidAaveReserve(address asset);

    constructor(
        address _vault,
        address _asset,
        address _pool,
        string memory name_
    ) BaseAdapter(_vault, _asset, name_) {
        if (_pool == address(0)) revert ZeroAddress();
        IAaveV3Pool.ReserveData memory data = IAaveV3Pool(_pool).getReserveData(_asset);
        if (data.aTokenAddress == address(0)) revert InvalidAaveReserve(_asset);

        pool = IAaveV3Pool(_pool);
        aToken = IERC20(data.aTokenAddress);
    }

    /// @inheritdoc IYieldAdapter
    function totalAssets() public view override returns (uint256) {
        return aToken.balanceOf(address(this)) + IERC20(asset).balanceOf(address(this));
    }

    /// @inheritdoc IYieldAdapter
    function maxWithdraw() public view override returns (uint256) {
        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (!_isPoolWithdrawable()) return localIdle;

        uint256 supplied = aToken.balanceOf(address(this));
        uint256 poolLiquidity = IERC20(asset).balanceOf(address(aToken));
        return Math.min(supplied, poolLiquidity) + localIdle;
    }

    /// @inheritdoc IYieldAdapter
    function estimatedApyBps() external view override returns (uint256) {
        IAaveV3Pool.ReserveData memory data = pool.getReserveData(asset);
        return uint256(data.currentLiquidityRate) / RAY_TO_BPS;
    }

    /// @inheritdoc IYieldAdapter
    function deposit(uint256 assets) external override onlyVault returns (uint256 deposited) {
        if (assets == 0) revert ZeroAmount();
        IERC20(asset).safeTransferFrom(msg.sender, address(this), assets);
        IERC20(asset).forceApprove(address(pool), assets);

        uint256 balBefore = IERC20(asset).balanceOf(address(this));
        pool.supply(asset, assets, address(this), 0);
        uint256 balAfter = IERC20(asset).balanceOf(address(this));

        IERC20(asset).forceApprove(address(pool), 0);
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
        if (_isPoolWithdrawable()) {
            uint256 needed = assets - localIdle;
            uint256 supplied = aToken.balanceOf(address(this));
            uint256 poolLiquidity = IERC20(asset).balanceOf(address(aToken));
            uint256 toPull = Math.min(needed, Math.min(supplied, poolLiquidity));

            if (toPull > 0) {
                uint256 reqAmt = (toPull == supplied && supplied <= poolLiquidity)
                    ? type(uint256).max
                    : toPull;
                uint256 poolOut = pool.withdraw(asset, reqAmt, vault);
                // poolOut verified via exact vault balance delta below
                if (poolOut == 0 && localIdle == 0) return 0;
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
        if (_isPoolWithdrawable()) {
            uint256 supplied = aToken.balanceOf(address(this));
            uint256 poolLiquidity = IERC20(asset).balanceOf(address(aToken));
            uint256 toPull = Math.min(supplied, poolLiquidity);

            if (toPull > 0) {
                uint256 reqAmt = (toPull == supplied && supplied <= poolLiquidity)
                    ? type(uint256).max
                    : toPull;
                uint256 poolOut = pool.withdraw(asset, reqAmt, vault);
                if (poolOut == 0 && IERC20(asset).balanceOf(address(this)) == 0) return 0;
            }
        }
        uint256 localIdle = IERC20(asset).balanceOf(address(this));
        if (localIdle > 0) {
            IERC20(asset).safeTransfer(vault, localIdle);
        }
        withdrawn = IERC20(asset).balanceOf(vault) - vaultBalBefore;
    }

    function _isPoolWithdrawable() internal view returns (bool) {
        uint256 cfg = pool.getReserveData(asset).configuration;
        return (cfg & AAVE_IS_ACTIVE_MASK) != 0 && (cfg & AAVE_IS_PAUSED_MASK) == 0;
    }

    function _isProtectedToken(address token) internal view override returns (bool) {
        return token == address(aToken);
    }
}
