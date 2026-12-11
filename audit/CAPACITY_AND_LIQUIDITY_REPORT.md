# Capital Capacity, Endogenous Compression & Liquidity Stress Report

**Reproducible Models:** [`audit/scripts/capacity_and_liquidity_model.py`](scripts/capacity_and_liquidity_model.py) & [`audit/scripts/founder_sensitivity_and_insolvency.py`](scripts/founder_sensitivity_and_insolvency.py)  
**Verified Output Data:** [`audit/data/capacity_and_founder_v2.json`](data/capacity_and_founder_v2.json)  
**Verified Logs:** [`audit/evidence/12_capacity_and_founder_v2.log`](evidence/12_capacity_and_founder_v2.log) & [`audit/evidence/13_founder_sensitivity_and_insolvency.log`](evidence/13_founder_sensitivity_and_insolvency.log)

**Bottom Line:** Base-only Cairn V1 (`Aave V3 + Compound V3 + Fluid fUSDC + Morpho Gauntlet Prime`) hits severe endogenous yield compression beyond **`$10M–$30M` TVL**. Scaling the current Base-only architecture to `$100M` collapses net user yield to **`2.14%`** (`-115 bps` below passive Base Aave V3 and `-153 bps` below direct 0%-fee `gtUSDCp`), and **`$1B` TVL on Base alone is physically unviable** (`0.99%` net APY with `21%` forced idle cash).

---

## 1. Live On-Chain Base Mainnet Venue Depth & Collateral Concentration (Dec 11, 2026)

Queried directly from Base Mainnet RPC (`https://base-rpc.publicnode.com`) and Morpho GraphQL (`https://blue-api.morpho.org/graphql`):

| Cairn Production Venue | Hard Cap | On-Chain Total Supply | Total Borrow | Instant Available Liquidity | Live Utilization | Live Spot APY |
|---|---:|---:|---:|---:|---:|---:|
| **Aave V3 Base (`aBasUSDC`)** | 35% (Tier-1) | `$161.40M` | `$131.11M` | `$30.29M` (`18.8%`) | `81.2%` | `3.28%` |
| **Compound V3 Base (`cUSDCv3`)** | 25% (Tier-1) | **`$5.25M`** | `$3.59M` | **`$2.48M`** (`47.2%` incl. res.) | `68.5%` | `2.47%` |
| **Fluid Lending Base (`fUSDC`)** | 30% (Core) | **`$6.21M`** | `~$5.42M` | **`$0.79M`** (`12.7%` Fluid Liq.) | `~87.3%` | `5.15%` |
| **Morpho Gauntlet Prime (`gtUSDCp`)** | 40% (Core) | `$298.38M` vault (`$1,329.93M` underlying mkts) | `$1,065.32M` mkts | **`$264.61M`** (`88.7%` of vault!) | `80.1%` | `3.66%` (`4.59%` 30d) |

### Critical Hidden Contagion Finding: `89.1%` Shared `cbBTC` Collateral Concentration
Although Cairn enforces per-venue exposure caps (`<= 40%`), live market-by-market inspection of Morpho Gauntlet Prime (`gtUSDCp`) exposes extreme **collateral-level correlation**:
- **`cbBTC` collateral markets:** **`$265.96M` (`89.1%` of `gtUSDCp`)**
- **`WETH` collateral markets:** `$27.43M` (`9.2%`)
- **`cbETH` collateral markets:** `$4.52M` (`1.5%`)
- **`wstETH` collateral markets:** `$0.46M` (`0.2%`)

Because Base Aave V3 and Base Compound V3 also hold heavy `cbBTC` / Coinbase-wrapped BTC collateral positions, a **Coinbase custody/bridge failure or `cbBTC` depeg** would strike **3 of Cairn's 4 venues simultaneously**, undermining the claimed independence of per-protocol venue caps.

---

## 2. Endogenous Kinked-IRM Yield Compression (`$250k` → `$1B` TVL on Base Mainnet)

Using a greedy marginal-rate allocator respecting all on-chain Cairn constraints (`>=20%` Tier-1 + `3%` idle, caps `35%/25%/30%/40%`) and kinked Interest Rate Model compression (`kink = 0.88–0.90`, fixed short-to-medium-run borrow demand):

| Cairn TVL | Gross APY | Net APY (8% Fee) | Spread vs Base Aave (`3.28%`) | Spread vs Direct `gtUSDCp` (`3.66%` spot) | Forced Idle Cash | Share of Fluid / Comp Supply | Stress Max Atomic Exit |
|---:|---:|---:|---:|---:|---:|---:|---:|
| **`$250,000`** | 3.86% | **3.55%** | `+27.2 bps` | `-11.1 bps` | 3.0% | 1.2% / 0.0% | 100.0% |
| **`$1,000,000`** | 3.76% | **3.46%** | `+18.2 bps` | `-20.0 bps` | 3.0% | 4.6% / 0.0% | 100.0% |
| **`$10,000,000`** | 3.21% | **2.96%** | **`-32.5 bps`** | **`-70.8 bps`** | 3.0% | **26.2%** / 0.0% | 90.6% |
| **`$50,000,000`** | 2.63% | **2.42%** | **`-86.3 bps`** | **`-124.6 bps`** | 3.0% | **57.8% / 32.3%** | 84.7% |
| **`$100,000,000`** | 2.32% | **2.14%** | **`-114.5 bps`** | **`-152.8 bps`** | 3.0% | **70.7% / 57.2%** | 77.5% |
| **`$500,000,000`** | 1.47% | **1.35%** | **`-192.9 bps`** | **`-231.1 bps`** | **16.0%** | **82.9% / 65.6%** | 67.8% |
| **`$1,000,000,000`** | 1.08% | **0.99%** | **`-229.1 bps`** | **`-267.3 bps`** | **21.0%** | **82.9% / 65.6%** | 55.4% |

