"""
Cairn Protocol — Constrained Autonomous Yield Rebalancer (Keeper Service)

Strictly non-custodial automation: the keeper holds ONLY `ALLOCATOR_ROLE`, which is
mathematically bounded on-chain by CairnVault:
  - Can ONLY move funds between timelock-whitelisted adapters
  - Strictly bounded by per-adapter `maxAllocationBps` (<=50% immutable ceiling)
  - Strictly bounded by Tier-1 instant liquidity floor (`minLiquidTierBps` >= 20%)
  - Strictly bounded by rebalance cooldown (`minRebalanceInterval`) & slippage invariant
  - Automatically fails closed on Chainlink USDC/USD depeg, stale feed, Base sequencer outage,
    or per-adapter loss circuit breaker.
"""

from __future__ import annotations
from dataclasses import dataclass
from typing import Dict, List, Tuple


BPS = 10_000


@dataclass
class VenueState:
    address: str
    name: str
    active: bool
    quarantined: bool
    is_tier1_liquid: bool
    max_allocation_bps: int
    current_assets: int          # USDC micro-units (6 decimals)
    max_withdraw: int            # Current immediately withdrawable liquidity
    ema_apy_bps: int             # Strictly lagged trailing EMA APY in bps (no look-ahead)
    venue_tvl_usd: float         # External venue total TVL for liquidity-depth capping
    utilization_pct: float       # Current venue utilization (0-100%)


@dataclass
class RebalancePlan:
    should_execute: bool
    reason: str
    pulls: List[Tuple[str, int]]
    pushes: List[Tuple[str, int]]
    current_weighted_apy_bps: float
    target_weighted_apy_bps: float
    expected_annual_gain_usd: float
    estimated_gas_usd: float


