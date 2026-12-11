# Cairn Protocol — Public Testnet & Mainnet Production Launch Runbook

This runbook governs the complete deployment, verification, monitoring, and staged activation lifecycle for Cairn Protocol on **Base Sepolia (Chain ID 84532)** and **Base Mainnet (Chain ID 8453)**.

---

## 1. Mandatory Pre-Mainnet Authorization & Safety Gates

> **HARD STOP — DO NOT BROADCAST TO BASE MAINNET UNTIL ALL FOUR GATES ARE SIGNED OFF:**
> 1. **[ ] Independent Human Security Audit:** Final report published from at least one independent Tier-1 auditing firm with 100% remediation of all Critical, High, and Medium findings.
> 2. **[ ] Regulatory & Legal Clearance:** Written sign-off from Australian financial services counsel regarding AFSL / *Digital Assets Framework Act 2026* / *ASIC v Web3 Ventures* [2026] HCA 21 / AUSTRAC compliance and any required geo-fencing or wholesale investor gating.
> 3. **[ ] Multisig Infrastructure Verified:**
>    - `FOUNDER_TREASURY_SAFE`: Gnosis Safe `3-of-5` (hardware wallet signers, tested with dummy tx on Base Mainnet);
>    - `GUARDIAN_SAFE`: Rapid-response Gnosis Safe `2-of-3` for emergency `pauseDeposits()` / `quarantineAdapter()` / `emergencyRecall()`;
>    - `KEEPER_ADDRESS`: Dedicated hot key funded with `~0.02 ETH` ONLY (strictly holds `ALLOCATOR_ROLE`, zero admin/withdrawal rights).
> 4. **[ ] Explicit Founder Authorization:** Founder explicitly reviews gas simulation, verifies target addresses, and signs deployment transactions using hardware wallet / Safe signer (never plaintext `.env` keys in production).

---

## 2. Public Testnet Deployment (Base Sepolia — Chain ID 84532)

