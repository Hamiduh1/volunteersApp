# Wallet Send-Money Loop Reference

Last updated: 2026-08-23

This folder captures wallet-specific behavior that must stay aligned between iOS,
Android, and the shared Cloud Functions. The current production posture is
transaction-only remittance: customers do not hold an in-app stored balance, and
provider/API secrets stay on the backend.

## 2026-08-10 Live Provider And Android Delta

### Provider Boundary

- Use Stripe only for saved-card and eligible linked-bank collection. The
  backend uses the live Stripe secret when `STRIPE_ENV=live`; Android ships only
  the Stripe publishable key and never calls Stripe secret APIs.
- Use Afriex for mobile-money collection and for all direct wallet remittance
  delivery to mobile money, local bank, or SWIFT bank. The backend selects the
  live Afriex runtime when `AFRIEX_ENV=live`; Android never calls Afriex APIs.
- A Stripe-funded transfer is **not delivered** when the card charge succeeds.
  It stays in progress until the linked Afriex payout reaches a terminal state.
- Do not show a customer wallet balance or permit add-money, cash-out, agent
  cash-in, or agent payout. Provider mirrors and admin revenue records are
  reporting state only, never a spendable SoftSolutions balance.

### Payment-Method Setup Boundary

Keep these three concepts separate in iOS, Android, and customer support copy.

- **Funding methods:** a saved Stripe card, eligible Stripe-linked US bank, or
  verified supported mobile-money collection method can fund checkout or a
  Send Money transfer. This is customer payment-method setup, not Stripe
  Connect onboarding.
- **Send Money receive routes:** a provider-verified mobile-money wallet or
  local/SWIFT bank route receives App User and direct Send Money delivery.
  The route must be registered and verified by the backend before it is shown
  as receive-ready. It does not require Stripe Connect onboarding.
- **Stripe seller setup:** use Stripe Connect only when a user receives their
  own Stripe commerce proceeds, currently Marketplace, Garage Sale, or paid
  Event sales. It is not required for App User transfers, mobile-money or bank
  receive routes, or to fund a transfer. Sponsored ads are platform purchases,
  not seller earnings, so advertisers do not need Stripe Connect just to run an
  ad.

The app must not represent a saved funding card as a receive route. Existing
backend behavior intentionally saves Stripe customer funding methods while not
attaching a buyer's card or bank as a Stripe Connect payout destination.

### Submit, Quote, And Recipient Rules

- Fetch a fresh server quote whenever the amount, destination country, route,
  recipient, or funding method changes. Do not enable Send until a valid quote
  is returned; the backend rejects expired quotes.
- Reuse a verified recipient without asking the user to verify again. Require
  re-verification only if the saved phone/account, country, network,
  institution, route, or SWIFT details changed.
- For App User transfers, apply the Afriex **collection** country list to the
  sender's saved mobile-money funding method, not to the recipient's receive
  route. Hide or disable a verified sender method outside that list and offer
  card/bank funding instead; recipient mobile-money delivery continues to use
  the separate Afriex mobile-money payout list.
- A successful NG/GH name enquiry may show the returned name. For other
  corridors, a successful route check means the number/account passed available
  validation even when Afriex does not return a name; show a concise reminder to
  confirm the recipient directly before saving.
- Use one active-transfer lock per lane: an in-progress Mobile Money transfer
  must not block Bank Account or App User, and vice versa. Show the real
  in-progress transfer link/message before any recipient-country validation.

### Status, Receipts, And Fees

- Render `Initiated -> In progress -> Delivered` from backend state. Stop the
  receipt refresh indicator and generate final delivery copy only for terminal
  `DELIVERED`; show a clear failure state for `FAILED`, `REVERSED`, or
  `CANCELLED`.
- Realtime listeners are primary. Offer an explicit refresh that calls the
  backend poll fallback; the backend also reconciles pending Afriex payouts.
- Keep exactly one customer activity/receipt lifecycle for a transfer, even
  when it includes Stripe funding followed by an Afriex payout. Never expose
  provider branding, raw IDs, webhook data, or invoice URLs in customer UI.
- Customer UI displays one total platform/transfer fee. Admin shows separate
  provider corridor cost, owner top-up, configurable FX margin, and the
  separate adjustable Stripe card transaction fee (default `0.6%`), which is
  booked only after final delivery.

### Live Webhooks

- Afriex sends signed `TRANSACTION.CREATED` and `TRANSACTION.UPDATED` events to
  `afriexWalletWebhook`. The backend verifies signatures, processes events
  idempotently, and does not allow sandbox soft verification in live mode.
