# Independent Quantitative Validation & Realized On-Chain Yield Audit

**Reproducible Pipelines:**
- [`audit/scripts/collect_raw_market_data.py`](scripts/collect_raw_market_data.py) → [`audit/data/provenance.json`](data/provenance.json) (38 raw daily series, SHA-256 hashed)
- [`audit/scripts/independent_quant_validation.py`](scripts/independent_quant_validation.py) → [`audit/data/independent_quant_results.json`](data/independent_quant_results.json)
- [`audit/scripts/audit_realized_vs_advertised_apy.py`](scripts/audit_realized_vs_advertised_apy.py) → [`audit/data/realized_vs_advertised_apy.json`](data/realized_vs_advertised_apy.json)

**Core Quantitative Verdict:** The prior AI agent's flagship claim of **`+40 bps` outperformance** and **`4.46–10.46` Sharpe ratios** is **FALSIFIED**. On the exact 4 deployed Base Mainnet adapters, Cairn (`crnUSDC`, Net 8% HWM fee) **statistically ties passive Base Aave V3 over 781 days (`-4.4 bps, p = 0.653`)**, **underperforms direct 0%-fee Morpho Gauntlet Prime by `-95.6 bps` (`p < 0.0001`)**, and **falls below passive Base Aave V3 as soon as TVL reaches `$10M+` (`-42 bps` in 2026 OOS, `p = 0.0`)** due to endogenous lending-rate compression on Base's small non-Morpho venues.

---

## 1. Methodological Flaws Exposed in Prior Agent's Backtest

Rebuilding the quantitative pipeline from scratch exposed **four critical methodological errors** in `research/scripts/quant_v2_validation.py`:

1. **Fabricated Steakhouse Competitor Series:** The prior script **never queried real Steakhouse Base data** — it synthesized a fake benchmark by multiplying Gauntlet Prime by `0.75` (`0.75 * gtUSDCp = 4.05%`), ignoring real **Steakhouse Base V2 (`$153.0M` TVL)** which actually realized **`4.44%`** (`4.35%` in 2026 OOS) — beating Cairn by **`+50 bps`** in 2026!
2. **Undeployed Venue Leakage (`BBQUSDC`) & Idle Buffer Mismatch:** The prior Base Core Credit backtest allocated **`10.42%` weight to Morpho `BBQUSDC`**, which is **not deployed** in [`contracts/script/DeployBaseMainnet.s.sol`](../contracts/script/DeployBaseMainnet.s.sol), and modeled `1%` idle float instead of the frontend/architecture's `3%` idle target.
3. **Artificially Inflated Sharpe (`4.46–10.46`) & Sortino (`6.16–59.82`) Ratios:** Computing Sharpe on daily DeFi lending APR time series yields near-zero daily volatility (`0.06%–0.11%` annualized), dividing excess return by tiny interest-rate smoothness while treating **credit default, oracle failure, and stablecoin depeg risk as zero variance**. Adding a realistic **`1.00%` annualized credit/depeg tail sigma** collapses Cairn's 2026 OOS Sharpe from `5.50` down to **`+0.05` at `$1M`** and **`-0.61` at `$10M`**.
4. **Zero Endogenous Compression & Survivorship Bias:** The prior backtest assumed Cairn could deploy `$10M–$1B` into `$6.2M` Fluid `fUSDC` and `$5.2M` Compound V3 Base with zero utilization dilution, and evaluated strictly surviving Base blue-chip venues while omitting historical bad-debt events (e.g., Euler 2023, Harvest/Sonne, April 18, 2026 KelpDAO `$292M` exploit).

---

## 2. Independent Backtest Rebuild (Oct 22, 2024 – Dec 11, 2026 · Exact 4 Deployed Base Adapters)

All strategies evaluated strictly on **organic `apyBase` (0% token incentives)**, consistent dates, `3%` idle float, `8.00%` HWM performance fee, and `3.80%` risk-free benchmark:

