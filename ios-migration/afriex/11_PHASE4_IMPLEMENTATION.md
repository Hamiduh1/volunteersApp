# Phase 4 — Transaction Status Notifications

Status: implemented in Cloud Functions (2026-07-12)

## Behavior

When an Afriex-backed `payout_requests` row reaches a terminal mobile-money status (`COMPLETED`, `FAILED`, `REVERSED`), the backend sends an FCM notification if the sender has an FCM token.

## Trigger paths

| Path | When |
|------|------|
| `afriexWalletWebhook` | After successful payout bridge apply |
| `reconcilePendingAfriexPayouts` | After poll applies terminal status |
| `pollAfriexTransactionStatus` | After client/ops poll applies terminal status |

## Payload

- Notification title/body: transfer completed vs update
- Data / APNs category: `afriex_transaction`
- Data keys: `payoutRequestId`, `status`, `type` / `category`

Helper: `notifyAfriexPayoutTerminalStatus` in `index.ts`.

## Client notes

- iOS should treat category `afriex_transaction` like other wallet/transfer pushes (deep-link to transfer detail when ready).
- No new callable required for Phase 4.
- In-app history should continue reading Firestore `payout_requests` / mirrors — not live-poll Afriex on every open (use `pollAfriexTransactionStatus` only as fallback).

## Verify Phase 4

1. Device with FCM token signed in as sender.
2. Complete sandbox UG transfer.
3. On terminal webhook/reconcile, receive push with category `afriex_transaction`.
4. Force-fail path also delivers a non-success update push.

## Remaining client gap

Backend push is live. iOS notification category registration / deep-link for `afriex_transaction` is still a follow-up (system banner may show; tap routing not wired).

## Next phase

Phase 5: docs + Android parity summary.
