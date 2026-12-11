# Cairn Protocol — Material Financial, Technical & Regulatory Risk Disclosures

Depositing digital assets into decentralized smart contracts involves **substantial risk of partial or total loss of capital**. Before interacting with Cairn Protocol (`crnUSDC`), every user and treasury committee must independently evaluate the following material risks:

---

## 1. Pre-Audit Software Notice
- **Current Status:** Automated verification (Foundry unit/regression/fuzz/invariant suites, Slither, Halmos symbolic proofs, live Base Mainnet fork testing, and internal adversarial review) has been completed. **An independent third-party human smart contract security audit has NOT yet been completed.**
- **Action Required:** Users must **NOT** deposit real mainnet assets until independent human audit reports are published and verified.

## 2. Smart Contract & Integration Risk
- **Cairn Core Contracts:** Despite formal verification, fuzzing, and defense-in-depth engineering, undiscovered bugs in `CairnVault`, `CairnFeeSplitter`, `ChainlinkPegGuard`, or adapter contracts could result in loss or locking of funds.
- **Third-Party Protocol Risk:** Cairn allocates deposited `USDC` into external, independently governed DeFi protocols (**Aave V3**, **Morpho / Gauntlet Prime**, **Fluid Lending**, **Compound V3**). An exploit, governance attack, oracle manipulation, or bad-debt event in any underlying protocol can cause losses to `crnUSDC` holders.
  - *Mitigation (Not Elimination):* Cairn enforces hard per-adapter allocation caps (`<= 35%–40%`, immutable `50%` ceiling) and Guardian `quarantineAdapter()` to bound contagion, but losses up to an impaired venue's current allocation remain possible.

## 3. Liquidity & Utilization Risk
- During extreme market stress (such as the April 2026 lending utilization spike), one or more underlying venues may temporarily reach **100% utilization**, preventing immediate withdrawal of the portion of TVL deployed in that venue.
- *Mitigation:* Cairn maintains a `>= 20%` Yield-Bearing Tier-1 Liquidity Floor (`Aave V3` + `Compound V3`) and a fail-safe `try/catch` withdrawal waterfall so unaffected liquidity remains withdrawable. However, if aggregate vault withdrawals simultaneously exceed total liquid assets across all venues, later withdrawers may have to wait until borrowers repay or liquidate.

## 4. Stablecoin (`USDC`) Depeg & Issuer Risk
- Cairn is denominated strictly in Circle's native Base `USDC`. If `USDC` loses its \$1.00 USD peg due to banking reserve failure, regulatory freeze, or market panic, `crnUSDC` retains full exposure to `USDC`'s USD value.
- Circle retains the technical ability to blacklist specific Ethereum/Base addresses at the `USDC` token contract level. While `CairnFeeSplitter` isolates blacklisted B2B partners (`M-02`), blacklisting of the vault itself or a major underlying protocol would freeze affected `USDC`.
- `ChainlinkPegGuard` automatically halts deposits and rebalance pushes outside `[$0.985, $1.015]`, while keeping user withdrawals open.

## 5. Oracle & Base L2 Sequencer Risk
- Cairn relies on **Chainlink's Base USDC/USD feed** and **Base L2 Sequencer Uptime Feed**. Prolonged Chainlink downtime or Base L2 sequencer outage will halt new deposits and positive rebalances (fail-closed safety) until feeds recover and the 1-hour sequencer grace period elapses.
- Base is an Optimistic Rollup (OP Stack L2) with sequencer liveness, bridge security, and upgrade council risks inherent to the Base network.

## 6. Variable Yield & Non-Guaranteed Returns
- Historical backtests (781-day empirical simulation) reflect past organic lending rates across surviving protocols and **do not guarantee future performance** (survivorship bias applies).
- Organic borrowing demand fluctuates with market cycles; net APY may fall below historical averages or temporarily trail risk-free Treasury yields.
- **No Principal Guarantee:** `crnUSDC` is **not** a bank deposit, is **not** insured by the Australian Financial Claims Scheme (FCS), FDIC, or any government agency, and carries no yield or principal guarantee.

## 7. Governance, Timelock & Constrained Keeper Risk
- `DEFAULT_ADMIN_ROLE` is controlled by a **48-hour `TimelockController`** governed by a multi-sig Safe. Users who disagree with any queued parameter change (e.g., adding a new adapter or adjusting fees within the immutable 15% cap) have a 48-hour window to withdraw freely before execution.
- `GUARDIAN_ROLE` can instantaneously pause new deposits, lower caps, recall funds to idle USDC, or quarantine an impaired venue — it cannot steal principal or pause withdrawals.
- `ALLOCATOR_ROLE` (automated keeper) optimizes allocations within strict on-chain caps and slippage bounds (`<= 0.10%`), but rapid adverse rate shifts between hourly rebalances could briefly cause suboptimal yield positioning.

## 8. Regulatory & Tax Risk
- Regulatory frameworks for DeFi protocols (including Australia's *Digital Assets Framework Act 2026*, ASIC *INFO 225*, AUSTRAC VASP rules, EU MiCA, and US SEC/CFTC enforcement) are actively evolving and may restrict front-end availability or protocol operations in certain jurisdictions.
- Depositing `USDC` for `crnUSDC` and redeeming `crnUSDC` for `USDC` may trigger taxable capital gains or income events depending on your jurisdiction. Users are solely responsible for their own tax reporting and legal compliance.
