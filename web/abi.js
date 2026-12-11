// Cairn Protocol — Minimal Verified Human-Readable ABIs (ethers v6)

export const ERC20_ABI = [
  "function name() view returns (string)",
  "function symbol() view returns (string)",
  "function decimals() view returns (uint8)",
  "function totalSupply() view returns (uint256)",
  "function balanceOf(address owner) view returns (uint256)",
  "function allowance(address owner, address spender) view returns (uint256)",
  "function approve(address spender, uint256 value) returns (bool)",
];

export const CAIRN_VAULT_ABI = [
  ...ERC20_ABI,
  "function asset() view returns (address)",
  "function totalAssets() view returns (uint256)",
  "function idleAssets() view returns (uint256)",
  "function totalLiquidAssets() view returns (uint256)",
  "function tier1LiquidAssets() view returns (uint256)",
  "function sharePrice() view returns (uint256)",
  "function highWaterMark() view returns (uint256)",
  "function performanceFeeBps() view returns (uint16)",
  "function MAX_PERFORMANCE_FEE_BPS() view returns (uint16)",
  "function MAX_ADAPTER_CAP_BPS() view returns (uint16)",
  "function depositCap() view returns (uint256)",
  "function minLiquidTierBps() view returns (uint16)",
  "function maxAdapterLossBps() view returns (uint16)",
  "function maxRebalanceSlippageBps() view returns (uint16)",
  "function minRebalanceInterval() view returns (uint256)",
  "function depositsPaused() view returns (bool)",
  "function quarantinedCount() view returns (uint256)",
  "function MAX_DAILY_SLIPPAGE_BPS() view returns (uint16)",
  "function dailySlippageUsedBps() view returns (uint256)",
  "function feeRecipient() view returns (address)",
  "function pegGuard() view returns (address)",
  "function totalFeeSharesMinted() view returns (uint256)",
  "function totalFeeAssetsAccrued() view returns (uint256)",
  "function estimatedVaultApyBps() view returns (uint256 grossApyBps, uint256 netApyBps)",
  "function getPortfolioSnapshot() view returns (tuple(address adapter, string protocolName, bool active, bool isTier1Liquid, bool quarantined, uint16 maxAllocationBps, uint256 totalAssets, uint256 maxWithdraw, uint256 estimatedApyBps, uint256 lastRecordedAssets)[])",
  "function previewDeposit(uint256 assets) view returns (uint256)",
  "function previewRedeem(uint256 shares) view returns (uint256)",
  "function convertToAssets(uint256 shares) view returns (uint256)",
  "function maxDeposit(address receiver) view returns (uint256)",
  "function maxRedeem(address owner) view returns (uint256)",
  "function maxWithdraw(address owner) view returns (uint256)",
  "function deposit(uint256 assets, address receiver) returns (uint256 shares)",
  "function withdraw(uint256 assets, address receiver, address owner) returns (uint256 shares)",
  "function redeem(uint256 shares, address receiver, address owner) returns (uint256 assets)",
  "function accruePerformanceFee() returns (uint256 feeShares)",
  "event SharePriceSnapshot(uint256 indexed timestamp, uint256 sharePrice, uint256 totalAssets, uint256 totalSupply)",
];

export const CAIRN_FEE_SPLITTER_ABI = [
  "function founderTreasury() view returns (address)",
  "function founderShareBps() view returns (uint16)",
  "function MIN_FOUNDER_SHARE_BPS() view returns (uint256)",
  "function totalSharesDistributed() view returns (uint256)",
  "function totalAssetsDistributed() view returns (uint256)",
  "function founderSharesReceived() view returns (uint256)",
  "function founderAssetsReceived() view returns (uint256)",
  "function pendingFees() view returns (uint256 pendingShares, uint256 pendingAssets)",
  "function getPartners() view returns (tuple(address recipient, uint16 shareBps, string label)[])",
  "function distributeAssets() returns (uint256 assetsDistributed)",
  "function distributeShares() returns (uint256 distributed)",
];

export const PEG_GUARD_ABI = [
  "function isPegHealthy() view returns (bool healthy, int256 price, uint256 updatedAt)",
  "function minPrice() view returns (int256)",
  "function maxPrice() view returns (int256)",
  "function maxStaleness() view returns (uint256)",
  "function gracePeriod() view returns (uint256)",
];

// Live Base Mainnet Read-Only Verification ABIs (directly probing underlying venues!)
export const CHAINLINK_FEED_ABI = [
  "function decimals() view returns (uint8)",
  "function latestRoundData() view returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)",
];

export const AAVE_POOL_ABI = [
  "function getReserveData(address asset) view returns (tuple(uint256 configuration, uint128 liquidityIndex, uint128 currentLiquidityRate, uint128 variableBorrowIndex, uint128 currentVariableBorrowRate, uint128 currentStableBorrowRate, uint40 lastUpdateTimestamp, uint16 id, address aTokenAddress, address stableDebtTokenAddress, address variableDebtTokenAddress, address interestRateStrategyAddress, uint128 accruedToTreasury, uint128 unbacked, uint128 isolationModeTotalDebt))",
];

export const COMPOUND_COMET_ABI = [
  "function getUtilization() view returns (uint256)",
  "function getSupplyRate(uint256 utilization) view returns (uint64)",
  "function totalSupply() view returns (uint256)",
  "function totalBorrow() view returns (uint256)",
  "function isWithdrawPaused() view returns (bool)",
];

export const ERC4626_MIN_ABI = [
  "function totalAssets() view returns (uint256)",
  "function decimals() view returns (uint8)",
  "function convertToAssets(uint256 shares) view returns (uint256)",
  "function symbol() view returns (string)",
];
