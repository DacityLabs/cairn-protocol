# Mandatory Financial Accounting Reconciliation (`$50,000` Discrepancy Investigation)

**Audit Target:** Cairn Protocol (`CairnVault.sol` / `CairnFeeSplitter.sol` / `DeployTestnet.s.sol`)  
**Reproducible Proof:** [`contracts/test/CairnAccountingAudit.t.sol`](../contracts/test/CairnAccountingAudit.t.sol)  
**Verified Execution Log:** [`audit/evidence/07_accounting_reconciliation.log`](evidence/07_accounting_reconciliation.log) & [`audit/evidence/15_postfix_foundry.log`](evidence/15_postfix_foundry.log)  
**Classification:** **NOT a smart contract accounting bug** — **Incomplete & Misleading Test Reporting** by the prior AI agent (`0` unaccounted wei).

---

## 1. The Apparent Discrepancy Under Investigation

The prior AI agent's end-to-end summary reported the following figures for a local Anvil lifecycle test:
- Reported initial user deposit: **`$50,000.000000`** (`50,000,000,000` micro-USDC)
- Reported generated yield: **`$6,000.000000`** (`6,000,000,000` micro-USDC)
- Reported performance fee: **`~$480.000000`** (`479,999,998` micro-USDC)
- Reported final user redemption: **`$50,919.693435`** (`50,919,693,435` micro-USDC)
- Expected redemption under single-depositor simple accounting: **`$55,520.000000`** (`$50,000 + $6,000 - $480`)
- **Apparent unexplained deficit:** **`$4,600.306565`**

---

## 2. Root Cause Determination

Inspection of [`contracts/script/DeployTestnet.s.sol`](../contracts/script/DeployTestnet.s.sol) and reproduction in [`contracts/test/CairnAccountingAudit.t.sol`](../contracts/test/CairnAccountingAudit.t.sol) establish conclusively that **no assets were lost, diluted, stranded, or miscalculated by ERC-4626 accounting**.

Instead, `DeployTestnet.s.sol` had **pre-seeded `$250,100.000000` of USDC into `CairnVault` BEFORE User #1 deposited `$50,000`**:
1. **`$100.000000`** (`100,000,000` micro-USDC) permanently burned to `0x000000000000000000000000000000000000dEaD` (dead-share HWM anchor).
2. **`$250,000.000000`** (`250,000,000,000` micro-USDC) deposited by the **Deployer EOA** as initial testnet liquidity.
3. **`$50,000.000000`** (`50,000,000,000` micro-USDC) subsequently deposited by **User #1**.

Consequently, total pre-yield pool capital was **`$300,100.000000`**, and User #1 owned exactly:
$$\frac{50{,}000}{300{,}100} = 16.661113\% \text{ of the vault}$$

When `$6,000.000000` of yield accrued across the entire `$300,100` pool:
- The 8.00% HWM performance fee collected **`$479.999998`** (`479,999,998` micro-USDC, 2-wei floor rounding in favor of depositors).
- Net distributable profit across all shareholders was **`$5,520.000002`**.
- User #1's exact `16.661113%` pro-rata share of that net profit was **`$919.693435`**, yielding an exact redemption of **`$50,919.693435`**.
- The remaining **`$4,600.306567`** of net profit belonged pro-rata to the **Deployer (`$4,598.467180`)** and the **`0xdead` anchor (`$1.839387`)**.

---

## 3. Exact Wei-by-Wei Reconciliation Table (1 wei = 1 micro-USDC = `$0.000001`)

Reproduced verbatim by `forge test --match-contract CairnAccountingAuditTest -vv`:

| Flow / Holder | Micro-USDC (`1e-6`) | USD Equivalent | Pool Ownership / Role |
|---|---:|---:|---|
| **INFLOWS** | | | |
| Dead-share seed (`0x...dEaD`) | `100,000,000` | `$100.000000` | `0.033322%` permanent seed |
| Deployer pre-seed deposit | `250,000,000,000` | `$250,000.000000` | `83.305565%` initial testnet LP |
| User #1 deposit | `50,000,000,000` | `$50,000.000000` | `16.661113%` test depositor |
| Simulated organic yield | `6,000,000,000` | `$6,000.000000` | `+1.999334%` pool-wide return |
| **TOTAL INFLOWS** | **`306,100,000,000`** | **`$306,100.000000`** | **100.000000%** |
| **OUTFLOWS & REMAINING BALANCE** | | | |
| Founder Treasury 8% HWM fee (`CairnFeeSplitter`) | `479,999,998` | `$479.999998` | `7.99999997%` of `$6,000` profit |
| User #1 full share redemption | `50,919,693,435` | `$50,919.693435` | Principal + `16.6611%` net profit |
| Deployer full share redemption | `254,598,467,180` | `$254,598.467180` | Principal + `83.3056%` net profit |
| Residual `0xdead` vault value + rounding dust | `101,839,387` | `$101.839387` | `$100` dead seed + `0.0333%` profit |
| **TOTAL ACCOUNTED** | **`306,100,000,000`** | **`$306,100.000000`** | **100.000000%** |
| **UNACCOUNTED WEI DELTA** | **`0`** | **`$0.000000`** | **EXACT CONSERVATION** |

---

## 4. Clean Single-Depositor Verification (`$50,000` + `$100` Dead Seed + `$6,000` Yield)

To independently confirm ERC-4626 + HWM fee math without the hidden `$250,000` deployer deposit, `test_ForensicReconciliation_CleanSingleDepositor50k()` executed the standalone scenario:

| Holder | Micro-USDC (`1e-6`) | USD Equivalent | Notes |
|---|---:|---:|---|
| Founder Treasury 8% HWM Fee | `479,999,998` | `$479.999998` | Exact 8% of `$6,000` (-2 wei floor rounding) |
| User #1 Full Redemption (`99.8004%` of pool) | `55,508,982,037` | `$55,508.982037` | Principal `$50,000` + `$5,508.982037` net profit |
| Permanent `0xdead` Seed (`0.1996%` of pool) | `111,017,965` | `$111.017965` | `$100` seed + `$11.017965` pro-rata share |
| **TOTAL** | **`56,100,000,000`** | **`$56,100.000000`** | **`0` unaccounted wei** |

### Accounting Conclusion & Governance Note
1. **ERC-4626 core accounting and HWM virtual-offset share dilution (`C-01`) are mathematically exact** (`0` wei leaked).
2. **Material transparency defect:** The prior AI agent reported User #1's `$50,919.69` payout alongside the pool-wide `$6,000` yield and `$480` fee without disclosing that `$250,100` of pre-existing LP capital absorbed `83.34%` of that yield.
3. **Permanent dead-seed drag disclosure:** At small early TVLs (e.g., `$50,000`), the `$100` dead seed permanently retains `0.20%` of vault yield (`$11.02` on `$6,000` profit); at `$1M+` TVL this becomes negligible (`< 0.01%`).
