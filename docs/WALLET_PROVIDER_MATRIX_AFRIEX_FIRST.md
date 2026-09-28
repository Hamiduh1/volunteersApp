# Wallet Provider Matrix: Afriex First

This document translates the hosted-provider wallet model into concrete product lanes for this repo.

Decision:

- Stripe is used for marketplace, service, and event payments plus connected-account payouts in supported Stripe seller markets, including supported African Stripe markets
- Afriex is the first provider for hosted wallet, remittance, and African commerce corridors where collection or payout may go by bank deposit or mobile money
- Dahabshiil is deferred until corridor, API, and contractual parity are confirmed
- Provider choice should stay flexible by product lane, country, and supported rail rather than being hard-coded by continent alone

## Product lanes

### Lane A: Provider-hosted wallet and remittance

Primary provider:

- Afriex

Purpose:

- add money into a provider-hosted balance
- show provider-backed wallet balance in the app
- send remittance from that provider-held balance
- withdraw from that provider-held balance to supported payout rails

SoftSolutions role:

- show balance
- create top-up requests
- create transfer requests
- create payout requests
- store mirrored status locally
- process verified provider webhooks

SoftSolutions must not:

- hold the money
- pool the money
- pre-credit local balance without provider confirmation
- run its own FX ledger

### Lane B: Marketplace, service, and event payouts

Primary provider:

- Stripe Connect

Fallback / regional alternative:

- Afriex where the corridor or payout rail is better served by Afriex and the flow remains tied to a real commerce transaction

Purpose:

- customer pays for a real order, booking, service, event, or marketplace transaction
- seller / organizer / provider receives funds through connected-account payout flows

SoftSolutions role:

- create transaction-linked payment flow
- onboard connected accounts
- manage payout readiness UX
- show order and payout status

SoftSolutions must not:

- market this lane as a general wallet
- use Stripe for generic P2P remittance
- use Stripe as a digital-wallet engine

### Lane C: African commerce collection and seller payout choice

Primary provider:

- Afriex

Purpose:

- collect buyer payments from the supported Afriex rail for that corridor
- let sellers or organizers choose payout delivery by supported mobile-money or bank destinations
- settle platform profit separately to the business account defined in the provider relationship

SoftSolutions role:

- create the transaction-linked buyer collection request
- store seller payout destination details and verification state
- mirror provider transaction status locally
- show payout completion, failure, and reference details in the app
- allow the seller or organizer to choose the best supported final destination, typically bank deposit or mobile money

SoftSolutions must not:

- receive the buyer funds into its own bank account
- hold seller proceeds in an app wallet
- batch seller payouts from an internal float
- treat platform profit as user wallet funds

### Lane D: Somalia-specific hosted payment flows

Provider status:

- Dahabshiil / eDahab planned, not yet primary

Purpose:

- Somalia and related corridors where Dahabshiil is the right provider of record

Implementation note:

- do not treat Dahabshiil as interchangeable with Afriex until the production API package and corridor matrix are confirmed

## Routing rules

### Route to Afriex when

- the user is using a hosted wallet or remittance flow
- the corridor is supported by Afriex
- the funding and payout rails exist in Afriex for that route
- the buyer or seller is using African collection or payout rails for a real platform transaction
- the seller or organizer prefers a supported bank-deposit or mobile-money destination that Stripe does not serve well in that corridor

### Route to Stripe when

- the flow is tied to a concrete platform transaction
- the recipient is a seller, organizer, provider, employer, or similar connected-account payee
- the flow is not generic remittance or wallet behavior
- the seller market is one where Stripe payout setup is actually supported
- Stripe has a supported connected-account and payout path for that country and payee type

### Do not route to Stripe when

- the flow is described as `send money`
- the user expects a wallet top-up
- the recipient is just another person rather than a platform payee
- the product is acting like a remittance or stored-value wallet

### Route to Dahabshiil later when

- Somalia corridor support is contractually confirmed
- webhook and reconciliation details are documented
- production sandbox and authentication are available

## Balance model

For Afriex-hosted wallet lanes, the local app should store:

- `provider = afriex`
- `available_balance_cents`
- `pending_debit_cents`
- `pending_credit_cents`
- `currency`
- `provider_customer_id`
- `provider_wallet_id` if exposed

Displayed balance:

- `display_balance_cents = available_balance_cents`

Not displayed as spendable:

- `pending_debit_cents`
- `pending_credit_cents`

## Suggested user-facing language

For Afriex wallet screens:

- `Wallet balance`
- `Funds held by Afriex`
- `Top up`
- `Send`
- `Withdraw`

Avoid:

- `bank balance`
- `our wallet`
- `stored with SoftSolutions`

For African commerce screens:

- `Choose payout method`
- `Choose the best available payout method`
- `Pay with the best supported bank or mobile-money rail for this corridor`
- `Seller payout by Afriex where available`
- `Stripe or Afriex may be used depending on corridor support`
- `Platform profit settles separately`

For Stripe payout screens:

- `Receive payouts`
- `Payout setup`
- `Seller payout`
- `Organizer payout`

Avoid:

- `wallet top-up`
- `send money`

## Backend ownership split

### Afriex lane

Collections and records:

- `wallets`
- `provider_transactions`
- `provider_webhooks`

Key principle:

- provider webhook finalizes ledger mirror state

### Stripe lane

Collections and records:

- order-specific payment records
- payout records for connected-account settlement

Key principle:

- no generic wallet balance should be increased by Stripe payments

## Final-destination setup

The app may store seller and organizer destination details ahead of time:

- Stripe connected-account payout setup for supported Stripe payout markets
- Afriex-supported bank destination details
- Afriex-supported mobile-money destination details

Important distinction:

- a saved destination is not the same thing as an enabled live payout corridor
- provider and country support must still be checked at runtime
- admin should mirror readiness, route choice, and settlement status, but SoftSolutions should not be the fund holder

## Immediate implementation priorities

### First

- add provider-backed wallet schema and models
- add provider transaction and webhook tables/collections
- mark wallet provider in app models

### Second

- build Afriex-only wallet mirror flows
- keep Stripe payout setup but stop treating it as a wallet engine

### Third

- hide or relabel wallet features that still assume internal custody

## Out of scope for the Afriex-first pass

- Dahabshiil production implementation
- cross-provider wallet switching
- single balance aggregated across multiple providers
- wallet-to-wallet internal transfers
- agent-held float inside app balance
