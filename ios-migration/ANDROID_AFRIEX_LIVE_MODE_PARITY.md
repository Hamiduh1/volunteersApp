# Android Parity — Wallet, Stripe Collection, Afriex Payout

Last updated: 2026-08-23. The detailed wallet handoff is
[`afriex/wallet/README.md`](./afriex/wallet/README.md); it takes precedence if
this file and an older implementation note conflict.

Source of truth for iOS/server: `ios-migration/afriex/`, especially
`14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md`. Android must call the
same Cloud Functions as iOS. Do not call Afriex or Stripe secret APIs directly
from the Android app.

## Product Decisions

| Decision | Android behavior |
|----------|------------------|
| Mode | Transaction-only remittance. Do not show or spend a customer stored balance. |
| Card funding | Stripe collects from saved card/debit-card methods where Stripe accepts the card. |
| Bank funding | Stripe ACH/bank collection only where backend/payment method supports it. |
| Mobile money funding | Afriex mobile-money cash-in only when sender country is in `AFRIEX_MOBILE_MONEY_DEPOSIT_COUNTRIES`. |
| Payout delivery | Afriex pays supported destination mobile-money or bank routes. |
| Receipt status | Show Delivered only after the linked Afriex payout is terminal success. |
| Provider branding | Do not show "Afriex" in customer receipt/fee UI; say payment partner only when needed. |

## Route Allowlist Contract

Android must keep collection/source support separate from payout/destination
support.

```dotenv
AFRIEX_MOBILE_MONEY_DEPOSIT_COUNTRIES=BJ,CM,CI,ET,KE,TZ,UG
AFRIEX_MOBILE_MONEY_PAYOUT_COUNTRIES=BJ,BW,CM,CG,CI,ET,GM,GH,GN,KE,MG,MW,MZ,RW,SN,SL,TZ,UG,ZM
AFRIEX_LOCAL_BANK_INSTITUTION_COUNTRIES=NG,GH,KE,ZA,EG
AFRIEX_BANK_PAYOUT_COUNTRIES=<server-supplied broader bank destination list>
AFRIEX_SWIFT_PAYOUT_COUNTRIES=<server-supplied production USD SWIFT-100 country list>
STRIPE_CARD_COLLECTION_COUNTRIES=STRIPE
```

`STRIPE_CARD_COLLECTION_COUNTRIES=STRIPE` means Android should not pre-block
card issuer/source countries. Stripe is the runtime authority for card eligibility,
SCA/3DS, issuer decline, Radar, currency, and network rules.

The Android client must fetch all route-status lists, including
`mobileMoneyDepositComingSoonCountries`, from
`getMobileMoneySupportedCountries` / diagnostics and must not use the snippets
above as an offline country picker. Show mobile-money countries outside the live
payout list as **Coming soon** and keep them non-selectable. A route marked
**Payout only** may receive money but cannot be used as mobile-money funding.
`BANK_ACCOUNT` institution lookup applies
only to the Local Bank list (`NG`, `GH`, `KE`, `ZA`, `EG`). Other approved bank
destinations use the SWIFT/routing flow and its `channel=SWIFT` institution
lookup. Do not show a country in both Local Bank and SWIFT Bank.

## Valid Money Routes

Use these route chains only:

```text
Stripe card/debit-card collection -> Stripe success -> Afriex mobile-money payout
Stripe card/debit-card collection -> Stripe success -> Afriex bank payout
Stripe verified bank/ACH collection -> Stripe success/processing -> Afriex payout when backend releases it
Afriex mobile-money cash-in -> provider success -> Afriex mobile-money or bank payout
```

Do not send Stripe card/bank funding into the Afriex mobile-money deposit API.
Do not use the Afriex mobile-money deposit allowlist to decide whether Stripe
cards can be used.

## Customer Send-Money UX

- Use a three-stage progress model: `Initiated -> In progress -> Delivered`.
- Keep receipt spinner/refresh animation active only for non-terminal states.
- On terminal success, turn the status green and stop the spinner.
- Keep App User, Mobile Money, and Bank Account as separate send loops. Recent recipients and Send Again must reopen the original lane instead of defaulting bank/app-user transfers into mobile money.
- App-user transfers should show as app-user transfers to the customer even when the recipient's saved payout method is mobile money or bank account.
- One customer transaction should appear for the send-money lifecycle. Do not show separate "card funding" and "mobile money transfer" rows to the customer.
- Customer fee preview shows one total `Transfer fee`. Do not split provider fee and owner/top-up fee in customer UI.
- Owner/admin fee previews may show provider cost, owner/top-up fee, FX margin, and total.
- Bank recipients must allow alphanumeric account numbers or IBANs, not numeric-only input.
- Bank recipient UI must require a supported bank/institution code when the backend says the route needs one.
- Mobile-money recipients must preserve country, phone, network, and institution code from add-recipient flow. Do not show an extra unsupported network picker on send if the recipient already has a supported saved network.
- A passed recipient route remains verified even when the provider cannot return
  a registered name. Require re-verification only after material saved details
  change, not after every send.