- Stripe sends platform events to `stripeWebhook`. Configure a separate Stripe
  **Connected accounts** destination for direct Marketplace, Garage Sale, and
  Event Ticket charges. Store its different signing secret only in
  `STRIPE_WEBHOOK_SECRET_CONNECTED_ACCOUNTS`; use
  `STRIPE_WEBHOOK_SECRET` for **Your account** events. The backend verifies
  either secret without logging payment payloads on signature failure. During
  an endpoint-secret rotation, `STRIPE_WEBHOOK_SECRET_PREVIOUS` may hold the
  old signing secret temporarily; remove it after Stripe has retried old events.

## Current Send Loops

| Loop | Customer entry point | Final destination | Backend owner |
|------|----------------------|-------------------|---------------|
| App user | Send Money -> App User | Recipient's saved mobile-money or bank payout route | `initiateTransfer` / app-user hosted route |
| Mobile money | Send Money -> Mobile Money | External mobile-money recipient | `initiateTransfer` / provider payout route |
| Bank account | Send Money -> Bank Account | External bank recipient | `initiateTransfer` / bank payout route |

Keep these loops visually and logically separate. Recent recipients and Send
Again actions must reopen the same lane that produced the original transaction.

## Bank Account Loop

The bank lane has two sub-routes.

- `Local bank` is for destinations where a local bank institution list is
  available through the provider `BANK_ACCOUNT` channel. Use
  `bankInstitutionListCountries` for this picker, not the broader
  `bankPayoutSupportedCountries`. The live provider-confirmed list is
  `NG,GH,KE,ZA,EG`, configured by `AFRIEX_LOCAL_BANK_INSTITUTION_COUNTRIES`.
  The client fetches the provider list for the selected country and requires a
  returned institution code; the backend repeats that validation before it
  creates a provider payment method.
- `SWIFT bank` is for USD international bank payouts. The client must save
  `providerChannel` / `afriexProviderChannel` as `SWIFT`, collect recipient
  email, recipient address, account number or IBAN, SWIFT/BIC or US routing
  number. The backend generates the required per-transfer invoice and emails it
  to the sender after Afriex accepts the transfer.
- The new-recipient SWIFT picker excludes countries already available under
  `Local bank` (`NG`, `GH`, `KE`, `ZA`, `EG`) so a country is not offered twice.
  An existing beneficiary explicitly saved as SWIFT remains editable and keeps
  its original rail until the user changes it.
- The app loads institution lists through the backend callable only. Use
  `channel=SWIFT` for the SWIFT sub-route and `channel=BANK_ACCOUNT` only for
  the local-bank sub-route.
- US SWIFT-bank recipients use `codeType=routing_number`; non-US SWIFT-bank
  recipients use `codeType=swift_code`.
- Customer screens should show one total transfer/platform fee. Provider charge
  and owner charge stay split in backend/admin reporting.

## Admin Fee Settings

Customers see one transfer fee, but owner/admin views keep the partner charge
and platform earnings split for reporting.

- Mobile money keeps the existing provider-fee, owner top-up, and optional FX
  margin controls by country.
- Local bank keeps the existing provider-fee, owner top-up, and optional FX
  margin controls by local-bank country.
- SWIFT bank has its own zero-default controls for future launch: provider
  charge (`remittanceDefaultSwiftProviderFeeUsd`), fixed owner top-up
  (`remittanceDefaultSwiftTopUpUsd`), percentage owner top-up
  (`remittanceSwiftTopUpRate`), and SWIFT FX margin
  (`remittanceSwiftFxMargin`).
- Backend pricing must use the SWIFT controls only when
  `destinationRoute=BANK_ACCOUNT` and `providerChannel=SWIFT`.

## App-User Loop Audit

The iOS app-user lane is intentionally separate from direct external recipient
payouts.

- iOS uses `WalletRecipientLane.appUser` and stores the selected app user by
  `recipientUserId`.
- App-user receive options are built from the recipient's saved payout methods.
  A recipient may receive through mobile money or bank account, but the customer
  is still sending to an app user.
- Show a saved recipient route only when it is provider-verified: mobile money
  requires verified ownership plus a registered destination; bank routes require
  the provider-ready payout flag or destination ID. Do not treat manually saved
  bank details as eligible before registration succeeds.
- The sender may fund with an eligible card, verified ACH bank, or verified
  mobile-money collection method. The backend re-checks both the selected
  funding method and the recipient route before it starts collection.
- Submit calls the backend through `sendToAppUser` with `destinationType:
  "WALLET"`, optional `recipientPaymentMethodId`, funding method, and the local
  quote for server validation.
- The backend blocks self-send, validates funding, validates the quote, resolves
  the recipient's saved payout route, and creates a payout request that remains
  pending/in-progress until provider completion.
- Direct app-user card/bank payout attempts are not allowed to bypass the
  provider-hosted route. The backend reroutes or blocks unsafe combinations.