### Prerequisites
- Fund a dedicated testnet deployer wallet with ~`0.05 Base Sepolia ETH` from Coinbase CDP / Alchemy / QuickNode Base Sepolia faucet (free testnet ETH; note faucets require interactive auth/CAPTCHA completed directly by the founder).
- Obtain a free `BASESCAN_API_KEY` from [basescan.org](https://basescan.org/myapikey).

### Deployment & Automated Basescan Verification Command
```bash
cd contracts
export BASE_SEPOLIA_RPC_URL="https://sepolia.base.org"
export BASESCAN_API_KEY="<YOUR_BASESCAN_API_KEY>"

# Deploy full protocol stack (mocks + 48h Timelock + PegGuard + CairnVault + CairnFeeSplitter + 4 Adapters + $100 dead-share seed)
forge script script/DeployTestnet.s.sol:DeployTestnet \
  --rpc-url "$BASE_SEPOLIA_RPC_URL" \
  --account <foundry-keystore-name> \
  --broadcast \
  --verify \
  --etherscan-api-key "$BASESCAN_API_KEY" \
  -vvvv
```

### Post-Testnet E2E Verification Checklist
1. Record all deployed Base Sepolia contract addresses and verify green checkmarks on `sepolia.basescan.org`.
2. Update `web/config.js` (`NETWORKS.baseSepolia.contracts`) with the deployed Base Sepolia addresses and commit to `main` (GitHub Pages auto-redeploys).
3. Execute full end-to-end UI transaction test with MetaMask / Coinbase Wallet on Base Sepolia:
   - Mint test USDC -> Approve -> `deposit()` -> Verify `crnUSDC` balance & share price;
   - Run `keeper/rebalancer.py` -> Verify multi-adapter allocation, caps, and `>=20%` Tier-1 floor;
   - Accrue test yield -> Call `CairnFeeSplitter.distributeAssets()` -> Verify founder treasury receives `8%` fee in USDC;
   - Redeem 100% of user shares -> Verify full principal + 92% net profit returned.

---

## 3. Base Mainnet Deployment (Chain ID 8453 — Guarded Stage 1: \$250,000 Cap)

### Step 3.1: Verified Live Fork Dry-Run (Already Validated Dec 11, 2026)
Our live Base Mainnet fork dry-run (`DeployBaseMainnet.s.sol` against Chain 8453 block `69066370`) confirmed:
- **Estimated Total Gas:** `22,946,004 gas`
- **Estimated Base L2 ETH Cost:** `~0.0002524 ETH` (`< $1.00 USD`)
- **Atomic Post-Deploy Guarantees Verified:**
  - `TimelockController` deployed with `48 hours` (`172,800s`) delay, owned by `FOUNDER_TREASURY_SAFE`;
  - `ChainlinkPegGuard` wired to live Base USDC/USD (`0x7e86...2bc6B`, `90,000s` staleness) + Base L2 Sequencer Feed (`0xBCF8...433`, `3,600s` grace);
  - `CairnVault` deployed with `800 bps` (8.00%) HWM fee and `250,000e6` Stage-1 cap;
  - `CairnFeeSplitter` wired as `feeRecipient`, governed by `TimelockController`;
  - 4 production adapters registered (`Aave V3 <=35% T1`, `Morpho Gauntlet Prime <=40%`, `Fluid fUSDC <=30%`, `Compound V3 <=25% T1`);
  - Atomic `$100 USDC` dead-share seed burned to `0x...dEaD` (requires deployer to hold `100 USDC` + `0.01 ETH` on Base Mainnet);
  - `DEFAULT_ADMIN_ROLE` granted to `TimelockController` and **renounced by deployer in the same transaction**.

### Step 3.2: Mainnet Broadcast Command (Founder Hardware Wallet Only)
```bash
cd contracts
export BASE_MAINNET_RPC_URL="<PRIVATE_DEDICATED_BASE_MAINNET_RPC>"
export BASESCAN_API_KEY="<YOUR_BASESCAN_API_KEY>"
export FOUNDER_TREASURY_SAFE="0x..."   # 3-of-5 Safe Multisig
export GUARDIAN_SAFE="0x..."           # 2-of-3 Safe Multisig
export KEEPER_ADDRESS="0x..."          # Dedicated constrained keeper EOA

# 1. Dry-run first (NO --broadcast) and inspect every logged address!
forge script script/DeployBaseMainnet.s.sol:DeployBaseMainnet \
  --rpc-url "$BASE_MAINNET_RPC_URL" -vv

# 2. ONLY AFTER EXPLICIT FOUNDER SIGN-OFF + AUDIT + LEGAL CLEARANCE:
forge script script/DeployBaseMainnet.s.sol:DeployBaseMainnet \
  --rpc-url "$BASE_MAINNET_RPC_URL" \
  --ledger \
  --broadcast \
  --verify \
  --etherscan-api-key "$BASESCAN_API_KEY" \
  -vvvv
```

### Step 3.3: Post-Deployment Verification Assertions (Run Immediately via `cast`)
```bash
# Verify deployer has ZERO admin role & Timelock holds DEFAULT_ADMIN_ROLE
cast call $CAIRN_VAULT "hasRole(bytes32,address)(bool)" 0x0000000000000000000000000000000000000000000000000000000000000000 $DEPLOYER   # MUST be false
cast call $CAIRN_VAULT "hasRole(bytes32,address)(bool)" 0x0000000000000000000000000000000000000000000000000000000000000000 $TIMELOCK   # MUST be true
cast call $CAIRN_VAULT "performanceFeeBps()(uint16)"     # MUST be 800
cast call $CAIRN_VAULT "depositCap()(uint256)"           # MUST be 250000000000 ($250k)
cast call $CAIRN_VAULT "totalSupply()(uint256)"          # MUST be >= 100000000000000 ($100 dead seed)
cast call $CAIRN_PEG_GUARD "isPegHealthy()(bool,int256,uint256)" # MUST be true
```

---

## 4. Staged Cap Expansion & Safe Multisig Governance

Pre-built Safe Transaction Builder template is stored at [`deploy/safe-mainnet-batch.base.json`](../deploy/safe-mainnet-batch.base.json) (with verified `setDepositCap(2_000_000e6)` calldata `0x86651203...`).

| Stage | Deposit Cap | Entry Criteria |
|---|---:|---|
| **Stage 1** | **\$250,000** | Initial mainnet launch; 14 days continuous monitoring, >=3 clean rebalances, >=1 live `CairnFeeSplitter` payout |
| **Stage 2** | **\$2,000,000** | Schedule via 48h Timelock (`safe-mainnet-batch.base.json`); Immunefi bounty live; DeFiLlama adapter merged |
| **Stage 3** | **\$25,000,000** | 30+ days zero-incident operation; external liquidity stress verification; second security review |
| **Stage 4** | **\$250,000,000** | Institutional treasury adoption; redundant keeper & multi-RPC alerting infrastructure |

---

## 5. 24/7 Monitoring & Incident Response Activation

1. Populate `.env` from `.env.example` with private Base RPCs and webhook/PagerDuty endpoints.
2. Start the hardened containers:
   ```bash
   docker compose -f deploy/docker-compose.yml up -d
   ```
3. Load [`deploy/prometheus-alerts.yml`](../deploy/prometheus-alerts.yml) into Prometheus/Alertmanager.
4. **Incident Playbook (Guardian 2-of-3 Safe):**
   - **External Venue Exploit / Bad Debt:** Immediately call `vault.quarantineAdapter(badAdapter)` (atomically blocks inflows & marks value to withdrawable amount, stopping asymmetric bank runs), then call `vault.emergencyRecall(badAdapter)` to sweep all recoverable liquidity.
   - **USDC Depeg / Oracle Failure:** `ChainlinkPegGuard` automatically blocks deposits & rebalance pushes; confirm user exits remain open.
   - **Permanent Protocol Insolvency:** After 48-hour public notice via `TimelockController`, execute `vault.forceRemoveAdapter(deadAdapter)`.