- Keep the active-transfer lock scoped to the selected lane and show the actual
  in-progress receipt link before country/recipient validation.

## Receipt And Activity Contract

Android should mirror iOS receipt behavior:

- Fetch receipt by `payoutRequestId` through the backend, not by reading raw provider docs directly.
- If the transfer was Stripe-funded, the backend links the funding collection row to the payout row using `collectionRequestId` and `transferIntentPayoutRequestId`.
- Generate/share final receipt only when `progressState` is `DELIVERED` or `FAILED`.
- While pending/in-progress, use the backend poll fallback (`pollAfriexTransactionStatus`) only from detail/receipt screens or admin tools, not continuously from every list row.
- Activity/history should coalesce linked funding and payout rows into one visible transfer item.
- Transfer receipt detail must expose `Download receipt PDF` and `Print receipt`.
- Recent activity detail must expose the same PDF download/print actions for App User, Mobile Money, Bank Account, Stripe-funded, and linked payout activity.
- Receipt PDFs must be customer-safe: include reference, status, date, amount, fees, recipient/customer, and status message; exclude provider branding, raw webhook payloads, and secret/internal provider data.

## Firestore Read/Write Rules Android Must Respect

- Read user-owned `users/{uid}/transactions` for activity, but never create/update/delete these docs from Android.
- Read user-owned `payout_requests` where allowed, but never create/update/delete payout requests directly.
- Read user-owned `provider_transactions` for mirror/debug display only.
- Never read/write `provider_webhooks` from Android.
- Never read/write `user_private/{uid}` from Android.
- `users/{uid}/payment_methods` creation must go through callables; client updates are limited to safe preferences such as `isDefault`.
- `users/{uid}/beneficiaries` may be client-managed only with safe fields for `MOBILE_MONEY` or `BANK_ACCOUNT`.

## Callable Contract

Mirror iOS `CallableFunction`, `GlobalWalletRepository`, and
`AfriexLiveModeRepository`:

| Function | Android use |
|----------|-------------|
| `initiateTransfer` | Primary send path for Stripe-funded and Afriex-funded direct transfers. |
| `requestExternalDeposit` | Legacy/controlled external funding flow; do not create deposits directly. |
| `getSecureExchangeRate` / quote callables | Quote display where still used outside remittance-specific pricing. |
| `getAfriexRates` | Live provider-aligned remittance FX. |
| `getAfriexInstitutions` | Supported network/bank dropdowns by `channel` + country. |
| `resolveAfriexAccount` | Pre-confirm beneficiary details where provider supports resolution. |
| `pollAfriexTransactionStatus` | Pending receipt/detail fallback. |
| `getAfriexLiveModeDiagnostics` | Owner/admin diagnostics only. |
| `syncAfriexBusinessWalletMirror` | Owner/admin mirror refresh only. |
| `getAfriexBalance` | Owner/admin business wallet mirror only. |
| `topupAfriexSandboxBusinessWallet` | Sandbox owner/admin only. |

## Admin / Owner Dashboard Parity

Android owner UI can display:

- `system/platform_revenue` reporting totals and source buckets.
- Provider/network mix from `processorTotals`.
- Recent revenue transactions from `system/platform_revenue/transactions`.
- Country revenue explorer derived from revenue ledger plus user country fields.
- `system/afriex_business_wallet` as a provider business-wallet mirror only. Label it clearly as not platform revenue and not a customer stored balance.

Owner cash-out through an in-app wallet remains disabled. Treat platform revenue
as reporting/settlement accounting until Stripe/Afriex/provider settlement pays
the business bank account.

## Do Not Port To Android

- Afriex API keys or direct Afriex REST calls.
- Stripe secret-key calls.
- Webhook verification.
- Customer stored-balance add-money/cash-out UI.
- Any copy saying customer funds "add to wallet balance" or "wallet balance increases".
- Any customer-facing receipt/provider label that names Afriex.

## Android Implementation Checklist

1. Update Android route constants to match the env/doc allowlists above.
2. Split funding method eligibility: Stripe card, Stripe verified bank/ACH, Afriex verified mobile money.
3. Split recipient destination routes: mobile money vs bank account.
4. Add bank recipient dropdown/institution-code support and IBAN/account input.
5. Keep the send-money quote server-validated before final submit.
6. Show one customer fee and one customer activity row per transfer lifecycle.
7. Stop the receipt spinner when receipt state becomes terminal.
8. Keep admin fee/revenue buckets split behind owner/admin screens.
9. Add PDF download/share and Android print support to transfer receipt and activity detail screens.
10. Verify App User, Mobile Money, and Bank Account recent/send-again routes stay separated.
