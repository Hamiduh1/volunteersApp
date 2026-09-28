# Afriex Use Case Meeting Brief

This note summarizes the app features that are most relevant for an Afriex use-case discussion.

It is written as a product and technical briefing, not legal advice.

## 1. Product Summary

The app is a multi-sided platform with:

- wallet and remittance features
- mobile money services
- agent-assisted cash services
- community commerce features
- organizer/event payments
- employer and social/community features

Afriex is only relevant to the parts of the app that involve:

- customer balances
- bank payout routes
- mobile money routes
- remittance / send-money flows
- agent-assisted customer money movement
- provider-backed transaction status and mirror balances

Afriex is **not** the primary fit for:

- general social/chat
- jobs and applications
- live streaming
- non-financial content features

## 2. Afriex-Relevant User Types

Afriex will mainly care about these user roles:

- standard end users with wallet/send-money/mobile-money access
- users receiving money to bank or mobile money
- beneficiaries / saved payout destinations
- agents / staff members handling desk collection and cash services
- admins reviewing mirrored balances, payout state, provider failures, and partner revenue

## 3. Current Wallet Model In The App

The current app implementation is shaped as a provider-backed mirror model:

- the app displays a wallet
- the app stores mirrored balance/status fields
- send/withdraw/collection flows are supposed to be provider-led
- the app blocks live money actions until provider activation/setup is ready

Important implementation assumption in the codebase:

- the app is designed around the safer idea that **customer funds are held by the provider**, not by SoftSolutions

This is why the Afriex statement matters so much:

- if Afriex does **not** hold end-customer balances and instead all inflows/outflows hit the company wallet, then the current intended product model no longer matches their operating model

## 4. Wallet Features Afriex Will Care About

### A. Wallet Activation

Users currently see:

- `Wallet Active`
- `Complete Your Profile`
- `Activation Pending`
- `Activate Wallet`

Afriex will care about:

- what profile/KYC data is collected before activation
- whether Afriex is expected to create the wallet/customer
- whether activation is for a real end-customer wallet or only a company wallet

### B. Payment Methods

The app currently separates:

- cards for top-ups / checkout
- receive-money routes:
  - bank
  - mobile money
- optional business payout setup for Stripe-supported commerce cases

Afriex will care about:

- whether bank/mobile-money methods are meant to be **customer payout destinations**
- whether cards are only funding sources or also intended as payout destinations
- which corridors/countries should support bank vs mobile money

### C. Send Money

The app currently supports two main send lanes:

1. `App User`
- sender chooses another app user
- recipient receives through their saved bank or mobile-money route
- the app does **not** currently rely on true wallet-to-wallet credit

2. `Mobile Money`
- sender chooses a saved beneficiary
- payout goes to mobile money

Afriex will care about:

- whether this is consumer remittance / P2P
- whether sender funds come from provider-held balance, external funding, or both
- whether the recipient is another app member or an external beneficiary
- supported payout rails by corridor

### D. Withdraw / Cash Out

The app currently assumes users can:

- withdraw from provider-backed balance
- receive via saved bank or mobile-money route
- use pickup-code / agent-assisted cash flows in some cases

Afriex will care about:

- whether end users are holding balances with Afriex or with SoftSolutions
- whether these are standard payouts, remittances, or wallet withdrawals
- whether pickup-code / assisted-cash flows are permitted

### E. Beneficiaries

The app allows saved recipients for mobile money and payout routes.

Afriex will care about:

- beneficiary verification requirements
- whether beneficiary creation is internal app-only or expected to map to Afriex records
- whether AML/sanctions screening is expected before payout initiation

### F. History / Receipts / Status

The app already mirrors:

- transaction status
- receipts
- pending / processing / delivered / failed states
- returned-funds / reversal messaging

Afriex will care about:

- webhook event support
- final-state reliability
- whether their references and failure reasons can be mirrored cleanly

## 5. Agent / Staff Features Afriex Will Care About

These are likely the most sensitive flows in the meeting.

### A. Customer Collection

Current product intent:

- agent enters customer phone number
- customer approves a provider-side mobile-money collection on their phone
- after provider confirmation, agent hands over cash
- the app mirrors provider status and balance effects

Afriex will care about:

- whether they support this exact collection model
- whether the customer must already be an Afriex customer
- whether they support collection-first / cash-handover-after-confirmation workflows

### B. Cash Desk / Pickup Code

Current product intent:

- code-based cash pickup / assisted payout flow
- app mirrors reserved / completed status

Afriex will care about:

- whether pickup-code or agent-assisted withdrawal patterns are allowed
- whether their API supports reserve/redeem style cash service
- whether they expect this to be outside their scope

### C. Agent Deposit

