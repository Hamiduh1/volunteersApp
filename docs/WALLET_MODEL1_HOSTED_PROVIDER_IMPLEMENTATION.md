# Wallet Model 1: Hosted Provider / Tech Partner Implementation

This document refines the proposed Model 1 into a safer implementation target for this codebase.

Intent:

- the app can still show a wallet
- the wallet must represent provider-held funds, not funds held by SoftSolutions
- user money must never settle into SoftSolutions bank accounts
- the app should act as a technology interface and mirror provider state

This is not legal advice. It is an engineering and operating model note.

## Revised summary

The earlier short summary needs a few important corrections so the product stays aligned with the safer model:

- Afriex and Dahabshiil can be treated as hosted-wallet or remittance providers where the contract and corridor support it.
- Stripe should not be treated as a generic hosted wallet for person-to-person remittance or stored-value behavior.
- Stripe is appropriate here for real marketplace, service, and event flows where funds settle through Connect or other supported platform-payment patterns.
- The admin dashboard may mirror provider-held balances, profits, and payout states, but mirrored admin values do not mean SoftSolutions is holding customer money.
- Saved bank or mobile-money destination details inside the app are only payout destinations and verification records; they are not proof that a live provider corridor is enabled.

## Core model

### What the wallet means

Under Model 1, the wallet shown in the app is:

- a mirrored display of value held by the licensed partner
- not a SoftSolutions deposit account
- not a SoftSolutions general ledger liability
- not an internal pooled balance you can independently spend or settle

In other words:

- provider holds the money
- provider processes pay-in and pay-out
- provider owns the regulated flow
- your app stores a local mirror for UX, history, and availability checks

### What must never happen

These break the model:

- user money lands in a SoftSolutions bank account
- the app credits balances before provider confirmation
- the app runs off an independent wallet balance that can drift from provider records
- one provider collects the funds and another provider pays them out unless the contractual structure explicitly supports that
- the app offers generic remittance while the upstream provider contract only supports merchant checkout

## Important corrections to the original summary

### 1. "0 licenses" is too absolute

Safer wording:

- the goal is to rely on the licensed provider as principal money transmitter or regulated financial provider
- SoftSolutions should avoid independently accepting, holding, or transmitting customer funds
- contracts, disclosures, operating model, and actual money flow still matter

### 2. "You just pass name/email" is too light

In practice, providers often need more than name and email.

Expect to pass or collect some combination of:

- legal name
- email
- phone
- country
- address
- date of birth
- recipient details
- transaction purpose
- source of funds or occupation in higher-risk cases
- provider customer id and KYC status

### 3. "No refunds" is not correct

You can avoid wallet-funded refund logic, but you do not eliminate refund or cancellation obligations entirely.

For remittance or stored-value flows run by a provider:

- cancellation rules may still apply
- error-resolution flows may still apply
- provider-led reversals and refunds may still occur
- your app should display status and hand users into the provider-backed support path

The difference is:

- SoftSolutions should not refund out of its own funds for provider-held balances
- provider should be the source of funds for refunds, reversals, and cancellations

### 3b. "Never deduct until payout.success" is too simple

For a provider-hosted mirror, the safer pattern is:

- reserve a local pending debit when the provider payout or transfer request is created
- keep the spendable balance separate from the reserved amount
- finalize the debit only when the verified provider webhook confirms success
- release the reservation if the provider fails, cancels, or reverses the transaction

This avoids double-spending while still keeping the provider as the holder of funds.

### 4. Webhooks should be the source of truth, but pending states still matter

Do not rely only on immediate API responses for final balance changes.

However, to avoid overspending and race conditions, you still need pending state locally:

- `available_balance_cents`
- `pending_debit_cents`
- `pending_credit_cents`

A safe pattern is:

- create transfer request
- reserve pending debit locally
- wait for provider webhook
- finalize on success or release on failure/cancel

## Provider fit by market

## Stripe

