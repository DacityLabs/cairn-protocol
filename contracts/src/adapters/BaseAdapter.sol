// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";

/// @title BaseAdapter
/// @notice Abstract base contract for all CairnVault yield venue adapters.
/// @dev Enforces strict vault-only execution and immutable asset/vault bindings so no external actor
///      (including founder or keeper) can ever divert funds away from CairnVault.
abstract contract BaseAdapter is IYieldAdapter {
    using SafeERC20 for IERC20;

    address public immutable override vault;
    address public immutable override asset;
    string internal _protocolName;

    error OnlyVault();
    error ZeroAddress();
    error ZeroAmount();
    error ProtectedToken(address token);

    modifier onlyVault() {
        if (msg.sender != vault) revert OnlyVault();
        _;
    }

    constructor(address _vault, address _asset, string memory name_) {
        if (_vault == address(0) || _asset == address(0)) revert ZeroAddress();
        vault = _vault;
        asset = _asset;
        _protocolName = name_;
    }

    /// @inheritdoc IYieldAdapter
    function protocolName() external view override returns (string memory) {
        return _protocolName;
    }

    /// @notice Allows the parent vault to rescue accidentally air-dropped non-core tokens (e.g., reward tokens).
    /// @dev Strictly forbids transferring the underlying `asset` or any protected receipt token.
    function rescueToken(address token, address to) external onlyVault {
        if (to == address(0)) revert ZeroAddress();
        if (token == asset || _isProtectedToken(token)) revert ProtectedToken(token);
        uint256 bal = IERC20(token).balanceOf(address(this));
        if (bal > 0) {
            IERC20(token).safeTransfer(to, bal);
        }
    }

    /// @dev Override in concrete adapters to protect receipt/share tokens (aToken, fUSDC, etc.).
    function _isProtectedToken(address token) internal view virtual returns (bool);
}