Current product intent:

- agent can send a deposit to a member’s saved bank/mobile-money destination
- flow is limited by live available float / provider-backed spendable balance

Afriex will care about:

- whether agents are sending from a company-level balance
- whether this is treasury/disbursement vs consumer remittance
- whether agents are acting under a regulated service model or just internal staff tooling

### D. Agent Earnings

Current app behavior:

- agent fees/commission are mirrored
- admin sees owner share and agent share separately

Afriex will care about:

- whether this is just internal revenue logic
- or whether their API is expected to compute, hold, or distribute agent commission

## 6. Commerce Features Afriex May Ask About

Afriex may also ask whether they are expected to serve only wallet/remittance, or also commerce lanes.

### Current direct-commerce lanes in the app

These are already treated separately from the provider-wallet model:

- marketplace purchases
- garage sale checkout
- sponsored ad listing fees
- blind date entry / rejoin fees
- paid events / organizer income
- some direct service-style payments

These lanes are currently modeled as:

- direct commerce settlement
- not general wallet stored-value behavior

Afriex should be told clearly whether:

- they are only being considered for wallet/remittance/mobile-money lanes
- or also for some African commerce collection/payout corridors

## 7. Admin / Backoffice Views Afriex Will Care About

The admin side now behaves as a mirror rather than an internal customer wallet ledger.

Admin currently sees:

- platform revenue
- settlement mirror
- partner/provider mix
- payout queue
- refund/reversal state
- agent earnings / owner share split

Afriex will care about:

- whether admin controls customer funds directly
- whether admin can manually credit/debit balances
- whether the app is merely mirroring provider status or acting as its own ledger

The intended answer from the app design is:

- admin mirrors
- admin should not be the source of truth for customer funds

## 8. What To Tell Afriex Clearly In The Meeting

These points should be stated plainly:

1. The app is designed around a provider-backed customer balance model, not a company-held omnibus customer wallet.
2. The app wants to show end-customer balances, send money, mobile money, agent-assisted service, receipts, and transaction history.
3. The app expects the regulated provider to be the holder/provider-of-record for customer funds in supported lanes.
4. The app can mirror statuses, balances, pending holds, receipts, and payout routes locally.
5. The app can separate:
   - wallet/remittance/mobile-money lanes
   - commerce lanes like marketplace/events/ads
6. The team does **not** want to launch a model where customer money simply sits in the company wallet unless there is a compliant licensed structure supporting it.

## 9. Questions Afriex Is Likely To Ask

Prepare to answer:

- Who are the end customers?
- Are they U.S. users, African users, or both?
- Are users consumers, businesses, or both?
- Is this P2P remittance, merchant payment, stored-value wallet, or treasury/disbursement?
- Which countries and payout rails matter first?
- Is cash pickup / agent cash service part of the MVP?
- Who handles KYC/KYB/AML?
- Are balances meant to belong to end customers individually?
- Are there sub-wallets or just one business wallet?
- Does the company want Afriex for:
  - balance custody
  - payouts only
  - mobile-money collection only
  - or all of the above

## 10. Recommended Demo Scope For Afriex

If you give Afriex pre-meeting access, keep the demo narrow.

Best demo path:

1. Wallet home
2. Payment Methods
3. Send Money
   - app user
   - mobile money
4. Beneficiaries
5. Receipts / Activity
6. Agent Workspace
   - customer collection
   - cash desk
   - agent deposit
   - agent earnings
7. Admin settlement mirror

Do **not** rely on them exploring the whole app freely to understand the use case.

## 11. Advice On Letting Afriex View The App Before The Meeting

Using `appreview@softsolutionstech.com` can be useful, but only if you control the experience carefully.

Recommended:

- use a sandbox/demo build only
- use demo accounts with seeded sample data
- avoid exposing live credentials or real customer data
- send a short walkthrough path
- tell them exactly which screens are relevant

Better than “please browse the app”:

- TestFlight build
- one demo user
- one agent/staff demo user
- one admin/demo account
- 1-page guide saying:
  - open Wallet
  - open Payment Methods
  - test Send Money
  - open Agent Workspace
  - open Admin settlement mirror

Not recommended:

- giving them unrestricted access without context
- asking them to infer your use case from the full app
- exposing unfinished or legally sensitive flows without explanation

## 12. Best Practical Next Step

Before the meeting, prepare:

- one short use-case summary
- one screen-by-screen demo guide
- one list of exactly what you want Afriex to support:
  - customer balance custody
  - app-user send to bank/mobile money
  - beneficiary mobile-money payouts
  - collection flows
  - agent-assisted cash service
  - webhooks/status/reversal support

That will make the meeting much more productive than simply sharing the app alone.
