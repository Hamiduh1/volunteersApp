# Afriex Live Mode — UAT & Integration Reference

Date captured: 2026-07-11

This folder stores the Afriex partner UAT workbook content for **sandbox-first live mode integration**. Use it during iOS implementation and when drafting the Android parity summary. Do not start coding from memory — treat these files as the source of truth alongside [Afriex API docs](https://docs.afriex.com).

**API version:** v1 (1.0.7)  
**UAT target:** Complete partner UAT before production go-live  
**Official docs:** https://docs.afriex.com

---

## How to use this folder

1. Read [00_COVER_AND_INSTRUCTIONS.md](./00_COVER_AND_INSTRUCTIONS.md), then [01_ENVIRONMENT_AND_PREREQUISITES.md](./01_ENVIRONMENT_AND_PREREQUISITES.md), and complete every prerequisite before testing.
2. Work through test-case files in order:
   - [02_SETUP_AND_REFERENCE_TEST_MATRIX.md](./02_SETUP_AND_REFERENCE_TEST_MATRIX.md)
   - [03_PAYOUTS_WITHDRAW_TEST_MATRIX.md](./03_PAYOUTS_WITHDRAW_TEST_MATRIX.md)
   - [04_WEBHOOKS_AND_STATUS_POLLING.md](./04_WEBHOOKS_AND_STATUS_POLLING.md)
3. For each test case, record Actual Result, Status, Severity, Date Tested, and Notes when executing UAT.
4. Only test channels and countries in scope for VolunteersApp. Mark out-of-scope rows **N/A**.
5. In **sandbox**, transactions auto-settle in ~1–2 minutes.
   - Force **FAILED**: include the word `fail` in `meta.reference`.
   - Any other reference settles as **SUCCESS**.
6. Endpoints marked **Production only** (Virtual Account, Pool Account, Crypto Wallet) cannot be exercised in sandbox — coordinate controlled production validation with Afriex.
7. Complete [05_SIGN_OFF.md](./05_SIGN_OFF.md) when UAT is done.
8. Raise blockers/defects on the integration support channel with Test ID and request/response payloads.

---

## Status legend

| Status | Meaning |
|--------|---------|
| Not Started | Test has not yet been executed |
| Pass | Actual result matches expected result |
| Fail | Actual result does not match — log a defect |
| Blocked | Cannot execute due to dependency or environment issue |
| N/A | Channel/service not in scope for this partner |

---

## Files in this pack

| File | Content |
|------|---------|
| [00_COVER_AND_INSTRUCTIONS.md](./00_COVER_AND_INSTRUCTIONS.md) | Partner UAT cover, scope, status legend, and execution instructions |
| [01_ENVIRONMENT_AND_PREREQUISITES.md](./01_ENVIRONMENT_AND_PREREQUISITES.md) | Sandbox/prod URLs, API keys, webhooks, idempotency, in-scope corridors |
| [02_SETUP_AND_REFERENCE_TEST_MATRIX.md](./02_SETUP_AND_REFERENCE_TEST_MATRIX.md) | SET-01 … SET-10 customers, institutions, rates, balance |
| [03_PAYOUTS_WITHDRAW_TEST_MATRIX.md](./03_PAYOUTS_WITHDRAW_TEST_MATRIX.md) | PAY-* withdrawal rails (bank, mobile money, SWIFT, UPI) |
| [04_WEBHOOKS_AND_STATUS_POLLING.md](./04_WEBHOOKS_AND_STATUS_POLLING.md) | WH-* webhooks + status polling fallback |
| [05_SIGN_OFF.md](./05_SIGN_OFF.md) | Partner / Afriex sign-off block |
| [06_SANDBOX_IMPLEMENTATION_RECOMMENDATION.md](./06_SANDBOX_IMPLEMENTATION_RECOMMENDATION.md) | Suggested implementation order (sandbox) |
| [07_PHASE0_IMPLEMENTATION.md](./07_PHASE0_IMPLEMENTATION.md) | Phase 0 module + owner diagnostics callables |
| [08_PHASE1_IMPLEMENTATION.md](./08_PHASE1_IMPLEMENTATION.md) | Phase 1 customer, institutions, resolve, rates |
| [09_PHASE2_IMPLEMENTATION.md](./09_PHASE2_IMPLEMENTATION.md) | Phase 2 webhooks, reconcile, poll |
| [10_PHASE3_IMPLEMENTATION.md](./10_PHASE3_IMPLEMENTATION.md) | Phase 3 UG WITHDRAW payment-method + transaction |
| [11_PHASE4_IMPLEMENTATION.md](./11_PHASE4_IMPLEMENTATION.md) | Phase 4 FCM terminal status |
| [12_PHASE5_IMPLEMENTATION.md](./12_PHASE5_IMPLEMENTATION.md) | Phase 5 docs + deploy checklist |
| [13_SUPPORTED_COUNTRIES_REFERENCE.md](./13_SUPPORTED_COUNTRIES_REFERENCE.md) | Afriex supported countries, live mobile-money allowlist, coming-soon corridors, and bank payout reference |
| [14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md](./14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md) | Official Afriex supported currencies/payment rails snapshot, including deposit vs payout routing |
| [15_OFFICIAL_PAYMENT_METHOD_INSTITUTIONS_AND_BANK_CODES.md](./15_OFFICIAL_PAYMENT_METHOD_INSTITUTIONS_AND_BANK_CODES.md) | Official List Institutions, Institution Codes, and routing-number/SWIFT bank payout notes |
| [16_OFFICIAL_API_INTRODUCTION_AND_SWIFT_COVERAGE.md](./16_OFFICIAL_API_INTRODUCTION_AND_SWIFT_COVERAGE.md) | Official API introduction and SWIFT-100 source capture, including current documentation items to confirm |
| [17_CONFIRMED_PAYOUT_COMMERCIALS_AND_NETWORKS.md](./17_CONFIRMED_PAYOUT_COMMERCIALS_AND_NETWORKS.md) | Current mobile-money and bank payout commercials plus runtime network allowlist |
| [18_OFFICIAL_BALANCE_CHECKOUT_RATES_KYC_AND_PAYMENT_METHODS.md](./18_OFFICIAL_BALANCE_CHECKOUT_RATES_KYC_AND_PAYMENT_METHODS.md) | Official top-up, checkout, rates, customer KYC, payment-method list, and institution-code integration status |
| [19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md](./19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md) | Test-ID traceability: implemented code, intentional N/A scope, and UAT evidence still required before sign-off |
| [20_AFRIEX_PRODUCTION_UAT_SUBMISSION.md](./20_AFRIEX_PRODUCTION_UAT_SUBMISSION.md) | Ready-to-send, limited-scope sandbox UAT submission and production-access request |
| [21_AFRIEX_PRODUCTION_UAT_EMAIL.md](./21_AFRIEX_PRODUCTION_UAT_EMAIL.md) | Short email to submit the UAT document to Afriex |
| [wallet/README.md](./wallet/README.md) | Wallet send-money loop reference, app-user audit, and receipt download/print parity notes |

Android parity: [../ANDROID_AFRIEX_LIVE_MODE_PARITY.md](../ANDROID_AFRIEX_LIVE_MODE_PARITY.md)

---

## Related repo docs

- [docs/WALLET_PROVIDER_MATRIX_AFRIEX_FIRST.md](../../docs/WALLET_PROVIDER_MATRIX_AFRIEX_FIRST.md) — product lanes (wallet vs commerce)
- [docs/AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md](../../docs/AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md) — transaction-only model when wallet custody is deferred
- [docs/AFRIEX_USE_CASE_MEETING_BRIEF.md](../../docs/AFRIEX_USE_CASE_MEETING_BRIEF.md) — use-case summary
- Backend: `my-firebase-project/my-firebase-functions/src/index.ts` — existing `AFRIEX_*` commerce/runtime hooks

---

## Workbook tabs not yet captured

The partner workbook also references these tabs (add when Afriex shares full matrices):

- Collections (deposits)
- SWAP / FX
- Error Handling

When received, add `07_COLLECTIONS_TEST_MATRIX.md`, `08_SWAP_FX_TEST_MATRIX.md`, `09_ERROR_HANDLING_TEST_MATRIX.md` and link them here.
