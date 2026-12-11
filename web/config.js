// Cairn Protocol — Network, Verified Contract & Empirical Benchmark Configuration
// Mode: TESTNET / READ-ONLY PRE-AUDIT MODE (Mainnet deposits disabled until human audit + AU legal clearance)

export const PROTOCOL_MODE = {
  label: "TESTNET & READ-ONLY PRE-AUDIT MODE",
  auditCompleted: false,
  legalCleared: false,
  mainnetDepositsEnabled: false,
  performanceFeeBps: 800,       // 8.00% HWM performance fee
  maxPerformanceFeeBps: 1500,   // 15.00% immutable contract ceiling
  managementFeeBps: 0,
  depositWithdrawFeeBps: 0,
  minLiquidTierBps: 2000,       // 20.00% Yield-Bearing Tier-1 Liquidity Floor
  timelockDelayHours: 48,
};

export const NETWORKS = {
  baseMainnet: {
    key: "baseMainnet",
    name: "Base Mainnet (Read-Only Pre-Audit)",
    chainId: 8453,
    chainIdHex: "0x2105",
    rpcUrl: "https://base-rpc.publicnode.com",
    explorerUrl: "https://basescan.org",
    readOnly: true,
    contracts: {
      // CairnVault & FeeSplitter are intentionally unset until post-audit mainnet deployment
      vault: null,
      feeSplitter: null,
      pegGuard: null,
      timelock: null,
      // Live verified Base Mainnet dependencies (checked on-chain Dec 11, 2026)
      usdc: "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913",
      aaveV3Pool: "0xA238Dd80C259a72e81d7e4664a9801593F98d1c5",
      aaveABasUsdc: "0x4e65fE4DbA92790696d040ac24Aa414708F5c0AB",
      morphoGauntletPrime: "0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61",
      fluidFusdc: "0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169",
      compoundComet: "0xb125E6687d4313864e53df431d5425969c15Eb2F",
      chainlinkUsdcUsd: "0x7e860098F58bBFC8648a4311b374B1D669a2bc6B",
      chainlinkSequencer: "0xBCF85224fc0756B9Fa45aA7892530B47e10b6433",
    },
  },
  baseSepolia: {
    key: "baseSepolia",
    name: "Base Sepolia Testnet",
    chainId: 84532,
    chainIdHex: "0x14a34",
    rpcUrl: "https://sepolia.base.org",
    explorerUrl: "https://sepolia.basescan.org",
    readOnly: false,
    contracts: {
      vault: null, // Populate after founder executes DeployTestnet.s.sol --broadcast
      feeSplitter: null,
      pegGuard: null,
      timelock: null,
      usdc: "0x036CbD53842c5426634e7929541eC2318f3dCF7e",
    },
  },
  localAnvil: {
    key: "localAnvil",
    name: "Local Anvil (E2E Sandbox)",
    chainId: 31337,
    chainIdHex: "0x7a69",
    rpcUrl: "http://127.0.0.1:8545",
    explorerUrl: null,
    readOnly: false,
    contracts: {
      // Deterministic Forge Anvil default deployer addresses (overridable in UI)
      vault: null,
      feeSplitter: null,
      pegGuard: null,
      timelock: null,
      usdc: null,
    },
  },
};

export const TARGET_ALLOCATIONS = [
  {
    id: "morpho",
    name: "Morpho Gauntlet Prime (gtUSDCp)",
    address: "0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61",
    tier: "Core Credit (0% Fee)",
    isTier1: false,
    targetWeightPct: 35,
    hardCapPct: 40,
    auditStatus: "Spearbit / Cantina / Formal",
    underlyingFeePct: 0.0,
  },
  {
    id: "fluid",
    name: "Fluid Lending (fUSDC)",
    address: "0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169",
    tier: "Core Credit (0% Fee)",
    isTier1: false,
    targetWeightPct: 25,
    hardCapPct: 30,
    auditStatus: "Statemind / MixBytes",
    underlyingFeePct: 0.0,
  },
  {
    id: "aave",
    name: "Aave V3 Base (aBasUSDC)",
    address: "0xA238Dd80C259a72e81d7e4664a9801593F98d1c5",
    tier: "Tier-1 Liquid Floor",
    isTier1: true,
    targetWeightPct: 25,
    hardCapPct: 35,
    auditStatus: "Trail of Bits / Certora / OpenZeppelin",
    underlyingFeePct: 0.0,
  },
  {
    id: "compound",
    name: "Compound V3 Comet (cUSDCv3)",
    address: "0xb125E6687d4313864e53df431d5425969c15Eb2F",
    tier: "Tier-1 Liquid Backup",
    isTier1: true,
    targetWeightPct: 12,
    hardCapPct: 25,
    auditStatus: "OpenZeppelin / ChainSecurity",
    underlyingFeePct: 0.0,
  },
  {
    id: "idle",
    name: "Operational Float (Vault USDC)",
    address: "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913",
    tier: "Instant Idle Buffer",
    isTier1: true,
    targetWeightPct: 3,
    hardCapPct: 100,
    auditStatus: "Circle Native USDC",
    underlyingFeePct: 0.0,
  },
];

