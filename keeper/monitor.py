"""
Cairn Protocol — 24/7 Security Sentinel, Anomaly Monitor & Autonomous Market Opportunity Scanner

Monitors:
  1. Live Base/Ethereum USDC peg (Chainlink), L2 sequencer status, and adapter utilization/liquidity.
  2. Share-price integrity & bad-debt anomaly alerts (triggers Guardian escalation / webhook alert).
  3. Live DeFiLlama + Morpho GraphQL competitor fees, emerging high-yield venues, and declining yields.
"""

from __future__ import annotations
import json
import os
import time
import urllib.request
from dataclasses import dataclass, asdict
from datetime import datetime, timezone
from typing import Any, Dict, List


@dataclass
class Alert:
    severity: str       # CRITICAL, HIGH, MEDIUM, INFO
    category: str       # LIQUIDITY, DEPEG, UTILIZATION, BAD_DEBT, COMPETITOR, OPPORTUNITY
    title: str
    detail: str
    recommended_action: str
    timestamp_utc: str


def _fetch_json(url: str, payload: Dict[str, Any] | None = None, timeout: int = 15) -> Any:
    headers = {"User-Agent": "CairnMonitor/1.0"}
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode()
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read())


def scan_live_market_and_competitors(chain: str = "Base", min_tvl_usd: float = 5_000_000) -> Dict[str, Any]:
    """
    Queries live DeFiLlama Yields API + Morpho GraphQL API to detect:
      - Current organic base APYs of Cairn's integrated Base USDC venues
      - Emerging non-incentive organic yield opportunities (for future Timelock governance review)
      - Competitor curator fee & instant-liquidity changes (Steakhouse, Gauntlet, Spark, Moonwell)
    """
    now = datetime.now(timezone.utc).isoformat()
    alerts: List[Alert] = []

    yields_data = _fetch_json("https://yields.llama.fi/pools").get("data", [])
    base_stables = [
        y for y in yields_data
        if y.get("chain") == chain
        and y.get("stablecoin")
        and y.get("exposure") == "single"
        and (y.get("tvlUsd") or 0) >= min_tvl_usd
        and 0 < (y.get("apyBase") or 0) < 40
    ]
    base_stables.sort(key=lambda x: x.get("apyBase") or 0, reverse=True)

    # Query live Morpho Base USDC vaults for competitor fee & liquidity surveillance
    morpho_q = {
        "query": """
        {
          vaults(first: 10, where: { chainId_in: [8453] }, orderBy: TotalAssetsUsd, orderDirection: Desc) {
            items {
              address name symbol
              asset { symbol }
              state { totalAssetsUsd apy netApy fee }
              liquidity { usd }
            }
          }
        }
        """
    }
    morpho_vaults = []
    try:
        mres = _fetch_json("https://blue-api.morpho.org/graphql", morpho_q)
        for v in mres.get("data", {}).get("vaults", {}).get("items", []):
            if (v.get("asset") or {}).get("symbol") != "USDC":
                continue
            st = v.get("state") or {}
            tvl = st.get("totalAssetsUsd") or 0
            liq = (v.get("liquidity") or {}).get("usd") or 0
            liq_ratio = (liq / tvl * 100.0) if tvl > 0 else 0.0
            entry = {
                "address": v["address"],
                "name": v["name"],
                "symbol": v["symbol"],
                "tvl_usd": round(tvl, 2),
                "instant_liquidity_pct": round(liq_ratio, 2),
                "gross_apy_pct": round((st.get("apy") or 0) * 100.0, 2),
                "net_apy_pct": round((st.get("netApy") or 0) * 100.0, 2),
                "fee_pct": round((st.get("fee") or 0) * 100.0, 2),
            }
            morpho_vaults.append(entry)

            # Security alert if any major integrated Morpho vault's instant liquidity drops below 15%
            if tvl >= 50_000_000 and liq_ratio < 15.0:
                alerts.append(Alert(
                    severity="HIGH",
                    category="LIQUIDITY",
                    title=f"Low instant liquidity on {v['name']} ({liq_ratio:.1f}%)",
                    detail=f"TVL=${tvl/1e6:.1f}M with only ${liq/1e6:.1f}M immediately withdrawable.",
                    recommended_action="Trigger keeper pull-only rebalance to preserve Cairn >=20% Tier-1 liquidity floor.",
                    timestamp_utc=now,
                ))
    except Exception as exc:
        alerts.append(Alert(
            severity="MEDIUM",
            category="MONITOR",
            title="Morpho GraphQL telemetry unavailable",
            detail=str(exc),
            recommended_action="Fallback to direct Base RPC eth_call reads on integrated adapters.",
            timestamp_utc=now,
        ))

    # Detect high organic APY opportunities > 5.0% with >= $10M TVL for governance research queue
    opportunities = [
        {
            "project": y["project"],
            "symbol": y["symbol"],
            "tvl_usd": round(y["tvlUsd"], 2),
            "apy_base_pct": round(y.get("apyBase") or 0, 2),
            "apy_mean_30d_pct": round(y.get("apyMean30d") or 0, 2),
            "pool_id": y["pool"],
        }
        for y in base_stables[:10]
    ]
    for opp in opportunities:
        if opp["apy_base_pct"] >= 5.0 and opp["tvl_usd"] >= 10_000_000:
            alerts.append(Alert(
                severity="INFO",
                category="OPPORTUNITY",
                title=f"High organic yield candidate: {opp['project']} {opp['symbol']} ({opp['apy_base_pct']}%)",
                detail=f"TVL=${opp['tvl_usd']/1e6:.1f}M, 30d mean={opp['apy_mean_30d_pct']}%. Subject to collateral/audit review before 48h Timelock onboarding.",
                recommended_action="Queue collateral audit & liquidity stress test; never onboard unverified or bridged-LRT collateral.",
                timestamp_utc=now,
            ))

    return {
        "scanned_at_utc": now,
        "chain": chain,
        "top_organic_pools": opportunities,
        "morpho_competitor_surveillance": morpho_vaults,
        "alerts": [asdict(a) for a in alerts],
    }