### Maximum Economically Sustainable Base TVL
- **With Fluid `fUSDC` (`$6.21M`) + Compound V3 Base (`$5.25M`) as core/backup venues:** Cairn's positive spread over passive Base Aave V3 turns **negative around `~$4M–$6M` TVL** under live Dec 2026 rates.
- **Even with elastic borrower entry (assuming 50% borrow-demand elasticity over 3–6 months):** Base-only maximum economically sustainable TVL caps out at **`~$20M–$30M`**, far below the `$55M–$222M` TVL needed to break even under Australian institutional compliance!
- **To reach `$100M–$1B` without self-cannibalizing yield:** Cairn **must** deploy onto **Ethereum Mainnet** (`$10B+` Aave V3/V4, Morpho, Fluid, Sky/Spark credit depth) and Arbitrum rather than Base alone.

---

## 3. Simultaneous Withdrawal Run Simulations (`10%`, `25%`, `50%`, `75%`, `100%` of TVL)

Percentage of requested redemption filled **atomically in a single block** across three regimes:
- **Normal:** Existing on-chain available liquidity plus Cairn's own added supply.
- **Correlated Stress:** Borrowers draw down all venues simultaneously to `85%` utilization (`15%` pool free liquidity remaining).
- **2-Venue Freeze:** Both Core Credit venues (`Morpho gtUSDCp` + `Fluid fUSDC`) freeze simultaneously at `100%` utilization while Tier-1 (`Aave + Compound`) has `35%` withdrawable.

| TVL Tier | 10% Run (Norm / Stress / 2-Freeze) | 25% Run (Norm / Stress / 2-Freeze) | 50% Run (Norm / Stress / 2-Freeze) | 75% Run (Norm / Stress / 2-Freeze) | 100% Run (Norm / Stress / 2-Freeze) |
|---|---|---|---|---|---|
| **`$1M`** | 100% / 100% / 100% | 100% / 100% / 49.8% | 100% / 100% / 24.9% | 100% / 100% / 16.6% | 100% / 100% / 12.4% |
| **`$10M`** | 100% / 100% / 100% | 100% / 100% / 61.0% | 100% / 100% / 30.5% | 100% / 100% / 20.3% | 100% / 90.6% / 15.2% |
| **`$50M`** | 100% / 100% / 100% | 100% / 100% / 68.0% | 100% / 100% / 34.0% | 100% / 100% / 22.7% | 100% / 84.7% / 17.0% |
| **`$100M`** | 100% / 100% / 100% | 100% / 100% / 70.8% | 100% / 100% / 35.4% | 100% / 100% / 23.6% | 100% / 77.5% / 17.7% |
| **`$1B`** | 100% / 100% / 100% | 100% / 100% / 100% | 100% / 100% / 67.2% | 100% / 73.9% / 44.8% | 100% / 55.4% / 33.6% |

---

## 4. Correlated Multi-Protocol Insolvency & Contagion Stress Scenarios (`$50M` TVL)

| Extreme Contagion Scenario | Affected Venues | Modeled Vault Principal Loss | Instant Atomic Exit Available | Years of 3% Net Yield Erased | Architectural Defense in v1.2 |
|---|---|---:|---:|---:|---|
| **Single-Venue Bad Debt:** Morpho `gtUSDCp` (`40%`) suffers `-25%` bad debt | Morpho | **`-10.00%`** | `60.0%` | `3.33 yrs` | `ADV-01` halts inflows; Guardian `quarantineAdapter()` stops bank runs; `ADV-03` prevents phantom fees |
| **Dual-Venue Liquidity Freeze:** Morpho + Fluid hit `100%` utilization simultaneously | Morpho + Fluid | `0.00%` (illiquid) | `19.0%` (`$9.5M`) | `0.0 yrs` | `try/catch` waterfall skips frozen venues; withdrawals stay open up to `$9.5M` |
| **Correlated `cbBTC` / Bridge Contagion:** `-30%` on `gtUSDCp` + `-10%` on Aave/Comp `cbBTC` | Morpho + Aave + Comp | **`-16.00%`** | **`5.6%`** (`$2.8M`) | **`5.33 yrs`** | **EXPOSES GAP:** Venue caps do NOT diversify shared collateral (`cbBTC`)! Requires collateral-level exposure caps in V2 |
| **Total Single-Venue Exploit (`100%` loss on Fluid at `17%` deployed / `30%` cap)** | Fluid | **`-17.0%`** (up to `-30.0%` at cap) | `83.0%` | `5.67 yrs` | `quarantineAdapter()` + 48h timelocked `forceRemoveAdapter()` isolates loss cleanly |
| **USDC Depeg to `$0.96` (SVB-Style) + `50%` Depositor Exit** | All venues (`PegGuard`) | `0.00%` USDC (`-4.0%` USD MTM) | `84.7%` | N/A | `ChainlinkPegGuard` halts inflows; withdrawals remain `100%` open |