// Verified 781-day backtest metrics from research/results/quant_v2_results.json (Oct 22, 2024 – Dec 11, 2026)
export const BACKTEST_METRICS = {
  windowLabel: "Oct 22, 2024 – Dec 11, 2026 (781 Days, Organic apyBase Only)",
  strategies: [
    {
      name: "Cairn Base Core Credit (Net 8% HWM)",
      cagr: 4.10,
      vol: 0.064,
      sharpe: 4.46,
      sortino: 6.16,
      oos2026: 3.99,
      oosSharpe: 5.50,
      maxDd: 0.00,
      highlight: true,
    },
    {
      name: "Cairn Eth Core Credit (Net 8% HWM)",
      cagr: 4.41,
      vol: 0.091,
      sharpe: 6.46,
      sortino: 19.83,
      oos2026: null,
      oosSharpe: null,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Cairn All-Weather V2 Hybrid (Net 8% HWM)",
      cagr: 5.02,
      vol: 0.111,
      sharpe: 10.46,
      sortino: 59.82,
      oos2026: 4.00,
      oosSharpe: 5.95,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Benchmark: Steakhouse Base USDC (25% Fee)",
      cagr: 4.05,
      vol: 0.079,
      sharpe: 3.06,
      sortino: 7.01,
      oos2026: null,
      oosSharpe: null,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Benchmark: Passive Base Aave V3 USDC",
      cagr: 4.48,
      vol: 0.114,
      sharpe: 5.73,
      sortino: 19.80,
      oos2026: 3.59,
      oosSharpe: -3.93,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Benchmark: Passive Eth Aave V3 USDC",
      cagr: 4.26,
      vol: 0.128,
      sharpe: 3.43,
      sortino: 9.96,
      oos2026: 3.44,
      oosSharpe: -4.96,
      maxDd: 0.00,
      highlight: false,
    },
  ],
  // Quarterly cumulative growth index (Base = 100.00 on Oct 22, 2024) anchored to verified CAGRs
  quarterlyIndex: [
    { label: "Q4 '24", cairnBase: 100.00, cairnHybrid: 100.00, baseAave: 100.00, steakhouse: 100.00 },
    { label: "Q1 '25", cairnBase: 101.18, cairnHybrid: 101.62, baseAave: 101.49, steakhouse: 101.12 },
    { label: "Q2 '25", cairnBase: 102.29, cairnHybrid: 103.05, baseAave: 102.81, steakhouse: 102.21 },
    { label: "Q3 '25", cairnBase: 103.42, cairnHybrid: 104.58, baseAave: 104.05, steakhouse: 103.30 },
    { label: "Q4 '25", cairnBase: 104.55, cairnHybrid: 106.04, baseAave: 105.29, steakhouse: 104.41 },
    { label: "Q1 '26", cairnBase: 105.61, cairnHybrid: 107.18, baseAave: 106.25, steakhouse: 105.45 },
    { label: "Q2 '26", cairnBase: 106.68, cairnHybrid: 108.28, baseAave: 107.18, steakhouse: 106.48 },
    { label: "Q3 '26", cairnBase: 107.76, cairnHybrid: 109.40, baseAave: 108.15, steakhouse: 107.52 },
    { label: "Dec '26", cairnBase: 108.95, cairnHybrid: 111.05, baseAave: 109.84, steakhouse: 108.85 },
  ],
};

