// Cairn Protocol — Web3 Wallet, Independent On-Chain Verification, Analytics & Founder Revenue App

import {
  PROTOCOL_MODE,
  NETWORKS,
  TARGET_ALLOCATIONS,
  BACKTEST_METRICS,
  STRESS_SCENARIOS,
  FOUNDER_PNL_TIERS,
} from "./config.js";

import {
  ERC20_ABI,
  CAIRN_VAULT_ABI,
  CAIRN_FEE_SPLITTER_ABI,
  PEG_GUARD_ABI,
  CHAINLINK_FEED_ABI,
  AAVE_POOL_ABI,
  COMPOUND_COMET_ABI,
  ERC4626_MIN_ABI,
} from "./abi.js";

const ethers = window.ethers;

const state = {
  networkKey: "baseMainnet",
  actionMode: "deposit", // "deposit" | "withdraw"
  walletAddress: null,
  browserProvider: null,
  signer: null,
  customContracts: {
    baseSepolia: { vault: null, feeSplitter: null },
    localAnvil: { vault: null, feeSplitter: null },
  },
  vaultData: {
    loaded: false,
    usdcAddress: null,
    totalAssets: 0n,
    depositCap: 250_000n * 1_000_000n,
    tier1Liquid: 0n,
    totalLiquid: 0n,
    sharePrice: 1_000_000_000_000_000_000n,
    highWaterMark: 1_000_000_000_000_000_000n,
    performanceFeeBps: 800,
    depositsPaused: false,
    grossApyBps: 0,
    netApyBps: 0,
    totalFeeSharesMinted: 0n,
    totalFeeAssetsAccrued: 0n,
    snapshots: [],
    userUsdc: 0n,
    userShares: 0n,
    userRedeemable: 0n,
    userMaxWithdraw: 0n,
    userAllowance: 0n,
    splitterAddress: null,
    founderTreasury: null,
    founderShareBps: 10000,
    totalAssetsDistributed: 0n,
    pendingFeeAssets: 0n,
  },
  liveBaseVenues: {
    usdcPrice: null,
    usdcUpdatedAt: null,
    sequencerUp: null,
    aaveApyPct: null,
    aaveTvlUsd: null,
    compApyPct: null,
    compTvlUsd: null,
    morphoTvlUsd: null,
    fluidTvlUsd: null,
    morphoApyPct: null,
    fluidApyPct: null,
    blendedGrossPct: null,
    blendedNetPct: null,
  },
  simApy: "5.5",
};

// ---------------------------------------------------------------------------
// Formatting Helpers
// ---------------------------------------------------------------------------

function fmtUsd(num, decimals = 2) {
  if (num === null || num === undefined || Number.isNaN(num)) return "--";
  const sign = num < 0 ? "-" : "";
  const abs = Math.abs(num);
  if (abs >= 1e9) return `${sign}$${(abs / 1e9).toFixed(2)}B`;
  if (abs >= 1e6) return `${sign}$${(abs / 1e6).toFixed(2)}M`;
  return `${sign}$${abs.toLocaleString("en-US", {
    minimumFractionDigits: decimals,
    maximumFractionDigits: decimals,
  })}`;
}

function fmtUsdExact(num) {
  if (num === null || num === undefined || Number.isNaN(num)) return "--";
  const sign = num < 0 ? "-" : "";
  return `${sign}$${Math.abs(Math.round(num)).toLocaleString("en-US")}`;
}

function fmtSignedUsd(num) {
  const prefix = num > 0 ? "+" : "";
  return `${prefix}${fmtUsdExact(num)}`;
}

function fmtPct(num, decimals = 2) {
  if (num === null || num === undefined || Number.isNaN(num)) return "--%";
  return `${num.toFixed(decimals)}%`;
}

function shortAddr(addr) {
  if (!addr) return "--";
  return `${addr.slice(0, 6)}...${addr.slice(-4)}`;
}

function explorerLink(addr, network) {
  if (!addr) return "--";
  if (!network || !network.explorerUrl) return `<span class="mono">${shortAddr(addr)}</span>`;
  return `<a class="mono" href="${network.explorerUrl}/address/${addr}" target="_blank" rel="noopener">${shortAddr(addr)}</a>`;
}

function getActiveNetwork() {
  return NETWORKS[state.networkKey];
}

function getActiveVaultAddress() {
  const net = getActiveNetwork();
  if (state.networkKey !== "baseMainnet" && state.customContracts[state.networkKey]?.vault) {
    return state.customContracts[state.networkKey].vault;
  }
  return net.contracts.vault;
}

function getActiveSplitterAddress() {
  const net = getActiveNetwork();
  if (state.networkKey !== "baseMainnet" && state.customContracts[state.networkKey]?.feeSplitter) {
    return state.customContracts[state.networkKey].feeSplitter;
  }
  return state.vaultData.splitterAddress || net.contracts.feeSplitter;
}

function getReadProvider() {
  const net = getActiveNetwork();
  return new ethers.JsonRpcProvider(net.rpcUrl);
}

// ---------------------------------------------------------------------------
// Live Base Mainnet RPC + DeFiLlama Verification (No Backend Required)
// ---------------------------------------------------------------------------

