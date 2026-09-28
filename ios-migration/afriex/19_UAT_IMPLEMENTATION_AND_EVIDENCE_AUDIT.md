# UAT Implementation And Evidence Audit

Audit date: 2026-07-27

## Result

The Functions and iOS integration cover the current transaction-only send-money
product: customer provisioning, institution lookup, account resolution, pricing,
sandbox balance operations, mobile-money/bank/SWIFT payout submission, verified
webhook handling, polling reconciliation, and terminal transfer notifications.

This is **not** a completed UAT sign-off. The blank Actual Result/Status cells in
the matrices are correct until a tester records a real Afriex sandbox result.

## Traceability

| Workbook area | Implementation | Status required before sign-off |
|---------------|----------------|---------------------------------|
| Cover & instructions | `00_COVER_AND_INSTRUCTIONS.md` now records scope and the difference between implemented code and UAT evidence. | Complete owner/contact/dates. |
| Environment & prerequisites | Server-only runtime configuration, App Check callables, raw-body webhook verification, idempotency, and institution caching exist. | Verify deployed sandbox key, balance, webhook URL, public key, and a signed delivery. |
| Setup & reference | `ensureAfriexCustomer`, `getAfriexInstitutions`, `resolveAfriexInstitutionCode`, `resolveAfriexAccount`, `getAfriexRates`, `getAfriexBalance`, and sandbox top-up exist. | Run SET-01, 02, 04-10 and store results. |
| Payouts / withdrawals | Customer-facing Mobile Money, Bank Account, and SWIFT Bank loops create provider destinations and send only through Functions. | Record a terminal provider result per launched corridor. |
| Webhooks / polling | `afriexWalletWebhook`, `pollAfriexTransactionStatus`, and `reconcilePendingAfriexPayouts` are idempotent and ownership-scoped. | Capture CREATED, UPDATED/SUCCESS, UPDATED/FAILED, and polling-fallback evidence. |
| Sign-off | Template is present. | Requires completed in-scope matrix, no unresolved high defects, and Afriex approval. |

## Intentional N/A Items

- Customer KYC update, customer-list UI, and customer deletion: intentionally not
  exposed without a separate compliance-approved identity-data workflow.
- UPI, Interac, WeChat Pay, Alipay, Paybill/Till, Crypto, Virtual Account, Pool
  Account, and an end-customer stored wallet: not enabled in this product.
- Afriex Checkout Session and Afriex mobile-money deposit collection: not used by
  the current card/bank collection flow; Stripe remains separate.

## External Blocks, Not Code Gaps

- Afriex must provide usable sandbox SWIFT beneficiary fixtures before PAY-SW
  rows can be marked Pass.
- The Afriex dashboard must point to the deployed `afriexWalletWebhook` URL and
  use the matching sandbox public key before WH rows can be marked Pass.
- Each bank or mobile-money corridor needs its own provider-enabled sandbox
  institution and beneficiary. A public country list alone is not test proof.

## Recommended Test Order

1. Run SET-09 and SET-10 as an owner/admin to prove sandbox funding.
2. Run SET-01, SET-04/05, SET-07, and SET-08 for the intended corridor.
3. Run one successful mobile-money or bank payout and capture WH-01, WH-02, and
   WH-08 evidence.
4. Run one `fail` reference payout and capture the FAILED terminal update.
5. Repeat only for launch corridors; mark the intentional exclusions N/A.
