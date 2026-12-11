/**
 * Cairn Protocol — DeFiLlama TVL Adapter (Ready for DefiLlama/DefiLlama-Adapters PR)
 * Chain: Base Mainnet (8453) — portable to Ethereum Mainnet (1)
 *
 * Reports net underlying USDC assets managed by CairnVault via canonical ERC-4626 `totalAssets()`.
 * Does NOT double-count underlying lending pools when submitted under category "Onchain Capital Allocator"
 * / "Yield Aggregator" per DeFiLlama methodology.
 */

const VAULTS = {
  base: [
    // Replace with verified mainnet CairnVault address upon founder-authorized deployment
    process.env.CAIRN_VAULT_BASE || "0x0000000000000000000000000000000000000000",
  ],
};

async function tvl(api) {
  const vaults = (VAULTS[api.chain] || []).filter(
    (v) => v && v !== "0x0000000000000000000000000000000000000000"
  );
  if (vaults.length === 0) return;

  const [assets, totalAssets] = await Promise.all([
    api.multiCall({ abi: "address:asset", calls: vaults }),
    api.multiCall({ abi: "uint256:totalAssets", calls: vaults }),
  ]);

  vaults.forEach((_, i) => {
    api.add(assets[i], totalAssets[i]);
  });
}

module.exports = {
  methodology:
    "TVL equals the sum of canonical ERC-4626 `totalAssets()` across all CairnVault instances (idle USDC plus net verifiable positions across whitelisted non-custodial lending adapters).",
  base: { tvl },
};