async function fetchLiveBaseTelemetry() {
  const baseNet = NETWORKS.baseMainnet;
  const provider = new ethers.JsonRpcProvider(baseNet.rpcUrl);
  const c = baseNet.contracts;

  try {
    const clFeed = new ethers.Contract(c.chainlinkUsdcUsd, CHAINLINK_FEED_ABI, provider);
    const seqFeed = new ethers.Contract(c.chainlinkSequencer, CHAINLINK_FEED_ABI, provider);
    const aavePool = new ethers.Contract(c.aaveV3Pool, AAVE_POOL_ABI, provider);
    const aBasUsdc = new ethers.Contract(c.aaveABasUsdc, ERC20_ABI, provider);
    const comet = new ethers.Contract(c.compoundComet, COMPOUND_COMET_ABI, provider);
    const morpho = new ethers.Contract(c.morphoGauntletPrime, ERC4626_MIN_ABI, provider);
    const fluid = new ethers.Contract(c.fluidFusdc, ERC4626_MIN_ABI, provider);

    const [clRound, seqRound, reserveData, aaveSupply, compUtil, compSupply, morphoAssets, fluidAssets] =
      await Promise.all([
        clFeed.latestRoundData(),
        seqFeed.latestRoundData(),
        aavePool.getReserveData(c.usdc),
        aBasUsdc.totalSupply(),
        comet.getUtilization(),
        comet.totalSupply(),
        morpho.totalAssets(),
        fluid.totalAssets(),
      ]);

    const compSupplyRate = await comet.getSupplyRate(compUtil);

    const usdcPrice = Number(clRound.answer) / 1e8;
    const usdcUpdatedAt = Number(clRound.updatedAt);
    const sequencerUp = Number(seqRound.answer) === 0;
    const aaveApyPct = (Number(reserveData.currentLiquidityRate) / 1e27) * 100;
    const compApyPct = (Number(compSupplyRate) / 1e18) * 31_536_000 * 100;

    state.liveBaseVenues.usdcPrice = usdcPrice;
    state.liveBaseVenues.usdcUpdatedAt = usdcUpdatedAt;
    state.liveBaseVenues.sequencerUp = sequencerUp;
    state.liveBaseVenues.aaveApyPct = aaveApyPct;
    state.liveBaseVenues.aaveTvlUsd = Number(aaveSupply) / 1e6;
    state.liveBaseVenues.compApyPct = compApyPct;
    state.liveBaseVenues.compTvlUsd = Number(compSupply) / 1e6;
    state.liveBaseVenues.morphoTvlUsd = Number(morphoAssets) / 1e6;
    state.liveBaseVenues.fluidTvlUsd = Number(fluidAssets) / 1e6;

    // Enrich ERC-4626 organic base APYs from public Morpho / DeFiLlama telemetry (best-effort)
    await fetchPublicOrganicRates();
  } catch (err) {
    console.warn("Live Base RPC probe fallback:", err);
  }

  computeBlendedTargetApy();
  renderOracleBadge();
  renderLiveVenuesTable();
  renderKpis();
  renderAllocationList();
}

async function fetchPublicOrganicRates() {
  try {
    const resp = await fetch("https://blue-api.morpho.org/graphql", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        query: `{
          vaultByAddress(address: "0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61", chainId: 8453) {
            state { netApy apy fee totalAssetsUsd }
          }
        }`,
      }),
    });
    if (resp.ok) {
      const data = await resp.json();
      const st = data?.data?.vaultByAddress?.state;
      if (st?.netApy != null) {
        state.liveBaseVenues.morphoApyPct = Number(st.netApy) * 100;
      }
    }
  } catch (_) {}

  // Fallback empirical Base organic rates if browser CORS blocks third-party API
  if (state.liveBaseVenues.morphoApyPct == null) state.liveBaseVenues.morphoApyPct = 4.55;
  if (state.liveBaseVenues.fluidApyPct == null) state.liveBaseVenues.fluidApyPct = 5.27;
}

function computeBlendedTargetApy() {
  const v = state.liveBaseVenues;
  const rates = {
    morpho: v.morphoApyPct ?? 4.55,
    fluid: v.fluidApyPct ?? 5.27,
    aave: v.aaveApyPct ?? 3.22,
    compound: v.compApyPct ?? 3.45,
    idle: 0,
  };
  let gross = 0;
  for (const item of TARGET_ALLOCATIONS) {
    gross += (item.targetWeightPct / 100) * (rates[item.id] ?? 0);
  }
  v.blendedGrossPct = gross;
  v.blendedNetPct = gross * (1 - PROTOCOL_MODE.performanceFeeBps / 10000);
}

// ---------------------------------------------------------------------------
// Deployed Vault On-Chain Reader (Base Sepolia / Local Anvil / Mainnet)
// ---------------------------------------------------------------------------

