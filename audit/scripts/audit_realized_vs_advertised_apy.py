"""
Section 4 Independent Investigation: Realized On-Chain APY vs Advertised APY
Queries live archive state on Ethereum Mainnet (chain 1) and Base Mainnet (chain 8453)
at exact historical blocks (T, T-1d, T-7d, T-30d, T-90d) to compute TRUE realized on-chain
annualized yield directly from share-price / exchange-rate / liquidityIndex growth, and compares
against spot rates, Morpho GraphQL, Lido SMA API, and DeFiLlama advertised APYs.
"""

from __future__ import annotations
import json
import math
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ETH_RPC = "https://eth.drpc.org"
BASE_RPC = "https://base.drpc.org"
OUT_PATH = Path("/home/antigravity/cairn-independent-audit/audit/data/realized_vs_advertised_apy.json")


def rpc(url: str, method: str, params: list):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    urls = [url]
    if "base.drpc.org" in url:
        urls.append("https://base-rpc.publicnode.com")
    last_err = None
    for u in urls:
        try:
            req = urllib.request.Request(u, data=body, headers={"Content-Type": "application/json", "User-Agent": "CairnAudit/1.0"})
            with urllib.request.urlopen(req, timeout=20) as resp:
                res = json.loads(resp.read())
            if "error" in res:
                last_err = RuntimeError(f"RPC error {method}: {res['error']}")
                continue
            return res["result"]
        except Exception as e:
            last_err = e
    raise last_err


def eth_call_uint(url: str, to: str, data: str, block_tag: str = "latest", word_idx: int = 0) -> int:
    raw = rpc(url, "eth_call", [{"to": to, "data": data}, block_tag])
    h = raw[2:]
    word = h[word_idx * 64 : (word_idx + 1) * 64]
    return int(word, 16)


def get_block_ts(url: str, block_num: int) -> int:
    b = rpc(url, "eth_getBlockByNumber", [hex(block_num), False])
    return int(b["timestamp"], 16)


def find_block_by_timestamp(url: str, head_bn: int, head_ts: int, target_ts: int, sec_per_block_est: float) -> tuple[int, int]:
    """Robust bracketed binary search locating exact block within +-120s of target_ts even across block-time upgrades."""
    lo = max(1, int(head_bn - (head_ts - target_ts) / 0.15))
    hi = head_bn
    guess = max(lo, int(head_bn - (head_ts - target_ts) / sec_per_block_est))
    ts = get_block_ts(url, guess)
    if abs(ts - target_ts) <= 120:
        return guess, ts
    if ts < target_ts:
        lo = guess
    else:
        hi = guess
    for _ in range(18):
        mid = (lo + hi) // 2
        ts = get_block_ts(url, mid)
        if abs(ts - target_ts) <= 120 or hi - lo <= 10:
            return mid, ts
        if ts < target_ts:
            lo = mid
        else:
            hi = mid
    return (lo + hi) // 2, ts


def annualized_pct(r_now: int, r_old: int, dt_sec: int) -> float | None:
    if r_old <= 0 or r_now <= 0 or dt_sec <= 0:
        return None
    ratio = r_now / r_old
    return ((ratio ** (365.0 * 86400.0 / dt_sec)) - 1.0) * 100.0


def fetch_json_optional(url: str) -> dict | None:
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "CairnAudit/1.0"})
        with urllib.request.urlopen(req, timeout=12) as resp:
            return json.loads(resp.read())
    except Exception:
        return None


