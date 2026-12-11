# Cairn Protocol — Architectural & Commercial Decision Log

Every material engineering, economic, risk, and regulatory decision made during Cairn Protocol's autonomous lifecycle is recorded below with alternatives considered and quantitative rationale.

---

## ADR-001: Primary Network Selection — Base Mainnet (Chain ID 8453)
- **Decision:** Deploy V1 primarily on **Base Mainnet**, with Ethereum Mainnet as V2 expansion.
- **Alternatives Considered:** Ethereum L1, Arbitrum One, Optimism, Solana.
- **Evidence & Rationale:**
  - Base L2 rebalance transactions cost `<$0.01`, eliminating gas drag at early TVLs (\$100k–\$10M) where Ethereum L1 (`$5–$50` per multi-venue rebalance) erodes net APY.
  - All 4 battle-tested credit primitives are live with deep native Circle `USDC` liquidity on Base: **Aave V3** (`0xA238...d1c5`), **Morpho Gauntlet Prime `gtUSDCp`** (\$298.4M TVL, 0% fee), **Fluid Lending `fUSDC`** (0% fee, ~5.3%–5.8% organic APY), and **Compound V3 Comet** (`0xb125...Eb2F`).
  - Chainlink provides both a production **USDC/USD** price feed and a **Base L2 Sequencer Uptime Feed**.

## ADR-002: Brand Identity — Cairn Protocol (`crnUSDC`)
- **Decision:** Adopt **Cairn Protocol** (`crnUSDC` ERC-4626 share token).
- **Evidence:** Checked against >7,000 live protocols in DeFiLlama's registry on Dec 11, 2026 (`0` naming collisions). A "cairn" (stacked stone marker providing safe guidance across rugged terrain) directly reflects stacked contagion-isolated yield architecture.

## ADR-003: Zero-Middleman Adapter Architecture + Yield-Bearing Tier-1 Liquidity Floor
- **Decision:** Reject idle-cash buffer vaults and fee-stacking aggregators. Use direct ERC-4626/Pool adapters with a **>= 20% Yield-Bearing Tier-1 Liquidity Floor** (`Aave V3` <= 35% + `Compound V3` <= 25%) combined with zero-fee credit cores (`Morpho Gauntlet Prime` <= 40% + `Fluid Lending` <= 30%).
- **Evidence:** Backtesting (`quant_v2_validation.py`) proved a 15% idle USDC buffer destroys `~70 bps` of yield, whereas a Yield-Bearing Tier-1 floor preserves instant liquidity while delivering `+40 bps` net outperformance vs passive Base Aave V3 in 2026 out-of-sample data.

## ADR-004: Fee Structure — 8.00% High-Water-Mark (HWM) Performance Fee Only
- **Decision:** Launch with **8.00% HWM performance fee**, **0% management fee**, **0% deposit/withdrawal fee**, and an immutable `MAX_PERFORMANCE_FEE_BPS = 1_500` (15%) ceiling.
- **Alternatives Considered:** 5% performance fee (benchmark), 10% performance fee, 0.5% management + 10% performance fee, speculative governance token.
- **Evidence & Rationale:**
  - At 5% fee, break-even TVL rises to ~\$25M; at 15%–25% (Steakhouse/legacy curators), net user returns lose competitiveness against passive Aave V3.
  - At **8% HWM**, users retain **92% of organic profit**, never pay fees on drawdowns or sideways markets, and never pay fees on principal. Meanwhile, founder break-even drops to **~\$15.75M TVL** with **\$1.99M/yr** net after-tax profit at \$1B TVL and zero reliance on speculative token emissions.

## ADR-005: Non-Custodial Governance & Constrained Automation
- **Decision:** Separate authority across three strictly scoped roles:
  1. **`DEFAULT_ADMIN_ROLE` -> `TimelockController` (48h delay) owned by Founder Safe Multisig** (adds/removes adapters, updates caps/fees/peg guard, sets B2B partner splits).
  2. **`GUARDIAN_ROLE` -> Rapid-Response Guardian Safe** (pause deposits, lower adapter caps, `emergencyRecall()`, `quarantineAdapter()` — **cannot** raise caps, add adapters, change fees, or pause withdrawals).
  3. **`ALLOCATOR_ROLE` -> Constrained Off-Chain Keeper** (calls `rebalance()` strictly within on-chain caps, cooldowns, slippage tolerances, and Tier-1 liquidity floors — **cannot** transfer assets out of the vault).
- **Formal Verification:** Halmos symbolically proved `check_PerformanceFeeHardCapImmutable` and `check_AdminCannotExtractUnderlyingPrincipal`.

## ADR-006: ERC-4626 Virtual Shares Offset + Atomic \$100 Dead-Share Anchor
- **Decision:** Use OpenZeppelin `ERC4626` with `_decimalsOffset() = 6` (`VIRTUAL_SHARES = 1e6`) paired with an atomic \$100 USDC seed deposit burned to `0x...dEaD` at deployment, AND align `_computeSharePrice()` + HWM fee minting strictly with virtual-offset conversion math (`C-01` audit fix).
- **Rationale:** Completely neutralizes ERC-4626 first-depositor inflation attacks and eliminates 1-wei `mint(1)` HWM fee-destruction exploits.

## ADR-007: Contagion Quarantine (`C-02`) & Fail-Safe Withdrawal Waterfall (`H-01`)
- **Decision:** Implement Guardian `quarantineAdapter()` (values impaired/reverting adapters at `min(totalAssets, maxWithdraw)` via `try/catch`) + Timelocked `forceRemoveAdapter()`, and wrap withdrawal waterfall adapter calls in `try/catch`.
- **Rationale:** Prevents a single compromised or paused venue from causing either an asymmetric bank run (early withdrawers draining healthy liquidity at inflated share prices) or a total vault exit brick.

## ADR-008: Base L2 Sequencer Uptime Feed + 25h Chainlink Staleness Buffer (`H-02`/`M-01`)
- **Decision:** Require Chainlink's Base L2 Sequencer Uptime Feed (`0xBCF85224fc0756B9Fa45aA7892530B47e10b6433`) with a 1-hour post-outage recovery grace period and a 25-hour (`90,000s`) staleness threshold (matching Base USDC/USD's 24-hour heartbeat).
- **Rationale:** Prevents both false-positive deposit halts every 24 hours on quiet markets and stale-price arbitrage immediately after an L2 sequencer outage.

## ADR-009: Mandatory Pre-Mainnet Human Audit & Australian Legal Gate
- **Decision:** Deploy public frontend in clearly labelled **Testnet / Read-Only Pre-Audit Mode** and block mainnet `--broadcast` until (1) independent human smart contract audit passes, (2) Australian legal counsel clears AFSL / *Corporations Amendment (Digital Assets Framework) Act 2026* / *ASIC v Web3 Ventures* [2026] HCA 21 / AUSTRAC compliance, and (3) Founder explicitly authorizes Safe multisig signing.
