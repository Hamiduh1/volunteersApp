# Wallet Non-Custodial Stripe Connect Migration

This document maps the current wallet implementation to a safer non-custodial model.

Goal:

- do not hold customer funds in an in-app wallet
- do not maintain user stored-value balances
- do not build refund/reversal machinery around internal wallet debits
- route supported payments through Stripe Connect when the flow is a real marketplace or service payment

This is a product and engineering migration note, not legal advice.

## Current completion status

Updated: May 25, 2026

The current iOS state is now split into two groups:

- direct commerce lanes
- provider-backed wallet lanes

The goal is still the same:

- no app-held customer funds
- no stored-value balance controlled by SoftSolutions
- no live money movement that depends on debiting an internal customer wallet first

### Complete for the current iOS direct commerce path

The following service lanes can now be treated as complete for the current in-app commerce path because they no longer depend on wallet-funded customer debits:

- Marketplace purchases
  - buyer pays by saved Stripe funding method
  - seller proceeds route through Stripe commerce settlement records
  - platform fee is mirrored to admin revenue
- Garage sale checkout
  - buyer pays by saved Stripe funding method
  - seller proceeds route through Stripe commerce settlement records
  - platform fee is mirrored to admin revenue
- Sponsored ad listing fee
  - listing fee is charged directly
  - no customer wallet preload is required
  - revenue is mirrored to admin revenue
- Blind Date entry and rejoin fee
  - direct one-time Stripe charge
  - no wallet-funded debit path
  - revenue is mirrored to admin revenue
- Paid event ticket / organizer income
  - attendee pays directly
  - organizer sale proceeds and owner fee are mirrored through commerce settlement records
  - legacy organizer wallet transfer path is disabled
- Agent authorization fee
  - direct one-time Stripe charge
  - revenue is mirrored to admin revenue

### Complete for the current iOS provider-backed wallet path

The following wallet experiences have been restored on iOS, but now run as provider-backed mirror flows instead of app-held wallet flows:

- Wallet home
  - shows the mirrored wallet state
  - blocks live money actions until provider activation is ready
  - exposes `Send Money`, `Mobile Money`, `Payment Methods`, `Beneficiaries`, `History`, `Recent Activity`, and agent access from one entry point
- Wallet activation states
  - `Wallet Active`
  - `Complete Your Profile`
  - `Activation Pending`
  - `Activate Wallet`
  - users are guided into profile completion or retry instead of seeing raw provider/setup errors
- Send Money
  - app user transfer uses the recipient's saved bank or mobile money destination
  - mobile money transfer uses saved beneficiary routes
  - spendable balance comes from the mirrored provider wallet, not `users/{uid}.wallet.balance`
- Mobile Money
  - cash in and cash out now run as provider-based flows
  - the app only reflects balance/status after the payout or collection rail confirms the result
- Agent Portal
  - customer mobile collection is the live path
  - old internal-custody customer wallet behavior is not the active live model
- Agent Cash-Out
  - code generation and completion are tied to provider-backed balance logic
- Payment Methods
  - stores cards, banks, and mobile money methods
  - supports seller / organizer payout-destination setup
  - public copy is generic and does not overexpose processor details
- History and Recent Activity
  - receipts and activity are shown from server-authoritative records
  - the UI no longer presents an internal wallet ledger as the source of truth

### Admin dashboard status on iOS

The owner/admin side is now treated as a settlement mirror, not an internal wallet control panel:

- `Platform Revenue`
  - reflects platform revenue totals
- `Settlement Mirror`
  - explicitly tells admins that customer funds are not held in-app
- `Partner Network Mix`
  - mirrors partner/provider revenue mix
  - currently includes Stripe, Afriex, Dahabshiil, and Other
- revenue and payout screens
  - show settlement/provider context for operations
  - do not present customer wallet custody as the intended live model

### Remaining non-complete items

- live provider compliance / onboarding still gates some hosted-wallet rails
- flexible live routing between Stripe and Afriex is implemented for several lanes, but still depends on provider/corridor readiness
- Dahabshiil production corridor rollout is still pending
- full retirement of every legacy internal-wallet code path that remains only for historical reads, cleanup, or migration handling is still in progress

So the honest product status is:

- the named direct commerce lanes are complete for the current live checkout path
- the iOS wallet section is restored as a provider-backed mirror experience
- some provider-backed wallet rails still depend on provider-side enablement
- the old app-held wallet model should not be considered the live product

## iOS implementation summary for Android parity

This is the Android handoff summary for the wallet/admin work already completed on iOS.

### 1. Wallet source of truth

Android should mirror the same source-of-truth model:

- read wallet state from `/wallets/{uid}` first
- use provider-backed fields such as:
  - `provider`
  - `providerCustomerId`
  - `availableBalanceCents`
  - `pendingDebitCents`
  - `pendingCreditCents`
  - `currency`