| Strategy / Direct Competitor | 781d Net CAGR | Daily APR Vol | Credit-Adj Sharpe (`+1%` tail) | Naive Sharpe | 2026 OOS (345d) | 2026 Credit-Adj SR |
|---|---:|---:|---:|---:|---:|---:|
| **Cairn 4-Venue Base (`$1M`, Uncompressed, Net 8%)** | **4.44%** | 0.082% | **+0.61** | +7.43 | **3.85%** | **+0.05** |
| Cairn 4-Venue Base (`$1M`, Compressed, Net 8%) | 4.13% | 0.074% | +0.31 | +4.22 | 3.61% | -0.18 |
| **Cairn 4-Venue Base (`$10M`, Compressed, Net 8%)** | **3.23%** | 0.050% | **-0.55** | -10.95 | **3.17%** | **-0.61** |
| Cairn 4-Venue Base (`$50M`, Compressed, Net 8%) | 1.80% | 0.039% | -1.95 | -49.84 | 2.19% | -1.56 |
| Cairn 4-Venue Base (`$100M`, Compressed, Net 8%) | 1.28% | 0.036% | -2.46 | -67.53 | 1.81% | -1.94 |
| **Competitor: Direct Morpho Gauntlet Prime (`0%` fee)** | **5.40%** | 0.103% | **+1.52** | +14.79 | **4.38%** | **+0.56** |
| **Competitor: Real Morpho Steakhouse Base V2** | **4.44%** *(375d)* | 0.037% | **+0.61** | +16.38 | **4.35%** | **+0.53** |
| Competitor: Real Morpho Spark Base (`10%` fee) | 4.87% *(695d)* | 0.060% | +1.02 | +17.12 | — | — |
| **Competitor: Passive Base Aave V3 USDC** | **4.48%** | 0.114% | **+0.65** | +5.73 | **3.59%** | **-0.21** |
| Competitor: Direct Base Fluid Lending `fUSDC` | 4.19% | 0.130% | +0.37 | +2.89 | 4.34% | +0.52 |
| Competitor: Direct Base Compound V3 USDC | 4.56% | 0.105% | +0.72 | +6.94 | — | — |
| Competitor: Yearn V3 Base USDC-1 *(note spike)* | 10.38%* | 0.791% | +4.82* | +7.77* | 13.17%* | — |

*\*Yearn V3 Base USDC-1 (`$1.96M` TVL) mean is heavily distorted by a 5-day `155%` harvest spike (`2026-04-28` to `2026-05-02` at `$0.77M` TVL following the KelpDAO rate spike); its **2026 median** is `4.95%` (and Yearn Base USDC-2 `$1.15M` has `3.80%` median / `3.65%` mean with zero spikes).*

---

## 3. Block-Bootstrap Significance Tests (`n = 1,000`, 14-Day Stationary Blocks)

To test whether Cairn's claimed `+40 bps` outperformance is statistically meaningful, we ran 14-day block-bootstrap tests preserving interest-rate autocorrelation:

| Pairwise Comparison (Net 8% Cairn vs Benchmark) | Window | Observed Spread | 95% Bootstrap CI | Two-Sided `p`-value | Verdict |
|---|---|---:|---:|---:|---|
| Cairn `$1M` (Uncompressed) vs Base Aave V3 | 781d Full | **`-4.4 bps`** | `[-22.4, +13.6]` bps | `0.653` | **NOT Significant (Tie)** |
| Cairn `$1M` (Uncompressed) vs Base Aave V3 | 345d 2026 OOS | **`+26.2 bps`** | `[+2.6, +48.5]` bps | `0.027` | Weakly positive ONLY at `<$2M` TVL |
| Cairn `$1M` (Uncompressed) vs Gauntlet Prime (`0%`) | 780d Full | **`-95.6 bps`** | `[-112.1, -79.0]` bps | `< 0.0001` | **Significant UNDERPERFORMANCE** |
| Cairn `$10M` (Compressed) vs Base Aave V3 | 781d Full | **`-125.2 bps`** | `[-166.3, -89.4]` bps | `0.000` | **Significant UNDERPERFORMANCE** |
| Cairn `$10M` (Compressed) vs Base Aave V3 | 345d 2026 OOS | **`-42.0 bps`** | `[-66.0, -21.2]` bps | `0.000` | **Significant UNDERPERFORMANCE** |
| Cairn `$10M` (Compressed) vs Gauntlet Prime (`0%`) | 780d Full | **`-216.5 bps`** | `[-249.9, -187.1]` bps | `0.000` | **Severe UNDERPERFORMANCE** |