Use Stripe for:

- marketplace
- event payments
- service payments
- seller or provider payouts
- supported African commerce markets where Stripe Connect can legally and operationally serve the seller or organizer

Do not use Stripe for:

- peer-to-peer money transmission
- generic remittance
- digital wallets that Stripe would treat as unsupported or restricted

Important correction:

- Stripe may hold or settle funds inside its own marketplace and connected-account framework, but that is not the same thing as SoftSolutions offering a general user wallet on Stripe
- do not describe Stripe in the product as the user’s remittance wallet

## Afriex

Afriex appears suitable for hosted customer and transaction models in supported corridors.

Current public docs show:

- customer management
- payment method management
- deposit and withdraw transactions
- exchange rates
- payment rails including bank, virtual account, pool account, and mobile money

This is the strongest public fit for the provider-hosted wallet model in the current sources.

Public Afriex docs also show:

- bank-account and mobile-money payment-method support
- withdraw transactions
- country and rail matrices that vary by corridor

So the right model is:

- use Afriex for provider-hosted balance, remittance, and African bank or mobile-money rails where supported
- verify the specific country, currency, and payout rail before enabling the route in-app

## Dahabshiil / eDahab

Public docs confirm:

- merchant invoice / push collection
- transaction verification
- merchant-side credit payments

But the public eDahab docs visible here look more like merchant and mobile-money API docs than a complete publicly documented consumer hosted-wallet remittance stack.

So for Dahabshiil:

- do not assume parity with Afriex from public docs alone
- require formal API package, commercial confirmation, and corridor confirmation before implementation

Do not assume from public docs alone that every Dahabshiil wallet flow supports:

- bank withdrawal
- seller payout deposits
- all cross-border hosted-wallet use cases

Those may be available commercially, but the public docs visible here are not enough to treat them as implemented parity.

## Recommended architecture

### 1. Separate provider-backed wallets from local display wallets

Keep a local `wallets` table, but redefine it as a mirror:

- `provider`
- `provider_customer_id`
- `provider_wallet_id` if the provider exposes one
- `available_balance_cents`
- `pending_debit_cents`
- `pending_credit_cents`
- `currency`
- `last_provider_sync_at`
- `last_provider_balance_ref`

Do not treat this table as your own source of real funds.

### 2. One provider per wallet / corridor

Do not let one wallet balance be mixed across providers without a deliberate cross-provider ledger design.

Safer model:

- `wallet_provider = afriex` for corridors supported by Afriex-hosted balances
- `wallet_provider = dahabshiil` for Somalia / Dahabshiil-supported corridors
- `wallet_provider = stripe_connect` only for marketplace-style product payments, not remittance wallet balances

Flexible routing does not mean mixing providers inside one transfer. It means:

- choose the best supported provider for the lane
- keep one provider responsible for each money movement end to end
- mirror the result in admin and user views after the provider confirms it

### 3. Provider ledger is canonical

Your local DB is a mirror for UX and speed.

Canonical order of truth:

1. provider ledger or provider transaction status
2. verified webhook event
3. fallback reconciliation poll
4. local display balance

### 4. Every state change must be idempotent

For all provider operations:

- generate your own idempotency key
- store provider reference ids
- mark webhook processing idempotently
- never apply the same credit or debit twice

## Updated database shape

Keep `wallets`, but change the meaning.

### wallets

- `id`
- `user_id`
- `provider`
- `provider_customer_id`
- `provider_wallet_id`
- `available_balance_cents`
- `pending_debit_cents`
- `pending_credit_cents`
- `currency`
- `status`
- `last_provider_sync_at`
- `last_provider_balance_ref`
- `created_at`
- `updated_at`

### provider_transactions

- `id`
- `user_id`
- `provider`
- `provider_transaction_id`
- `provider_customer_id`
- `type`
- `amount_cents`
- `currency`
- `status`
- `direction`
- `local_reference`
- `idempotency_key`
- `raw_summary`
- `created_at`
- `updated_at`

