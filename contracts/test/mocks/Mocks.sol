// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice 6-decimal USDC mock for deterministic unit, fuzz, invariant, and testnet testing.
contract MockUSDC is ERC20 {
    constructor() ERC20("USD Coin", "USDC") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external {
        _burn(from, amount);
    }
}

/// @notice Controllable ERC-4626 yield venue simulating organic yield, bad-debt losses, and utilization freezes.
contract MockYieldVenue is ERC4626 {
    using SafeERC20 for IERC20;

    uint256 public lockedLiquidity; // Simulates borrowed/illiquid assets (utilization freeze)
    uint256 public simulatedSlippageBps; // Optional deposit/withdraw friction for testing

    constructor(IERC20 _asset, string memory _name, string memory _symbol)
        ERC20(_name, _symbol)
        ERC4626(_asset)
    {}

    /// @notice Mints organic borrower-paid yield directly into the venue.
    function accrueYield(uint256 yieldAmount) external {
        MockUSDC(asset()).mint(address(this), yieldAmount);
    }

    /// @notice Simulates external protocol bad debt / exploit loss.
    function simulateLoss(uint256 lossAmount) external {
        uint256 bal = IERC20(asset()).balanceOf(address(this));
        uint256 actual = lossAmount < bal ? lossAmount : bal;
        if (actual > 0) {
            MockUSDC(asset()).burn(address(this), actual);
        }
    }

    /// @notice Simulates a lending pool utilization freeze where `locked` amount cannot be withdrawn.
    function setLockedLiquidity(uint256 locked) external {
        lockedLiquidity = locked;
    }

    function setSimulatedSlippageBps(uint256 bps) external {
        simulatedSlippageBps = bps;
    }

    function maxWithdraw(address owner) public view override returns (uint256) {
        uint256 ownerAssets = super.maxWithdraw(owner);
        uint256 total = totalAssets();
        uint256 avail = total > lockedLiquidity ? total - lockedLiquidity : 0;
        return Math.min(ownerAssets, avail);
    }

    function maxRedeem(address owner) public view override returns (uint256) {
        if (lockedLiquidity == 0) return balanceOf(owner);
        uint256 avail = maxWithdraw(owner);
        return Math.min(balanceOf(owner), convertToShares(avail));
    }

    function _deposit(address caller, address receiver, uint256 assets, uint256 shares) internal override {
        super._deposit(caller, receiver, assets, shares);
        if (simulatedSlippageBps > 0) {
            uint256 slip = (assets * simulatedSlippageBps) / 10_000;
            if (slip > 0 && IERC20(asset()).balanceOf(address(this)) >= slip) {
                MockUSDC(asset()).burn(address(this), slip);
            }
        }
    }
}

/// @notice Controllable Chainlink AggregatorV3 mock for peg-deviation and stale-oracle circuit breaker testing.
contract MockAggregatorV3 {
    uint8 public decimals = 8;
    uint80 public roundId = 1;
    int256 public answer = 100_000_000; // $1.00000000
    uint256 public startedAt;
    uint256 public updatedAt;
    uint80 public answeredInRound = 1;

    constructor() {
        startedAt = block.timestamp;
        updatedAt = block.timestamp;
    }

    function setRoundData(
        uint80 _roundId,
        int256 _answer,
        uint256 _updatedAt,
        uint80 _answeredInRound
    ) external {
        roundId = _roundId;
        answer = _answer;
        startedAt = _updatedAt;
        updatedAt = _updatedAt;
        answeredInRound = _answeredInRound;
    }

    function setPrice(int256 _answer) external {
        roundId += 1;
        answer = _answer;
        startedAt = block.timestamp;
        updatedAt = block.timestamp;
        answeredInRound = roundId;
    }

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (roundId, answer, startedAt, updatedAt, answeredInRound);
    }
}