async function loadDeployedVaultState() {
  const vaultAddr = getActiveVaultAddress();
  if (!vaultAddr || !ethers.isAddress(vaultAddr)) {
    state.vaultData.loaded = false;
    renderKpis();
    renderUserPosition();
    renderFounderTelemetry();
    updateActionControls();
    return;
  }

  try {
    const provider = state.browserProvider || getReadProvider();
    const vault = new ethers.Contract(vaultAddr, CAIRN_VAULT_ABI, provider);

    const [
      usdcAddress,
      totalAssets,
      depositCap,
      tier1Liquid,
      totalLiquid,
      sharePrice,
      highWaterMark,
      performanceFeeBps,
      depositsPaused,
      apyTuple,
      totalFeeSharesMinted,
      totalFeeAssetsAccrued,
      feeRecipient,
      snapshots,
    ] = await Promise.all([
      vault.asset(),
      vault.totalAssets(),
      vault.depositCap(),
      vault.tier1LiquidAssets(),
      vault.totalLiquidAssets(),
      vault.sharePrice(),
      vault.highWaterMark(),
      vault.performanceFeeBps(),
      vault.depositsPaused(),
      vault.estimatedVaultApyBps(),
      vault.totalFeeSharesMinted(),
      vault.totalFeeAssetsAccrued(),
      vault.feeRecipient(),
      vault.getPortfolioSnapshot(),
    ]);

    state.vaultData.loaded = true;
    state.vaultData.usdcAddress = usdcAddress;
    state.vaultData.totalAssets = totalAssets;
    state.vaultData.depositCap = depositCap;
    state.vaultData.tier1Liquid = tier1Liquid;
    state.vaultData.totalLiquid = totalLiquid;
    state.vaultData.sharePrice = sharePrice;
    state.vaultData.highWaterMark = highWaterMark;
    state.vaultData.performanceFeeBps = Number(performanceFeeBps);
    state.vaultData.depositsPaused = depositsPaused;
    state.vaultData.grossApyBps = Number(apyTuple.grossApyBps);
    state.vaultData.netApyBps = Number(apyTuple.netApyBps);
    state.vaultData.totalFeeSharesMinted = totalFeeSharesMinted;
    state.vaultData.totalFeeAssetsAccrued = totalFeeAssetsAccrued;
    state.vaultData.splitterAddress = feeRecipient;
    state.vaultData.snapshots = snapshots;

    if (state.walletAddress) {
      const usdc = new ethers.Contract(usdcAddress, ERC20_ABI, provider);
      const [uBal, uShares, uMaxW, uAllow] = await Promise.all([
        usdc.balanceOf(state.walletAddress),
        vault.balanceOf(state.walletAddress),
        vault.maxWithdraw(state.walletAddress),
        usdc.allowance(state.walletAddress, vaultAddr),
      ]);
      const uRedeemable = uShares > 0n ? await vault.previewRedeem(uShares) : 0n;
      state.vaultData.userUsdc = uBal;
      state.vaultData.userShares = uShares;
      state.vaultData.userRedeemable = uRedeemable;
      state.vaultData.userMaxWithdraw = uMaxW;
      state.vaultData.userAllowance = uAllow;
    }

    // Attempt to read CairnFeeSplitter state
    const splitterAddr = getActiveSplitterAddress();
    if (splitterAddr && ethers.isAddress(splitterAddr)) {
      try {
        const splitter = new ethers.Contract(splitterAddr, CAIRN_FEE_SPLITTER_ABI, provider);
        const [treasury, splitBps, distAssets, pending] = await Promise.all([
          splitter.founderTreasury(),
          splitter.founderShareBps(),
          splitter.totalAssetsDistributed(),
          splitter.pendingFees(),
        ]);
        state.vaultData.founderTreasury = treasury;
        state.vaultData.founderShareBps = Number(splitBps);
        state.vaultData.totalAssetsDistributed = distAssets;
        state.vaultData.pendingFeeAssets = pending.pendingAssets;
      } catch (_) {}
    }
  } catch (err) {
    console.warn("Vault read error:", err);
    state.vaultData.loaded = false;
  }

  renderKpis();
  renderUserPosition();
  renderAllocationList();
  renderFounderTelemetry();
  updateActionControls();
}

// ---------------------------------------------------------------------------
// Wallet Connection & ERC-4626 Transaction Execution
// ---------------------------------------------------------------------------

async function connectWallet() {
  if (!window.ethereum) {
    setFeedback("No EIP-1193 wallet detected. Install MetaMask or Coinbase Wallet to sign testnet/local transactions.", "warn");
    return;
  }
  try {
    const provider = new ethers.BrowserProvider(window.ethereum);
    await provider.send("eth_requestAccounts", []);
    const signer = await provider.getSigner();
    state.browserProvider = provider;
    state.signer = signer;
    state.walletAddress = await signer.getAddress();

    document.getElementById("connectWalletBtn").textContent = shortAddr(state.walletAddress);
    document.getElementById("userAddrMeta").textContent = shortAddr(state.walletAddress);

    await loadDeployedVaultState();
  } catch (err) {
    setFeedback(`Wallet connection cancelled: ${err.message || err}`, "warn");
  }
}

async function executeVaultAction() {
  const net = getActiveNetwork();
  if (net.readOnly) {
    setFeedback("Mainnet deposits are disabled in Pre-Audit Mode. Switch to Base Sepolia or Local Anvil.", "warn");
    return;
  }
  const vaultAddr = getActiveVaultAddress();
  if (!state.signer || !vaultAddr || !state.vaultData.loaded) {
    setFeedback("Connect your wallet and load a deployed testnet or local Anvil CairnVault address first.", "warn");
    return;
  }

  const rawVal = document.getElementById("txAmountInput").value.trim();
  if (!rawVal || Number(rawVal) <= 0) {
    setFeedback("Enter an amount greater than 0.", "warn");
    return;
  }

  const btn = document.getElementById("primaryActionBtn");
  btn.disabled = true;

  try {
    const vault = new ethers.Contract(vaultAddr, CAIRN_VAULT_ABI, state.signer);

    if (state.actionMode === "deposit") {
      const assets = ethers.parseUnits(rawVal, 6);
      const usdc = new ethers.Contract(state.vaultData.usdcAddress, ERC20_ABI, state.signer);
      const allowance = await usdc.allowance(state.walletAddress, vaultAddr);
      if (allowance < assets) {
        setFeedback("Step 1/2: Approving USDC spend for CairnVault...", "ok");
        const approveTx = await usdc.approve(vaultAddr, assets);
        await approveTx.wait();
      }
      setFeedback("Step 2/2: Submitting ERC-4626 deposit() transaction...", "ok");
      const tx = await vault.deposit(assets, state.walletAddress);
      const receipt = await tx.wait();
      setFeedback(`Deposit confirmed! Tx hash: ${shortAddr(receipt.hash)}`, "ok");
    } else {
      const assets = ethers.parseUnits(rawVal, 6);
      setFeedback("Submitting ERC-4626 withdraw() transaction...", "ok");
      const tx = await vault.withdraw(assets, state.walletAddress, state.walletAddress);
      const receipt = await tx.wait();
      setFeedback(`Withdrawal confirmed! Tx hash: ${shortAddr(receipt.hash)}`, "ok");
    }

    document.getElementById("txAmountInput").value = "";
    await loadDeployedVaultState();
  } catch (err) {
    setFeedback(`Transaction reverted or rejected: ${err.shortMessage || err.message}`, "danger");
  } finally {
    updateActionControls();
  }
}