### provider_webhooks

- `id`
- `provider`
- `event_type`
- `provider_event_id`
- `raw_body`
- `signature_verified`
- `processing_status`
- `processed_at`
- `failure_reason`
- `created_at`

### users

Add fields such as:

- `default_wallet_provider`
- `afriex_customer_id`
- `dahabshiil_customer_id`
- `wallet_disclosure_version_accepted`

## Updated flow design

### Flow 1: Add Money / Top Up

Safer generic flow:

- app asks backend to create provider pay-in session or provider funding transaction
- backend stores local pending credit record
- provider hosts the checkout or funding UX
- provider webhook confirms completion
- local wallet mirror increases only after verified webhook

Important note:

- actual endpoint names differ by provider
- do not hard-code the sample endpoint names until confirmed from live provider docs or partner documentation

### Flow 2: Send Money / Remit

Safer flow:

- app checks mirrored available balance
- backend creates provider transfer
- backend reserves local pending debit
- provider executes transfer from provider-held funds
- webhook finalizes debit on success or releases reservation on failure/cancel

Do not wait until `transfer.success` to start any local reservation at all, or the same balance can be spent twice.

### Flow 3: Withdraw

Same pattern:

- create provider payout request
- reserve local pending debit
- finalize only on webhook success
- release on failure/cancel

Provider note:

- Afriex public docs clearly expose withdraw-style transaction flows and bank-account payment methods
- Stripe withdrawals should be understood here as connected-account or platform payout mechanics for commerce flows, not as a generic user remittance wallet withdrawal
- Dahabshiil withdrawal support should be treated as contract-specific until the production API package confirms the exact flow

### Flow 4: Webhooks

Webhooks are the final-state trigger, but production safety also needs:

- signature verification
- idempotent processing
- dead-letter or retry handling
- reconciliation job for missed webhooks

## What to remove from the current codebase

The current app still contains internal-wallet custody logic. That should be removed or de-scoped for Model 1:

- wallet top-up logic that treats SoftSolutions as holder of funds
- wallet-funded user-to-user transfers
- wallet-funded mobile-money cash-out
- wallet-funded card/bank withdrawal
- wallet refund/reversal logic tied to SoftSolutions-held balances
- agent portal flows that move money through agent wallet balances inside the app

## What can stay

- wallet UI
- transaction history UI
- recipient management UI
- provider onboarding and KYC collection UI
- seller and organizer destination setup for bank and mobile-money endpoints
- admin mirrors of provider-held balance, platform profit, payout state, and settlement route
- provider-backed balance display
- provider-backed transfer confirmations
- legal disclosures and provider branding

## Minimum compliance / ops checklist

Before production:

- signed MSA naming provider as regulated party for custody and transmission
- approved disclosures for wallet, cancellation, support, and provider branding
- clear statement in-app that funds are held by the provider, not SoftSolutions
- support runbook for provider failures, pending transactions, cancellations, and disputes
- reconciliation job between local mirror and provider records
- provider-by-provider corridor matrix

## Best implementation sequence

### Phase A

- freeze existing internal wallet growth
- keep wallet UI but relabel as provider-backed
- add provider-backed wallet schema and webhook tables

### Phase B

- implement one provider first
- Afriex is the cleaner public-docs-first candidate based on currently available sources

### Phase C

- migrate top-up, send, and withdraw to provider-backed flows
- remove internal balance mutation code

### Phase D

- add second provider after corridor and contract confirmation
- do not assume provider parity without confirmed docs and test credentials

## Practical recommendation for this repo

The cleanest first implementation is:

- use Afriex first for hosted wallet corridors where Afriex supports both deposit and payout rails
- keep Stripe Connect for marketplace/service payouts only
- add Dahabshiil only after confirmed API package and hosted-wallet or corridor-operating confirmation

That approach is more realistic than trying to make all three providers interchangeable on day one.