- Receipts classify the lifecycle as `APP_USER` when the payout has a
  `recipientUserId`, even if the final provider rail is mobile money or bank.

No customer-facing screen should name Afriex. Use neutral copy such as payment
partner, delivery partner, or transfer partner only when provider wording is
needed.

## Receipt And Activity Export

iOS now supports local PDF export and printing for wallet receipts and activity
details.

- Transfer receipt sheets expose `Download receipt PDF` and `Print receipt`.
- Recent activity rows open the activity detail sheet, so recent App User,
  Mobile Money, Bank Account, card-funded, and collection-linked activity can be
  exported.
- Activity detail sheets expose the same PDF download/print actions.
- Generated PDFs are local temporary files and contain customer-safe fields:
  reference, status, date, amount, fee, recipient/customer, and status message.
- PDFs must not expose provider branding, provider IDs intended only for ops, API
  payloads, or webhook payloads.
- Terminal receipts should reflect final backend status. Pending/in-progress
  receipts can be exported as pending activity records, but final delivery copy
  must wait for terminal success.

## iOS Reference Files

| Behavior | iOS file |
|----------|----------|
| Send-money lane UI and receipt sheet | `VolunteersAppiOS/Features/Wallet/WalletTransactView.swift` |
| Send-money validation and submit orchestration | `VolunteersAppiOS/Features/Wallet/WalletTransactViewModel.swift` |
| Cloud Function request mapping | `VolunteersAppiOS/Core/Repositories/GlobalWalletRepository.swift` |
| Activity detail sheet | `VolunteersAppiOS/Features/Wallet/WalletTransactionHistoryView.swift` |
| PDF export and print helper | `VolunteersAppiOS/Features/Wallet/WalletReceiptExportSupport.swift` |
| Backend transfer orchestration | `my-firebase-project/my-firebase-functions/src/index.ts` |

## Android Parity Notes

Android should mirror iOS at the behavior level, not by duplicating Swift UI
structure.

- Add a reusable PDF receipt/export helper for transfer receipts and transaction
  activity rows.
- Use Android's share sheet for PDF download/share and Android print framework
  for printing.
- Keep App User, Mobile Money, and Bank Account as three separate send lanes.
- Use the original transaction lane for recent activity and Send Again.
- Implement the Bank Account lane with the same two sub-routes as iOS: Local
  bank and SWIFT bank.
- Use `bankInstitutionListCountries` for the Local bank picker and
  `channel=BANK_ACCOUNT` when loading those institutions.
- For SWIFT bank, persist `providerChannel`, `afriexProviderChannel`,
  `recipientEmail`, `recipientAddress`, `institutionAddress`, and `swiftBic`
  on the saved beneficiary/payment method. Do not persist a customer-entered
  invoice URL; the backend creates a protected invoice per payout.
- Use `swiftPayoutSupportedCountries` / `AFRIEX_SWIFT_PAYOUT_COUNTRIES` for the
  SWIFT country picker. Use the backend institution-code endpoints to auto-fill
  routing/SWIFT details where available.
- Do not show two customer-facing rows for one transfer lifecycle when Stripe
  funding and provider payout are linked.
- Continue to use backend callables only; Android must not call Stripe secret
  APIs or Afriex APIs directly.

## 2026-08-23 Android Wallet Implementation Handoff

Use this section as the implementation checklist for the current Android wallet
pass. The server response, not a bundled country list, is the runtime authority
for every route, institution, quote, fee, and terminal transfer status.

### Send Money Navigation And Progress

- Present three distinct entry cards: **App User**, **Mobile Money**, and
  **Bank Account**. Each card owns its own recipient list, draft, quote,
  in-progress state, history filter, and Send Again route.
- Show a lane-scoped `Transfer in progress` card above recipient validation.
  It must link to that lane's receipt/activity detail. A Mobile Money transfer
  must never block an App User or Bank Account transfer, and vice versa.
- The customer flow is: select funding method -> select or add recipient ->
  enter amount -> receive fresh quote -> review one total fee -> submit ->
  receipt/progress. Do not show a transient intermediary screen after Submit;
  navigate directly to the durable in-progress receipt state.
- Render `Initiated`, `In progress`, `Delivered`, and terminal failure from
  backend state. Realtime listeners are primary; the receipt screen may offer
  an explicit refresh that calls `pollAfriexTransactionStatus`. Stop all
  spinners on `DELIVERED`, `FAILED`, `REVERSED`, or `CANCELLED`.

### Funding And Receiving Are Different

- Funding-method setup supports saved Stripe cards, eligible Stripe-linked
  banks, and verified Afriex mobile-money collection methods. Every send
  payload must include the canonical non-empty `fundingSourceType`; never
  infer it from a display label or send an empty value.
- Receive routes are saved recipient destinations. A card used to fund a
  transfer is never a receive route.