- treat any legacy root-user wallet fields as fallback / historical only
- never let the client write balance fields directly

### 2. Wallet activation UX

Android should implement the same four setup states:

- `Wallet Active`
- `Complete Your Profile`
- `Activation Pending`
- `Activate Wallet`

Behavior:

- if profile data is incomplete, show the exact missing profile fields
- if provider setup is pending or blocked, fail closed and show a clean retry/setup state
- do not expose raw provider headers, auth setup, or internal support details on the main wallet screen

### 3. Wallet home structure

Android should mirror this information architecture:

- hero balance card
- wallet setup / activation card when not ready
- quick actions:
  - `Methods`
  - `History`
  - `Transfers`
- wallet services section:
  - `Send Money`
  - `Mobile Money`
  - `Payment Methods`
  - `Beneficiaries`
  - `History`
- agent access section
- recent activity section
- optional FX calculator and local-currency snapshot

### 4. Transfer flow

Android should match the current iOS transfer rules:

- route choice first:
  - `App User`
  - `Mobile Money`
- app user transfer:
  - choose app user
  - use the recipient's saved bank or mobile money destination
- mobile money transfer:
  - choose saved beneficiary
  - preview conversion if needed
- funding:
  - use provider-backed available balance only in the hosted-wallet path
- confirmation:
  - show neutral wording like `Available Balance`, `Recent Activity`, and `Manage Payment Methods`
- do not rebuild generic internal wallet-to-wallet funding

### 5. Mobile money and agent tools

Android should mirror these current iOS behaviors:

- `Mobile Money`
  - cash in
  - cash out
  - provider-backed quote / status refresh
- `Agent Portal`
  - live customer mobile collection path
  - fail closed when the wallet is not active or the account is not eligible
- `Agent Cash-Out`
  - live code-based flow tied to provider-backed balance logic

### 6. Payment methods

Android should support the same saved-destination model:

- cards
- bank accounts
- mobile money methods

The public UX should:

- stay generic where possible
- avoid overexplaining processors in normal user flow
- keep long policy/provider detail in secondary policy/help sections

### 7. Admin dashboard

Android admin/owner should mirror iOS:

- `Platform Revenue`
- `Settlement Mirror`
- `Revenue Sources`
- `Partner Network Mix`
- `Country Revenue Explorer`
- operational payout/reversal views

Important:

- admin may show partner/provider names for operational clarity
- the admin dashboard should not read like a customer stored-value wallet ledger

### 8. Guardrails Android must keep

- client cannot write to:
  - `/wallets`
  - `/provider_transactions`
  - `/provider_webhooks`
  - `/deposit_requests`
  - `/payout_requests`
- wallet actions fail closed until provider activation is ready
- direct commerce lanes stay separate from provider-wallet lanes
- Stripe remains for real commerce / payout lanes only
- provider-backed wallet lanes remain provider-led, not app-held

## Current iOS code map

The following iOS files now define the active provider-backed wallet behavior.

### Wallet home and activation

- `VolunteersAppiOS/Features/Wallet/GlobalWalletHomeView.swift`
  - wallet dashboard layout
  - activation/setup card
  - quick actions
  - recent activity
  - agent access entry points
- `VolunteersAppiOS/Features/Wallet/GlobalWalletHomeViewModel.swift`
  - wallet activation state machine
  - provider-backed summary loading
  - profile-readiness and activation precheck
  - local-currency snapshot / FX helper state

### Transfers

- `VolunteersAppiOS/Features/Wallet/WalletTransactView.swift`
  - app-user vs mobile-money route chooser
  - recipient steps
  - amount / funding / confirmation flow
  - recent activity preview
- `VolunteersAppiOS/Features/Wallet/WalletTransactViewModel.swift`
  - provider-backed spendable balance rules
  - app-user destination resolution
  - beneficiary routing
  - transfer confirmation / submission
  - fail-closed activation checks

### Mobile money and agent tools

- `VolunteersAppiOS/Features/Wallet/WalletOperationsView.swift`
  - mobile money screen
  - customer mobile collection UI
  - agent portal surface
  - agent cash service guidance
- `VolunteersAppiOS/Features/Wallet/WalletOperationsViewModel.swift`
  - mobile money cash-in / cash-out state
  - agent customer lookup
  - customer mobile collection flow
  - agent access gating
  - provider-backed readiness checks

### Payment methods and payout destinations

- `VolunteersAppiOS/Features/Shared/Payments/PaymentMethodsView.swift`
  - end-user payment-method UI
  - cards / banks / mobile money destination management
  - setup and policy copy
- `VolunteersAppiOS/Features/Shared/Payments/PaymentMethodsViewModel.swift`
  - payout-status refresh
  - card/bank/mobile-money add and relink flows
  - generic user-facing status mapping

### Data access