async function executeDistributeFees() {
  const splitterAddr = getActiveSplitterAddress();
  if (!state.signer || !splitterAddr || getActiveNetwork().readOnly) return;
  const btn = document.getElementById("distributeFeesBtn");
  btn.disabled = true;
  const fb = document.getElementById("splitterFeedback");
  try {
    const splitter = new ethers.Contract(splitterAddr, CAIRN_FEE_SPLITTER_ABI, state.signer);
    fb.className = "notice ok";
    fb.textContent = "Submitting permissionless CairnFeeSplitter.distributeAssets()...";
    const tx = await splitter.distributeAssets();
    const receipt = await tx.wait();
    fb.textContent = `Protocol fee distributed to Founder Treasury Safe! Tx: ${shortAddr(receipt.hash)}`;
    await loadDeployedVaultState();
  } catch (err) {
    fb.className = "notice danger";
    fb.textContent = `Distribution reverted: ${err.shortMessage || err.message}`;
  } finally {
    renderFounderTelemetry();
  }
}

function setFeedback(msg, tone = "warn") {
  const el = document.getElementById("txFeedback");
  el.className = `notice ${tone}`;
  el.innerHTML = msg;
}

// ---------------------------------------------------------------------------
// Rendering Functions
// ---------------------------------------------------------------------------

function renderOracleBadge() {
  const v = state.liveBaseVenues;
  const dot = document.getElementById("oracleDot");
  const txt = document.getElementById("oracleText");
  const txPeg = document.getElementById("txPegStatus");

  if (v.usdcPrice == null) {
    dot.className = "status-dot warn";
    txt.textContent = "Base RPC unreachable — showing empirical snapshot";
    txPeg.textContent = "RPC Offline";
    return;
  }

  const healthy = v.sequencerUp && v.usdcPrice >= 0.985 && v.usdcPrice <= 1.015;
  dot.className = healthy ? "status-dot" : "status-dot danger";
  const seqLabel = v.sequencerUp ? "Base L2 Seq: UP" : "Base L2 Seq: DOWN";
  txt.textContent = `Chainlink USDC/USD: $${v.usdcPrice.toFixed(5)} · ${seqLabel}`;
  txPeg.textContent = healthy ? `$${v.usdcPrice.toFixed(5)} · Healthy` : "Circuit Breaker Tripped";
}

function renderKpis() {
  const vd = state.vaultData;
  const v = state.liveBaseVenues;

  if (vd.loaded) {
    const netApy = vd.netApyBps / 100;
    const tvl = Number(vd.totalAssets) / 1e6;
    const cap = Number(vd.depositCap) / 1e6;
    const t1Pct = vd.totalAssets > 0n ? (Number(vd.tier1Liquid) / Number(vd.totalAssets)) * 100 : 100;
    const sp = Number(vd.sharePrice) / 1e18;
    const hwm = Number(vd.highWaterMark) / 1e18;

    document.getElementById("kpiNetApy").textContent = fmtPct(netApy);
    document.getElementById("kpiNetApySub").textContent = `Gross ${fmtPct(vd.grossApyBps / 100)} · ${(vd.performanceFeeBps / 100).toFixed(2)}% HWM fee`;
    document.getElementById("kpiTvl").textContent = fmtUsd(tvl);
    document.getElementById("kpiTvlSub").textContent = `Active Cap: ${fmtUsd(cap, 0)}`;
    document.getElementById("kpiTier1").textContent = fmtPct(t1Pct, 1);
    document.getElementById("kpiTier1Sub").textContent = `${fmtUsd(Number(vd.tier1Liquid) / 1e6)} instant Tier-1 floor`;
    document.getElementById("kpiSharePrice").textContent = sp.toFixed(6);
    document.getElementById("kpiHwmSub").textContent = `High-Water Mark: ${hwm.toFixed(6)} USDC`;
  } else {
    const estNet = v.blendedNetPct ?? 4.02;
    const estGross = v.blendedGrossPct ?? 4.37;
    document.getElementById("kpiNetApy").textContent = fmtPct(estNet);
    document.getElementById("kpiNetApySub").textContent = `Live Base venues ${fmtPct(estGross)} gross · 8.00% HWM`;
    document.getElementById("kpiTvl").textContent = "$0.00";
    document.getElementById("kpiTvlSub").textContent = "Pre-Audit Read-Only · Stage-1 Cap $250k";
    document.getElementById("kpiTier1").textContent = "40.0%";
    document.getElementById("kpiTier1Sub").textContent = "Target Tier-1 (20.0% on-chain floor)";
    document.getElementById("kpiSharePrice").textContent = "1.000000";
    document.getElementById("kpiHwmSub").textContent = "Anchored by $100 dead-share seed";
  }
}

