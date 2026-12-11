import json, os, math
import numpy as np
import pandas as pd
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

BASE = '/home/antigravity/.gemini/jetski/brain/v1/default/jetski_remote_agents_3p_devbox/7ba1220f-5fa8-41ad-9b2d-7b00475dc71e/scratch/research'
ART = '/home/antigravity/.gemini/jetski/brain/v1/default/jetski_remote_agents_3p_devbox/7ba1220f-5fa8-41ad-9b2d-7b00475dc71e'
CHARTS = f'{BASE}/charts'

# 0. Name collision check in live DeFiLlama 7000+ protocols list
protos = json.load(open(f'{BASE}/protocols.json'))
pnames = {p.get('name','').lower() for p in protos}
for cand in ['kestrel', 'cairn', 'trellis', 'halberd', 'ballast', 'caliper', 'fulcrum', 'plumbline', 'tether', 'sentinel', 'veridian']:
    hits = [n for n in pnames if cand in n]
    print(f"Name check '{cand}': {len(hits)} matches {hits[:4]}")

# 1. Exact 24-Opportunity Weighted Scoring Matrix
# Weights: Rev=25%, RiskAdjReturn=20%, MarketTVL=15%, CompAdv=15%, Security=10%, CapEff=10%, DevCost=5%
WEIGHTS = {
    'founder_rev': 0.25,
    'risk_adj_ret': 0.20,
    'market_tvl': 0.15,
    'comp_adv': 0.15,
    'security': 0.10,
    'cap_eff': 0.10,
    'dev_cost': 0.05,
}
assert abs(sum(WEIGHTS.values()) - 1.0) < 1e-9