- `VolunteersAppiOS/Core/Repositories/GlobalWalletRepository.swift`
  - reads `/wallets/{uid}` first
  - falls back to legacy wallet fields only when needed
  - provider-hosted wallet initialization
  - transfer / mobile-money / quote repository calls
- `VolunteersAppiOS/Core/Models/CoreModels.swift`
  - provider-backed wallet summary model
  - provider enum
  - transaction and payment-method records

### Admin / owner mirror

- `VolunteersAppiOS/Features/Admin/Dashboard/OwnerDashboardView.swift`
  - settlement mirror UI
  - partner network mix
  - revenue-source presentation
- `VolunteersAppiOS/Features/Admin/Dashboard/OwnerDashboardViewModel.swift`
  - provider / network aggregation
  - settlement labels
  - country revenue explorer logic
- `VolunteersAppiOS/Core/Repositories/OwnerAdminRepository.swift`
  - revenue summary loading
  - provider totals parsing
  - admin payout/deposit queue data loading
- `VolunteersAppiOS/Features/Admin/Payouts/AdminPayoutQueueView.swift`
  - settlement-focused payout queue copy

### Security and rules

- `firestore.rules`
  - blocks client writes to:
    - `/wallets`
    - `/provider_transactions`
    - `/provider_webhooks`
    - `/deposit_requests`
    - `/payout_requests`
- `VolunteersAppiOS/Features/Wallet/WalletSecurityGateView.swift`
  - extra wallet access protection on-device

## Current iOS reality vs historical repo code

The repo still contains historical wallet-era backend and data-model code in some places for:

- cleanup
- reconciliation
- old history rendering
- migration fallback

That does not mean those paths are the intended live iOS wallet model.

The active iOS wallet UX now assumes:

- mirrored provider-backed balance
- fail-closed activation
- settlement/provider confirmation before reflecting live money movement
- no customer-funds custody by the app

## Core rule

The app should stop acting like a stored-value wallet.

That means:

- no user pre-funding into `users/{uid}.wallet.balance`
- no wallet-to-wallet user transfers
- no debit-first-then-payout-second flows for user money
- no refund logic whose only job is to reverse a previously held app wallet balance

Stripe Connect is appropriate when the app is a marketplace or platform that collects payment for a specific seller, organizer, provider, or recipient and routes payout through connected accounts.

## What the current code does today

The current codebase still uses an internal user-funds ledger.

Examples:

- user profiles are created with a wallet balance in `VolunteersAppiOS/Core/Services/AuthService.swift`
- card and ACH deposits eventually credit wallet balance through `requestExternalDeposit` and `onDepositRequestCreated`
- user transfers debit sender wallet balance in `initiateTransfer`
- mobile-money cash-out debits user wallet balance in `requestMobileMoneyCashOut`
- agent customer portal debits and credits customer and agent wallet balances in the `agent*` callables
- many refund and reversal functions exist only because wallet funds were already held and need to be returned on failure

These are the key custody loops.

## Keep, remove, replace

### Keep

These pieces can stay and be reused:

- Stripe Connect onboarding:
  - `createConnectAccount`
  - `createConnectOnboardingLink`
  - `getConnectAccountStatus`
  - external payout method linking in the Stripe payment method flow
- recipient onboarding / payout metadata:
  - connected account ids
  - external payout account ids
  - payout-readiness checks
- platform revenue accounting that does not represent stored user funds
- transaction or order history records, if rewritten to reference real charge/order objects instead of wallet balance changes

### Remove

These flows are built around stored funds and should be retired:

- app wallet deposits:
  - `requestExternalDeposit`
  - `onDepositRequestCreated`
  - pending deposit reconciliation
  - external deposit hold release logic
- app wallet withdrawals:
  - wallet-funded card payout
  - wallet-funded bank payout
  - wallet-funded mobile-money payout
- app-user wallet transfers:
  - `initiateTransfer` with `fundingSourceType = WALLET`
- wallet-funded mobile-money beneficiary transfer and its refund logic
- agent portal wallet custody:
  - customer wallet withdrawal
  - customer wallet deposit by phone
  - agent wallet settlement on customer withdrawal
  - mobile-money collection that credits agent wallet
- organizer transfer between global wallet and organizer sub-ledger if the source of truth is user wallet value

### Replace

These features should be rebuilt as non-custodial flows:

- marketplace purchase:
  - replace wallet debit and seller wallet credit with Stripe payment for a specific order
  - use destination charges or another Connect pattern chosen per final business model
- garage sale payment:
  - same as marketplace purchase
- event fee / ticket / application payment:
  - direct payment for that event action, not wallet preload then fee debit
- blind date fee:
  - direct one-time platform charge, not wallet debit
- agent-assisted payments:
  - only keep if the payment is tied to a real collected charge and a licensed or supported rail
  - do not re-create an app wallet under a different name

