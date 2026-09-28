# Phase 2 — Webhooks & Status Polling

Status: implemented in Cloud Functions + iOS repository (2026-07-12)

## Product decision (unchanged)

- **Mode:** `transaction_only`
- **Corridor:** Uganda (`UG`) mobile money
- Webhooks update `payout_requests` + provider mirrors; no end-customer custody wallet

## UAT coverage

| Test ID | Implementation |
|---------|----------------|
| WH-01 | `afriexWalletWebhook` accepts `TRANSACTION.CREATED` / pending payloads |
| WH-02 | Same handler applies terminal status via `applyMobileMoneyProviderResult` |
| WH-07 | Customer / payment-method events acknowledged; light `user_private` sync |
| WH-08 | `pollAfriexTransactionStatus` + scheduled `reconcilePendingAfriexPayouts` |

## Auth

1. **Preferred:** `x-webhook-signature` verified with `AFRIEX_WEBHOOK_PUBLIC_KEY` (RSA-SHA256; EC sandbox key fallbacks).
2. **Fallback:** shared secret via `AFRIEX_WEBHOOK_SECRET` / `AFRIEX_WEBHOOK_HEADER` (or mobile-money env aliases).

Raw body is used for signature verify (`req.rawBody`).

## Functions

| Export | Type | Purpose |
|--------|------|---------|
| `afriexWalletWebhook` | HTTPS POST | Verify → mirror `provider_webhooks` / `provider_transactions` → bridge `meta.reference` → `payout_requests` |
| `reconcilePendingAfriexPayouts` | Pub/Sub every 10 min | Poll Afriex for `PENDING_PROVIDER` / `PROCESSING_PROVIDER` AFRIEX payouts |
| `pollAfriexTransactionStatus` | Callable (App Check) | WH-08 client/ops fallback by `transactionId` or `payoutRequestId` |

## Bridging rule

Afriex `meta.reference` must be:

- `payoutRequestId`, or
- `fail_<payoutRequestId>` (sandbox force-fail)

Webhook strips the `fail_` prefix when looking up `payout_requests`.

## Env

```bash
AFRIEX_WEBHOOK_PUBLIC_KEY=   # required for RSA/EC signature path
AFRIEX_WEBHOOK_SECRET=       # optional fallback
AFRIEX_WEBHOOK_HEADER=x-afriex-webhook-secret
```

## Afriex dashboard

Point the sandbox webhook URL at the deployed HTTPS endpoint, e.g.:

`https://us-central1-<project>.cloudfunctions.net/afriexWalletWebhook`

## Deploy

```bash
cd my-firebase-project
firebase deploy --only \
  functions:afriexWalletWebhook,\
  functions:reconcilePendingAfriexPayouts,\
  functions:pollAfriexTransactionStatus
```

## Verify Phase 2

1. Configure webhook URL + public key in Afriex dashboard.
2. Complete a sandbox UG send (`initiateTransfer` or Phase 3 withdraw).
3. Within ~1–2 minutes, webhook updates `payout_requests` status; Owner/user sees terminal state.
4. Force fail: submit with `forceFail: true` → `meta.reference` contains `fail` → FAILED.
5. Call `pollAfriexTransactionStatus` with `payoutRequestId` while pending → status converges with webhook.

## Cross-check hardening (2026-07-12)

- `initiateTransfer` now stamps `processor` / `settlementProvider: AFRIEX` so reconcile covers app sends.
- `pollAfriexTransactionStatus` requires `payoutRequestId` (ownership enforced; no bare transactionId IDOR).
- Customer→uid webhook lookup also queries `user_private.afriexCustomerId`.
- Terminal FCM deduped via `afriexTerminalPushSentAt` on the payout doc.
- Firestore index: `payout_requests` (`processor` + `status`).

## Next phase

Phase 3: UAT WITHDRAW payment-method + transaction callables (UG).
