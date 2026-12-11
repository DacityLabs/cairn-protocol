# Adversarial Smart Contract Security Audit Report ($1B TVL Threat Model)

**Audit Target:** Cairn Protocol (`contracts/src/*`, `contracts/script/*`, `.github/workflows/ci.yml`)  
**Baseline Commit Audited:** `51d739` (`v1.1`)  
**Remediated Branch:** `audit/independent-adversarial-review` (`v1.2`)  
**PoC & Regression Suite:** [`contracts/test/CairnAdversarialAudit.t.sol`](../contracts/test/CairnAdversarialAudit.t.sol)  
**Pre-Fix PoC Log:** [`audit/evidence/08_adversarial_pocs.log`](evidence/08_adversarial_pocs.log)  
**Post-Fix Verification Logs:** [`audit/evidence/14_postfix_sizes.log`](evidence/14_postfix_sizes.log), [`15_postfix_foundry.log`](evidence/15_postfix_foundry.log), [`16_postfix_base_fork.log`](evidence/16_postfix_base_fork.log), [`17_postfix_slither.log`](evidence/17_postfix_slither.log), [`18_postfix_halmos.log`](evidence/18_postfix_halmos.log)

> [!CAUTION]
> **MANDATORY HUMAN AUDIT GATE:** Automated testing, fuzzing, invariant testing, Slither, and Halmos symbolic verification **DO NOT** replace an independent, multi-week human security audit (e.g., Spearbit, Trail of Bits, OpenZeppelin, Cantina, or ChainSecurity). Cairn Protocol MUST NOT accept public mainnet capital prior to independent human audit sign-off and remediation verification.

---

## 1. Executive Security Summary

Treating Cairn Protocol as if it will eventually custody **`$1,000,000,000`** in third-party USDC, our independent adversarial audit disproved the prior agent's claim that v1.1 had resolved all High and Medium security defects. We discovered and produced reproducible local Foundry exploits for **3 new High-severity defects**, **4 new Medium-severity defects**, and **1 Low/CI assurance defect** (`ADV-01` through `ADV-08`).

All 8 findings have been **remediated in v1.2** on branch `audit/independent-adversarial-review`, verified with **31/31 local Foundry tests**, **3/3 live Base Mainnet fork tests**, **16,384 expanded stateful invariant calls**, **strict Slither `--fail-high`** (removing `|| true`), and **2/2 Halmos formal proofs** while keeping [`CairnVault`](../contracts/src/CairnVault.sol) (`24,159 B`) strictly beneath the EIP-170 `24,576 B` bytecode ceiling.

| ID | Severity | Title | Reproducible PoC (v1.1) | Status in v1.2 |
|---|---|---|---|---|
| **ADV-01** | **HIGH** | `deposit()` / `mint()` bypass 0.50% adapter loss circuit breaker | Confirmed (`+$50k` deposited after `-25%` bad debt) | **FIXED & REGRESSION-TESTED** |
| **ADV-02** | **HIGH** | Permissionless `syncAdapterHighWater()` enables 48h adapter push DoS | Confirmed (unprivileged caller locked `a2` pushes) | **FIXED & REGRESSION-TESTED** |
| **ADV-03** | **HIGH** | Quarantine haircut + liquidity recovery extracts phantom 8% fee from forfeited principal | Confirmed (`$2,798.60` fee skimmed with `$0` yield) | **FIXED & REGRESSION-TESTED** |
| **ADV-04** | **MEDIUM** | Permissionless `ERC4626Adapter.refreshRateCheckpoint()` zeroes on-chain APY telemetry | Confirmed (`499 bps -> 0 bps` via unprivileged call) | **FIXED & REGRESSION-TESTED** |
| **ADV-05** | **MEDIUM** | `DeployBaseMainnet.s.sol` silently skips `$100` dead-share seed if deployer lacks USDC | Code verified (admin burned to 48h timelock unseeded) | **FIXED (`require` + opt-in dry-run)** |
| **ADV-06** | **MEDIUM** | `rebalance()` pull & `ERC4626Adapter._currentShareRate()` revert on impaired quarantined venue | Confirmed (`VENUE_TOTAL_ASSETS_REVERT` blocked `$5k` pull) | **FIXED & REGRESSION-TESTED** |
| **ADV-07** | **MEDIUM** | Compromised hot keeper bleeds `2.07%` TVL in 48h via sub-threshold hourly slippage churn | Confirmed (`207 bps` = `$4,160` lost on `$200k` in 48h) | **FIXED (`<=25 bps/24h` rolling cap)** |
| **ADV-08** | **LOW/CI** | CI hides Slither failures (`|| true`), omits 2/4 Halmos proofs (timeout), narrow invariant handler | Confirmed (165 Slither msgs, 2 Halmos timeouts) | **REMEDIATED (CI + Invariants; Halmos gap disclosed)** |

