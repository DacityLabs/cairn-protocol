// Cairn Protocol — Network, Verified Contract & Independent Audit Benchmark Configuration
// Mode: TESTNET & READ-ONLY PRE-AUDIT MODE (Mainnet deposits disabled until human audit + AU legal clearance)

export const PROTOCOL_MODE = {
  label: "TESTNET & READ-ONLY PRE-AUDIT MODE (v1.2 AUDIT-HARDENED)",
  auditCompleted: false,
  legalCleared: false,
  mainnetDepositsEnabled: false,
  performanceFeeBps: 800,       // 8.00% HWM performance fee
  maxPerformanceFeeBps: 1500,   // 15.00% immutable contract ceiling
  managementFeeBps: 0,
  depositWithdrawFeeBps: 0,
  minLiquidTierBps: 2000,       // 20.00% Yield-Bearing Tier-1 Liquidity Floor
  maxDailySlippageBps: 25,      // 0.25% cumulative 24h rebalance slippage ceiling (ADV-07)
  timelockDelayHours: 48,
};

export const NETWORKS = {
  baseMainnet: {
    key: "baseMainnet",
    name: "Base Mainnet (Read-Only Pre-Audit)",
    chainId: 8453,
    chainIdHex: "0x2105",
    rpcUrl: "https://base-rpc.publicnode.com",
    archiveRpcUrl: "https://base.drpc.org",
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
      morphoSteakhouseV1: "0xbeeF010f9cb27031ad51e3333f9aF9C6B1228183",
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
    archiveRpcUrl: "https://sepolia.base.org",
    explorerUrl: "https://sepolia.basescan.org",
    readOnly: false,
    contracts: {
      vault: null,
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
    archiveRpcUrl: "http://127.0.0.1:8545",
    explorerUrl: null,
    readOnly: false,
    contracts: {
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

// Independent Adversarial Audit Rebuilt Backtest (Oct 22, 2024 – Dec 11, 2026; 781 Days, Organic apyBase Only)
// Exact 4 deployed Base adapters (zero undeployed BBQUSDC leakage, real Steakhouse data, credit-tail adjusted Sharpe)
export const BACKTEST_METRICS = {
  windowLabel: "Oct 22, 2024 – Dec 11, 2026 (781 Days, Exact 4 Deployed Base Adapters · Credit-Tail Adjusted)",
  strategies: [
    {
      name: "Cairn 4-Venue Base ($1M TVL, Uncompressed, Net 8%)",
      cagr: 4.44,
      vol: 0.082,
      creditAdjSharpe: 0.61,
      naiveSharpe: 7.43,
      oos2026: 3.85,
      oosCreditSharpe: 0.05,
      maxDd: 0.00,
      highlight: true,
    },
    {
      name: "Cairn 4-Venue Base ($10M TVL, IRM-Compressed, Net 8%)",
      cagr: 3.23,
      vol: 0.050,
      creditAdjSharpe: -0.55,
      naiveSharpe: -10.95,
      oos2026: 3.17,
      oosCreditSharpe: -0.61,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Direct Competitor: Morpho Gauntlet Prime (0% Fee)",
      cagr: 5.40,
      vol: 0.103,
      creditAdjSharpe: 1.52,
      naiveSharpe: 14.79,
      oos2026: 4.38,
      oosCreditSharpe: 0.56,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Direct Competitor: Real Steakhouse Base V2 (USDC)",
      cagr: 4.44,
      vol: 0.037,
      creditAdjSharpe: 0.61,
      naiveSharpe: 16.38,
      oos2026: 4.35,
      oosCreditSharpe: 0.53,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Direct Competitor: Passive Base Aave V3 USDC",
      cagr: 4.48,
      vol: 0.114,
      creditAdjSharpe: 0.65,
      naiveSharpe: 5.73,
      oos2026: 3.59,
      oosCreditSharpe: -0.21,
      maxDd: 0.00,
      highlight: false,
    },
    {
      name: "Direct Competitor: Fluid Lending Base fUSDC",
      cagr: 4.19,
      vol: 0.130,
      creditAdjSharpe: 0.37,
      naiveSharpe: 2.89,
      oos2026: 4.34,
      oosCreditSharpe: 0.52,
      maxDd: 0.00,
      highlight: false,
    },
  ],
  // Quarterly cumulative growth index (Base = 100.00 on Oct 22, 2024) anchored to verified independent audit CAGRs
  quarterlyIndex: [
    { label: "Q4 '24", cairn1m: 100.00, cairn10m: 100.00, baseAave: 100.00, gauntlet: 100.00 },
    { label: "Q1 '25", cairn1m: 101.24, cairn10m: 100.85, baseAave: 101.49, gauntlet: 101.60 },
    { label: "Q2 '25", cairn1m: 102.45, cairn10m: 101.66, baseAave: 102.81, gauntlet: 103.18 },
    { label: "Q3 '25", cairn1m: 103.65, cairn10m: 102.46, baseAave: 104.05, gauntlet: 104.76 },
    { label: "Q4 '25", cairn1m: 104.88, cairn10m: 103.28, baseAave: 105.29, gauntlet: 106.34 },
    { label: "Q1 '26", cairn1m: 105.94, cairn10m: 104.09, baseAave: 106.25, gauntlet: 107.62 },
    { label: "Q2 '26", cairn1m: 107.01, cairn10m: 104.92, baseAave: 107.18, gauntlet: 108.92 },
    { label: "Q3 '26", cairn1m: 108.10, cairn10m: 105.75, baseAave: 108.15, gauntlet: 110.23 },
    { label: "Dec '26", cairn1m: 109.76, cairn10m: 107.04, baseAave: 109.84, gauntlet: 111.92 },
  ],
};

export const STRESS_SCENARIOS = [
  {
    name: "External Bad Debt >0.50% on Any Adapter (ADV-01 Fixed)",
    impact: "Deposits & mints revert immediately; maxDeposit() = 0",
    defense: "v1.2 _checkAdaptersHealthyForInflow() + Guardian quarantineAdapter() stops bank runs",
    status: "VERIFIED",
  },
  {
    name: "Quarantine Haircut + Liquidity Recovery (ADV-03 Fixed)",
    impact: "0% phantom fee extracted from forfeited user principal",
    defense: "quarantinedCount freezes fee accrual; liftQuarantine() ratchets HWM to post-recovery price",
    status: "VERIFIED",
  },
  {
    name: "Compromised Hot Keeper Slippage Churn (ADV-07 Fixed)",
    impact: "Cumulative 24h slippage bounded <= 0.25% (vs 2.07% prior)",
    defense: "Rolling 24h MAX_DAILY_SLIPPAGE_BPS (25 bps) + 0.10%/tx + 1h cooldown",
    status: "VERIFIED",
  },
  {
    name: "April 2026 KelpDAO / 100% Venue Utilization Freeze",
    impact: "1 venue maxWithdraw() = 0; unaffected venues remain open",
    defense: "Fail-safe try/catch withdrawal waterfall & crisis pull-only recovery (ADV-06 fixed)",
    status: "VERIFIED",
  },
  {
    name: "Circle USDC Depeg (< $0.985 or > $1.015) / L2 Sequencer Down",
    impact: "Inflows & rebalance pushes auto-halted; exits stay open",
    defense: "ChainlinkPegGuard fail-closed + 25h heartbeat + 1h Base Sequencer grace period",
    status: "VERIFIED",
  },
  {
    name: "First-Depositor Inflation & 1-Wei HWM Attack (C-01 / ADV-05)",
    impact: "0% share dilution; 0% fee destruction",
    defense: "Virtual shares offset (1e6) + mandatory $100 dead seed in DeployBaseMainnet.s.sol",
    status: "VERIFIED",
  },
  {
    name: "Malicious Admin / Keeper Sweep or Unprivileged Griefing (ADV-02/04)",
    impact: "Reverts (ProtectedAsset / AccessControl / OnlyVault)",
    defense: "Halmos formal proofs (2/2 non-custodial invariants) + role-restricted watermarks",
    status: "PROVED",
  },
  {
    name: "Partner USDC Blacklist DoS on Fee Splitter (M-02)",
    impact: "Founder treasury & healthy partners unaffected",
    defense: "Best-effort _tryTransfer() defers blacklisted partner payout to claimable balance",
    status: "VERIFIED",
  },
];

// Independent Founder Economics V2 (Institutional AU-Compliant Cost Structure: $160k -> $1.52M OpEx, 25% AU Corp Tax)
export const FOUNDER_PNL_TIERS = {
  "3.6": {
    label: "Conservative Base-Only (3.6% Gross, IRM-Compressed at Scale)",
    rows: [
      { tvl: 250_000, effGross: 3.60, grossFee: 720, partnerShare: 0, protoRev: 720, opex: 160_000, tax: 0, net: -159_280 },
      { tvl: 1_000_000, effGross: 3.60, grossFee: 2_880, partnerShare: 0, protoRev: 2_880, opex: 160_000, tax: 0, net: -157_120 },
      { tvl: 10_000_000, effGross: 3.60, grossFee: 28_800, partnerShare: 4_320, protoRev: 24_480, opex: 190_000, tax: 0, net: -165_520 },
      { tvl: 50_000_000, effGross: 2.89, grossFee: 115_696, partnerShare: 28_924, protoRev: 86_772, opex: 320_000, tax: 0, net: -233_228 },
      { tvl: 100_000_000, effGross: 2.67, grossFee: 213_333, partnerShare: 53_333, protoRev: 160_000, opex: 480_000, tax: 0, net: -320_000 },
      { tvl: 500_000_000, effGross: 2.26, grossFee: 903_026, partnerShare: 270_908, protoRev: 632_118, opex: 980_000, tax: 0, net: -347_882 },
      { tvl: 1_000_000_000, effGross: 2.12, grossFee: 1_694_118, partnerShare: 508_235, protoRev: 1_185_882, opex: 1_520_000, tax: 0, net: -334_118 },
    ],
  },
  "4.4": {
    label: "Multi-Chain Pivot (4.4% Blended Gross across Eth + Arb + Base)",
    rows: [
      { tvl: 250_000, effGross: 4.40, grossFee: 880, partnerShare: 0, protoRev: 880, opex: 160_000, tax: 0, net: -159_120 },
      { tvl: 1_000_000, effGross: 4.40, grossFee: 3_520, partnerShare: 0, protoRev: 3_520, opex: 160_000, tax: 0, net: -156_480 },
      { tvl: 10_000_000, effGross: 4.40, grossFee: 35_200, partnerShare: 5_280, protoRev: 29_920, opex: 190_000, tax: 0, net: -160_080 },
      { tvl: 50_000_000, effGross: 4.40, grossFee: 176_000, partnerShare: 44_000, protoRev: 132_000, opex: 320_000, tax: 0, net: -188_000 },
      { tvl: 100_000_000, effGross: 4.40, grossFee: 352_000, partnerShare: 88_000, protoRev: 264_000, opex: 480_000, tax: 0, net: -216_000 },
      { tvl: 500_000_000, effGross: 4.25, grossFee: 1_698_639, partnerShare: 509_592, protoRev: 1_189_047, opex: 980_000, tax: 52_262, net: 156_785 },
      { tvl: 1_000_000_000, effGross: 4.10, grossFee: 3_282_826, partnerShare: 984_848, protoRev: 2_297_978, opex: 1_520_000, tax: 194_495, net: 583_483 },
    ],
  },
  "6.5": {
    label: "Optimistic Multi-Chain Bull (6.5% Gross APY)",
    rows: [
      { tvl: 250_000, effGross: 6.50, grossFee: 1_300, partnerShare: 0, protoRev: 1_300, opex: 160_000, tax: 0, net: -158_700 },
      { tvl: 1_000_000, effGross: 6.50, grossFee: 5_200, partnerShare: 0, protoRev: 5_200, opex: 160_000, tax: 0, net: -154_800 },
      { tvl: 10_000_000, effGross: 6.50, grossFee: 52_000, partnerShare: 7_800, protoRev: 44_200, opex: 190_000, tax: 0, net: -145_800 },
      { tvl: 50_000_000, effGross: 6.50, grossFee: 260_000, partnerShare: 65_000, protoRev: 195_000, opex: 320_000, tax: 0, net: -125_000 },
      { tvl: 100_000_000, effGross: 6.50, grossFee: 520_000, partnerShare: 130_000, protoRev: 390_000, opex: 480_000, tax: 0, net: -90_000 },
      { tvl: 500_000_000, effGross: 5.88, grossFee: 2_353_270, partnerShare: 705_981, protoRev: 1_647_289, opex: 980_000, tax: 166_822, net: 500_467 },
      { tvl: 1_000_000_000, effGross: 5.65, grossFee: 4_521_739, partnerShare: 1_356_522, protoRev: 3_165_217, opex: 1_520_000, tax: 411_304, net: 1_233_913 },
    ],
  },
};