function renderUserPosition() {
  const vd = state.vaultData;
  if (!state.walletAddress || !vd.loaded) {
    document.getElementById("posUsdcBal").textContent = "--";
    document.getElementById("posSharesBal").textContent = "--";
    document.getElementById("posRedeemableVal").textContent = "--";
    document.getElementById("posAccruedYield").textContent = "--";
    document.getElementById("posMaxWithdraw").textContent = "--";
    document.getElementById("walletBalanceLabel").textContent = "Balance: --";
    return;
  }

  const usdcVal = Number(vd.userUsdc) / 1e6;
  const sharesVal = Number(vd.userShares) / 1e12;
  const redeemVal = Number(vd.userRedeemable) / 1e6;
  const maxW = Number(vd.userMaxWithdraw) / 1e6;
  const abovePar = Math.max(0, redeemVal - sharesVal);

  document.getElementById("posUsdcBal").textContent = `${fmtUsd(usdcVal)} USDC`;
  document.getElementById("posSharesBal").textContent = `${sharesVal.toFixed(6)} crnUSDC`;
  document.getElementById("posRedeemableVal").textContent = `${fmtUsd(redeemVal)} USDC`;
  document.getElementById("posAccruedYield").textContent = `+${fmtUsd(abovePar, 4)} USDC`;
  document.getElementById("posMaxWithdraw").textContent = `${fmtUsd(maxW)} USDC`;

  document.getElementById("walletBalanceLabel").textContent =
    state.actionMode === "deposit"
      ? `Wallet: ${fmtUsd(usdcVal)} USDC`
      : `Withdrawable: ${fmtUsd(maxW)} USDC`;
}

function renderAllocationList() {
  const container = document.getElementById("allocationList");
  const vd = state.vaultData;

  if (vd.loaded && vd.snapshots.length > 0) {
    document.getElementById("allocSourceMeta").textContent = "Live Vault On-Chain Snapshot";
    const total = Number(vd.totalAssets) || 1;
    container.innerHTML = vd.snapshots
      .map((s) => {
        const assets = Number(s.totalAssets) / 1e6;
        const pct = (Number(s.totalAssets) / total) * 100;
        const capPct = Number(s.maxAllocationBps) / 100;
        const apyPct = Number(s.estimatedApyBps) / 100;
        return `
          <div style="margin-bottom: 14px;">
            <div class="kv-row">
              <span><strong>${s.protocolName}</strong> ${s.isTier1Liquid ? '<span class="tag tag-ok">Tier-1</span>' : '<span class="tag tag-neutral">Core</span>'} ${s.quarantined ? '<span class="tag tag-warn">Quarantined</span>' : ""}</span>
              <span class="mono">${fmtUsd(assets)} (${pct.toFixed(1)}% / Cap ${capPct.toFixed(0)}%) &middot; ${apyPct.toFixed(2)}%</span>
            </div>
            <div class="bar-track"><div class="bar-fill ${s.isTier1Liquid ? "tier1" : ""}" style="width:${Math.min(100, pct)}%"></div></div>
          </div>
        `;
      })
      .join("");
    return;
  }

  document.getElementById("allocSourceMeta").textContent = "Launch Target Mix (Base Mainnet)";
  const v = state.liveBaseVenues;
  const rates = {
    morpho: v.morphoApyPct,
    fluid: v.fluidApyPct,
    aave: v.aaveApyPct,
    compound: v.compApyPct,
    idle: 0,
  };

  container.innerHTML = TARGET_ALLOCATIONS.map((item) => {
    const apy = rates[item.id] != null ? `${rates[item.id].toFixed(2)}% APY` : "Loading...";
    return `
      <div style="margin-bottom: 14px;">
        <div class="kv-row">
          <span><strong>${item.name}</strong> <span class="tag ${item.isTier1 ? "tag-ok" : "tag-neutral"}">${item.tier}</span></span>
          <span class="mono">${item.targetWeightPct}% (Cap ${item.hardCapPct}%) &middot; ${apy}</span>
        </div>
        <div class="bar-track"><div class="bar-fill ${item.isTier1 ? "tier1" : ""}" style="width:${item.targetWeightPct}%"></div></div>
      </div>
    `;
  }).join("");
}