def main():
    eth_head = int(rpc(ETH_RPC, "eth_blockNumber", []), 16)
    base_head = int(rpc(BASE_RPC, "eth_blockNumber", []), 16)
    eth_ts = get_block_ts(ETH_RPC, eth_head)
    base_ts = get_block_ts(BASE_RPC, base_head)
    print(f"Ethereum head: {eth_head} ({datetime.fromtimestamp(eth_ts, tz=timezone.utc).isoformat()})")
    print(f"Base head    : {base_head} ({datetime.fromtimestamp(base_ts, tz=timezone.utc).isoformat()})")

    # Exact timestamp windows (1d, 7d, 30d, 90d) resolved via iterative timestamp lookup
    # Note: Base Mainnet runs ~0.2s blocks in 2026 (~432,000 blocks/day)!
    windows_sec = {"1d": 86400, "7d": 7 * 86400, "30d": 30 * 86400, "90d": 90 * 86400}

    eth_blocks = {"now": (eth_head, eth_ts)}
    for k, dt in windows_sec.items():
        eth_blocks[k] = find_block_by_timestamp(ETH_RPC, eth_head, eth_ts, eth_ts - dt, 12.0)

    base_blocks = {"now": (base_head, base_ts)}
    for k, dt in windows_sec.items():
        bn, ts = find_block_by_timestamp(BASE_RPC, base_head, base_ts, base_ts - dt, 0.2)
        base_blocks[k] = (bn, ts)
        print(f"  Base {k:3s}: block {bn} (actual dt = {(base_ts - ts)/86400:.3f} days)")

    # Load DeFiLlama live snapshot for comparison
    dl_base = json.load(open("/home/antigravity/cairn-independent-audit/audit/data/base_usdc_pools_live.json"))
    dl_lst = json.load(open("/home/antigravity/cairn-independent-audit/audit/data/eth_lsts_live.json"))
    dl_eth = json.load(open("/home/antigravity/cairn-independent-audit/audit/data/eth_benchmarks_live.json"))
    morpho_live = json.load(open("/home/antigravity/cairn-independent-audit/audit/data/morpho_base_vaults_live.json"))
    morpho_by_addr = {
        v["address"].lower(): v
        for v in morpho_live.get("data", {}).get("vaults", {}).get("items", [])
    }

    # Fetch Lido official API APR (7d SMA & last)
    lido_sma = fetch_json_optional("https://eth-api.lido.fi/v1/protocol/steth/apr/sma")
    lido_last = fetch_json_optional("https://eth-api.lido.fi/v1/protocol/steth/apr/last")

    # Selectors:
    # wstETH.stEthPerToken() = 0x035faf82
    # weETH.getRate() = 0x679aefce
    # ETHx StaderStakePoolsManager.getExchangeRate() on 0xcf5EA1b38380f6aF39068375516Daf40Ed70D299 -> 0xe6aa216c
    # ERC4626.convertToAssets(uint256): 0x07a2d13a + pad32(amount)
    # Aave V3 Pool.getReserveData(address): 0x35ea6a75 + pad32(asset) -> word 1 = liquidityIndex, word 2 = currentLiquidityRate
    SEL_CONVERT_1E24 = "0x07a2d13a" + f"{10**24:064x}"
    SEL_CONVERT_1E12 = "0x07a2d13a" + f"{10**12:064x}"
    SEL_AAVE_BASE_USDC = "0x35ea6a75" + "000000000000000000000000833589fcd6edb6e08f4c7c32d4f71b54bda02913"
    SEL_AAVE_ETH_USDC = "0x35ea6a75" + "000000000000000000000000a0b86991c6218b36c1d19d4a2e9eb0ce3606eb48"
    # Compound V3 Comet.totalsBasic() -> 0x4528d9d7? Simpler: baseSupplyIndex is in getSupplyRate/utilization + balanceOf,
    # or check Comet.totalsBasic() (0xb7d42c1a? Let's query Comet.getUtilization()=0x7eb71131 & getSupplyRate(uint256)=0xd955759d)

    targets = [
        {
            "protocol": "Lido (wstETH)",
            "chain": "Ethereum",
            "address": "0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0",
            "rpc": ETH_RPC,
            "blocks": eth_blocks,
            "calldata": "0x035faf82",
            "word_idx": 0,
            "method_desc": "wstETH.stEthPerToken()",
            "advertised_note": f"Lido API 7d SMA={lido_sma['data']['smaApr']:.2f}% | last={lido_last['data']['apr']:.2f}%" if lido_sma and lido_last else "Lido API",
            "dl_match": next((x for x in dl_lst if x["project"] == "lido"), None),
        },
        {
            "protocol": "Ether.fi (weETH)",
            "chain": "Ethereum",
            "address": "0xCd5fE23C85820F7B72D0926FC9b05b43E359b7ee",
            "rpc": ETH_RPC,
            "blocks": eth_blocks,
            "calldata": "0x679aefce",
            "word_idx": 0,
            "method_desc": "weETH.getRate()",
            "advertised_note": "DeFiLlama / Ether.fi app (excludes points/EigenLayer/ETHFI campaigns)",
            "dl_match": next((x for x in dl_lst if "ether.fi" in x["project"]), None),
        },
        {
            "protocol": "Stader (ETHx)",
            "chain": "Ethereum",
            "address": "0xcf5EA1b38380f6aF39068375516Daf40Ed70D299",
            "rpc": ETH_RPC,
            "blocks": eth_blocks,
            "calldata": "0xe6aa216c",
            "word_idx": 0,
            "method_desc": "StakePoolsManager.getExchangeRate()",
            "advertised_note": "DeFiLlama / Stader app (organic ETH staking + MEV/EL rewards)",
            "dl_match": next((x for x in dl_lst if x["project"] == "stader"), None),
        },
        {
            "protocol": "Aave V3 Ethereum (USDC)",
            "chain": "Ethereum",
            "address": "0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2",
            "rpc": ETH_RPC,
            "blocks": eth_blocks,
            "calldata": SEL_AAVE_ETH_USDC,
            "word_idx": 1,
            "spot_word_idx": 2,
            "method_desc": "AaveV3Pool.getReserveData(USDC).liquidityIndex",
            "advertised_note": "Spot currentLiquidityRate vs realized liquidityIndex growth",
            "dl_match": next((x for x in dl_eth if x["project"] == "aave-v3" and x["symbol"] == "USDC"), None),
        },
        {
            "protocol": "Aave V3 Base (USDC)",
            "chain": "Base",
            "address": "0xA238Dd80C259a72e81d7e4664a9801593F98d1c5",
            "rpc": BASE_RPC,
            "blocks": base_blocks,
            "calldata": SEL_AAVE_BASE_USDC,
            "word_idx": 1,
            "spot_word_idx": 2,
            "method_desc": "AaveV3Pool.getReserveData(USDC).liquidityIndex",
            "advertised_note": "Spot currentLiquidityRate vs realized liquidityIndex growth",
            "dl_match": next((x for x in dl_base if x["project"] == "aave-v3"), None),
        },
        {
            "protocol": "Morpho Gauntlet Prime Base (gtUSDCp)",
            "chain": "Base",
            "address": "0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61",
            "rpc": BASE_RPC,
            "blocks": base_blocks,
            "calldata": SEL_CONVERT_1E24,
            "word_idx": 0,
            "method_desc": "ERC4626.convertToAssets(1e24)",
            "advertised_note": "Morpho GraphQL spot netApy vs avgNetApy vs on-chain share price",
            "dl_match": next((x for x in dl_base if x["symbol"] == "GTUSDCP"), None),
        },
        {
            "protocol": "Morpho Spark Base (sparkUSDC)",
            "chain": "Base",
            "address": "0x7BfA7C4f149E7415b73bdeDfe609237e29CBF34A",
            "rpc": BASE_RPC,
            "blocks": base_blocks,
            "calldata": SEL_CONVERT_1E24,
            "word_idx": 0,
            "method_desc": "ERC4626.convertToAssets(1e24)",
            "advertised_note": "Morpho GraphQL spot vs realized on-chain share price",
            "dl_match": next((x for x in dl_base if x["symbol"] == "SPARKUSDC"), None),
        },
        {
            "protocol": "Fluid Lending Base (fUSDC)",
            "chain": "Base",
            "address": "0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169",
            "rpc": BASE_RPC,
            "blocks": base_blocks,
            "calldata": SEL_CONVERT_1E12,
            "word_idx": 0,
            "method_desc": "ERC4626.convertToAssets(1e12)",
            "advertised_note": "DeFiLlama apyBase vs realized on-chain fUSDC share price",
            "dl_match": next((x for x in dl_base if x["project"] == "fluid-lending"), None),
        },
    ]

    # Add top Steakhouse Base USDC vault dynamically from Morpho GraphQL
    for addr, mv in morpho_by_addr.items():
        if "steak" in (mv.get("name") or "").lower() and (mv.get("asset") or {}).get("symbol") == "USDC":
            targets.append({
                "protocol": f"Morpho {mv['name']} ({mv['symbol']})",
                "chain": "Base",
                "address": mv["address"],
                "rpc": BASE_RPC,
                "blocks": base_blocks,
                "calldata": SEL_CONVERT_1E24,
                "word_idx": 0,
                "method_desc": "ERC4626.convertToAssets(1e24)",
                "advertised_note": f"Morpho fee={(mv['state'].get('fee') or 0)*100:.1f}%",
                "dl_match": next((x for x in dl_base if x["symbol"] == "STEAKUSDC"), None),
            })
            break

    results = []
    print("\n=== REALIZED ON-CHAIN APY (EXACT SHARE-PRICE GROWTH) VS ADVERTISED APY ===")
    for t in targets:
        rec = {
            "protocol": t["protocol"],
            "chain": t["chain"],
            "address": t["address"],
            "method": t["method_desc"],
            "realized_apy_pct": {},
            "spot_or_advertised": {},
        }
        try:
            bn_now, ts_now = t["blocks"]["now"]
            r_now = eth_call_uint(t["rpc"], t["address"], t["calldata"], hex(bn_now), t["word_idx"])
            rec["rate_now"] = str(r_now)

            if "spot_word_idx" in t:
                spot_ray = eth_call_uint(t["rpc"], t["address"], t["calldata"], hex(bn_now), t["spot_word_idx"])
                # Aave liquidityRate is APR in ray (1e27); APY = (1 + APR/31536000)^31536000 - 1 ~ exp(APR)-1
                apr = spot_ray / 1e27
                rec["spot_or_advertised"]["aave_spot_apr_pct"] = round(apr * 100, 3)
                rec["spot_or_advertised"]["aave_spot_apy_pct"] = round((math.exp(apr) - 1) * 100, 3)

            for w in ("1d", "7d", "30d", "90d"):
                bn_old, ts_old = t["blocks"][w]
                try:
                    r_old = eth_call_uint(t["rpc"], t["address"], t["calldata"], hex(bn_old), t["word_idx"])
                    apy = annualized_pct(r_now, r_old, ts_now - ts_old)
                    rec["realized_apy_pct"][w] = round(apy, 3) if apy is not None else None
                except Exception as e:
                    rec["realized_apy_pct"][w] = f"ERR: {str(e)[:40]}"

            if t.get("dl_match"):
                rec["spot_or_advertised"]["defillama_apyBase_pct"] = round(t["dl_match"].get("apyBase") or 0, 3)
                rec["spot_or_advertised"]["defillama_apyReward_pct"] = round(t["dl_match"].get("apyReward") or 0, 3)
                rec["spot_or_advertised"]["defillama_apyMean30d_pct"] = round(t["dl_match"].get("apyMean30d") or 0, 3)

            mv = morpho_by_addr.get(t["address"].lower())
            if mv:
                st = mv["state"]
                rec["spot_or_advertised"]["morpho_fee_pct"] = round((st.get("fee") or 0) * 100, 2)
                rec["spot_or_advertised"]["morpho_spot_gross_apy_pct"] = round((st.get("apy") or 0) * 100, 3)
                rec["spot_or_advertised"]["morpho_spot_net_ex_rew_pct"] = round((st.get("netApyExcludingRewards") or 0) * 100, 3)
                rec["spot_or_advertised"]["morpho_spot_net_incl_rew_pct"] = round((st.get("netApy") or 0) * 100, 3)
                rec["spot_or_advertised"]["morpho_avgNetApy_pct"] = round((st.get("avgNetApy") or 0) * 100, 3)

            if "Lido" in t["protocol"] and lido_sma and lido_last:
                rec["spot_or_advertised"]["lido_api_7d_sma_pct"] = round(lido_sma["data"]["smaApr"], 3)
                rec["spot_or_advertised"]["lido_api_last_apr_pct"] = round(lido_last["data"]["apr"], 3)

            r = rec["realized_apy_pct"]
            adv = rec["spot_or_advertised"]
            print(f"  {t['protocol']:38s} | Realized 1d={r.get('1d')} 7d={r.get('7d')} 30d={r.get('30d')} 90d={r.get('90d')} | Adv={adv}")
        except Exception as exc:
            rec["error"] = str(exc)
            print(f"  {t['protocol']:38s} | ERROR: {exc}")
        results.append(rec)

    payload = {
        "captured_utc": datetime.now(timezone.utc).isoformat(),
        "eth_blocks": {k: {"block": v[0], "ts": v[1]} for k, v in eth_blocks.items()},
        "base_blocks": {k: {"block": v[0], "ts": v[1]} for k, v in base_blocks.items()},
        "protocols": results,
    }
    OUT_PATH.write_text(json.dumps(payload, indent=2))
    print(f"\nSaved realized vs advertised APY audit to {OUT_PATH}")


if __name__ == "__main__":
    main()
