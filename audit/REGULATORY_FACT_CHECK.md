# Regulatory & Legal Fact-Check Report (Australian & International)

**Audit Date:** December 11, 2026  
**Scope:** Primary-source verification of every Australian legislation citation, High Court decision, ASIC guidance, AUSTRAC AML/CTF rule, and ATO tax ruling cited by the prior agent, plus a structured briefing for qualified Australian financial services counsel.

> [!CAUTION]
> **NOT LEGAL ADVICE OR CLEARANCE:** This report is an independent factual verification audit of publicly available Australian legal sources as of December 11, 2026. It does **NOT** constitute legal advice or regulatory clearance. Cairn Protocol MUST obtain formal written advice from a qualified Australian financial services lawyer prior to public launch or accepting public deposits.

---

## 1. Primary-Source Fact-Check of Prior Legal Citations

| Legal Authority | Prior Agent Claim | Independent Primary-Source Verification (Dec 11, 2026) | Status & Material Omissions Exposed |
|---|---|---|---|
| **Corporations Amendment (Digital Assets Framework) Act 2026** *(Act No. 38 of 2026)* | Passed Parliament 1 Apr 2026; Royal Assent 8 Apr 2026; establishes Digital Asset Platform (DAP) & Tokenised Custody Platform (TCP) AFSL regimes. | **VERIFIED** via Australian Parliament / ASIC (`asic.gov.au`): Royal Assent 8 April 2026; commences **8 April 2027** (Act commencement table & ASIC CP 392; note ASIC's April 2026 roadmap cited 9 April 2027 — counsel must confirm gazetted day). Covers custodial arrangements (`s912BE`/`s912BF`/RG 166 NTA). | **CRITICAL OMISSION:** Prior agent completely missed **ASIC Consultation Paper 392 (CP 392, published 15 October 2026)**, which sets out draft regulatory guidance, custody standards, and net tangible asset requirements for DAPs/TCPs! |
| ***ASIC v Web3 Ventures Pty Ltd* [2026] HCA 21** *(17 June 2026)* | Unanimous High Court decision holding Block Earner's yield product was a financial investment (`s 763B`) and derivative (`s 761D`). | **VERIFIED** (`7:0` unanimous judgment on 17 June 2026 reversing the Full Federal Court). **HOWEVER**, primary case analysis reveals two nuanced errors in the prior agent's interpretation: | **CORRECTION 1 (`s 761D` derivative):** HCA 21's derivative finding turned specifically on **AUD ↔ crypto conversion** at entry/exit (`s 761D(1)(c)`). Pure USDC-in / USDC-out DeFi vaults are less directly exposed to the `s 761D` limb than AUD-fiat products.<br>**CORRECTION 2 (`s 763B` financial investment — SEVERE RISK TO CAIRN!):** HCA 21's `s 763B` reasoning (pooling user contributions to generate a financial return + operator earning a margin/fee) **directly threatens Cairn** because the founder runs an active `ALLOCATOR_ROLE` keeper and earns an `8%` fee spread! Non-custodial smart contracts alone DO NOT automatically defeat `s 763B`.<br>**CORRECTION 3 (MIS Ch 5C):** ASIC did **NOT** appeal the Full Federal Court's rejection of the Managed Investment Scheme claim, leaving Ch 5C MIS interpretation unresolved for DeFi vaults! |
| **ASIC Information Sheet 225 (INFO 225)** *(updated 29 Oct 2025)* | Updated guidance on digital assets as financial products; extended no-action relief for applicants. | **VERIFIED** (`asic.gov.au`): INFO 225 updated 29 Oct 2025. Extended class no-action position **expired on 30 September 2026** (over `140` AFSL applications were lodged before deadline). | **MATERIAL IMPACT:** Cairn missed the 30 September 2026 transitional no-action window. Operating a regulated product without an AFSL/CAR now carries **immediate strict enforcement exposure** with no transitional safe harbor! |
| **AUSTRAC AML/CTF Amendment Act 2024 & 2026 Reforms** | Core obligations commenced 31 Mar 2026; expanded VASP/Tranche 2 commenced 1 Jul 2026; Travel Rule & sanctions screening apply. | **PARTIALLY VERIFIED** (`austrac.gov.au`): 31 March 2026 (core existing entities) and 1 July 2026 (Tranche 2 + expanded VASPs including virtual-asset-to-virtual-asset transfers/safekeeping) are **VERIFIED**. | **TWO MISSED AUSTRAC CLARIFICATIONS:** (1) Under the ***AML/CTF Transitional Rules 2026***, reporting of transfers involving **unverified self-hosted wallets is deferred until 31 March 2029**; (2) AUSTRAC explicitly clarified Australian reporting entities are **NOT legally required to screen foreign sanctions lists (e.g., US OFAC)** for Australian AML/CTF compliance — Australian DFAT Consolidated List obligations apply instead. |
| **ATO DeFi & Wrapping Tax Guidance** *(updated 19 August 2026)* | Not analyzed by prior agent (prior agent only mentioned 25% corporate tax). | **VERIFIED** (`ato.gov.au`, updated 19 Aug 2026): ATO explicitly states that depositing crypto into a DeFi liquidity pool, lending protocol, or wrapping contract where the user **"no longer controls the asset through their private key"** (`USDC` → `crnUSDC`) triggers a **CGT event (`C2` or `A1`) on BOTH deposit AND withdrawal**! | **SEVERE COMMERCIAL FRICTION FOR AUSTRALIAN USERS:** Every Australian deposit into `crnUSDC` triggers an immediate taxable AUD/USD FX disposal event, AND every withdrawal triggers a second CGT event — making retail Australian adoption highly tax-inefficient! Also, a company earning passive protocol fees must verify the **<=80% passive-income test** to qualify for the `25%` Base Rate Entity tax rate (otherwise `30%` corporate tax applies!). |

---

## 2. Verified Legal Facts vs Unresolved Legal Interpretation

### Verified Legal Facts (High Certainty)
1. **No active ASIC no-action safe harbor exists after 30 September 2026.**
2. **Offering a `s 763B` financial product or MIS to Australian retail clients without an AFSL (or Authorised Representative appointment) violates `s 911A` of the *Corporations Act 2001 (Cth)*** — carrying civil penalties up to `$15M+` / `10%` turnover and potential criminal liability for directors.
3. **Australian Consumer Law (ACL) & *ASIC Act 2001* `s 12DA` (Misleading or Deceptive Conduct):** Apply strictly regardless of decentralization or AFSL status! Publishing fabricated competitor proxies (`0.75 * gtUSDCp`), unverified Sharpe `10.46`, or claiming `"0.50% Drop Halts Inflows"` when code did not enforce it (`ADV-01`) would create direct statutory liability under `s 12DA`! (Fixed in our v1.2 audit PR.)
4. **Australian Corporate & Director Liability:** An unincorporated solo founder operating a keeper (`ALLOCATOR_ROLE`), multisig (`DEFAULT_ADMIN_ROLE`), website, and fee treasury faces **unlimited personal liability**. Incorporating an Australian Pty Ltd (or offshore foundation with independent governance) does not shield directors from `s 911A` accessorial liability (`s 79`) or misleading conduct (`s 12DA`).
5. **Employment & Conflict-of-Interest Obligations:** Any founder concurrently employed in Australia must verify employment IP assignment clauses, restraint-of-trade/conflict policies, and outside-business-activity disclosures before deploying commercial financial software.
6. **International Distribution:** Accepting US persons without SEC/CFTC exemption or FinCEN analysis, or UK/EU retail without FCA financial promotions approval / MiCA CASP analysis, creates cross-border enforcement risk requiring strict geographic & TOS restrictions (note geoblocking alone is not a complete legal defense if actively soliciting).

### Unresolved Legal Interpretations (Require Formal Counsel Opinion)
1. **Whether Cairn's non-custodial ERC-4626 architecture + active founder-operated `ALLOCATOR_ROLE` keeper + `8%` HWM fee constitutes a `s 763B` "making a financial investment" facility under *Web3 Ventures* [2026] HCA 21.**
2. **Whether `crnUSDC` shares trigger Chapter 5C Managed Investment Scheme registration** (left unresolved after ASIC declined to appeal the Full Federal Court's MIS dismissal).
3. **Whether operating an automated non-custodial keeper + frontend triggers AUSTRAC VASP registration** as "transferring virtual assets on behalf of another person" under the 1 July 2026 expanded VASP definitions.
4. **Whether structuring Cairn strictly as a Wholesale-Only (`s 761G` sophisticated/professional investors, `>=A$500k` or accountant certificate) or Pure Non-Australian Offshore Protocol / Open-Source Software Licensor** legally removes retail AFSL/PDS/DDO obligations.

---

## 3. Concise Briefing for Qualified Australian Financial Services Counsel

**To:** Australian Financial Services & Digital Assets Counsel  
**Re:** Pre-Launch Regulatory Structuring — Cairn Protocol (`crnUSDC`, v1.2)  
**Date:** December 11, 2026

1. **Product Mechanics (Technical Facts):**
   - `CairnVault` is an immutable (non-upgradeable) ERC-4626 smart contract deployed on Base (an Ethereum Layer 2). Users deposit native USDC (`ERC-20`) directly into the contract and receive transferable `crnUSDC` vault shares.
   - Neither the founder nor any operator can withdraw, transfer, or redirect user USDC principal to an external wallet (mathematically enforced and formally verified via Halmos).
   - An automated off-chain bot holding `ALLOCATOR_ROLE` rebalances pooled USDC strictly among pre-approved on-chain lending adapters (Aave V3, Compound V3, Fluid, Morpho) subject to on-chain caps (`<=40%`), slippage ceilings (`<=0.10%/tx`, `<=0.25%/24h`), and a `>=20%` Tier-1 liquidity floor.
   - A Guardian multisig (`GUARDIAN_ROLE`) can pause deposits, lower caps, recall funds to the vault, or quarantine impaired adapters. Parameter changes require a 48-hour `TimelockController` governed by a multisig.
   - The protocol automatically mints `8.00%` of positive share-price gains above a High-Water Mark to `CairnFeeSplitter`, which converts shares into USDC for the founder's corporate treasury multisig.
2. **Specific Questions Requested for Written Legal Opinion:**
   - **Q1 (`s 763B` / HCA 21):** Given the founder controls `ALLOCATOR_ROLE`, the frontend, and receives the `8%` fee, does `crnUSDC` constitute a financial investment under *ASIC v Web3 Ventures* [2026] HCA 21, and if so, does a Corporate Authorised Representative (CAR) appointment under an existing wholesale/retail AFSL cover launch?
   - **Q2 (*DAF Act 2026* / CP 392):** Does non-custodial smart contract possession fall outside the DAP/TCP custodial regime commencing April 2027, or could multisig `DEFAULT_ADMIN_ROLE` / `GUARDIAN_ROLE` create "factual control" bringing Cairn within `s912BE`/`s912BF`?
   - **Q3 (Chapter 5C MIS & DDO):** Does `crnUSDC` require MIS registration if offered to retail clients, and what exact technical/KYC gating is required to operate strictly under the `s 761G` **wholesale client exemption**?
   - **Q4 (AUSTRAC):** Does operating the off-chain keeper or public web UI constitute a registrable virtual asset service post-1 July 2026?
   - **Q5 (Alternative B2B Software Model):** If the founder pivots to licensing open-source vault infrastructure (`SaaS` / integration fees) exclusively to licensed institutional/DAO operators (who run their own multisigs and keepers) with zero retail frontend or fee extraction from retail pools, does that eliminate AFSL and AUSTRAC licensing obligations?
   - **Q6 (Tax / BRE):** Confirm whether performance fee revenue earned by an Australian Pty Ltd qualifies as active business income (`25%` Base Rate Entity) vs passive investment income (`30%`), and confirm appropriate user disclosures regarding ATO's August 2026 DeFi wrapping CGT ruling.