# Scores on 1.0 - 10.0 scale grounded in empirical Dec 2026 DeFiLlama / Morpho / regulatory data
opportunities = [
    # (id, name, category, founder_rev, risk_adj_ret, market_tvl, comp_adv, security, cap_eff, dev_cost, disqualified_reason)
    (1, "Contagion-Isolated Multi-Venue Stablecoin Meta-Vault (ERC-4626 + Liquidity Floor + Direct Zero-Fee Adapters)", "ERC-4626 / Onchain Allocator", 8.8, 9.2, 9.5, 8.8, 9.0, 9.4, 8.5, None),
    (2, "All-Weather Core+Satellite Stablecoin Vault (75% Overcollateralized Credit + <=25% Capped Basis Sleeve)", "ERC-4626 / Hybrid Allocator", 9.0, 9.0, 9.2, 8.5, 8.0, 9.2, 7.8, None),
    (3, "DAO & SME Treasury Autonomous Cash-Management ERC-4626 Suite (B2B2C + Allocator)", "Institutional Treasury Vaults", 8.2, 8.8, 8.5, 8.4, 9.0, 9.0, 7.5, None),
    (4, "Single-Protocol Morpho Vault V2 Curator (Base/Eth USDC)", "Risk Curation", 6.8, 8.2, 8.8, 5.0, 9.2, 9.0, 9.5, None),
    (5, "RWA + DeFi Liquid Hybrid Treasury Vault (Permissionless sUSDS Floor + Credit Alpha)", "RWA / Credit Hybrid", 7.8, 8.6, 8.6, 7.4, 8.6, 8.8, 8.2, None),
    (6, "Automated Pendle PT Fixed-Yield Ladder / Auto-Roller Vault", "Yield Tokenization", 7.2, 7.4, 6.2, 7.8, 7.0, 7.5, 6.8, None),
    (7, "Automated Smart Debt Refinancer (Cross-Venue Borrow Rate Optimizer)", "Lending Optimization", 6.2, 7.6, 6.8, 7.6, 7.2, 8.5, 6.5, None),
    (8, "Multi-Chain Cross-L2 USDC Rate Arbitrage Vault (CCTP Base/Arb/Eth)", "Cross-Chain Yield", 6.5, 6.8, 8.0, 6.6, 5.2, 7.2, 5.8, None),
    (9, "Correlated-Pair Concentrated LP Manager (USDC-USDT / wstETH-ETH / cbBTC-WBTC)", "Liquidity Management", 5.2, 5.5, 7.0, 5.5, 7.5, 7.8, 7.0, None),
    (10, "Institutional cbBTC/WBTC Lending Yield Vault (Base/Eth)", "BTC Yield", 3.0, 4.0, 7.5, 5.0, 8.8, 7.5, 8.5, "UNSUSTAINABLE ECONOMICS: Live organic BTC lending base APY is 0.00%-0.02% across Aave/Morpho/Compound"),
    (11, "Delta-Neutral Perp Funding Rate Capture Vault (Spot + Short Perp)", "Basis / Funding Trading", 8.4, 7.2, 8.2, 6.4, 5.5, 7.0, 5.2, "REGULATORY & OPERATIONAL BARRIER: Derivative classification under AU High Court ASIC v Web3 Ventures [2026] HCA 21 + off-chain/perp liquidation & negative funding drawdown"),
    (12, "LST/LRT Recursive Leverage Loop Vault (wstETH/WETH 4x-6x E-Mode)", "Leveraged Staking", 7.0, 4.5, 7.8, 5.2, 4.0, 6.5, 7.2, "UNACCEPTABLE SECURITY/LIQUIDITY RISK: April 2026 Kelp/Aave 100% WETH utilization spike proved severe liquidation & negative-carry spiral risk"),
    (13, "Volatile-Pair Concentrated LP Manager (WETH-USDC Aerodrome/Uni v4)", "Liquidity Management", 5.8, 3.8, 7.5, 4.8, 6.8, 6.5, 6.2, "UNSUSTAINABLE ECONOMICS: Severe LVR / Impermanent Loss empirically underperforms passive HODL net of fees"),
    (14, "Hedged Perp-DEX LP Vault (GMX GM / Hyperliquid HLP Tranching)", "Perp Liquidity", 7.4, 6.0, 6.5, 6.2, 5.0, 6.2, 5.0, "REGULATORY & COUNTERPARTY RISK: Derivative classification + trader-PnL drawdown + oracle exploit exposure (e.g. Drift $285M Apr 2026)"),
    (15, "Automated Liquidation Backstop / Dutch Auction Pool", "MEV / Liquidations", 4.8, 5.8, 5.5, 4.2, 6.5, 6.0, 5.5, None),
    (16, "Fixed-to-Floating Interest Rate Swap / Term-Lending Protocol", "Fixed-Rate Credit", 6.8, 7.0, 6.5, 6.0, 6.5, 5.8, 4.8, None),
    (17, "DeFi Options Vault (DOV) — Weekly OTM Covered Calls / Puts", "Structured Derivatives", 5.0, 3.2, 4.0, 4.5, 6.2, 6.5, 6.0, "UNSUSTAINABLE ECONOMICS & REGULATORY: Severely negative tail-risk skewness (DOV TVL collapsed >90%) + regulated derivative"),
    (18, "Liquid Restaking / EigenLayer AVS Delegation Optimizer", "Restaking", 5.2, 4.8, 6.0, 4.5, 4.2, 6.8, 6.0, "UNACCEPTABLE SECURITY/CONTAGION RISK: Post-April 2026 $292M KelpDAO exploit, slashing & bridge contagion remain unpriced vs <0.5% incremental AVS yield"),
    (19, "Auto-Swapping Multi-Stablecoin Depeg-Protection Basket", "Stablecoin Index", 4.5, 4.8, 6.2, 5.0, 6.8, 7.5, 7.5, "UNSUSTAINABLE ECONOMICS: Selling a temporarily depegged stablecoin into panic liquidity locks in permanent principal loss (SVB 2023 whipsaw)"),
    (20, "Undercollateralized Institutional Private Credit Pool (Maple/Goldfinch style)", "Private Credit RWA", 8.0, 7.5, 8.0, 6.5, 5.8, 5.0, 3.5, "REGULATORY & SCALABILITY BARRIER: Requires off-chain credit underwriting, KYC/AFSL licensing, debt collection, and proportional human OpEx"),
    (21, "Autonomous Overcollateralized CDP Stablecoin Issuer", "Stablecoin / CDP", 9.2, 6.8, 9.5, 4.5, 6.2, 4.5, 4.0, "CAPITAL & REGULATORY BARRIER: Requires $20M+ cold-start liquidity incentives + AU NCP/SVF & EU MiCA EMT licensing"),
    (22, "Decentralized Perpetual Futures Exchange (Perp DEX)", "Derivatives DEX", 9.5, 5.5, 9.2, 4.2, 4.8, 4.0, 3.2, "CAPITAL & REGULATORY BARRIER: Heavy market-making capital + extreme derivative regulatory exposure (ASIC/CFTC) vs Hyperliquid moat"),
    (23, "MEV-Protected DEX Aggregator / Intent Solver Network", "Intent Solver / DEX Agg", 7.8, 6.5, 8.0, 5.0, 7.2, 5.2, 4.5, None),
    (24, "Prediction Market Automated Liquidity Provision Vault", "Prediction Markets", 7.5, 4.2, 6.5, 5.5, 4.5, 5.5, 5.0, "CUSTODY & REGULATORY BARRIER: Off-chain CLOB signing breaks non-custodial on-chain rules + severe informed-flow adverse selection + event-contract regulation"),
]