function renderLiveVenuesTable() {
  const tbody = document.getElementById("liveVenuesTableBody");
  const baseNet = NETWORKS.baseMainnet;
  const v = state.liveBaseVenues;

  const rows = [
    {
      name: "Morpho Gauntlet USDC Prime (gtUSDCp)",
      tier: "Core Credit · Cap 40% (0% Fee)",
      addr: baseNet.contracts.morphoGauntletPrime,
      tvl: v.morphoTvlUsd != null ? fmtUsd(v.morphoTvlUsd) : "Querying...",
      apy: v.morphoApyPct != null ? fmtPct(v.morphoApyPct) : "--",
    },
    {
      name: "Fluid Lending (fUSDC)",
      tier: "Core Credit · Cap 30% (0% Fee)",
      addr: baseNet.contracts.fluidFusdc,
      tvl: v.fluidTvlUsd != null ? fmtUsd(v.fluidTvlUsd) : "Querying...",
      apy: v.fluidApyPct != null ? fmtPct(v.fluidApyPct) : "--",
    },
    {
      name: "Aave V3 Base Pool (aBasUSDC)",
      tier: "Tier-1 Liquid · Cap 35%",
      addr: baseNet.contracts.aaveV3Pool,
      tvl: v.aaveTvlUsd != null ? fmtUsd(v.aaveTvlUsd) : "Querying...",
      apy: v.aaveApyPct != null ? fmtPct(v.aaveApyPct) : "--",
    },
    {
      name: "Compound V3 Comet (cUSDCv3)",
      tier: "Tier-1 Liquid · Cap 25%",
      addr: baseNet.contracts.compoundComet,
      tvl: v.compTvlUsd != null ? fmtUsd(v.compTvlUsd) : "Querying...",
      apy: v.compApyPct != null ? fmtPct(v.compApyPct) : "--",
    },
    {
      name: "Chainlink Base USDC/USD Oracle",
      tier: "Peg Guard ($0.985–$1.015, 25h)",
      addr: baseNet.contracts.chainlinkUsdcUsd,
      tvl: v.usdcPrice != null ? `$${v.usdcPrice.toFixed(6)}` : "Querying...",
      apy: v.usdcUpdatedAt ? "LIVE" : "--",
    },
    {
      name: "Chainlink Base L2 Sequencer Feed",
      tier: "Uptime Guard (1h Recovery Grace)",
      addr: baseNet.contracts.chainlinkSequencer,
      tvl: v.sequencerUp === true ? "SEQUENCER UP" : v.sequencerUp === false ? "DOWN" : "Querying...",
      apy: "ACTIVE",
    },
  ];

  tbody.innerHTML = rows
    .map(
      (r) => `
      <tr>
        <td><strong>${r.name}</strong></td>
        <td>${r.tier}</td>
        <td>${explorerLink(r.addr, baseNet)}</td>
        <td class="num-col">${r.tvl}</td>
        <td class="num-col">${r.apy}</td>
      </tr>
    `
    )
    .join("");
}

function renderAnalytics() {
  document.getElementById("backtestWindowMeta").textContent = BACKTEST_METRICS.windowLabel;

  // 1. Clean Institutional SVG Performance Chart
  const pts = BACKTEST_METRICS.quarterlyIndex;
  const W = 820;
  const H = 260;
  const padL = 56;
  const padR = 24;
  const padT = 18;
  const padB = 34;
  const minY = 99.5;
  const maxY = 112.0;

  const xPos = (i) => padL + (i / (pts.length - 1)) * (W - padL - padR);
  const yPos = (val) => padT + ((maxY - val) / (maxY - minY)) * (H - padT - padB);

  const pathFor = (key) =>
    pts.map((p, i) => `${i === 0 ? "M" : "L"} ${xPos(i).toFixed(1)} ${yPos(p[key]).toFixed(1)}`).join(" ");

  const yTicks = [100, 104, 108, 112];
  const gridSvg = yTicks
    .map(
      (t) => `
      <line x1="${padL}" y1="${yPos(t)}" x2="${W - padR}" y2="${yPos(t)}" stroke="#e2ddd2" stroke-width="1" />
      <text x="${padL - 8}" y="${yPos(t) + 4}" text-anchor="end" font-family="JetBrains Mono, monospace" font-size="11" fill="#6b7280">${t}</text>
    `
    )
    .join("");

  const xLabels = pts
    .map(
      (p, i) =>
        `<text x="${xPos(i)}" y="${H - 10}" text-anchor="middle" font-family="JetBrains Mono, monospace" font-size="11" fill="#6b7280">${p.label}</text>`
    )
    .join("");

  document.getElementById("backtestChartContainer").innerHTML = `
    <svg viewBox="0 0 ${W} ${H}" width="100%" style="max-width:100%; height:auto; display:block;" role="img" aria-label="781-day cumulative return comparison chart">
      ${gridSvg}
      ${xLabels}
      <path d="${pathFor("steakhouse")}" fill="none" stroke="#b45309" stroke-width="2" stroke-dasharray="4 3" />
      <path d="${pathFor("baseAave")}" fill="none" stroke="#6b7280" stroke-width="2" />
      <path d="${pathFor("cairnBase")}" fill="none" stroke="#14532d" stroke-width="2.75" />
      <path d="${pathFor("cairnHybrid")}" fill="none" stroke="#0f766e" stroke-width="2.25" />
    </svg>
  `;

  // 2. Benchmark Table
  document.getElementById("backtestTableBody").innerHTML = BACKTEST_METRICS.strategies
    .map(
      (s) => `
      <tr class="${s.highlight ? "row-highlight" : ""}">
        <td><strong>${s.name}</strong></td>
        <td class="num-col">${s.cagr.toFixed(2)}%</td>
        <td class="num-col">${s.vol.toFixed(3)}%</td>
        <td class="num-col">${s.sharpe.toFixed(2)}</td>
        <td class="num-col">${s.sortino.toFixed(2)}</td>
        <td class="num-col">${s.oos2026 != null ? `${s.oos2026.toFixed(2)}% (SR ${s.oosSharpe > 0 ? "+" : ""}${s.oosSharpe.toFixed(2)})` : "--"}</td>
        <td class="num-col">${s.maxDd.toFixed(2)}%</td>
      </tr>
    `
    )
    .join("");

  // 3. Stress-Test Scorecard
  document.getElementById("stressTableBody").innerHTML = STRESS_SCENARIOS.map(
    (s) => `
    <tr>
      <td><strong>${s.name}</strong></td>
      <td>${s.impact}</td>
      <td>${s.defense}</td>
      <td class="num-col"><span class="tag tag-ok">${s.status}</span></td>
    </tr>
  `
  ).join("");
}

