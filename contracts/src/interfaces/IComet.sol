// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IComet
/// @notice Minimal Compound V3 (Comet) interface matching Base & Ethereum mainnet USDC Comets.
interface IComet {
    function baseToken() external view returns (address);
    function supply(address asset, uint256 amount) external;
    function withdraw(address asset, uint256 amount) external;
    function withdrawTo(address to, address asset, uint256 amount) external;
    function balanceOf(address account) external view returns (uint256);
    function getUtilization() external view returns (uint256);
    function getSupplyRate(uint256 utilization) external view returns (uint64);
    function isWithdrawPaused() external view returns (bool);
}