- Stripe Connect onboarding is only for a seller receiving their own commerce
  earnings (Marketplace, Garage Sale, or paid Event sales). Do not require it
  for App User delivery, direct Mobile Money/Bank Account recipients, or a
  sender funding method.
- Do not pre-block cardholders by country. `STRIPE_CARD_COLLECTION_COUNTRIES`
  is currently `STRIPE`, which delegates card availability, SCA/3DS, issuer
  decline, Radar, currency, and network checks to Stripe at runtime.

### Recipient Registration And Editing

- **Mobile Money:** collect country, supported network/institution, phone, and
  re-entered phone confirmation. Resolve/verify through the backend before
  saving. When the route passes available provider checks, save it as verified.
  NG/GH may return a registered name; other corridors can validly return no
  name. In that case show only: `Please confirm the recipient directly before
  saving.` Do not downgrade a passed route to unverified because a name is not
  returned.
- **Local Bank:** show countries returned in `bankInstitutionListCountries`.
  Query institutions through `getAfriexInstitutions(channel=BANK_ACCOUNT)` and
  save the returned institution code. The current configured local-bank list is
  `NG`, `GH`, `KE`, `ZA`, and `EG`; do not replace it with a static Android
  bank list.
- **SWIFT Bank:** show only countries returned in
  `swiftPayoutSupportedCountries` that are not already in Local Bank. Save
  `providerChannel=SWIFT`, `afriexProviderChannel=SWIFT`, recipient email,
  recipient address, account/IBAN, bank/institution address where required,
  and the resolved code. US uses a routing number; non-US routes use SWIFT/BIC.
  The backend creates and emails the protected per-transfer invoice; Android
  must never ask the customer to paste an invoice URL.
- **App User:** choose the actual app user, then show only that user's
  provider-verified payout routes. The customer is still sending to an App
  User even if the recipient finally receives via bank or mobile money.
- Reuse a verified saved recipient. Reverify only after a material recipient
  detail changes: country, phone/account, network, bank institution, route,
  routing/BIC, recipient email, or address. Preserve the original Local/SWIFT
  tab and all populated fields when editing a bank recipient.

### Quote, Submit, And Fees

- Invalidate and refresh the server quote when amount, funding method,
  recipient, destination country, route, network/institution, or SWIFT/local
  channel changes. Disable submission without a fresh matching quote; Android
  must pass the quote details back for backend validation.
- Show customers only one `Transfer fee` and one total debit. Do not reveal
  provider corridor cost, owner top-up, or internal processing fees.
- Owner/admin fee settings remain separate and adjustable in
  `app_config/fee_settings`: Mobile Money/Bank provider fee maps, owner top-up
  maps, corridor FX margins, SWIFT provider/fixed/rate fees and FX margin, plus
  `stripeTransactionOwnerFeeRate` (default `0.6%`) for external-card-funded
  remittance. The existing Stripe FX margin remains separate from that card
  transaction fee.
- The backend records provider cost in `transferFeeProviderUsd`, owner remittance
  earnings in `transferFeeTopUpUsd`, and the Stripe card owner fee separately.
  Android owner UI may show the split; customer UI must not. Revenue is recorded
  only after the linked transfer reaches final delivery.

### History, Receipts, And Notifications

- Collapse linked card/bank collection and payout records into one customer
  activity item. Its original lane (`APP_USER`, `MOBILE_MONEY`, or
  `BANK_ACCOUNT`) controls filters, receipt labels, and Send Again.
- Include recipient name, reference, created date/time, amount, one total fee,
  delivery status, and status message in receipt/activity UI and generated PDF.
  Never expose provider branding, raw provider IDs, webhook payloads, or signed
  replay/invoice URLs.
- Support `Download receipt PDF`, Android share, and Android print for both
  transfer receipts and activity details. Pending items may export as pending
  records, but a final delivered receipt is generated only after terminal
  success.
- Notifications identify the recipient by name and deep-link to the single
  transfer lifecycle. Do not send separate customer notifications for funding
  and payout legs.

### Android Data And Security Rules

- Fetch supported countries/institutions through backend callables each time
  configuration is refreshed. Respect the separate sender Mobile Money deposit
  list, destination Mobile Money payout list, Local Bank institution list,
  broader Bank payout list, and SWIFT payout list.
- Do not write `payout_requests`, provider transactions/webhooks, payment-method
  verification state, receipt settlement state, or admin revenue from Android.
  Android reads its authorized mirrors and starts actions only through Firebase
  callable Functions with App Check.
- Never embed Afriex keys, Stripe secret keys, webhooks, or provider storage
  credentials. The dashboard's Afriex/Stripe balances are reporting mirrors,
  not a SoftSolutions customer or owner wallet.