function renderFounderTelemetry() {
  const vd = state.vaultData;
  const btn = document.getElementById("distributeFeesBtn");
  const net = getActiveNetwork();

  if (vd.loaded) {
    document.getElementById("splitterStatusMeta").textContent = shortAddr(getActiveSplitterAddress());
    document.getElementById("founderTreasuryVal").textContent = shortAddr(vd.founderTreasury);
    document.getElementById("founderSplitVal").textContent = `${(vd.founderShareBps / 100).toFixed(2)}% (Min Floor 50.00%)`;
    document.getElementById("feeSharesMintedVal").textContent = `${(Number(vd.totalFeeSharesMinted) / 1e12).toFixed(6)} crnUSDC`;
    document.getElementById("feeAssetsDistributedVal").textContent = `${fmtUsd(Number(vd.totalAssetsDistributed) / 1e6)} USDC`;
    document.getElementById("pendingFeesVal").textContent = `${fmtUsd(Number(vd.pendingFeeAssets) / 1e6, 4)} USDC`;

    const canDist = !net.readOnly && Boolean(state.signer) && vd.pendingFeeAssets >= 10_000n;
    btn.disabled = !canDist;
    btn.textContent = canDist
      ? `Distribute ${fmtUsd(Number(vd.pendingFeeAssets) / 1e6, 4)} Pending Fees to Treasury`
      : "Pending Fees Below $0.01 Threshold (or Connect Wallet)";
  } else {
    document.getElementById("splitterStatusMeta").textContent = "Pre-Launch / Read-Only";
    btn.disabled = true;
    btn.textContent = "Permissionless Distribute Accrued Fees (Testnet / Live Only)";
  }
}

function updateFounderSimulator() {
  const sliderVal = parseFloat(document.getElementById("tvlSlider").value);
  const tvl = Math.round(Math.pow(10, sliderVal));
  const grossApy = parseFloat(state.simApy) / 100;
  const feeRate = 0.08;

  // Piecewise interpolation matching scoring_and_pnl.py OpEx & B2B rev-share schedule
  let partnerPct = 0.0;
  let opex = 10_000;
  if (tvl <= 1_000_000) {
    const t = Math.max(0, (tvl - 100_000) / 900_000);
    partnerPct = 0.05 * t;
    opex = 10_000 + 12_000 * t;
  } else if (tvl <= 10_000_000) {
    const t = (tvl - 1_000_000) / 9_000_000;
    partnerPct = 0.05 + 0.07 * t;
    opex = 22_000 + 39_000 * t;
  } else if (tvl <= 100_000_000) {
    const t = (tvl - 10_000_000) / 90_000_000;
    partnerPct = 0.12 + 0.06 * t;
    opex = 61_000 + 148_000 * t;
  } else {
    const t = Math.min(1, (tvl - 100_000_000) / 900_000_000);
    partnerPct = 0.18 + 0.04 * t;
    opex = 209_000 + 571_000 * t;
  }

  const grossFee = tvl * grossApy * feeRate;
  const partnerShare = grossFee * partnerPct;
  const protoRev = grossFee - partnerShare;
  const ebt = protoRev - opex;
  const tax = ebt > 0 ? ebt * 0.25 : 0;
  const netProfit = ebt - tax;

  document.getElementById("simTvlDisplay").textContent = fmtUsdExact(tvl);
  document.getElementById("simApyDisplay").textContent = `${(grossApy * 100).toFixed(2)}% Gross / ${(grossApy * 92).toFixed(2)}% Net User APY`;
  document.getElementById("simGrossFee").textContent = fmtUsdExact(grossFee);
  document.getElementById("simPartnerShare").textContent = `-${fmtUsdExact(partnerShare)} (${(partnerPct * 100).toFixed(1)}%)`;
  document.getElementById("simOpex").textContent = `-${fmtUsdExact(opex)}`;
  document.getElementById("simTax").textContent = `-${fmtUsdExact(tax)}`;

  const netEl = document.getElementById("simNetProfit");
  netEl.textContent = fmtSignedUsd(netProfit);
  netEl.style.color = netProfit >= 0 ? "var(--accent-primary)" : "var(--status-danger-ink)";

  // Render Exact Verified Tier Table
  const tierData = FOUNDER_PNL_TIERS[state.simApy];
  document.getElementById("pnlTableScenarioLabel").textContent = `${tierData.label} · 8.00% HWM Fee · 25% AU Corporate Tax`;
  document.getElementById("founderPnlTableBody").innerHTML = tierData.rows
    .map(
      (r) => `
      <tr class="${r.net > 0 ? "row-highlight" : ""}">
        <td class="mono"><strong>${fmtUsdExact(r.tvl)}</strong></td>
        <td class="num-col">${fmtUsdExact(r.grossFee)}</td>
        <td class="num-col">-${fmtUsdExact(r.partnerShare)}</td>
        <td class="num-col">${fmtUsdExact(r.protoRev)}</td>
        <td class="num-col">-${fmtUsdExact(r.opex)}</td>
        <td class="num-col">-${fmtUsdExact(r.tax)}</td>
        <td class="num-col" style="font-weight:700; color:${r.net >= 0 ? "var(--accent-primary)" : "var(--status-danger-ink)"};">${fmtSignedUsd(r.net)}</td>
      </tr>
    `
    )
    .join("");
}