## Recommended target architecture

### 1. No customer wallet balance

Stop using `users/{uid}.wallet.balance` as customer money.

If the field remains during migration, treat it as legacy-only and read-only until removed.

Long term:

- remove customer funding features from the UI
- stop writing new customer wallet balance changes
- migrate screens and calculations away from wallet balance assumptions

### 2. Use order-based money movement

All customer money movement should be attached to a specific purpose:

- marketplace order
- garage sale order
- event payment
- service payment
- organizer payout for completed activity

Use records such as:

- `orders`
- `payments`
- `payouts`
- `platform_revenue`

instead of a generic user wallet.

### 3. Stripe Connect for recipient payouts

For supported marketplace and service flows:

- onboard recipients as connected accounts
- attach supported payout methods to the connected account
- create the charge for the transaction itself
- route funds through Stripe Connect
- collect platform fees through Connect, not by debiting an internal wallet

### 4. Internal ledgers only for platform accounting

If internal accounting is still needed, split it clearly from user funds:

- `platform_revenue_ledger`
- `platform_fee_ledger`
- `organizer_earnings_ledger`
- `agent_commission_ledger`

These are reporting and internal business ledgers, not user cash balances.

## Codebase mapping

### Backend functions to de-scope or remove

High-priority removal candidates in `my-firebase-project/my-firebase-functions/src/index.ts`:

- `requestExternalDeposit`
- `onDepositRequestCreated`
- `reconcilePendingBankDeposits`
- `releaseMaturedExternalDepositHolds`
- `requestMobileMoneyCashOut`
- `requestMobileMoneyCashIn`
- `initiateTransfer`
- `agentStartCustomerWithdrawal`
- `agentVerifyCustomerWithdrawalOtp`
- `agentRequestCustomerWithdrawalApproval`
- `agentGetCustomerWithdrawalSession`
- `agentConfirmCustomerCashHandover`
- `agentCancelCustomerWithdrawal`
- `agentProcessCustomerDepositByPhone`
- `agentStartCustomerMobileMoneyCollection`
- `agentGetCustomerMobileMoneyCollectionSession`
- `agentConfirmCustomerMobileMoneyCollectionCashHandover`
- `agentCancelCustomerMobileMoneyCollection`
- wallet refund / reversal helpers tied to these flows

### Backend functions that can stay, with redesign

- `createConnectAccount`
- `createConnectOnboardingLink`
- `getConnectAccountStatus`
- payout processing only when the payout is tied to a real completed order and not a prior wallet debit

`processPayoutRequest` should be reviewed carefully before reuse. In its current form it assumes a prior wallet debit reservation for some flows.

### iOS UI and repository flows to de-scope

Likely UI removals or redesigns:

- `WalletTransactView`
- wallet `Deposit` and `Withdraw` screens in `GlobalWalletHomeView`
- wallet transaction history sections centered on deposits/withdrawals/app-user transfers
- agent customer portal wallet custody flows
- admin deposit queue centered on stored-funds processing

Repository calls to de-scope or remove:

- `depositFromExternalSource`
- `sendToAppUser`
- `sendToBeneficiary` when backed by wallet funding
- `sendToRecipientPayout`
- all `agent*` customer wallet custody methods

### iOS flows to keep

- payment method capture and display where needed for:
  - Stripe funding on a specific transaction
  - Stripe payout onboarding
  - Stripe payout destination management
- connected account onboarding and payout readiness UX

## Migration order

### Phase 1: Freeze stored-value growth

- stop expanding wallet features
- hide or feature-flag wallet deposit, withdraw, and send-money entry points
- stop adding new product work on wallet-funded transfers

### Phase 2: Convert fee-based features first

These are the easiest to convert away from stored value:

- blind date fee
- event fees
- marketplace and garage sale payments

Each should become a direct charge for a concrete action or order.

### Phase 3: Convert recipient payout flows

- keep Connect onboarding
- rebuild recipient payout to start from a real order or service payment
- remove wallet debit prerequisites

### Phase 4: Remove legacy custody paths

- delete deposit queue and deposit settlement code
- delete reversal code that only exists because the app held funds
- delete agent wallet custody logic
- delete wallet-to-wallet transfer code

## Practical product boundaries

The safest scope for this codebase is:

- marketplace payments
- event or service payments
- seller / organizer / provider payout through Stripe Connect

The riskiest scope, and the one this migration should avoid, is:

- generic person-to-person money transfer
- app wallet stored value
- “send money” not tied to a real purchase, order, or service
- agent cash handling that depends on the app holding or reserving customer funds

## Immediate engineering recommendation

Before large code deletions, make one product decision:

- keep only marketplace / service / event money flows and rebuild them on Stripe Connect
- retire generic wallet, transfer, and agent custody flows

That decision should drive the implementation changes.
