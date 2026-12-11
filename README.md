# Cairn Protocol (`crnUSDC`)

**Contagion-Isolated, Non-Custodial ERC-4626 Base USDC Meta-Vault**

[![CI & Security Verification](https://github.com/DacityLabs/cairn-protocol/actions/workflows/ci.yml/badge.svg)](https://github.com/DacityLabs/cairn-protocol/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

> **PRE-AUDIT & TESTNET STATUS NOTICE:** Cairn Protocol smart contracts have completed automated security verification (Foundry unit/regression/fuzz/invariant suites, Slither static analysis, Halmos formal symbolic proofs, local Anvil E2E broadcast, live Base Mainnet fork verification, and internal adversarial audit remediating all 2 Critical, 5 High, and 7 Medium findings). **Independent third-party human smart contract audit and Australian financial services legal clearance are mandatory before mainnet deposits are enabled.**

---

## Live Application (Testnet & Read-Only Pre-Audit Mode)

- **Web3 Interface, Independent On-Chain Verification, Public Analytics & Founder Revenue Dashboard:**  
  https://dacitylabs.github.io/cairn-protocol/ *(deployed automatically from [`web/`](./web/))*

---

## Why Cairn Protocol?

Live December 2026 DeFi market research across 24 candidate business models exposed two acute structural failures in existing stablecoin yield markets:

1. **Monolithic Lending Contagion:** Following the April 18, 2026 \$292M KelpDAO/Aave utilization freeze (\$10.9B 5-day bank run), single-protocol depositors faced lockups and contagion risk.
2. **Liquidity Traps & Excessive Curator Fees:** Major Base USDC MetaMorpho vaults averaged just **34% instant liquidity** (dipping to **2.1%**) while charging **15%–25% performance fees** (e.g., Steakhouse Base USDC at 25% fee).

**Cairn Protocol** solves both simultaneously without speculative governance token emissions:
- **Yield-Bearing Tier-1 Instant Liquidity Floor (`>= 20%`):** Anchors instant liquidity in **Aave V3 Base** (`<=35%` cap) and **Compound V3 Comet** (`<=25%` cap) — eliminating idle cash drag while preserving rapid exits.
- **Zero-Middleman Credit Core (`0%` underlying curator fees):** Allocates directly into **Morpho Gauntlet Prime (`gtUSDCp`, `<=40%` cap, `0%` fee)** and **Fluid Lending (`fUSDC`, `<=30%` cap, `0%` fee)**.
- **Transparent, Aligned Monetization:** **8.00% High-Water-Mark (HWM) performance fee** on genuine positive profit only (`0%` management / deposit / withdrawal fee; `15.00%` immutable contract hard cap). Routed transparently via [`CairnFeeSplitter`](./contracts/src/CairnFeeSplitter.sol) to a Founder Treasury Safe multisig with optional on-chain B2B wallet/integrator rev-share (`>=50%` founder floor).
- **Defense-in-Depth Non-Custodial Controls:**
  - Withdrawals are **never paused** (`try/catch` waterfall skips frozen/reverting venues);
  - Immutable [`ChainlinkPegGuard`](./contracts/src/ChainlinkPegGuard.sol) enforcing Base USDC/USD peg (`$0.985–$1.015`, 25h staleness) + **Base L2 Sequencer Uptime Feed** (1h recovery grace);
  - Guardian `quarantineAdapter()` halting inflows & marking impaired venues to withdrawable value only;
  - **48-hour `TimelockController`** governance; formally proved via **Halmos** that neither admin nor keeper can extract user principal.

---

## Empirical Quantitative Validation (781 Days, Organic `apyBase` Only)

Zero-look-ahead backtest (`Oct 22, 2024 – Dec 11, 2026`, zero token incentives, reproducible via [`research/quant_v2_validation.py`](./research/quant_v2_validation.py)):

| Strategy / Benchmark | Net CAGR | Ann. Vol | Sharpe (vs 3.8%) | Sortino | 2026 Out-of-Sample |
|---|---:|---:|---:|---:|---:|
| **Cairn Base Core Credit (Net 8% HWM)** | **4.10%** | **0.064%** | **+4.46** | **6.16** | **3.99%** (Sharpe `+5.50`) |
| **Cairn All-Weather V2 Hybrid (Net 8% HWM)** | **5.02%** | **0.111%** | **+10.46** | **59.82** | **4.00%** (Sharpe `+5.95`) |
| Benchmark: Steakhouse Base (25% Fee) | 4.05% | 0.079% | +3.06 | 7.01 | — |
| Benchmark: Passive Base Aave V3 | 4.48% | 0.114% | +5.73 | 19.80 | 3.59% (Sharpe `-3.93`) |
| Benchmark: Passive Eth Aave V3 | 4.26% | 0.128% | +3.43 | 9.96 | 3.44% (Sharpe `-4.96`) |

*Founder P&L (`8% HWM`, conservative `5.5%` gross APY, `25%` AU corporate tax, [`research/scoring_and_pnl.py`](./research/scoring_and_pnl.py)):* Break-even **~\$15.75M TVL**; **+\$113,850/yr** net after-tax at \$100M TVL; **+\$1,989,000/yr** net after-tax at \$1B TVL (Bull 8% APY: **+\$3,159,000/yr**).

---

## Repository Structure

```text
cairn-protocol/
├── contracts/               # Solidity 0.8.24 Foundry project (ERC-4626 Vault, FeeSplitter, PegGuard, 3 Adapters)
│   ├── src/                 # Production contracts (all verified < EIP-170 24,576 B limit)
│   ├── test/                # Unit, audit regression, fuzz (2,000 runs), invariant (16,384 calls), Halmos & Base fork tests
│   └── script/              # DeployTestnet.s.sol & DeployBaseMainnet.s.sol (48h Timelock + atomic dead seed)
├── keeper/                  # Constrained off-chain rebalancer, 24/7 security/competitor monitor & unit tests
├── web/                     # Zero-build static Web3 frontend (Vault, On-Chain Verification, Analytics, Founder Dashboard)
├── adapters/defillama/      # Ready-to-submit DeFiLlama TVL & Yields adapters
├── deploy/                  # Gnosis Safe mainnet batch JSON, Docker Compose monitor stack, Prometheus alert rules
├── research/                # Reproducible Python backtest/P&L scripts, 24-opportunity rankings & backtest chart
└── docs/                    # Architecture, Research Journal, Decision Log, Security Audit, Regulatory, Growth & Launch Runbook
```

---

## Quickstart & Local Verification

### 1. Smart Contract Tests (Foundry)
```bash
cd contracts
forge build --sizes
forge test --no-match-contract CairnVaultBaseMainnetForkTest -vv
```

### 2. Symbolic Formal Verification (Halmos)
```bash
cd contracts
halmos --contract CairnVaultFormalTest \
  --function "check_PerformanceFeeHardCapImmutable|check_AdminCannotExtractUnderlyingPrincipal" \
  --solver-threads 1
```

### 3. Constrained Keeper & Security Monitor Tests
```bash
python3 -m unittest discover -s keeper -p "test_*.py" -v
```

### 4. Local Anvil End-to-End Deployment & Frontend Preview
```bash
# Terminal 1: Start local Anvil node
anvil

# Terminal 2: Deploy full stack & seed $100 dead shares + $250k test liquidity
cd contracts
forge script script/DeployTestnet.s.sol:DeployTestnet --rpc-url http://127.0.0.1:8545 --broadcast -vv

# Terminal 3: Serve Web3 frontend locally
python3 -m http.server 8080 --directory web
```

---

## Documentation Index

- [Technical Architecture Specification](./docs/ARCHITECTURE.md)
- [Autonomous Market Research Journal & 24-Opportunity Matrix](./docs/RESEARCH_JOURNAL.md)
- [Architectural & Commercial Decision Log](./docs/DECISION_LOG.md)
- [Security Verification & Adversarial Audit Report](./docs/SECURITY_AUDIT_REPORT.md)
- [Australian & International Regulatory Analysis](./docs/REGULATORY_ANALYSIS.md)
- [Autonomous Growth & Revenue Optimization Strategy](./docs/GROWTH_STRATEGY.md)
- [Testnet & Mainnet Production Launch Runbook](./docs/MAINNET_LAUNCH_RUNBOOK.md)
- [Material Financial & Technical Risk Disclosures](./docs/RISK_DISCLOSURES.md)
- [Security Policy & Responsible Disclosure](./SECURITY.md)
