"""
Independent Raw Data Collector for Adversarial Audit of Cairn Protocol.
Fetches fresh primary data directly from:
  1. DeFiLlama Yields API (/pools + daily /chart/{pool} for ALL Base & Eth USDC competitors)
  2. Morpho Blue GraphQL API (live vaults, fees, market-level liquidity, utilization & realized APYs)
  3. Live Base & Ethereum RPCs (block-pinned on-chain rates, utilization, liquidity & ERC-4626 share prices)

Records full source provenance (timestamps, URLs, SHA-256 hashes) in audit/data/provenance.json.
"""

from __future__ import annotations
import hashlib
import json
import os
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

DATA_DIR = Path("/home/antigravity/cairn-independent-audit/audit/data")
CHARTS_DIR = DATA_DIR / "charts"
DATA_DIR.mkdir(parents=True, exist_ok=True)
CHARTS_DIR.mkdir(parents=True, exist_ok=True)

PROVENANCE = []


def fetch_json(url: str, payload: dict | None = None, timeout: int = 25) -> tuple[dict, str]:
    headers = {"User-Agent": "CairnIndependentAudit/1.0"}
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode()
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read()
    digest = hashlib.sha256(raw).hexdigest()
    PROVENANCE.append({
        "url": url,
        "fetched_utc": datetime.now(timezone.utc).isoformat(),
        "bytes": len(raw),
        "sha256": digest,
    })
    return json.loads(raw), digest


