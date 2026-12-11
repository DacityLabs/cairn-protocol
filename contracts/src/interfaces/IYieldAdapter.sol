// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IYieldAdapter
/// @notice Minimal, non-custodial yield venue adapter interface for CairnVault.
/// @dev Adapters must ONLY allow the parent CairnVault to deposit or withdraw assets.
interface IYieldAdapter {
    /// @notice Underlying ERC-20 asset address (must match CairnVault.asset()).
    function asset() external view returns (address);

    /// @notice Authorized parent CairnVault address.
    function vault() external view returns (address);

    /// @notice Human-readable name of the underlying protocol/venue for on-chain transparency.
    function protocolName() external view returns (string memory);

    /// @notice Total underlying assets currently valued in this adapter.
    function totalAssets() external view returns (uint256);

    /// @notice Maximum underlying assets immediately withdrawable right now (reflecting utilization/liquidity).
    function maxWithdraw() external view returns (uint256);

    /// @notice Estimated current organic annualized supply yield in basis points (e.g., 450 = 4.50%).
    function estimatedApyBps() external view returns (uint256);

    /// @notice Deposits `assets` pulled from `vault` into the underlying venue.
    /// @param assets Amount of underlying asset to deposit.
    /// @return deposited Actual amount deposited into the venue.
    function deposit(uint256 assets) external returns (uint256 deposited);

    /// @notice Withdraws up to `assets` from the underlying venue and transfers directly to `vault`.
    /// @param assets Target amount of underlying asset to withdraw.
    /// @return withdrawn Actual amount transferred back to `vault`.
    function withdraw(uint256 assets) external returns (uint256 withdrawn);

    /// @notice Emergency pull of all currently withdrawable assets back to `vault`.
    /// @return withdrawn Actual amount recovered to `vault`.
    function emergencyWithdraw() external returns (uint256 withdrawn);
}
