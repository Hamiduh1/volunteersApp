# Payment loop release blockers (second-eye follow-up)

Date: Nov 2026. Addresses the second-eye release checklist for the payment loop.

## Status

| ID | Item | Status |
| --- | --- | --- |
| P0 | Rotate live payment secrets / Secret Manager | **Ops required** — see below (no secret values in repo) |
| P0 | Functions `tsc` Stripe API-version typing | **Fixed** — cast to `Stripe.LatestApiVersion` |
| P1 | `stripeTransactionOwnerFeeRate` owner-settings whitelist | **Fixed** (+ aligned remittance fields with iOS payload) |
| P1 | Saved-card off-session consent | **Fixed** — UI toggle + server versioned record |
| P1 | Provider-hosted wallet setup in transaction-only | **Fixed** — callable + iOS callers gated |
| P2 | Android legacy card/bank placeholders | **Android must remove** — see handoff |

Controls confirmed by review (recipient verification, MM/bank/SWIFT separation, ACH Financial Connections) remain in place.

---

## P0 — Secret rotation (do before App Store / Play submission)

Live Functions config that stores Stripe, Afriex, webhooks, and related service keys in plain `functions.config()` / env readable by principals who can list Functions must be rotated.

1. Rotate **all** live keys that were ever present in Functions config:
   - Stripe secret + webhook signing secret(s)
   - Afriex API credentials
   - Any other payment/provider secrets previously listed in Functions config
2. Store replacements in **Google Secret Manager**.
3. Bind Functions to secrets via `runWith({ secrets: [...] })` / Secret Manager env — **not** `firebase functions:config:set`.
4. Restrict IAM: remove broad `cloudfunctions.functions.list` / config-read from non-deploy roles.
5. After rotation, re-enable Stripe webhook endpoints and replay only after confirming handlers remain **idempotent**.
6. Never commit secret values to git, docs, or chat.

This Mac must **not** deploy Functions. Run rotation + deploy from the Android `.env` machine.

---

## P0 — Build fix

`npx tsc --noEmit` failed because `apiVersion: "2026-01-28.clover"` is not in the installed Stripe package’s `LatestApiVersion` union (`stripe@16.x` types lag). Source now casts like the legacy module:

```ts
apiVersion: "2026-01-28.clover" as Stripe.LatestApiVersion
```

Before deploy: `npm run build`, then compare exported function names against the previous release.

---

## P1 — Owner fee whitelist

`ownerSaveFeeSettings` now accepts `stripeTransactionOwnerFeeRate` and the remittance / agent / wallet fee fields the iOS owner payload already sends. Runtime still applies `stripeTransactionOwnerFeeRate` for Stripe card owner fee (default 0.6% when configured).

---

## P1 — Card off-session consent

- Consent version: `2026-11-17.v1` (bump when copy changes).
- iOS Add Card / Re-link Card require an explicit toggle before Save.
- `createCardFundingSetupIntent` and `saveCardFundingMethod` reject without `offSessionConsentAccepted: true` + matching version.
- Saved method docs store `offSessionConsentAccepted`, `offSessionConsentVersion`, `offSessionConsentAcceptedAt`.

### Android (required)

Pass the same fields on both callables; show an explicit opt-in before creating the SetupIntent. Do **not** call `addCard` / `addBankAccount` placeholder writers (below).

---

## P1 — Provider-hosted wallet

- `initializeProviderHostedWallet` throws via `assertTransactionOnlyStoredBalanceDisabled()` while `TRANSACTION_ONLY_RELEASE` is true.
- iOS no longer auto-activates or manually activates hosted wallet mirrors in transaction-only mode.

---

## P2 — Android legacy placeholders

In `PaymentsViewModel.kt`, `addCard(...)` / `addBankAccount(...)` still write unverified CARD/BANK maps through the old client path (~lines 1014–1060). Current UI uses SetupIntent / Financial Connections, but these methods must be **removed or hard-fail** so a future screen cannot save an unverified funding method.

Also update `SAVE_CARD_FUNDING_METHOD` / `CREATE_CARD_FUNDING_SETUP_INTENT` payloads for consent (see P1).

---

## Before submission checklist

- [ ] Rotate secrets → Secret Manager + IAM lockdown
- [ ] `npx tsc --noEmit` clean; rebuild `lib/`; compare exports
- [ ] Deploy functions + rules from Android `.env` machine
- [ ] Owner fee save persists 0.6% Stripe transaction fee
- [ ] Add card requires consent toggle; Firestore method has consent fields
- [ ] `initializeProviderHostedWallet` returns failed-precondition in production
- [ ] Android: delete/block legacy `addCard`/`addBankAccount`; send consent on card save
- [ ] One controlled live txn per corridor: card, ACH, MM, local bank, SWIFT
- [ ] Webhook replay only after rotation; confirm idempotency