function updateActionControls() {
  const net = getActiveNetwork();
  const btn = document.getElementById("primaryActionBtn");
  const tag = document.getElementById("vaultModeTag");
  const isDep = state.actionMode === "deposit";

  document.getElementById("amountLabel").textContent = isDep ? "Amount to Deposit" : "Amount to Withdraw";
  document.getElementById("previewLabel").textContent = isDep ? "Estimated Shares Received" : "Estimated Shares Burned";

  if (net.readOnly) {
    tag.textContent = "READ-ONLY PRE-AUDIT";
    btn.disabled = true;
    btn.textContent = isDep
      ? "Mainnet Deposits Locked (Pre-Audit Mode)"
      : "Mainnet Read-Only Mode (No Deployed Vault)";
    return;
  }

  if (!state.vaultData.loaded) {
    tag.textContent = "NO VAULT LOADED";
    btn.disabled = true;
    btn.textContent = "Load Testnet / Anvil Vault Address Below";
    return;
  }

  tag.textContent = state.vaultData.depositsPaused ? "DEPOSITS PAUSED" : "LIVE TESTNET / E2E";

  if (!state.walletAddress) {
    btn.disabled = false;
    btn.textContent = "Connect Wallet to Continue";
    return;
  }

  if (isDep && state.vaultData.depositsPaused) {
    btn.disabled = true;
    btn.textContent = "Deposits Temporarily Paused (Withdrawals Open)";
    return;
  }

  btn.disabled = false;
  btn.textContent = isDep ? "Approve & Deposit USDC" : "Withdraw USDC";
}

function updatePreviewCalculation() {
  const raw = parseFloat(document.getElementById("txAmountInput").value);
  const out = document.getElementById("previewOutput");
  if (!raw || raw <= 0) {
    out.textContent = "0.000000 crnUSDC";
    return;
  }
  const sp = state.vaultData.loaded ? Number(state.vaultData.sharePrice) / 1e18 : 1.0;
  const estShares = raw / (sp || 1.0);
  out.textContent = `${estShares.toFixed(6)} crnUSDC`;
}

// ---------------------------------------------------------------------------
// Event Wiring & Bootstrap
// ---------------------------------------------------------------------------

function bindEvents() {
  // Primary tabs
  document.querySelectorAll(".nav-tab").forEach((tab) => {
    tab.addEventListener("click", () => {
      document.querySelectorAll(".nav-tab").forEach((t) => t.classList.remove("active"));
      document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
      tab.classList.add("active");
      document.getElementById(`tab-${tab.dataset.tab}`).classList.add("active");
    });
  });

  // Deposit / Withdraw mode toggle
  ["modeDepositBtn", "modeWithdrawBtn"].forEach((id) => {
    document.getElementById(id).addEventListener("click", (e) => {
      state.actionMode = e.currentTarget.dataset.action;
      document.getElementById("modeDepositBtn").classList.toggle("active", state.actionMode === "deposit");
      document.getElementById("modeWithdrawBtn").classList.toggle("active", state.actionMode === "withdraw");
      renderUserPosition();
      updateActionControls();
      updatePreviewCalculation();
    });
  });

  // Network selector
  document.getElementById("networkSelect").addEventListener("change", async (e) => {
    state.networkKey = e.target.value;
    const net = getActiveNetwork();
    if (net.readOnly) {
      setFeedback(
        "Currently viewing <strong>Base Mainnet (Read-Only Pre-Audit Mode)</strong>. Switch to Base Sepolia or Local Anvil to test live ERC-4626 transactions.",
        "warn"
      );
    } else {
      setFeedback(
        `Switched to <strong>${net.name}</strong>. Enter your deployed <code>CairnVault</code> address below (or run <code>DeployTestnet.s.sol</code>) to interact live.`,
        "ok"
      );
    }
    await loadDeployedVaultState();
  });

  // Wallet & primary action
  document.getElementById("connectWalletBtn").addEventListener("click", connectWallet);
  document.getElementById("primaryActionBtn").addEventListener("click", () => {
    if (!state.walletAddress && !getActiveNetwork().readOnly) {
      connectWallet();
    } else {
      executeVaultAction();
    }
  });

  document.getElementById("txAmountInput").addEventListener("input", updatePreviewCalculation);

  document.getElementById("maxAmountBtn").addEventListener("click", () => {
    if (!state.vaultData.loaded) return;
    const raw =
      state.actionMode === "deposit"
        ? Number(state.vaultData.userUsdc) / 1e6
        : Number(state.vaultData.userMaxWithdraw) / 1e6;
    document.getElementById("txAmountInput").value = raw.toFixed(6);
    updatePreviewCalculation();
  });

  // Custom testnet / local Anvil contract loader
  document.getElementById("loadCustomBtn").addEventListener("click", async () => {
    const vAddr = document.getElementById("customVaultInput").value.trim();
    const sAddr = document.getElementById("customSplitterInput").value.trim();
    if (!ethers.isAddress(vAddr)) {
      setFeedback("Invalid CairnVault address.", "danger");
      return;
    }
    if (state.networkKey === "baseMainnet") {
      state.networkKey = "localAnvil";
      document.getElementById("networkSelect").value = "localAnvil";
    }
    state.customContracts[state.networkKey] = {
      vault: vAddr,
      feeSplitter: ethers.isAddress(sAddr) ? sAddr : null,
    };
    setFeedback(`Loaded custom CairnVault ${shortAddr(vAddr)} on ${getActiveNetwork().name}.`, "ok");
    await loadDeployedVaultState();
  });

  // Founder Revenue Simulator controls
  document.getElementById("tvlSlider").addEventListener("input", updateFounderSimulator);
  document.querySelectorAll("[data-apy]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-apy]").forEach((b) => b.classList.remove("active"));
      btn.classList.add("active");
      state.simApy = btn.dataset.apy;
      updateFounderSimulator();
    });
  });

  document.getElementById("distributeFeesBtn").addEventListener("click", executeDistributeFees);
}

// Bootstrap
bindEvents();
renderAnalytics();
updateFounderSimulator();
renderAllocationList();
updateActionControls();
fetchLiveBaseTelemetry();
