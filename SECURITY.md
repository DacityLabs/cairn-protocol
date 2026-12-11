# Security Policy — Cairn Protocol

## Pre-Mainnet Audit Gate (Mandatory)

> **CRITICAL NOTICE:** Cairn Protocol smart contracts have completed automated security engineering (Foundry unit/regression/fuzz/invariant suites, Slither static analysis, Halmos symbolic formal verification, local Anvil E2E validation, Base Mainnet fork verification, and an internal adversarial audit resolving all 2 Critical, 5 High, and 7 Medium findings). **However, Cairn Protocol has NOT yet undergone an independent third-party human smart contract security audit.**
>
> **Do NOT deposit real mainnet funds** until:
> 1. At least one (recommended: two) independent Tier-1 human smart contract audit firms (e.g., Spearbit, Trail of Bits, Cantina, OpenZeppelin, Pashov Audit Group) publish final audit reports with 100% remediation of Critical/High/Medium findings;
> 2. A live Immunefi bug bounty program (minimum \$100,000 Critical bounty, scaling to 10% of TVL capped at \$1,000,000) is active;
> 3. Australian financial services legal counsel confirms compliant launch structure.

---

## Non-Custodial Architectural Guarantees

Cairn Protocol is engineered so that **neither the founder, nor governance, nor the automated keeper can arbitrarily extract user principal**:

1. **No Unrestricted Sweep:** `CairnVault.rescueStrayToken()` and `BaseAdapter.rescueToken()` strictly revert (`ProtectedAsset`) on `USDC`, `crnUSDC`, and adapter receipt tokens (`aBasUSDC`, `gtUSDCp`, `fUSDC`, `cUSDCv3`). Formally proved via Halmos (`check_AdminCannotExtractUnderlyingPrincipal`).
2. **Withdrawals Never Paused:** Even during a USDC depeg, Base L2 sequencer downtime, or Guardian emergency deposit pause, users can always exit via `withdraw()` / `redeem()` up to `totalLiquidAssets()`.
3. **Immutable Hard Ceilings:**
   - `MAX_PERFORMANCE_FEE_BPS = 1_500` (15.00% immutable ceiling; launch fee = 8.00% HWM; formally proved via Halmos).
   - `MAX_ADAPTER_CAP_BPS = 5_000` (50.00% single-protocol exposure ceiling).
   - `MAX_SLIPPAGE_BPS = 100` (1.00% max rebalance slippage ceiling).
   - `MIN_REBALANCE_INTERVAL_FLOOR = 5 minutes` (anti-churn floor; launch = 1 hour).
4. **48-Hour TimelockController:** Every governance parameter change (`addAdapter`, `setPerformanceFeeBps`, `setFeeRecipient`, `setPegGuard`, `forceRemoveAdapter`, `liftQuarantine`, `setDepositCap`) requires a 48-hour public delay via `TimelockController` owned by a multi-sig Safe, giving depositors 48 hours to exit freely before any change executes.
5. **Constrained Automation:** `ALLOCATOR_ROLE` (keeper) can ONLY move funds between pre-whitelisted adapters, cannot withdraw to external addresses, cannot violate per-adapter caps, cannot breach the 20% Tier-1 instant liquidity floor on pushes, and cannot bypass the 0.50% per-adapter loss circuit breaker.
6. **Contagion Quarantine (`C-02`):** `GUARDIAN_ROLE` can atomically `quarantineAdapter()` on a compromised or bad-debt venue — blocking inflows and marking its value strictly to `min(totalAssets, maxWithdraw)` so healthy depositors are protected from asymmetric bank runs while withdrawals from healthy venues stay open.

---

## Reporting a Vulnerability

Please **DO NOT** open public GitHub issues for suspected smart contract, oracle, or infrastructure vulnerabilities.

- **Responsible Disclosure Channel:** Use GitHub Private Security Advisories (`Security -> Advisories -> Report a vulnerability`) on `DacityLabs/cairn-protocol`.
- **Target Response SLA:**
  - Initial acknowledgement: within 24 hours.
  - Severity triage & reproduction: within 48 hours.
  - Fix verification & coordinated disclosure: prior to public announcement.

## Planned Post-Audit Bug Bounty Scope (Immunefi Target)

| Severity | Impact Examples | Target Reward (Post-Mainnet) |
|---|---|---|
| **Critical** | Direct theft of user principal, permanent freezing of funds, share-price/HWM insolvency | 10% of funds at risk (min \$50,000, max \$1,000,000) |
| **High** | Temporary freezing of withdrawals >24h, theft of accrued yield/fees, circuit-breaker bypass | \$10,000 – \$50,000 |
| **Medium** | Griefing, DoS of keeper rebalance, accounting drift >0.1% | \$2,500 – \$10,000 |
| **Low** | Minor gas inefficiencies, non-exploitable edge cases | \$500 – \$2,500 |
