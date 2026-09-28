# Revised Wallet / Withdrawal Summary

Updated: May 24, 2026

This replaces the earlier broad summary with a safer version that matches the current product direction.

## Short version

- Afriex can be the hosted-wallet and remittance provider for supported corridors.
- Stripe can be used where supported for marketplace, service, and event payments plus connected-account payouts.
- Dahabshiil should stay corridor-specific and contract-specific until the production integration package is confirmed.
- SoftSolutions should mirror balances, profits, and settlement state in admin, but should not hold customer funds.

## What is safe to say

### Afriex

For supported corridors, Afriex can support:

- hosted customer profiles
- bank-account and mobile-money destinations
- deposit and withdraw transactions
- provider-held balance that the app mirrors locally

Safer wording:

- `Funds are held and moved by Afriex in supported corridors.`
- `The app mirrors provider-confirmed balance and transaction status.`

### Stripe

Stripe is appropriate here for:

- marketplace sales
- event payments
- service payments
- seller, organizer, or provider payouts through connected accounts

Safer wording:

- `Stripe handles transaction-linked payments and connected-account payouts in supported markets.`

Do not say:

- `Stripe is the user’s wallet for remittance`
- `Stripe is the generic send-money rail`

### Dahabshiil

Public Dahabshiil and eDahab materials support:

- remittance and eWallet positioning
- bank-account, digital-wallet, and cash-pickup language on consumer routes
- merchant and mobile-money APIs in the public eDahab docs

Safer wording:

- `Dahabshiil is a planned provider for Somalia and related corridors once the contracted production API and exact withdrawal flows are confirmed.`

## Corrected flow model

### Deposit / top up

- user starts a provider funding session
- app creates a local pending-credit record
- provider confirms success by webhook
- app finalizes the mirrored balance only after the verified webhook

### Send / remit

- app checks mirrored available balance
- backend creates provider transfer
- app reserves a local pending debit
- provider completes or fails the transfer
- webhook finalizes or releases the reservation

### Withdraw

- user selects a saved final destination such as bank deposit or mobile money
- backend creates provider payout
- app reserves a local pending debit
- webhook finalizes on success or releases on failure

## Important corrections to the earlier summary

### 1. Do not wait until `payout.success` to reserve everything locally

Use pending debits and pending credits locally so the user cannot overspend while the provider request is in flight.

### 2. Do not treat Stripe and Afriex as interchangeable wallet holders

Use:

- `Afriex` for hosted-wallet / remittance style flows where supported
- `Stripe` for real commerce flows where a buyer is paying a seller, organizer, or provider

### 3. Do not assume card withdrawal support unless the provider docs or contract confirm it

Bank and mobile-money payout support is much clearer in the public materials than generic card cash-out.

### 4. Admin mirrors are okay, but they are mirrors

It is fine for admin to show:

- provider-held balance
- pending debits and credits
- platform profit by provider
- payout route and settlement status

It is not fine for admin mirrors to become an internal settlement ledger that SoftSolutions uses to move customer money itself.

## Destination setup

The app can save final destinations for later use:

- Stripe connected-account payout setup where Stripe is the commerce provider
- Afriex-supported bank destinations
- Afriex-supported mobile-money destinations

That setup is useful and consistent with the safer model, but:

- saved destination does not equal live corridor support
- runtime provider and country checks still decide whether a route can be used

## Best-practice product copy

Use:

- `Funds held by Afriex` for provider-hosted balance lanes
- `Seller payout destination`
- `Choose the best available payout method`
- `Stripe or Afriex may be used depending on corridor support`

Avoid:

- `our wallet`
- `SoftSolutions balance`
- `send money to anyone`
- `Stripe wallet`
- `withdraw to card` unless that exact route is confirmed for the provider and corridor
