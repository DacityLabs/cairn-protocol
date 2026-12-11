# Founder Economics V2 — Independent Business P&L Reconstruction

**Reproducible Models:** [`audit/scripts/capacity_and_liquidity_model.py`](scripts/capacity_and_liquidity_model.py) & [`audit/scripts/founder_sensitivity_and_insolvency.py`](scripts/founder_sensitivity_and_insolvency.py)  
**Verified Output Data:** [`audit/data/capacity_and_founder_v2.json`](data/capacity_and_founder_v2.json)  
**Verified Logs:** [`audit/evidence/12_capacity_and_founder_v2.log`](evidence/12_capacity_and_founder_v2.log) & [`audit/evidence/13_founder_sensitivity_and_insolvency.log`](evidence/13_founder_sensitivity_and_insolvency.log)

**Bottom Line:** The prior agent's claim of a **`$15.75M` break-even TVL** and `$10k–$209k/yr` operating expenses is **FALSE**. Once realistic Tier-1 external security audits, Australian AFSL/legal compliance, bug bounty reserves, B2B customer acquisition costs (CAC), dedicated infrastructure, and accounting/insurance are included, **every single commercial break-even TVL (`$30.8M` to `$320.0M`) EXCEEDS Base V1's economically viable uncompressed capacity (`~$20M–$30M`)**. Launching the current Base-only 8%-fee retail vault carries an estimated **3-year probability-weighted expected net outcome of `-$360,000` (`P(Profit) = 2.0%`)**.

---

## 1. Realistic Institutional Cost Structure vs Prior Agent's Omissions

The prior P&L model assumed `$10,000/yr` total OpEx at `$100k` TVL and `$61,000/yr` at `$10M` TVL — impossible for a regulated, audited Australian DeFi operator handling third-party funds:

| Annual Cost Category (USD) | Prior Agent Model (`$1M–$10M`) | Independent Audit V2 (`$250k–$1M`) | V2 (`$10M`) | V2 (`$50M`) | V2 (`$100M`) | V2 (`$500M`) | V2 (`$1B`) |
|---|---:|---:|---:|---:|---:|---:|---:|
| Recurring External Audits & Reviews | `$0–$15k` | `$40,000` | `$50,000` | `$90,000` | `$150,000` | `$250,000` | `$350,000` |
| Australian AFSL / CAR / Legal Compliance | `$0–$15k` | `$60,000` | `$65,000` | `$100,000` | `$140,000` | `$250,000` | `$350,000` |
| Bug Bounty Reserve / Security Retainer | `$0` | `$15,000` | `$20,000` | `$40,000` | `$60,000` | `$150,000` | `$250,000` |
| Infra (Dedicated RPCs, Keeper, 24/7 Sentinel) | `$3k–$8k` | `$12,000` | `$15,000` | `$24,000` | `$36,000` | `$75,000` | `$120,000` |
| Accounting, Tax, D&O / Reserve Insurance | `$2k–$8k` | `$15,000` | `$18,000` | `$30,000` | `$44,000` | `$100,000` | `$150,000` |
| B2B Sales, Integrations, Marketing (CAC) | `$5k–$15k` | `$18,000` | `$22,000` | `$36,000` | `$50,000` | `$155,000` | `$300,000` |
| **TOTAL REALISTIC ANNUAL OPEX** | **`$22k–$61k`** | **`$160,000`** | **`$190,000`** | **`$320,000`** | **`$480,000`** | **`$980,000`** | **`$1,520,000`** |

