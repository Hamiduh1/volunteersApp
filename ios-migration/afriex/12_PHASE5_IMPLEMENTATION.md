# Phase 5 — Docs & Android Parity

Status: complete (2026-07-12)

## Deliverables

| Item | Location |
|------|----------|
| Phase 0–4 implementation notes | `07` … `11` in this folder |
| Android parity summary | [ANDROID_AFRIEX_LIVE_MODE_PARITY.md](../ANDROID_AFRIEX_LIVE_MODE_PARITY.md) |
| Wallet loop reference | [wallet/README.md](./wallet/README.md) |
| Env example webhook vars | `my-firebase-functions/.env.example` |

## Deploy checklist (full live-mode slice)

```bash
cd my-firebase-project
firebase deploy --only \
  functions:getAfriexLiveModeDiagnostics,\
  functions:syncAfriexBusinessWalletMirror,\
  functions:topupAfriexSandboxBusinessWallet,\
  functions:ensureAfriexCustomer,\
  functions:getAfriexInstitutions,\
  functions:resolveAfriexAccount,\
  functions:getAfriexRates,\
  functions:getAfriexBalance,\
  functions:afriexWalletWebhook,\
  functions:reconcilePendingAfriexPayouts,\
  functions:pollAfriexTransactionStatus,\
  functions:createAfriexWithdrawPaymentMethod,\
  functions:createAfriexWithdrawTransaction
```

Also confirm Afriex dashboard webhook URL points at `afriexWalletWebhook`.

## Deferred (product)

- Hosted wallet UI (customer balance / top-up / withdraw custody)
- Non-UG corridors (bank/SWIFT/UPI) until product expands SET/PAY scope
- Collections / SWAP matrices when Afriex delivers those workbook tabs

## 2026-07-20 Wallet Parity Addendum

- App User, Mobile Money, and Bank Account now have separate documented send
  lanes. Android should not mix recent recipients or Send Again entries across
  those lanes.
- iOS receipt/activity details now support customer-safe PDF download and print
  actions for all wallet loops.
- App-user receipts stay classified as app-user transfers even when the final
  recipient payout rail is mobile money or bank account.
