# Phase 3 — Payouts / WITHDRAW (UG Mobile Money)

Status: implemented in Cloud Functions + iOS repository (2026-07-12)

## Product decision (unchanged)

- **Mode:** `transaction_only` — payment methods are disbursement destinations, not customer custody
- **In scope:** `PAY-MM-01` / `PAY-MM-02` for Uganda
- App UX continue to use `initiateTransfer` → `submitAfriexPayout`; Phase 3 callables are UAT-aligned direct WITHDRAW path

## Callables

| Callable | UAT | Purpose |
|----------|-----|---------|
| `createAfriexWithdrawPaymentMethod` | PAY-MM-01 | Create Afriex WITHDRAW / MOBILE_MONEY payment method; ensure customer |
| `createAfriexWithdrawTransaction` | PAY-MM-02 | Create `payout_requests` + submit WITHDRAW; optional `forceFail` |

## Sandbox force-fail

Pass `{ "forceFail": true }` to `createAfriexWithdrawTransaction`.

Server sets `meta.reference = fail_<payoutRequestId>` so Afriex settles FAILED and webhooks still bridge.

## iOS client

`AfriexLiveModeRepository`:

```swift
let repo = AfriexLiveModeRepository()
let pm = try await repo.createWithdrawPaymentMethod(
  accountName: "Jane Doe",
  accountNumber: "+2567...",
  institutionCode: "MTN",
  countryCode: "UG"
)
let result = try await repo.createWithdrawTransaction(
  destinationId: pm.paymentMethodId,
  sourceAmount: 5,
  destinationCurrency: "UGX",
  recipientName: "Jane Doe",
  recipientPhone: "+2567...",
  institutionCode: "MTN",
  forceFail: false
)
```

## Deploy

```bash
cd my-firebase-project
firebase deploy --only \
  functions:createAfriexWithdrawPaymentMethod,\
  functions:createAfriexWithdrawTransaction,\
  functions:afriexWalletWebhook
```

(Include webhook so PAY settlements land.)

## Verify Phase 3

1. As owner/admin: `createAfriexWithdrawPaymentMethod` → `paymentMethodId`.
2. As owner/admin: `createAfriexWithdrawTransaction` → `payoutRequestId` + provider transfer id; status PROCESSING then SUCCESS via webhook.
3. Repeat with `forceFail: true` → FAILED.
4. Existing app Send Money path still works (no regression).

## Cross-check hardening (2026-07-12)

- Callable is **owner/admin only** (prevents open business-float drain).
- Persists `afriexMetaIdempotencyKey` on create.
- Claims `PROCESSING_PROVIDER` before Afriex POST so `onPendingMobileMoneyProviderRequestCreated` cannot double-submit.

## Next phase

Phase 4: FCM on terminal Afriex transfer status.