export const STRESS_SCENARIOS = [
  {
    name: "April 2026 Kelp/Aave 100% Utilization Freeze",
    impact: "1 venue maxWithdraw() = 0",
    defense: "try/catch waterfall skips frozen venue; >=60% TVL stays immediately liquid",
    status: "PASS",
  },
  {
    name: "External Protocol Bad Debt (-30% on 1 Venue)",
    impact: "Bounded <= 9–12% worst-case vault impact (vs 100% monolithic loss)",
    defense: "50 bps loss breaker halts inflows; Guardian quarantineAdapter() stops bank runs",
    status: "PASS",
  },
  {
    name: "Circle USDC Depeg (< $0.985 or > $1.015)",
    impact: "Inflows & rebalance pushes auto-halted",
    defense: "ChainlinkPegGuard fail-closed; user withdrawals remain 100% open",
    status: "PASS",
  },
  {
    name: "Base L2 Sequencer Downtime / Stale Feed (>25h)",
    impact: "Inflows blocked until up + 1h grace period",
    defense: "Chainlink Sequencer Uptime Feed + 90,000s staleness guard",
    status: "PASS",
  },
  {
    name: "First-Depositor Inflation & 1-Wei HWM Attack (C-01)",
    impact: "0% share dilution; 0% revenue destruction",
    defense: "Virtual shares offset (1e6) + $100 dead seed + consistent HWM formula",
    status: "PROVED",
  },
  {
    name: "Mass 80% TVL Bank Run Withdrawal Wave",
    impact: "Idle -> Tier-1 -> Core Credit unwinds cleanly",
    defense: "0% exit fee, >=20% yield-bearing Tier-1 floor, monotonic share accounting",
    status: "PASS",
  },
  {
    name: "Malicious Admin / Compromised Keeper Sweep Attempt",
    impact: "Reverts (ProtectedAsset / AccessControl)",
    defense: "Formally proved via Halmos + 48h TimelockController governance",
    status: "PROVED",
  },
  {
    name: "Partner USDC Blacklist DoS on Fee Splitter (M-02)",
    impact: "Founder treasury & healthy partners unaffected",
    defense: "Best-effort _tryTransfer() defers blacklisted partner payout to claimable balance",
    status: "PASS",
  },
];

// Exact P&L tiers from research/results/founder_pnl_model.json (25% AU Base Rate Entity Tax)
export const FOUNDER_PNL_TIERS = {
  "4.2": {
    label: "Bear (4.2% Gross APY)",
    rows: [
      { tvl: 100_000, grossFee: 336, partnerShare: 0, protoRev: 336, opex: 10_000, tax: 0, net: -9_664 },
      { tvl: 1_000_000, grossFee: 3_360, partnerShare: 168, protoRev: 3_192, opex: 22_000, tax: 0, net: -18_808 },
      { tvl: 10_000_000, grossFee: 33_600, partnerShare: 4_032, protoRev: 29_568, opex: 61_000, tax: 0, net: -31_432 },
      { tvl: 100_000_000, grossFee: 336_000, partnerShare: 60_480, protoRev: 275_520, opex: 209_000, tax: 16_630, net: 49_890 },
      { tvl: 1_000_000_000, grossFee: 3_360_000, partnerShare: 739_200, protoRev: 2_620_800, opex: 780_000, tax: 460_200, net: 1_380_600 },
    ],
  },
  "5.5": {
    label: "Base (5.5% Gross APY)",
    rows: [
      { tvl: 100_000, grossFee: 440, partnerShare: 0, protoRev: 440, opex: 10_000, tax: 0, net: -9_560 },
      { tvl: 1_000_000, grossFee: 4_400, partnerShare: 220, protoRev: 4_180, opex: 22_000, tax: 0, net: -17_820 },
      { tvl: 10_000_000, grossFee: 44_000, partnerShare: 5_280, protoRev: 38_720, opex: 61_000, tax: 0, net: -22_280 },
      { tvl: 100_000_000, grossFee: 440_000, partnerShare: 79_200, protoRev: 360_800, opex: 209_000, tax: 37_950, net: 113_850 },
      { tvl: 1_000_000_000, grossFee: 4_400_000, partnerShare: 968_000, protoRev: 3_432_000, opex: 780_000, tax: 663_000, net: 1_989_000 },
    ],
  },
  "8.0": {
    label: "Bull (8.0% Gross APY)",
    rows: [
      { tvl: 100_000, grossFee: 640, partnerShare: 0, protoRev: 640, opex: 10_000, tax: 0, net: -9_360 },
      { tvl: 1_000_000, grossFee: 6_400, partnerShare: 320, protoRev: 6_080, opex: 22_000, tax: 0, net: -15_920 },
      { tvl: 10_000_000, grossFee: 64_000, partnerShare: 7_680, protoRev: 56_320, opex: 61_000, tax: 0, net: -4_680 },
      { tvl: 100_000_000, grossFee: 640_000, partnerShare: 115_200, protoRev: 524_800, opex: 209_000, tax: 78_950, net: 236_850 },
      { tvl: 1_000_000_000, grossFee: 6_400_000, partnerShare: 1_408_000, protoRev: 4_992_000, opex: 780_000, tax: 1_053_000, net: 3_159_000 },
    ],
  },
};