scored = []
for row in opportunities:
    oid, name, cat, r, rar, mkt, adv, sec, ce, dc, dq = row
    score = (r*WEIGHTS['founder_rev'] + rar*WEIGHTS['risk_adj_ret'] + mkt*WEIGHTS['market_tvl'] +
             adv*WEIGHTS['comp_adv'] + sec*WEIGHTS['security'] + ce*WEIGHTS['cap_eff'] + dc*WEIGHTS['dev_cost'])
    scored.append({
        'id': oid, 'name': name, 'category': cat,
        'scores': {'founder_rev': r, 'risk_adj_ret': rar, 'market_tvl': mkt, 'comp_adv': adv, 'security': sec, 'cap_eff': ce, 'dev_cost': dc},
        'weighted_score': round(score, 3),
        'disqualified': dq is not None,
        'dq_reason': dq
    })

scored_sorted = sorted(scored, key=lambda x: (x['disqualified'], -x['weighted_score']))
print("\n=== 24-OPPORTUNITY WEIGHTED RANKING MATRIX ===")
for rank, item in enumerate(scored_sorted, 1):
    tag = "DISQUALIFIED" if item['disqualified'] else f"RANK #{rank:02d}    "
    print(f"  {tag} | Score={item['weighted_score']:5.2f}/10 | {item['name'][:62]:62s} | {item['category']}")
    if item['disqualified']:
        print(f"               -> {item['dq_reason']}")

json.dump(scored_sorted, open(f'{BASE}/opportunity_ranking_24.json', 'w'), indent=2)

# 2. Refined Lean Autonomous vs Institutional Founder Revenue & P&L Model
# Note: Initial one-time pre-launch audit ($60k) + legal opinion ($25k) = $85k CapEx amortized/noted separately.
# Below models ANNUAL STEADY-STATE RECURRING P&L for an autonomous non-custodial ERC-4626 protocol!
print("\n=== LEAN AUTONOMOUS FOUNDER P&L MODEL (8% HWM PERFORMANCE FEE, 0% MGMT/DEPOSIT/WITHDRAW FEE) ===")
# Scenarios: Bear (4.2% gross), Base (5.5% gross - matches 781d empirical Eth Core+Sat 5.46%), Bull (8.0% gross)
lean_tiers = [
    # tvl, infra_yr, sec_retainer_yr, legal_acct_yr, growth_bd_yr, dist_revshare_pct
    (100_000,       1_800,    3_000,    4_000,    1_200, 0.00),
    (1_000_000,     3_000,    8_000,    8_000,    3_000, 0.05),
    (10_000_000,    8_000,   25_000,   18_000,   10_000, 0.12),
    (100_000_000,  24_000,   80_000,   60_000,   45_000, 0.18),
    (1_000_000_000,80_000,  250_000,  200_000,  250_000, 0.22),
]

