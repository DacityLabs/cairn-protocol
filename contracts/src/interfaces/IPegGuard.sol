// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IPegGuard
/// @notice Fail-closed oracle peg and staleness verifier for stablecoin vaults.
interface IPegGuard {
    /// @notice Reverts if the underlying stablecoin price feed is stale, invalid, or outside peg bounds.
    function checkPeg() external view;

    /// @notice Non-reverting view check returning whether the peg and feed are healthy.
    function isPegHealthy() external view returns (bool healthy, int256 price, uint256 updatedAt);

    /// @notice Returns the latest raw Chainlink price and timestamp.
    function getLatestPrice() external view returns (int256 price, uint256 updatedAt, uint8 feedDecimals);
}