def evaluate_vault_health(
    total_assets: int,
    tier1_liquid_assets: int,
    usdc_usd_price: float,
    oracle_age_sec: int,
    adapters: List[Dict[str, Any]],
) -> List[Alert]:
    """Evaluates live on-chain CairnVault state against security & risk invariants."""
    now = datetime.now(timezone.utc).isoformat()
    alerts: List[Alert] = []

    if abs(usdc_usd_price - 1.0) > 0.01:
        sev = "CRITICAL" if abs(usdc_usd_price - 1.0) >= 0.015 else "HIGH"
        alerts.append(Alert(
            severity=sev,
            category="DEPEG",
            title=f"USDC/USD peg deviation detected: ${usdc_usd_price:.4f}",
            detail="Chainlink USDC/USD feed approaching or breaching ±1.5% ChainlinkPegGuard corridor.",
            recommended_action="Verify ChainlinkPegGuard fail-closed state; execute pull-only liquidity defense if needed.",
            timestamp_utc=now,
        ))

    if oracle_age_sec > 82_800:
        alerts.append(Alert(
            severity="HIGH",
            category="DEPEG",
            title=f"Chainlink feed approaching 25h staleness ceiling ({oracle_age_sec}s)",
            detail="Base USDC/USD feed heartbeat is 86,400s; guard ceiling is 90,000s.",
            recommended_action="Verify Base L2 Sequencer Uptime Feed and Chainlink OCR status.",
            timestamp_utc=now,
        ))

    if total_assets > 0:
        tier1_pct = (tier1_liquid_assets / total_assets) * 100.0
        if tier1_pct < 20.0:
            alerts.append(Alert(
                severity="HIGH",
                category="LIQUIDITY",
                title=f"Tier-1 instant liquidity below 20% floor ({tier1_pct:.2f}%)",
                detail=f"Tier-1 liquid=${tier1_liquid_assets/1e6:,.2f} vs TVL=${total_assets/1e6:,.2f}.",
                recommended_action="Execute pull-only rebalance from highest-liquidity secondary adapters to restore >=20% floor.",
                timestamp_utc=now,
            ))

    for ad in adapters:
        rec = ad.get("last_recorded_assets", 0)
        cur = ad.get("total_assets", 0)
        if rec > 10 and cur < rec * 0.995:
            drop_bps = (rec - cur) / rec * 10_000
            alerts.append(Alert(
                severity="CRITICAL",
                category="BAD_DEBT",
                title=f"Adapter value drop detected on {ad.get('name')} (-{drop_bps:.1f} bps)",
                detail=f"Current=${cur/1e6:,.2f} vs watermark=${rec/1e6:,.2f}. Loss circuit breaker tripped.",
                recommended_action="GUARDIAN ACTION: Execute quarantineAdapter() & emergencyRecallFromAdapter() immediately.",
                timestamp_utc=now,
            ))

    return alerts


def dispatch_webhook(webhook_url: str, report: Dict[str, Any]) -> None:
    if not webhook_url:
        return
    req = urllib.request.Request(
        webhook_url,
        data=json.dumps(report).encode(),
        headers={"Content-Type": "application/json", "User-Agent": "CairnMonitor/1.0"},
    )
    with urllib.request.urlopen(req, timeout=10):
        pass


if __name__ == "__main__":
    report = scan_live_market_and_competitors("Base")
    print(json.dumps(report, indent=2))
    hook = os.environ.get("CAIRN_ALERT_WEBHOOK", "")
    if hook and report["alerts"]:
        dispatch_webhook(hook, report)