---

## 2. Detailed Findings, PoCs, Remediations & Verification

### [ADV-01] HIGH — User Inflows (`deposit`/`mint`) Never Enforce Adapter Loss Circuit Breaker
- **Root Cause:** Documentation and [`web/index.html`](../web/index.html) claimed `"Per-Adapter Loss Circuit Breaker: 0.50% Drop Halts Inflows"`. In commit `51d739`, `maxAdapterLossBps` was checked ONLY inside `rebalance()` pushes (`CairnVault.sol:575`) and **never** inside `deposit()`, `mint()`, or `maxDeposit()`.
- **Preconditions:** Any non-quarantined adapter suffers a bad-debt event `> 0.50%` before the Guardian manually pauses deposits or calls `quarantineAdapter()`.
- **Reproducible PoC (v1.1):** In `testPoC_ADV01_DepositIgnoresAdapterLossCircuitBreaker()`, after Venue 2 suffered `-25%` (`-$17,500`) bad debt, an uninformed user deposited `$50,000` and minted shares unhindered.
- **Financial Impact:** At `$1B` TVL, uninformed inflows enter an impaired vault while sophisticated bots front-run Guardian quarantine to arbitrage stale NAV or dilute recovery claims.
- **Remediation (v1.2):** Added `_checkAdaptersHealthyForInflow(bool revertOnFail)` in [`CairnVault.sol`](../contracts/src/CairnVault.sol#L1055-L1075), invoked by `maxDeposit()` (returns `0`), `deposit()`, and `mint()` (reverts with `AdapterLossCircuitBreaker`). Withdrawals remain 100% open.
- **Verification:** `test_Regression_ADV01_AdapterLossHaltsDepositsAndMints()` passes cleanly.

### [ADV-02] HIGH — Permissionless `syncAdapterHighWater()` Enables 48-Hour Adapter Push DoS
- **Root Cause:** `CairnVault.syncAdapterHighWater(address adapter)` had `external` visibility with zero access control (`CairnVault.sol:621`).
- **Preconditions:** Any underlying ERC-4626 or lending venue experiences a temporary `+0.51%` valuation spike (e.g., direct donation, flash-manipulable exchange rate, or interest rebate) that subsequently reverts.
- **Reproducible PoC (v1.1):** An unprivileged attacker called `syncAdapterHighWater(a2)` during a transient `+1%` (`+$700`) balance bump; once unwound, keeper pushes to `a2` permanently reverted with `AdapterLossCircuitBreaker(a2, 70000000000, 70699999999)` until 48-hour timelocked `resetAdapterAccounting()` executed.
- **Financial Impact:** Zero-cost DoS disabling allocation to any venue for 48+ hours (and with `ADV-01` fixed, would also halt all vault deposits for 48 hours!).
- **Remediation (v1.2):** Restricted `syncAdapterHighWater()` strictly to `ALLOCATOR_ROLE` or `GUARDIAN_ROLE` (`_checkRole(ALLOCATOR_ROLE)`).
- **Verification:** `test_Regression_ADV02_SyncAdapterHighWaterRestrictedToAuthorizedRoles()` confirms unprivileged callers revert with `AccessControlUnauthorizedAccount`.

### [ADV-03] HIGH — Quarantine Haircut + Liquidity Recovery Extracts Phantom 8% Fee on Forfeited Principal
- **Root Cause:** When Guardian calls `quarantineAdapter()`, the adapter is marked down to `min(totalAssets, maxWithdraw)`. If a temporary 100%-utilization liquidity crunch occurs (zero actual bad debt) and Alice exits at a `35%` haircut, her forfeited illiquid claim accrues to remaining holder Bob's share price once borrowers repay. Because `_calcPendingFee()` did not freeze during quarantine and `liftQuarantine()` did not ratchet `highWaterMark`, **8% of Alice's forfeited principal was minted to the Founder as "profit"** even with `$0` yield earned!
- **Reproducible PoC (v1.1):** In `testPoC_ADV03_QuarantineRecoveryChargesPhantomFeeOnForfeitedPrincipal()`, with **zero yield generated**, Alice exited during quarantine at `< $66k`; once borrowers repaid, calling `accruePerformanceFee()` + `distributeAssets()` extracted **`$2,798.60`** (`2,798,600,000` micro-USDC) to the Founder Treasury — even BEFORE `liftQuarantine()` was called!
- **Financial Impact:** At `$1B` TVL, a temporary 35% liquidity freeze with 50% panic exits would allow **~$14,000,000** in illegitimate "performance fees" to be skimmed directly from depositor principal!
- **Remediation (v1.2):**
  1. Added `quarantinedCount` state counter (incremented in `quarantineAdapter()`, decremented in `liftQuarantine()` and `_removeAdapterUnchecked()`).
  2. `_calcPendingFee()` returns `(0, 0)` whenever `quarantinedCount > 0`.
  3. `liftQuarantine()` ratchets `highWaterMark = max(highWaterMark, _computeSharePrice(totalAssets(), totalSupply()))` when the final quarantine lifts, permanently exempting recovered principal from fees while preserving normal 8% fees on genuine new post-recovery yield.
- **Verification:** `test_Regression_ADV03_ZeroPhantomFeeDuringAndAfterQuarantineRecovery()` confirms `$0` fee during and after recovery, and exact 8% (`$400`) on `$5,000` of genuine new post-recovery yield.

### [ADV-04] MEDIUM — Permissionless `ERC4626Adapter.refreshRateCheckpoint()` Zeroes APY Telemetry
- **Root Cause:** `ERC4626Adapter.refreshRateCheckpoint()` was `public`, allowing any external address to call it after `MIN_RATE_WINDOW` (`1 hour`) during any flat/rounding interval and overwrite `cachedApyBps = 0`.
- **Reproducible PoC (v1.1):** Attacker dropped `a2.estimatedApyBps()` from `499 bps` to `0 bps`, poisoning Vault APY views, DeFiLlama adapters, and keeper rebalancing optimization.
- **Remediation (v1.2):** Restricted `refreshRateCheckpoint()` to `onlyVault`, separated internal `_refreshRateCheckpoint()`, and required `>= 1 days` flat rate before zeroing `cachedApyBps`.
- **Verification:** `test_Regression_ADV04_RefreshRateCheckpointProtectedAgainstGriefing()` passes.

### [ADV-05] MEDIUM — Silent Unseeded Deployment Risk in `DeployBaseMainnet.s.sol`
- **Root Cause:** Line 100 used `if (IERC20(BASE_USDC).balanceOf(deployer) >= DEAD_SEED_AMOUNT)`, silently proceeding to renounce `DEFAULT_ADMIN_ROLE` to the 48h Timelock even if the deployer wallet held `< 100 USDC`, leaving mainnet deployed at `totalSupply == 0`.
- **Remediation (v1.2):** Replaced silent `if` with strict `require(IERC20(BASE_USDC).balanceOf(deployer) >= DEAD_SEED_AMOUNT, "INSUFFICIENT_DEAD_SEED_USDC")`, gated only behind explicit `ALLOW_UNSEEDED_DRY_RUN=true` for unfunded dry-runs.

### [ADV-06] MEDIUM — Pull-Only Crisis Recovery Reverts When Quarantined Adapter's `totalAssets()` Reverts
- **Root Cause:** Two coupled paths: (1) `CairnVault.rebalance()` line 558 called `IYieldAdapter(a).totalAssets()` without `try/catch`; (2) `ERC4626Adapter.withdraw()` unconditionally called `_refreshRateCheckpoint()` -> `targetVault.convertToAssets()` BEFORE checking `if (localIdle >= assets)`.
- **Reproducible PoC (v1.1):** With `$5,000` local idle USDC sitting on quarantined `a2` while underlying `v2.totalAssets()` reverted, `keeper` pull-only rebalance reverted with `VENUE_TOTAL_ASSETS_REVERT`.
- **Remediation (v1.2):** Wrapped `IYieldAdapter(a).totalAssets()` in `try/catch` inside `rebalance()` pull loop AND wrapped `targetVault.convertToAssets()` in `try/catch` inside `ERC4626Adapter._currentShareRate()` (returning early if `cur == 0`).
- **Verification:** `test_Regression_ADV06_RebalancePullSucceedsWhenQuarantinedTotalAssetsReverts()` confirms full `$5,000` recovery.

### [ADV-07] MEDIUM — Compromised Hot Keeper Can Bleed `2.07%` TVL in 48 Hours via Sub-Threshold Slippage Churn
- **Root Cause:** `rebalance()` only enforced a per-transaction `maxRebalanceSlippageBps = 10` (`0.10%/tx`) and `1 hour` cooldown with no cumulative daily slippage ceiling.
- **Reproducible PoC (v1.1):** On a venue with `25 bps` round-trip friction (`8.75 bps` vault impact per 35% push — passing the `10 bps` check!), a compromised keeper executing 24 hourly cycles over 48 hours bled **`207 bps` (`2.07%` = `$20.7M` on `$1B` TVL)** before the 48h timelock could replace the keeper!
- **Remediation (v1.2):** Added immutable `MAX_DAILY_SLIPPAGE_BPS = 25` (`0.25%/24h`) tracked over a rolling 24-hour window (`dailySlippageWindowStart`, `dailySlippageUsedBps`), reverting with `DailySlippageBudgetExceeded`. Cuts worst-case 24h bleed by >4x.
- **Verification:** `test_Regression_ADV07_DailyCumulativeSlippageBudgetHaltsKeeperChurn()` confirms compromised keeper halts automatically at `17 bps <= 25 bps`.

### [ADV-08] LOW/INFO — CI Security Gate Weaknesses (`slither || true`, Omitted Halmos Proofs, Narrow Invariants)
- **Findings:**
  1. `.github/workflows/ci.yml` appended `|| true` to Slither, meaning even a newly introduced Critical/High reentrancy would pass CI green! **Fixed:** Replaced with strict `--fail-high` (verified exit code 0 on v1.2).
  2. `CairnVaultInvariant.t.sol` never called `mint()`, `withdraw()`, `simulateLoss()`, `quarantineAdapter()`, or `CairnFeeSplitter.distributeAssets()`. **Fixed:** Expanded handler to all 8 lifecycle actions (16,384 calls, 5/5 invariants passing).
  3. **Unresolved Symbolic Verification Limitation (Honest Disclosure):** `CairnVaultFormal.t.sol` contains 4 `check_*` functions, but only 2 (`check_PerformanceFeeHardCapImmutable`, `check_AdminCannotExtractUnderlyingPrincipal`) pass in `1.60s`. The 2 financial-math proofs (`check_DepositRedeemNoArbitrageAndPrincipalSafe`, `check_HwmFeeBoundedAndIdempotent`) time out under `yices-smt2` due to nonlinear 512-bit `Math.mulDiv` arithmetic. Full formal verification of share-price rounding and HWM math requires Certora CVL or bounded bit-width SMT decomposition during an external audit.

---

## 3. Comprehensive 22-Class $1B TVL Threat-Model Coverage Matrix

| # | Attack Class / Threat Vector | Assessment in v1.2 | Residual Risk / Gate |
|---|---|---|---|
| 1 | ERC-4626 inflation & donation attacks | Mitigated (`VIRTUAL_DECIMALS_OFFSET = 6` + mandatory `$100` dead seed `ADV-05`) | Low |
| 2 | Share-price manipulation | Mitigated (virtual offset + real-time underlying queries + `ADV-01` inflow breaker) | Underlying venue oracle risk |
| 3 | First-depositor attacks | Mitigated (`C-01` virtual-offset HWM + mandatory atomic `$100` seed) | Low |
| 4 | Rounding exploitation | Mitigated (ERC-4626 directional floor/ceil + `M-07` non-zero redeem guard) | Recommend Certora CVL rounding audit |
| 5 | Reentrancy (direct & cross-function) | Mitigated (`nonReentrant` on all state-mutating vault/splitter functions + CEI) | External read-only reentrancy via exotic adapters (avoid non-standard hooks) |
| 6 | Flash-loan manipulation | Mitigated (`ADV-02` restricted `syncAdapterHighWater`, HWM checks) | Underlying ERC-4626 spot-price donation risk |
| 7 | High-water-mark accounting | Mitigated (`C-01` + `ADV-03` quarantine fee freeze & HWM lift ratchet) | Low |
| 8 | Fee dilution / illegitimate fee extraction | Mitigated (`ADV-03` fixed `$2,798` phantom fee bug; `15%` immutable ceiling) | Low |
| 9 | Deposit & redemption ordering | Mitigated (`_accruePerformanceFee()` before mint/burn; `ADV-01` halts deposits on loss) | Latency gap between sub-50bps bad debt and Guardian quarantine |
| 10 | Withdrawal denial of service | Mitigated (`H-01` `try/catch` waterfall + `ADV-06` pull `try/catch` + withdrawals never paused) | Underlying 100% utilization freezes still cap `maxWithdraw()` |
| 11 | Malicious or compromised adapters | Mitigated (48h Timelock `addAdapter`, `<=50%` immutable cap, Guardian `quarantineAdapter`) | Compromised 3-of-5 Safe + 48h inaction could onboard malicious adapter |
| 12 | Oracle manipulation & stale data | Mitigated (`ChainlinkPegGuard`: `$0.985–$1.015`, 25h heartbeat, Base Sequencer 1h grace) | Chainlink multisig/feed failure halts inflows (exits stay open) |
| 13 | Governance & privilege escalation | Mitigated (48h `TimelockController`, immutable fee/cap ceilings, `Halmos` proved non-custodial) | Multisig signer collusion / operational key security |
| 14 | Keeper compromise | Hardened (`ADV-07` rolling `25 bps/24h` slippage cap + `10 bps/tx` + `1h` cooldown + caps) | Compromised keeper can still misallocate yield within caps until Guardian pauses |
| 15 | Guardian compromise | Bounded (`GUARDIAN_ROLE` can ONLY pause deposits, lower caps, recall, or quarantine — cannot steal or unpause) | Malicious Guardian can DoS deposits/rebalances for 48h until Timelock revokes role |
| 16 | Timelock bypass | Mitigated (Deployer renounces `DEFAULT_ADMIN_ROLE` atomically; `TimelockController` sole admin) | Must verify on-chain tx trace prior to any mainnet deposit |
| 17 | USDC blacklist & freeze scenarios | Partial: `CairnFeeSplitter` (`M-02`) isolates blacklisted partners; **RESIDUAL:** Circle blacklisting `CairnVault` or an adapter itself permanently freezes USDC (systemic to all USDC DeFi) | Unavoidable Circle issuer risk — explicitly disclosed |
| 18 | Insolvent underlying protocols | Mitigated (`<=40%` caps, `ADV-01` inflow halt, `C-02` Guardian quarantine, `forceRemoveAdapter`) | Depositor principal still loses `cap% * badDebt%` |
| 19 | Cross-protocol contagion | **PARTIAL / ECONOMIC EXPOSURE:** Live check revealed `89.1%` of `gtUSDCp` is backed by `cbBTC`, overlapping with Aave/Compound Base `cbBTC` collateral! | Architecture caps venues, NOT shared collateral assets! |
| 20 | MEV-related losses | Low (zero DEX swaps; direct 1:1 USDC money-market deposits/withdrawals) | Negligible on direct lending adapters |
| 21 | Emergency shutdown & recovery | Verified (`pauseDeposits`, `emergencyRecallFromAdapter`, `quarantineAdapter`, `forceRemoveAdapter`) | Requires 24/7 Guardian multisig response SLA |
| 22 | Irrecoverable or stranded assets | Mitigated (`M-03` dust sweep, `M-04` `rescueAdapterToken`, `ADV-06` pull recovery) | Permanently bricked external protocol cannot be recovered on-chain |