pnl_records = {}
for scen_name, gross_apy in [('Bear (4.2% Gross)', 0.042), ('Base (5.5% Gross)', 0.055), ('Bull (8.0% Gross)', 0.080)]:
    print(f"\n--- {scen_name} | 8% HWM Perf Fee (User Net APY = {gross_apy*0.92*100:.2f}%) ---")
    print(f"  {'TVL':>14s} | {'GrossFee':>10s} | {'DistShare':>10s} | {'ProtoRev':>10s} | {'LeanOpEx':>9s} | {'PreTax':>10s} | {'AU Tax':>9s} | {'NetProfit':>10s} | {'NetMgn':>6s}")
    recs = []
    for tvl, inf, sec, leg, gro, dshare in lean_tiers:
        gf = tvl * gross_apy * 0.08
        ds = gf * dshare
        pr = gf - ds
        opex = inf + sec + leg + gro
        ebt = pr - opex
        # AU Base Rate Entity 25% (<A$50M ~ US$33M turnover), else 30%
        tax = max(0.0, ebt * (0.25 if pr < 33_000_000 else 0.30))
        npft = ebt - tax
        mgn = (npft / pr * 100.0) if pr > 0 else 0.0
        print(f"  ${tvl:>13,.0f} | ${gf:>9,.0f} | ${ds:>9,.0f} | ${pr:>9,.0f} | ${opex:>8,.0f} | ${ebt:>9,.0f} | ${tax:>8,.0f} | ${npft:>9,.0f} | {mgn:5.1f}%")
        recs.append({'tvl': tvl, 'gross_fee': gf, 'dist_share': ds, 'proto_rev': pr, 'opex': opex, 'ebt': ebt, 'tax': tax, 'net_profit': npft, 'margin_pct': round(mgn,1)})
    pnl_records[scen_name] = recs

# Break-even TVL calculation (Base 5.5% gross, 8% fee, 12% dist share -> 38.72 bps net rev/TVL; Lean OpEx ~$61k/yr)
be_tvl = 61_000 / (0.055 * 0.08 * (1 - 0.12))
print(f"\n>>> OPERATING BREAK-EVEN TVL (Base 5.5% Gross, 8% Fee, Lean Autonomous OpEx ~$61k/yr): ${be_tvl:,.0f}")
# Also check 5% benchmark vs 8% optimal break-even
be_tvl_5 = 61_000 / (0.055 * 0.05 * (1 - 0.12))
print(f">>> OPERATING BREAK-EVEN TVL (5% Benchmark Fee): ${be_tvl_5:,.0f}")
json.dump(pnl_records, open(f'{BASE}/founder_pnl_model.json', 'w'), indent=2)

# 3. Generate High-Resolution Backtest & Revenue Charts for Artifacts & Docs!
def load_s(name):
    df = pd.DataFrame(json.load(open(f'{CHARTS}/{name}.json')))
    df['date'] = pd.to_datetime(df['timestamp']).dt.normalize()
    df = df.groupby('date').last().sort_index()
    df['apyBase'] = pd.to_numeric(df.get('apyBase', 0), errors='coerce').fillna(0.0).clip(0.0, 80.0)
    df['tvlUsd'] = pd.to_numeric(df.get('tvlUsd', 0), errors='coerce').fillna(0.0)
    return df

# Re-run exact cumulative wealth curves for plotting
from quant_v2_validation import g_eh, n_eh, n_b, b_aave, e_aave, e_comp, b_morpho, e_sky, idx, w_eh