### Upfront Initial Capital & 24-Month Pre-Revenue Runway Required
| Pre-Launch / 24-Month Capital Item | Required USD | Notes |
|---|---:|---|
| Tier-1 External Smart Contract Audit (Spearbit / Trail of Bits / OZ) | `$90,000` | Mandatory gate before public deposits |
| Secondary Audit / Public Cantina/Sherlock Contest | `$45,000` | Required for `$10M+` institutional credibility |
| Australian Financial Services Legal Opinion & Entity/AFSL Structuring | `$65,000` | Covers *DAF Act 2026*, *HCA 21*, INFO 225, AUSTRAC |
| Initial Immunefi Bug Bounty Escrow | `$50,000` | Minimum credible bounty for stablecoin vault |
| Mandatory Dead-Share Seed + Testnet/Mainnet Gas | `$1,000` | `$100` dead seed + multisig/timelock deploy |
| Year 1 Infra, Dedicated RPCs, Monitoring & Accounting | `$30,000` | Non-negotiable operational hygiene |
| Year 2 Operating Reserve Before Reaching Break-Even | `$160,000` | Minimum 12-month survival runway post-launch |
| **TOTAL 24-MONTH CAPITAL REQUIRED** | **`$441,000`** | **29x higher than prior agent's implied `~$15k`!** |

---

## 2. Protocol Revenue vs Company Profit vs Personal Founder Income (8.00% HWM Fee)

Explicitly distinguishes **Protocol Gross Fee** → minus **B2B Distribution Partner Rev-Share** (`0%` at `<= $1M`, `15%` at `$10M`, `25%` at `$50M–$100M`, `30%` at `$500M–$1B`) → **Company Revenue** → minus **Realistic OpEx** → **Company EBT** → minus **25% AU Base Rate Entity Tax** → **Company Net Profit** → **70% Franked Dividend Distributable to Founder** (30% retained in corporate security/operating reserve; note personal top marginal AU tax gross-up of up to `47%` minus `25%` franking credit = `~22%` incremental personal tax on distributed dividends!).

### Scenario A — Conservative Base-Only V1 (`3.6%` Starting Gross, IRM-Compressed at Scale)
| TVL | Eff. Gross APY | Protocol Gross Fee | Partner Share | Company Rev | Realistic OpEx | Company Net Profit | Founder Cash Dist. (70%) |
|---:|---:|---:|---:|---:|---:|---:|---:|
| `$250k` | 3.60% | `$720` | `$0` | `$720` | `$160,000` | **`-$159,280`** | `$0` |
| `$1M` | 3.60% | `$2,880` | `$0` | `$2,880` | `$160,000` | **`-$157,120`** | `$0` |
| `$10M` | 3.60% | `$28,800` | `$4,320` | `$24,480` | `$190,000` | **`-$165,520`** | `$0` |
| `$50M` | 2.89% | `$115,696` | `$28,924` | `$86,772` | `$320,000` | **`-$233,228`** | `$0` |
| `$100M` | 2.67% | `$213,333` | `$53,333` | `$160,000` | `$480,000` | **`-$320,000`** | `$0` |
| `$500M` | 2.26% | `$903,026` | `$270,908` | `$632,118` | `$980,000` | **`-$347,882`** | `$0` |
| `$1B` | 2.12% | `$1,694,118` | `$508,235` | `$1,185,882` | `$1,520,000` | **`-$334,118`** | `$0` |

> [!WARNING]
> **STRUCTURAL INSOLVENCY OF BASE-ONLY V1:** Under current 2026 Base lending yields (`3.6%`) with Base-only compression and realistic Australian compliance costs, **Base-only Cairn V1 NEVER breaks even at ANY TVL tier up to `$1B`!**

### Scenario B — Multi-Chain Pivot (`4.4%` Blended Uncompressed Gross across Eth + Arb + Base, 8% Fee)
| TVL | Eff. Gross APY | Net User APY | Company Rev | Realistic OpEx | AU Corp Tax (25%) | Company Net Profit | Founder Cash Dist. (70%) |
|---:|---:|---:|---:|---:|---:|---:|---:|
| `$10M` | 4.40% | 4.05% | `$29,920` | `$190,000` | `$0` | **`-$160,080`** | `$0` |
| `$50M` | 4.40% | 4.05% | `$132,000` | `$320,000` | `$0` | **`-$188,000`** | `$0` |
| `$100M` | 4.40% | 4.05% | `$264,000` | `$480,000` | `$0` | **`-$216,000`** | `$0` |
| `$250M` | 4.40% | 4.05% | `$660,000` | `$720,000` | `$0` | **`-$60,000`** | `$0` |
| **`$500M`** | 4.25% | 3.91% | `$1,189,047` | `$980,000` | `$52,262` | **`+$156,785`** | **`$109,750`** |
| **`$1B`** | 4.10% | 3.78% | `$2,297,978` | `$1,520,000` | `$194,495` | **`+$583,483`** | **`$408,438`** |