### Credit Bad-Debt Tail Stress (Single `-25%` Default on 1 Venue at 35% Cap)
Even with Cairn's hard cap (`35%` allocation), a single `-25%` bad-debt event on one venue inflicts an instant **`-8.75%` principal drawdown**, collapsing Cairn's 2-year net CAGR from `+4.44%` to **`-1.09%`** (`2.0+ years` of organic yield wiped out). While strictly better than `-25%` in a monolithic venue, **8% performance fees cannot be justified on alpha alone** when direct `0%`-fee `gtUSDCp` beats Cairn by `+53` to `+96 bps/yr`.

---

## 4. Independent Investigation: Realized On-Chain APY vs Advertised APY (Section 4)

Using live Ethereum archive blocks (`eth.drpc.org`, head `#26,608,412`) and Base Mainnet archive blocks (`base.drpc.org` / `base-rpc.publicnode.com`, head `#69,095,264` — accounting for Base's `0.2s` Flashblocks transition across the 90d window via timestamp-verified binary search to exact `1.000d / 7.000d / 30.000d / 89.999d` intervals), we measured **TRUE realized share-price / `liquidityIndex` annualized yield** across 9 major DeFi protocols:

| Protocol & Chain | On-Chain Metric | Realized 24h | Realized 7d | Realized 30d | Realized 90d | Advertised / Spot APY | Verified Divergence / Transparency Audit |
|---|---|---:|---:|---:|---:|---:|---|
| **Lido (`wstETH`)** · Eth | `stEthPerToken()` | 2.302% | 2.996% | 2.615% | 2.555% | Lido API `7d SMA=2.953%`, `last=2.276%` | **+65 bps smoothing lag** on 7d SMA vs latest daily rebase (`2.30%`), though accurately labeled 7d SMA. |
| **Ether.fi (`weETH`)** · Eth | `getRate()` | 2.481% | 3.599% | 2.678% | 2.531% | DeFiLlama `apyBase=3.477%`, `mean30d=2.562%` | **+95 bps over 90d realized** due to lumpy 7d MEV/EL rebase spike; points/ETHFI incentives excluded. |
| **Stader (`ETHx`)** · Eth | `getExchangeRate()` | 2.288% | 2.273% | 2.130% | 2.367% | DeFiLlama `apyBase=2.248%`, `mean30d=2.112%` | Accurate within ±4 bps of realized 24h/7d/30d. |
| **Aave V3 (`USDC`)** · Eth | `liquidityIndex` | 3.338% | 3.250% | 3.612% | 3.997% | Spot APY `3.394%` (`3.337%` APR) | Clean spot tracking; 90d realized `4.00%` reflects higher Q3/Q4 rates. |
| **Aave V3 (`USDC`)** · Base | `liquidityIndex` | 3.286% | 3.235% | **4.557%** | 4.422% | Spot APY `3.282%`, DL `mean30d=4.494%` | **-128 bps recent rate drop:** 30d trailing (`4.56%`) is 128 bps above today's forward spot (`3.28%`). |
| **Morpho Gauntlet Prime (`gtUSDCp`)** · Base | `convertToAssets(1e24)` | 4.278% | 4.471% | **4.589%** | 4.745% | Morpho Spot Net `3.663%`, `avgNet=4.34%` | **-93 bps spot-vs-30d gap:** trailing 30d (`4.59%`) significantly exceeds current forward spot (`3.66%`). |
| **Morpho Spark (`sparkUSDC`)** · Base | `convertToAssets(1e24)` | 3.843% | 4.249% | 4.189% | 4.282% | Morpho Spot Net `3.289%` (`10%` fee) | **-90 bps spot-vs-30d gap**; 10% curator fee clearly deducted in `netApyExcludingRewards`. |
| **Fluid Lending (`fUSDC`)** · Base | `convertToAssets(1e12)` | 5.269% | 5.359% | 5.209% | 4.944% | DeFiLlama `apyBase=5.150%`, `mean30d=5.072%` | Closest alignment (±12 bps), small `$6.21M` pool. |
| **Morpho Steakhouse V1 (`steakUSDC`)** · Base | `convertToAssets(1e24)` | 3.192% | 3.525% | 3.478% | 3.556% | Morpho Spot Net `2.735%` (`25%` fee) | **Ticker collision risk:** 3 distinct Base vaults share `STEAKUSDC` at 25%, 5%, and 0% fees (`3.22%` vs `4.31%` on DeFiLlama!). |
| **Morpho Apostro Resolv** · Base | Morpho API | — | — | — | — | **Morpho API displays `133,843%` net APY** | **Extreme illiquidity distortion:** `$2.20M` vault with **`0.0%` instant liquidity** (100% frozen utilization)! |

### Key Finding on Industry APY Reporting
We found **no evidence of deliberate fraud** by Lido, Ether.fi, Stader, Aave, Fluid, or Morpho's core contracts, **but** we documented four pervasive structural distortions that mislead retail depositors:
1. **Trailing-Window Lag:** When lending rates compress (as in Dec 2026), trailing 30d APYs (`4.56%–4.59%`) overstate live forward yield (`3.28%–3.66%`) by **`+93` to `+128 bps`**.
2. **Lumpy Rebase Spikes:** LSTs (`weETH`, `wstETH`) and small vaults (`Yearn Base USDC-1`) experience single-day execution-layer/harvest spikes (`3.60%` or `155%`) that inflate short-window headline APYs.
3. **Ticker Collisions & Fee Opacity:** Identical tickers (`STEAKUSDC`) across 25%-fee and 0%-fee vaults cause aggregator confusion.
4. **Frozen-Pool Extreme-Utilization Mirage:** Illiquid vaults (`Apostro Resolv`, `0.0%` liquidity) display `>100,000%` spot APYs when borrowers cannot be liquidated and depositors cannot exit.

---

## 5. Implemented Cairn Realized Yield Verification System (v1.2)

To permanently separate estimated forward APY from verifiable on-chain realized returns:
1. **On-Chain Telemetry (`CairnVault.sol` v1.2):** Emits `SharePriceSnapshot(uint256 indexed timestamp, uint256 sharePrice, uint256 totalAssets, uint256 totalSupply)` on every deposit, mint, withdraw, redeem, rebalance, and performance fee accrual.
2. **Browser Archive Proof Engine ([`web/app.js`](../web/app.js) & [`web/index.html`](../web/index.html)):** Queries historical Base Mainnet archive blocks (`T`, `T-1d`, `T-7d`, `T-30d`, `T-90d`) directly from the browser (`batchMaxCount: 1` with `publicnode`/`drpc` failover) and displays:
   - True **Realized `24h / 7d / 30d / 90d` Annualized Yield** (both Gross and Net of 8% HWM fee), clearly separated from **Forward Spot Estimate (Not Guaranteed)**.
   - Exact **Base Block Number & UTC Freshness Timestamp**, cumulative **Performance Fees Paid**, **Realized Historical Drawdown**, and **Live Instant Withdrawal Liquidity**.
3. **Browser QA Verified:** Rendered `4.00%` Realized 30d Net APY vs `3.40%` Forward Spot Estimate at Base Block `#69,097,812` with zero console errors, matching Python archive verification to `±0.01%`.
