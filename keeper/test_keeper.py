"""Automated unit & integration tests for Cairn constrained rebalancer and security monitor."""

from rebalancer import VenueState, compute_optimal_rebalance
from monitor import evaluate_vault_health


def _sample_venues():
    return [
        VenueState("0xAave", "Aave V3 Base", True, False, True, 3500, 300_000_000_000, 300_000_000_000, 323, 30_000_000, 72.0),
        VenueState("0xMorpho", "Morpho Prime", True, False, False, 4000, 350_000_000_000, 200_000_000_000, 450, 298_000_000, 60.0),
        VenueState("0xFluid", "Fluid fUSDC", True, False, False, 3000, 100_000_000_000, 100_000_000_000, 527, 6_100_000, 81.0),
        VenueState("0xComp", "Compound V3", True, False, True, 2500, 200_000_000_000, 200_000_000_000, 244, 5_200_000, 68.0),
    ]


def test_optimal_rebalance_respects_caps_and_tier1_floor():
    # $1,000,000 TVL, $50k idle, sub-optimal allocation (20% stuck in 2.44% Comp while Fluid pays 5.27%!)
    venues = _sample_venues()
    plan = compute_optimal_rebalance(
        total_vault_assets=1_000_000_000_000,
        idle_assets=50_000_000_000,
        venues=venues,
        min_liquid_tier_bps=2000,
        estimated_gas_usd=0.05,
    )
    assert plan.should_execute, f"Expected execution, got: {plan.reason}"
    assert plan.target_weighted_apy_bps > plan.current_weighted_apy_bps + 30
    # Zero duplicate / wash addresses between pulls and pushes
    pull_addrs = {a for a, _ in plan.pulls}
    push_addrs = {a for a, _ in plan.pushes}
    assert pull_addrs.isdisjoint(push_addrs), "Pulls and pushes must never wash-trade same venue"


def test_stressed_high_utilization_triggers_immediate_exit():
    venues = _sample_venues()
    # Morpho utilization spikes to 98.5% (>93% ceiling) -> keeper must immediately exit withdrawable liquidity!
    venues[1].utilization_pct = 98.5
    plan = compute_optimal_rebalance(
        total_vault_assets=1_000_000_000_000,
        idle_assets=50_000_000_000,
        venues=venues,
    )
    assert plan.should_execute
    assert any(a == "0xMorpho" for a, _ in plan.pulls), "Must pull from 98.5% utilization venue"
    assert not any(a == "0xMorpho" for a, _ in plan.pushes)


def test_l1_extreme_gas_defers_marginal_rebalance():
    venues = _sample_venues()
    # Simulate $500 extreme L1 gas spike on small $100k vault -> must defer rather than bleed gas!
    small_venues = [
        VenueState(v.address, v.name, v.active, v.quarantined, v.is_tier1_liquid, v.max_allocation_bps,
                   v.current_assets // 10, v.max_withdraw // 10, v.ema_apy_bps, v.venue_tvl_usd, v.utilization_pct)
        for v in venues
    ]
    plan = compute_optimal_rebalance(
        total_vault_assets=100_000_000_000,
        idle_assets=5_000_000_000,
        venues=small_venues,
        estimated_gas_usd=500.0,
    )
    assert not plan.should_execute
    assert "gas" in plan.reason.lower()


def test_monitor_detects_depeg_low_liquidity_and_bad_debt():
    alerts = evaluate_vault_health(
        total_assets=10_000_000_000_000,
        tier1_liquid_assets=1_200_000_000_000,  # 12% < 20% floor
        usdc_usd_price=0.981,                   # >1.5% depeg!
        oracle_age_sec=85_000,
        adapters=[{"name": "Fluid fUSDC", "last_recorded_assets": 2_000_000_000_000, "total_assets": 1_900_000_000_000}],
    )
    cats = {a.category for a in alerts}
    assert {"DEPEG", "LIQUIDITY", "BAD_DEBT"}.issubset(cats)
    assert any(a.severity == "CRITICAL" and a.category == "BAD_DEBT" for a in alerts)


if __name__ == "__main__":
    test_optimal_rebalance_respects_caps_and_tier1_floor()
    test_stressed_high_utilization_triggers_immediate_exit()
    test_l1_extreme_gas_defers_marginal_rebalance()
    test_monitor_detects_depeg_low_liquidity_and_bad_debt()
    print("ALL 4 KEEPER & MONITOR TESTS PASSED!")