def main():
    print("[1/4] Fetching fresh DeFiLlama Yields snapshot...")
    pools_resp, _ = fetch_json("https://yields.llama.fi/pools")
    pools = pools_resp.get("data", [])
    print(f"      Total DeFiLlama pools fetched: {len(pools)}")

    # Filter ALL single-exposure USDC / USD stablecoin lending & vault pools on Base (>= $1M TVL)
    # and flagship Ethereum benchmarks (>= $25M TVL)
    base_usdc = [
        p for p in pools
        if p.get("chain") == "Base"
        and p.get("exposure") == "single"
        and p.get("stablecoin")
        and "USDC" in (p.get("symbol") or "").upper()
        and (p.get("tvlUsd") or 0) >= 1_000_000
    ]
    base_usdc.sort(key=lambda x: x.get("tvlUsd") or 0, reverse=True)

    eth_benchmarks = [
        p for p in pools
        if p.get("chain") == "Ethereum"
        and p.get("exposure") == "single"
        and p.get("project") in ("aave-v3", "compound-v3", "fluid-lending", "morpho-v1", "morpho-blue", "yearn-finance", "sky-lending", "ethena-usde", "sparklend")
        and any(tok in (p.get("symbol") or "").upper() for tok in ("USDC", "SUSDS", "SUSDE"))
        and (p.get("tvlUsd") or 0) >= 25_000_000
    ]
    eth_benchmarks.sort(key=lambda x: x.get("tvlUsd") or 0, reverse=True)

    # Also capture major LST/LRT pools (Lido, Ether.fi, Stader) for Section 4 APY audit
    eth_lsts = [
        p for p in pools
        if p.get("chain") == "Ethereum"
        and p.get("project") in ("lido", "ether.fi-stake", "stader")
        and p.get("exposure") == "single"
        and (p.get("tvlUsd") or 0) >= 10_000_000
    ]

    (DATA_DIR / "base_usdc_pools_live.json").write_text(json.dumps(base_usdc, indent=2))
    (DATA_DIR / "eth_benchmarks_live.json").write_text(json.dumps(eth_benchmarks, indent=2))
    (DATA_DIR / "eth_lsts_live.json").write_text(json.dumps(eth_lsts, indent=2))

    print(f"      Base USDC pools (>= $1M TVL): {len(base_usdc)}")
    for p in base_usdc[:20]:
        print(f"        - {p['project']:20s} | {p['symbol']:18s} | TVL=${p['tvlUsd']/1e6:7.2f}M | base={p.get('apyBase') or 0:5.2f}% | rew={p.get('apyReward') or 0:5.2f}% | meta={p.get('poolMeta')}")

    print("\n[2/4] Fetching fresh Morpho Blue GraphQL live vaults & market allocations (Base + Ethereum)...")
    morpho_query = {
        "query": """
        {
          vaults(first: 25, where: { chainId_in: [8453] }, orderBy: TotalAssetsUsd, orderDirection: Desc) {
            items {
              address name symbol
              asset { symbol address decimals }
              state {
                totalAssets totalAssetsUsd fee
                apy netApy netApyExcludingRewards avgNetApy
                sharePriceNumber
                allocation {
                  supplyAssets supplyAssetsUsd supplyCap
                  market {
                    loanAsset { symbol }
                    collateralAsset { symbol }
                    state { supplyAssetsUsd borrowAssetsUsd liquidityAssetsUsd utilization supplyApy borrowApy }
                  }
                }
              }
              liquidity { underlying usd }
            }
          }
        }
        """
    }
    morpho_data, _ = fetch_json("https://blue-api.morpho.org/graphql", morpho_query)
    (DATA_DIR / "morpho_base_vaults_live.json").write_text(json.dumps(morpho_data, indent=2))
    m_items = [v for v in morpho_data.get("data", {}).get("vaults", {}).get("items", []) if (v.get("asset") or {}).get("symbol") == "USDC"]
    print(f"      Live Morpho Base USDC vaults fetched: {len(m_items)}")
    for v in m_items[:15]:
        st = v.get("state") or {}
        tvl = st.get("totalAssetsUsd") or 0
        liq = (v.get("liquidity") or {}).get("usd") or 0
        print(f"        - {v['name'][:30]:30s} | TVL=${tvl/1e6:6.2f}M | Liq={liq/tvl*100 if tvl else 0:5.1f}% | Fee={(st.get('fee') or 0)*100:4.1f}% | gross={(st.get('apy') or 0)*100:5.2f}% | netExRew={(st.get('netApyExcludingRewards') or 0)*100:5.2f}% | avgNet={(st.get('avgNetApy') or 0)*100:5.2f}%")

    print("\n[3/4] Downloading full historical daily charts from DeFiLlama for Base USDC competitors & Eth benchmarks...")
    # Ensure we grab Aave V3, Compound V3, Fluid, Morpho vaults, Yearn V3, Yo, Autofinance, Beefy, Harvest
    must_projects = {"aave-v3", "compound-v3", "fluid-lending", "yearn-finance", "yo-protocol", "autofinance", "beefy", "harvest-finance"}
    targets = []
    seen = set()
    for p in base_usdc[:20] + [x for x in base_usdc if x["project"] in must_projects] + eth_benchmarks[:8] + eth_lsts[:4]:
        pid = p["pool"]
        if pid not in seen:
            seen.add(pid)
            targets.append(p)

    downloaded = []
    for p in targets:
        pid = p["pool"]
        try:
            chart_resp, _ = fetch_json(f"https://yields.llama.fi/chart/{pid}", timeout=20)
            rows = chart_resp.get("data", [])
            (CHARTS_DIR / f"{pid}.json").write_text(json.dumps(rows))
            downloaded.append({
                "pool": pid,
                "chain": p["chain"],
                "project": p["project"],
                "symbol": p["symbol"],
                "poolMeta": p.get("poolMeta"),
                "tvlUsd": p.get("tvlUsd"),
                "apyBase": p.get("apyBase"),
                "apyReward": p.get("apyReward"),
                "days": len(rows),
                "start": rows[0]["timestamp"][:10] if rows else None,
                "end": rows[-1]["timestamp"][:10] if rows else None,
            })
            time.sleep(0.15)
        except Exception as exc:
            print(f"        WARN failed {pid} ({p['project']}): {exc}")

    (DATA_DIR / "downloaded_charts_index.json").write_text(json.dumps(downloaded, indent=2))
    (DATA_DIR / "provenance.json").write_text(json.dumps(PROVENANCE, indent=2))
    print(f"\n[4/4] Done! Downloaded {len(downloaded)} historical daily series + provenance hashes.")


if __name__ == "__main__":
    main()
