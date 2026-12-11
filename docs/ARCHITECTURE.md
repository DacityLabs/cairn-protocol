# Cairn Protocol — Technical Architecture Specification

## 1. System Overview

Cairn Protocol is a modular, non-custodial, contagion-isolated **ERC-4626** stablecoin meta-vault designed for **Base Mainnet (Chain ID 8453)**. It aggregates organic lending yields across four independent, audited money markets while enforcing hard on-chain exposure limits, a yield-bearing instant liquidity floor, Chainlink + L2 Sequencer circuit breakers, and transparent High-Water-Mark (HWM) founder fee routing.

```mermaid
flowchart TD
    Users["Depositors / DAOs / Wallets (USDC)"] -->|deposit / withdraw / redeem| Vault["CairnVault (crnUSDC, ERC-4626)"]
    Keeper["Constrained Keeper (ALLOCATOR_ROLE)"] -->|rebalance within caps & floors| Vault
    Guardian["Guardian Safe (GUARDIAN_ROLE)"] -->|pauseDeposits / quarantine / emergencyRecall| Vault
    Timelock["48h TimelockController (DEFAULT_ADMIN_ROLE)"] -->|governed updates| Vault
    Timelock -->|configureSplit / setTreasury| Splitter["CairnFeeSplitter"]
    FounderSafe["Founder Treasury Safe (3-of-5)"] -->|propose & execute| Timelock

    Vault -->|checkPeg & L2 Sequencer| PegGuard["ChainlinkPegGuard"]
    PegGuard --> CLFeed["Chainlink USDC/USD (Base)"]
    PegGuard --> SeqFeed["Chainlink Base L2 Sequencer Feed"]

    Vault -->|8% HWM profit fee shares| Splitter
    Splitter -->|>= 50% floor (default 100%)| FounderSafe
    Splitter -->|Optional B2B Rev-Share| Partners["Wallet / Integrator Partners"]

    Vault -->|<= 35% Cap, Tier-1 Liquid| Aave["AaveV3Adapter -> Aave V3 Base"]
    Vault -->|<= 40% Cap, 0% Fee Core| Morpho["ERC4626Adapter -> Morpho Gauntlet Prime"]
    Vault -->|<= 30% Cap, 0% Fee Core| Fluid["ERC4626Adapter -> Fluid Lending fUSDC"]
    Vault -->|<= 25% Cap, Tier-1 Liquid| Comp["CompoundV3Adapter -> Compound V3 Comet"]
```

---

## 2. Smart Contract Inventory & Bytecode Budget (Solc 0.8.24, EVM Cancun)

All contracts compile cleanly well beneath the EIP-170 runtime bytecode ceiling (`24,576 B`):

| Contract | File | Runtime Size | EIP-170 Margin | Purpose |
|---|---|---:|---:|---|
| `CairnVault` | `contracts/src/CairnVault.sol` | `23,027 B` | `1,549 B` | Core ERC-4626 vault, HWM fees, contagion caps, liquidity waterfall, circuit breakers |
| `CairnFeeSplitter` | `contracts/src/CairnFeeSplitter.sol` | `9,842 B` | `14,734 B` | Permissionless fee share/USDC distributor with >=50% founder floor & blacklist-safe claims |
| `ChainlinkPegGuard` | `contracts/src/ChainlinkPegGuard.sol` | `2,642 B` | `21,934 B` | Immutable Chainlink USDC/USD peg, 25h staleness & Base L2 sequencer guard |
| `AaveV3Adapter` | `contracts/src/adapters/AaveV3Adapter.sol` | `7,216 B` | `17,360 B` | Direct Aave V3 Pool supply/withdraw adapter with active/paused bitmap checks |
| `ERC4626Adapter` | `contracts/src/adapters/ERC4626Adapter.sol` | `7,312 B` | `17,264 B` | Generic zero-middleman ERC-4626 adapter (Morpho Gauntlet Prime & Fluid Lending `fUSDC`) |
| `CompoundV3Adapter` | `contracts/src/adapters/CompoundV3Adapter.sol` | `6,778 B` | `17,798 B` | Direct Compound V3 Comet (`cUSDCv3`) adapter with `isWithdrawPaused()` guard |

---

## 3. Verified Live Base Mainnet Dependencies

All external addresses were verified directly on Base Mainnet (Chain ID 8453) via `cast call` on December 11, 2026:

