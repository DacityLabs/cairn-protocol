/**
 * Cairn Protocol — DeFiLlama Yields Adapter (Ready for DefiLlama/yield-server PR)
 * Computes transparent net organic APY directly from on-chain `estimatedVaultApyBps()` and `totalAssets()`.
 */

const sdk = require("@defillama/sdk");

const BASE_USDC = "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913";
const CAIRN_VAULT_BASE =
  process.env.CAIRN_VAULT_BASE || "0x0000000000000000000000000000000000000000";

const apy = async () => {
  if (CAIRN_VAULT_BASE === "0x0000000000000000000000000000000000000000") {
    return [];
  }

  const [{ output: totalAssets }, { output: apyRes }] = await Promise.all([
    sdk.api.abi.call({
      target: CAIRN_VAULT_BASE,
      abi: "uint256:totalAssets",
      chain: "base",
    }),
    sdk.api.abi.call({
      target: CAIRN_VAULT_BASE,
      abi: "function estimatedVaultApyBps() view returns (uint256 grossApyBps, uint256 netApyBps)",
      chain: "base",
    }),
  ]);

  const tvlUsd = Number(totalAssets) / 1e6;
  const apyBase = Number(apyRes.netApyBps) / 100; // bps -> %

  return [
    {
      pool: `${CAIRN_VAULT_BASE}-base`.toLowerCase(),
      chain: "Base",
      project: "cairn-protocol",
      symbol: "crnUSDC",
      tvlUsd,
      apyBase,
      apyReward: 0,
      underlyingTokens: [BASE_USDC],
      url: "https://dacitylabs.github.io/cairn-protocol/",
    },
  ];
};

module.exports = {
  timetravel: false,
  apy,
  url: "https://dacitylabs.github.io/cairn-protocol/",
};