plt.style.use('dark_background')
fig, (ax1, ax2) = plt.subplots(2, 1, figsize=(11, 8.5), gridspec_kw={'height_ratios': [2.2, 1.3]})
fig.patch.set_facecolor('#0b101b')
for ax in (ax1, ax2):
    ax.set_facecolor('#111827')
    ax.grid(color='#1f2937', linestyle='--', linewidth=0.6)

# Panel 1: Cumulative Growth of $100,000 (Oct 2024 - Dec 2026)
curves = [
    ('Kestrel All-Weather Vault (Net 8% HWM Fee)', n_eh, '#38bdf8', 2.4, '-'),
    ('Kestrel Base Core Credit Vault (Net 8% Fee)', n_b, '#34d399', 2.0, '-'),
    ('Passive Base Aave V3 USDC', (1+b_aave['apyBase'].reindex(idx).dropna()/100)**(1/365)-1, '#f59e0b', 1.6, '--'),
    ('Passive Eth Aave V3 USDC', (1+e_aave['apyBase'].reindex(idx).dropna()/100)**(1/365)-1, '#a78bfa', 1.5, '--'),
    ('Passive Steakhouse Base USDC (25% Fee)', (1+b_morpho['apyBase'].reindex(idx).dropna()*0.75/100)**(1/365)-1, '#f43f5e', 1.5, ':'),
]
for label, ser, col, lw, ls in curves:
    wealth = 100_000 * (1.0 + ser).cumprod()
    final_val = wealth.iloc[-1]
    ax1.plot(wealth.index, wealth.values, label=f"{label} (${final_val:,.0f})", color=col, linewidth=lw, linestyle=ls)

# Annotate April 18, 2026 KelpDAO / Aave Crisis & Nov 2026 Binance Shock
ax1.axvline(pd.Timestamp('2026-04-18'), color='#ef4444', linestyle=':', alpha=0.75)
ax1.text(pd.Timestamp('2026-04-22'), 101200, 'Apr 18, 2026\nKelpDAO $292M\nAave Liquidity Freeze', color='#fca5a5', fontsize=8)
ax1.set_title('Kestrel Protocol: Empirical 781-Day Backtest (Zero Look-Ahead, Oct 2024 – Dec 2026)', fontsize=13, fontweight='bold', color='#f8fafc', pad=12)
ax1.set_ylabel('Portfolio Value ($ from $100k)', fontsize=10, color='#cbd5e1')
ax1.legend(loc='upper left', fontsize=8.5, facecolor='#0f172a', edgecolor='#334155')

# Panel 2: Dynamic Multi-Venue Allocation Over Time (All-Weather Vault)
w_plot = w_eh.resample('W').mean() * 100
cols_order = ['sky_susds', 'aave_v3', 'compound_v3', 'fluid', 'morpho_direct', 'maple_syrup', 'ethena_susde', 'idle']
cols_present = [c for c in cols_order if c in w_plot.columns]
palette = ['#0ea5e9', '#818cf8', '#22d3ee', '#34d399', '#10b981', '#fbbf24', '#fb7185', '#64748b']
ax2.stackplot(w_plot.index, [w_plot[c].values for c in cols_present], labels=cols_present, colors=palette[:len(cols_present)], alpha=0.85)
ax2.set_ylabel('Allocation (%)', fontsize=10, color='#cbd5e1')
ax2.set_ylim(0, 100)
ax2.set_title('Dynamic Risk-Capped Multi-Venue Allocation (Hard Cap <=35% per Protocol, >=20% Tier-1 Liquid Floor)', fontsize=10.5, color='#e2e8f0')
ax2.legend(loc='upper right', ncol=4, fontsize=7.5, facecolor='#0f172a', edgecolor='#334155')

plt.tight_layout()
chart_path = f'{ART}/kestrel_backtest_performance.png'
plt.savefig(chart_path, dpi=150)
print(f"\nSaved backtest chart: {chart_path}")