| Dependency | Base Mainnet Address | Role in Cairn |
|---|---|---|
| Circle Native `USDC` | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` | Vault underlying asset (6 decimals) |
| Aave V3 Pool (`aBasUSDC`) | `0xA238Dd80C259a72e81d7e4664a9801593F98d1c5` | Tier-1 Liquid Anchor (`<= 35%` cap) |
| Morpho Gauntlet USDC Prime (`gtUSDCp`) | `0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61` | Zero-fee credit core (`<= 40%` cap) |
| Fluid Lending `fUSDC` | `0xf42f5795D9ac7e9D757dB633D693cD548Cfd9169` | Zero-fee high-efficiency core (`<= 30%` cap) |
| Compound V3 Comet (`cUSDCv3`) | `0xb125E6687d4313864e53df431d5425969c15Eb2F` | Tier-1 Independent Codebase Backup (`<= 25%` cap) |
| Chainlink USDC/USD Feed | `0x7e860098F58bBFC8648a4311b374B1D669a2bc6B` | Peg bounds (`$0.985`–`$1.015`, 25h max staleness) |
| Chainlink Base L2 Sequencer Feed | `0xBCF85224fc0756B9Fa45aA7892530B47e10b6433` | L2 uptime check + 1h post-outage grace period |

---

## 4. Core Financial Mechanics

### 4.1 Virtual-Offset ERC-4626 Accounting & High-Water-Mark (HWM) Fees
- `crnUSDC` uses 12 decimals (`asset.decimals() = 6` + `VIRTUAL_DECIMALS_OFFSET = 6`, `VIRTUAL_SHARES = 1e6`).
- Share price is computed consistently with ERC-4626 virtual-offset math (`C-01` hardened):
  ```solidity
  price = Math.mulDiv(assets + 1, PRICE_SCALE * VIRTUAL_SHARES, supply + VIRTUAL_SHARES, Math.Rounding.Floor);
  ```
- Performance fees crystallize **only** when `currentPrice > highWaterMark`:
  - `profitAssets = (currentPrice - highWaterMark) * (supply + VIRTUAL_SHARES) / (PRICE_SCALE * VIRTUAL_SHARES)`
  - `feeAssets = profitAssets * performanceFeeBps / 10_000`
  - `feeShares = feeAssets * (supply + VIRTUAL_SHARES) / (assets + 1 - feeAssets)` (floor rounding, preventing fee over-extraction).
  - `highWaterMark` updates to the post-fee share price. During any drawdown, **zero fees accrue** until share price exceeds the prior peak.

### 4.2 Withdrawal Liquidity Waterfall
When a user calls `withdraw()` or `redeem()`, `CairnVault._ensureLiquidity()` sources USDC in deterministic safety order inside `try/catch` blocks (`H-01`):
1. **Idle USDC balance** held directly in `CairnVault`;
2. **Tier-1 Instant Liquidity adapters** (`Aave V3`, `Compound V3`);
3. **Non-Tier-1 Core Credit adapters** (`Morpho`, `Fluid`), pulling up to each adapter's live `maxWithdraw()`.

If an adapter reverts or hits 100% utilization (`maxWithdraw == 0`), the waterfall cleanly skips it and fulfills exits from healthy adapters. `maxWithdraw()` and `maxRedeem()` reflect actual `totalLiquidAssets()`.

### 4.3 Constrained Rebalance Guardrails
Every keeper `rebalance(pulls, pushes)` call enforces:
1. **Duplicate / Wash-Trade Rejection (`M-05`):** An adapter cannot appear twice or in both `pulls` and `pushes`.
2. **Pull-Only Crisis Exemption (`H-05`):** When `pushes.length == 0`, the keeper can de-risk capital back to idle USDC even if deposits are paused, Chainlink peg is tripped, or Tier-1 liquidity is below floor.
3. **Push Invariants (when `pushes.length > 0`):**
   - `depositsPaused == false` and `ChainlinkPegGuard.checkPeg()` passes (USDC within `[$0.985, $1.015]`, fresh `<= 25h`, Base L2 Sequencer UP > 1h);
   - Rebalance cooldown (`minRebalanceInterval >= 5 min`, launch `1 hour`) respected;
   - Per-adapter loss circuit breaker (`maxAdapterLossBps = 50 bps`, 10-wei dust tolerance) passes on every push target;
   - Post-rebalance per-adapter allocation `<= maxAllocationBps` of `totalAfter` (each capped `<= 50%` immutable ceiling);
   - Post-rebalance `tier1LiquidAssets >= minLiquidTierBps` (20.00%) of `totalAfter`;
   - Round-trip value drift `<= maxRebalanceSlippageBps` (10 bps).

---

## 5. Role & Permission Matrix

| Capability | `DEFAULT_ADMIN_ROLE` (48h Timelock) | `GUARDIAN_ROLE` (Guardian Safe) | `ALLOCATOR_ROLE` (Keeper) | Permissionless User |
|---|:---:|:---:|:---:|:---:|
| Deposit / Mint (when unpaused & peg healthy) | — | — | — | Yes |
| Withdraw / Redeem (NEVER paused) | — | — | — | **Always Yes** |
| Accrue HWM Fee / Distribute Fee Splitter | — | — | — | Yes |
| Rebalance across whitelisted adapters | — | — | Constrained | — |
| Pause Deposits / Lower Adapter Cap | Yes | **Instant** | — | — |
| `emergencyRecall(adapter)` / `quarantineAdapter()` | — | **Instant** | — | — |
| Add Adapter / Raise Cap (<=50%) / Lift Quarantine | **48h Delay** | No | No | No |
| Force-Remove Dead Adapter (`forceRemoveAdapter`) | **48h Delay** | No | No | No |
| Update Fee (<=15%) / Fee Recipient / PegGuard | **48h Delay** | No | No | No |
| Extract User USDC Principal or Receipt Tokens | **IMPOSSIBLE** | **IMPOSSIBLE** | **IMPOSSIBLE** | Own shares only |