*(Note: At a competitive `5%` performance fee on a Multi-Chain Pivot, even `$1B` TVL generates `$1.436M` company revenue vs `$1.520M` institutional OpEx = `-$83,764` net loss — proving that pure low-fee performance monetization without B2B SaaS retainers or multi-billion scale cannot sustain standalone Australian regulatory overhead!)*

### Scenario C — Optimistic Multi-Chain Bull (`6.5%` Gross APY, 8% Fee)
| TVL | Eff. Gross APY | Company Rev | Realistic OpEx | Company Net Profit | Founder Cash Dist. (70%) |
|---:|---:|---:|---:|---:|---:|
| `$10M` | 6.50% | `$44,200` | `$190,000` | `-$145,800` | `$0` |
| `$100M` | 6.50% | `$390,000` | `$480,000` | `-$90,000` | `$0` |
| **`$500M`** | 5.88% | `$1,647,289` | `$980,000` | **`+$500,467`** | **`$350,327`** |
| **`$1B`** | 5.65% | `$3,165,217` | `$1,520,000` | **`+$1,233,913`** | **`$863,739`** |

---

## 3. Exact Break-Even TVL Matrix & Sensitivity Shocks

| Rate Regime | Lean Compliant (`$160k`, `0%` rev-share) | Early Growth (`$190k`, `15%` share) | Mid-Scale (`$320k`, `25%` share) | Full AU AFSL (`$480k`, `25%` share) | Exceeds Base V1 Cap (`$30M`)? |
|---|---:|---:|---:|---:|---|
| **Bear (`2.5%` Gross)** | `$80.00M` | `$111.76M` | `$213.33M` | `$320.00M` | **YES (ALL 4)** |
| **2026 Base (`3.6%` Gross)** | `$55.56M` | `$77.61M` | `$148.15M` | `$222.22M` | **YES (ALL 4)** |
| **Historical (`4.4%` Gross)** | `$45.45M` | `$63.50M` | `$121.21M` | `$181.82M` | **YES (ALL 4)** |
| **Bull (`6.5%` Gross)** | `$30.77M` | `$42.99M` | `$82.05M` | `$123.08M` | **YES (ALL 4)** |

### 50% TVL Outflow Shock & High-Water-Mark Revenue Lockout
- If Cairn scales to `$100M` TVL (committing `$480k/yr` OpEx) and suffers an overnight `50%` TVL outflow to `$50M`, annual company revenue collapses to `$106k` against `$480k` committed costs (**`-$374k/yr` burn**).
- Worse, if outflows coincide with even a `-1.5%` bad-debt drawdown, Cairn's HWM fee mechanism locks protocol fee revenue to **`$0.00` for ~6 months** until share price fully recovers above prior HWM.

---

## 4. Probability-Weighted 3-Year Expected Founder Outcome

Grounded in observed empirical Base aggregator TVLs (`Yearn V3 $3.1M`, `Yo $3.3M`, `Autofinance $2.7M`, `Beefy $1.2M`):

| Business Strategy | Outcome Distribution (3-Year Cumulative Net Founder P&L) | Expected 3-Yr Net (`E[V]`) | `P(Profit)` |
|---|---|---:|---:|
| **Current Base-Only V1 (`8%` retail wrapper)** | `65%` Stagnation `<$5M` (`-$380k`) · `25%` Niche `$10M–$25M` (`-$320k`) · `8%` Compressed `$50M` (`-$450k`) · `2%` Tail Partner `$150M+` (`+$150k`) | **`-$360,000`** | **`2.0%`** |
| **Pivoted Multi-Chain B2B / Institutional Engine (SaaS + Fee)** | `50%` Fails B2B traction (`-$350k`) · `30%` Mid-Market B2B + SaaS (`+$180k`) · `15%` `$300M–$500M` Mandate (`+$1.2M`) · `5%` `$1B+` Category Winner (`+$4.5M`) | **`+$284,000`** | **`50.0%`** |
