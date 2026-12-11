// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IPegGuard} from "./interfaces/IPegGuard.sol";

/// @notice Minimal Chainlink AggregatorV3 interface.
interface IAggregatorV3 {
    function decimals() external view returns (uint8);
    function latestRoundData()
        external
        view
        returns (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        );
}

/// @title ChainlinkPegGuard
/// @notice Immutable, fail-closed Chainlink USDC/USD peg, staleness, and Base L2 Sequencer Uptime circuit breaker.
/// @dev Remediates H-02 (Base L2 Sequencer Uptime Feed + post-outage grace period) and M-01
///      (allows >24h staleness buffer up to 48h for Base's 86,400s USDC/USD heartbeat).
contract ChainlinkPegGuard is IPegGuard {
    uint256 public constant MAX_ALLOWED_STALENESS = 172_800; // 48 hours ceiling (e.g. 90,000s for 24h Base feed)
    uint256 public constant MAX_GRACE_PERIOD = 86_400;       // 24 hours max sequencer recovery grace period

    IAggregatorV3 public immutable feed;
    IAggregatorV3 public immutable sequencerUptimeFeed;      // Optional (address(0) on L1 / testnets without feed)
    int256 public immutable minPrice;
    int256 public immutable maxPrice;
    uint256 public immutable maxStaleness;
    uint256 public immutable gracePeriod;
    uint8 public immutable feedDecimals;

    error ZeroAddress();
    error InvalidPriceBounds();
    error InvalidStaleness();
    error InvalidGracePeriod();
    error SequencerDown();
    error GracePeriodNotOver(uint256 timeSinceUp, uint256 requiredGrace);
    error InvalidOracleAnswer(int256 answer);
    error StaleOraclePrice(uint256 updatedAt, uint256 currentTime);
    error PegDeviationExceeded(int256 price, int256 minAllowed, int256 maxAllowed);

    /// @param _feed Chainlink price feed (e.g. Base USDC/USD 0x7e860098F58bBFC8648a4311b374B1D669a2bc6B).
    /// @param _sequencerUptimeFeed Chainlink L2 Sequencer Uptime Feed (Base: 0xBCF85224fc0756B9Fa45aA7892530B47e10b6433, or address(0) on L1).
    /// @param _minPrice Minimum acceptable price in feed decimals (e.g. 98_500_000 = $0.985).
    /// @param _maxPrice Maximum acceptable price in feed decimals (e.g. 101_500_000 = $1.015).
    /// @param _maxStaleness Maximum age of latest round in seconds (e.g. 90_000 = 25h for Base 24h heartbeat).
    /// @param _gracePeriod Seconds to wait after L2 sequencer restarts before re-enabling inflows (e.g. 3_600 = 1h).
    constructor(
        address _feed,
        address _sequencerUptimeFeed,
        int256 _minPrice,
        int256 _maxPrice,
        uint256 _maxStaleness,
        uint256 _gracePeriod
    ) {
        if (_feed == address(0)) revert ZeroAddress();
        if (_minPrice <= 0 || _minPrice >= _maxPrice) revert InvalidPriceBounds();
        if (_maxStaleness == 0 || _maxStaleness > MAX_ALLOWED_STALENESS) revert InvalidStaleness();
        if (_sequencerUptimeFeed != address(0) && (_gracePeriod == 0 || _gracePeriod > MAX_GRACE_PERIOD)) {
            revert InvalidGracePeriod();
        }

        feed = IAggregatorV3(_feed);
        sequencerUptimeFeed = IAggregatorV3(_sequencerUptimeFeed);
        minPrice = _minPrice;
        maxPrice = _maxPrice;
        maxStaleness = _maxStaleness;
        gracePeriod = _gracePeriod;
        feedDecimals = IAggregatorV3(_feed).decimals();
    }

    /// @inheritdoc IPegGuard
    function checkPeg() external view override {
        _checkSequencer();

        (, int256 answer, , uint256 updatedAt, ) = feed.latestRoundData();
        if (answer <= 0) revert InvalidOracleAnswer(answer);
        if (updatedAt == 0 || updatedAt > block.timestamp) {
            revert StaleOraclePrice(updatedAt, block.timestamp);
        }
        if (block.timestamp - updatedAt > maxStaleness) {
            revert StaleOraclePrice(updatedAt, block.timestamp);
        }
        if (answer < minPrice || answer > maxPrice) {
            revert PegDeviationExceeded(answer, minPrice, maxPrice);
        }
    }

    /// @inheritdoc IPegGuard
    function isPegHealthy()
        external
        view
        override
        returns (bool healthy, int256 price, uint256 updatedAt)
    {
        if (!_isSequencerHealthy()) {
            return (false, 0, 0);
        }
        try feed.latestRoundData() returns (
            uint80,
            int256 answer,
            uint256,
            uint256 _updatedAt,
            uint80
        ) {
            price = answer;
            updatedAt = _updatedAt;
            healthy = (
                answer > 0 &&
                _updatedAt != 0 &&
                _updatedAt <= block.timestamp &&
                (block.timestamp - _updatedAt) <= maxStaleness &&
                answer >= minPrice &&
                answer <= maxPrice
            );
        } catch {
            return (false, 0, 0);
        }
    }

    /// @inheritdoc IPegGuard
    function getLatestPrice()
        external
        view
        override
        returns (int256 price, uint256 updatedAt, uint8 decimals_)
    {
        (, price, , updatedAt, ) = feed.latestRoundData();
        if (price <= 0) revert InvalidOracleAnswer(price);
        if (updatedAt == 0 || updatedAt > block.timestamp || block.timestamp - updatedAt > maxStaleness) {
            revert StaleOraclePrice(updatedAt, block.timestamp);
        }
        decimals_ = feedDecimals;
    }

    function _checkSequencer() internal view {
        if (address(sequencerUptimeFeed) == address(0)) return;
        (, int256 answer, uint256 startedAt, , ) = sequencerUptimeFeed.latestRoundData();
        if (answer != 0) revert SequencerDown();
        if (startedAt == 0 || block.timestamp < startedAt) revert SequencerDown();
        uint256 timeSinceUp = block.timestamp - startedAt;
        if (timeSinceUp <= gracePeriod) revert GracePeriodNotOver(timeSinceUp, gracePeriod);
    }

    function _isSequencerHealthy() internal view returns (bool) {
        if (address(sequencerUptimeFeed) == address(0)) return true;
        try sequencerUptimeFeed.latestRoundData() returns (
            uint80,
            int256 answer,
            uint256 startedAt,
            uint256,
            uint80
        ) {
            return (
                answer == 0 &&
                startedAt != 0 &&
                block.timestamp >= startedAt &&
                (block.timestamp - startedAt) > gracePeriod
            );
        } catch {
            return false;
        }
    }
}