def compute_optimal_rebalance(
    total_vault_assets: int,
    idle_assets: int,
    venues: List[VenueState],
    min_liquid_tier_bps: int = 2_000,
    dust_idle_bps: int = 100,
    min_spread_bps: int = 30,
    max_utilization_pct: float = 93.0,
    max_venue_tvl_share: float = 0.25,
    estimated_gas_usd: float = 0.05,
    gas_payback_days: int = 7,
    gas_safety_multiplier: float = 5.0,
) -> RebalancePlan:
    """
    Computes a deterministic, risk-constrained rebalance plan maximizing net lagged APY
    subject to on-chain hard caps, Tier-1 instant liquidity floor, utilization ceiling,
    and gas-cost hurdle (`expected gain over gas_payback_days > gas_safety_multiplier * gas`).
    """
    if total_vault_assets <= 0:
        return RebalancePlan(False, "Vault empty", [], [], 0.0, 0.0, 0.0, estimated_gas_usd)

    tvl_usd = total_vault_assets / 1e6

    # 1. Identify eligible venues and effective caps (min of on-chain cap & external TVL depth cap)
    eligible: Dict[str, VenueState] = {}
    eff_cap_assets: Dict[str, int] = {}
    must_exit: List[str] = []

    for v in venues:
        is_stressed = (not v.active) or v.quarantined or (v.utilization_pct > max_utilization_pct)
        if is_stressed:
            if v.current_assets > 0 and v.max_withdraw > 0:
                must_exit.append(v.address)
            continue

        onchain_cap = (total_vault_assets * v.max_allocation_bps) // BPS
        depth_cap = int(v.venue_tvl_usd * max_venue_tvl_share * 1e6)
        cap = min(onchain_cap, depth_cap)
        if cap > 0:
            eligible[v.address] = v
            eff_cap_assets[v.address] = cap

    # 2. Target allocation: dust idle + Tier-1 yield-bearing liquidity floor + greedy highest-APY fill
    target_idle = (total_vault_assets * dust_idle_bps) // BPS
    rem_deploy = max(0, total_vault_assets - target_idle)
    target_alloc: Dict[str, int] = {v.address: 0 for v in venues}

    # Step 2A: Guarantee Tier-1 instant liquidity floor across highest-APY Tier-1 venues
    required_tier1 = (total_vault_assets * min_liquid_tier_bps) // BPS
    tier1_needed = max(0, required_tier1 - target_idle)
    tier1_sorted = sorted(
        [v for v in eligible.values() if v.is_tier1_liquid],
        key=lambda x: x.ema_apy_bps,
        reverse=True,
    )
    for v in tier1_sorted:
        if tier1_needed <= 0 or rem_deploy <= 0:
            break
        alloc = min(tier1_needed, eff_cap_assets[v.address], rem_deploy)
        target_alloc[v.address] += alloc
        tier1_needed -= alloc
        rem_deploy -= alloc

    # Step 2B: Allocate remaining capital greedily into highest lagged-EMA APY eligible venues
    for v in sorted(eligible.values(), key=lambda x: x.ema_apy_bps, reverse=True):
        if rem_deploy <= 0:
            break
        room = eff_cap_assets[v.address] - target_alloc[v.address]
        if room <= 0:
            continue
        alloc = min(rem_deploy, room)
        target_alloc[v.address] += alloc
        rem_deploy -= alloc

    # 3. Compute pulls and pushes (guaranteeing zero duplicate / wash entries!)
    pulls: List[Tuple[str, int]] = []
    pushes: List[Tuple[str, int]] = []
    min_delta = max(1_000_000, total_vault_assets // 200)  # ignore tiny <0.5% / <$1 churn

    for v in venues:
        tgt = target_alloc[v.address]
        if v.current_assets > tgt:
            diff = v.current_assets - tgt
            if v.address in must_exit or diff >= min_delta:
                pull_amt = min(diff, v.max_withdraw)
                if pull_amt > 0:
                    pulls.append((v.address, pull_amt))
        elif tgt > v.current_assets and v.address in eligible:
            diff = tgt - v.current_assets
            if diff >= min_delta:
                pushes.append((v.address, diff))

    # Bound total pushes by available idle + total planned pulls
    available_cash = idle_assets + sum(amt for _, amt in pulls)
    bounded_pushes: List[Tuple[str, int]] = []
    for addr, amt in pushes:
        actual = min(amt, available_cash)
        if actual > 0:
            bounded_pushes.append((addr, actual))
            available_cash -= actual

    if not pulls and not bounded_pushes:
        return RebalancePlan(False, "Allocation already optimal", [], [], 0.0, 0.0, 0.0, estimated_gas_usd)

    # 4. Evaluate expected weighted APY gain & gas hurdle
    cur_apy_bps = sum(v.current_assets * v.ema_apy_bps for v in venues) / total_vault_assets
    # Compute realized post-rebalance balances
    post_bal = {v.address: v.current_assets for v in venues}
    for addr, amt in pulls:
        post_bal[addr] -= amt
    for addr, amt in bounded_pushes:
        post_bal[addr] += amt
    tgt_apy_bps = sum(post_bal[v.address] * v.ema_apy_bps for v in venues) / total_vault_assets

    spread_bps = tgt_apy_bps - cur_apy_bps
    annual_gain_usd = tvl_usd * (spread_bps / BPS)
    payback_window_gain = annual_gain_usd * (gas_payback_days / 365.0)

    if must_exit:
        return RebalancePlan(
            True,
            f"Risk exit triggered for {len(must_exit)} stressed/high-utilization venue(s)",
            pulls,
            bounded_pushes,
            round(cur_apy_bps, 2),
            round(tgt_apy_bps, 2),
            round(annual_gain_usd, 2),
            estimated_gas_usd,
        )

    if spread_bps < min_spread_bps:
        return RebalancePlan(
            False,
            f"Expected spread +{spread_bps:.1f} bps below hysteresis threshold {min_spread_bps} bps",
            [],
            [],
            round(cur_apy_bps, 2),
            round(tgt_apy_bps, 2),
            round(annual_gain_usd, 2),
            estimated_gas_usd,
        )

    if payback_window_gain <= estimated_gas_usd * gas_safety_multiplier:
        return RebalancePlan(
            False,
            f"7d gain (${payback_window_gain:.2f}) <= {gas_safety_multiplier}x gas (${estimated_gas_usd:.2f})",
            [],
            [],
            round(cur_apy_bps, 2),
            round(tgt_apy_bps, 2),
            round(annual_gain_usd, 2),
            estimated_gas_usd,
        )

    return RebalancePlan(
        True,
        f"Optimal rebalance: +{spread_bps:.1f} bps (+${annual_gain_usd:,.0f}/yr projected)",
        pulls,
        bounded_pushes,
        round(cur_apy_bps, 2),
        round(tgt_apy_bps, 2),
        round(annual_gain_usd, 2),
        estimated_gas_usd,
    )
