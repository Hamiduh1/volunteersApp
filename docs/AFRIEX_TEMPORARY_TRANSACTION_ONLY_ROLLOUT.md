# Afriex Temporary Transaction-Only Rollout

This note defines the temporary product model to use while Afriex does not support end-customer wallet custody.

It is a product and implementation guide, not legal advice.

## 1. Decision Summary

For now, the app should operate as a **transaction-only send and payout product**, not a stored-value wallet product.

That means:

- no individual customer wallet balance
- no wallet-funded send
- no wallet top-up
- no wallet withdrawal
- no customer cash pickup from a stored balance
- no UI that suggests customer money is held individually by Afriex

The temporary working model is:

- customer initiates a direct send
- funds move straight to bank or mobile money
- the app stores recipients, transaction status, receipts, and history
- the app mirrors transaction progress, but not a persistent customer wallet balance

## 2. Safe Features To Keep Live Now

These are the features that fit the temporary Afriex-safe model best.

### A. Direct Send Money

Keep:

- direct send to bank
- direct send to mobile money
- app-user send where the final destination is the recipient's saved bank or mobile-money route
- beneficiary-based mobile-money send

Product rule:

- every transfer should be created as a direct transaction
- no transfer should depend on a stored customer balance first

### B. Beneficiaries

Keep:

- saved mobile-money beneficiaries
- saved payout destinations
- recipient search and selection

### C. Receipts And History

Keep:

- receipts
- transaction history
- pending / processing / delivered / failed states
- provider references and status updates

### D. Payment Methods For Delivery Routes

Keep:

- bank destination setup
- mobile-money destination setup
- beneficiary and receive-route management

Important note:

- these should be framed as send or receive routes, not wallet custody methods

## 3. Features To Mark Coming Soon / Not Supported For Now

These are the features that should not remain active under the temporary Afriex model.

### A. Wallet Balance

Disable:

- displayed customer wallet balance
- pending provider-backed spendable balance
- wallet mirror language implying individual held funds

Flyer:

- `Coming Soon`
- `Individual wallet balances are not supported in this release.`

### B. Add Money / Top Up

Disable:

- add money
- wallet funding
- top-up cards for remittance balance

Flyer:

- `Not Supported For Now`
- `Direct sends are available. Stored wallet funding is coming soon.`

### C. Withdraw / Cash Out

Disable:

- withdraw from wallet
- cash out from wallet
- any route that starts from customer stored balance

Flyer:

- `Coming Soon`
- `Wallet withdrawal is not supported in this release.`

### D. Cash Pickup Code

Disable:

- customer cash pickup code generation
- pickup redemption based on stored customer balance

Flyer:

- `Not Supported For Now`
- `Cash pickup from wallet balance is not available in this release.`

### E. Agent Workspace Money Flows

Disable for now:

- customer collection
- cash desk
- agent deposit
- agent float
- agent cash-out from customer balance

Reason:

- these flows are the most likely to imply SoftSolutions custody or internal value handling

Flyer:

- `Coming Soon`
- `Agent-assisted cash services are not supported in this release.`

### F. Wallet Activation

Disable or reframe:

- `Wallet Active`
- `Activate Wallet`
- `Activation Pending`

Recommended temporary wording:

- `Transfers Available`
- `Service Setup`
- `Direct Send Ready`

## 4. Screen-By-Screen Rollout Matrix

## Wallet Home

Keep:

- `Send Money`
- `Beneficiaries`
- `Activity`
- `Payment Methods`

Disable or replace:

- balance card
- add money
- withdraw
- cash pickup code
- wallet activation banners
- agent workspace entry

Recommended home flyer:

- `Direct bank and mobile-money transfers are available now.`
- `Stored wallet balance and cash services are coming soon.`

## Payment Methods

Keep:

- bank routes
- mobile-money routes
- beneficiary routing

Disable or reframe:

- remittance card funding unless separately confirmed and supported
- wallet funding language

Recommended section names:

- `Send routes`
- `Receive routes`
- `Recipients`

Recommended flyer:

- `Cards remain available for supported commerce or future funding flows only.`

## Send Money -> App User

Keep:

- recipient search
- recipient saved route display
- final delivery to bank or mobile money

Disable:

- wallet balance as funding source

Important rule:

- this should behave as direct send to the recipient's saved route

Recommended support text:

- `Transfers go directly to the recipient's saved bank or mobile-money route.`

## Send Money -> Mobile Money

Keep:

- beneficiary selection
- direct mobile-money payout

Disable:

- wallet balance as funding source
- any language that suggests value is first stored in-app

Recommended support text:

- `Transfers go directly to the selected mobile-money route.`

## Beneficiaries

Keep as-is with wording cleanup:

- saved recipients
- saved routes
- country/network info

Avoid:

- wallet-linked beneficiary wording

## History / Receipts

Keep as-is:

- receipts
- progress states
- support references
- history filters

Recommended addition:

- a small note that transfers are direct and status is mirrored from the provider

## Agent Workspace

Temporary action:

- hide from public users
- if shown to staff, make it flyer-only for now

Recommended flyer:

- `Agent-assisted cash services are under review and will return in a later release.`

## 5. Backend Guardrails Needed Before Implementation

Before switching the UI, align backend rules with the temporary model.

### Must fail closed

- top-up requests
- wallet-funded transfers
- withdraw from stored balance
- pickup-code generation
- customer-balance cash desk flows
- agent float and customer-balance deposit flows

### Must stay enabled

- direct transfer creation
- beneficiary management
- provider status sync
- receipts and history

### Important backend rule

- no transaction should credit or debit a local customer wallet balance as the source of truth

## 6. Admin Changes Needed

Admin should no longer present:

- customer wallet mirror balances
- agent float as customer-fund logic
- customer-balance cash workflows

Admin can still present:

- transaction count
- payout status
- provider references
- failed / returned transaction state
- support review tools

Recommended admin wording:

- `Transaction Monitor`
- `Direct Transfer Status`
- `Provider References`

Avoid:

- `Wallet Settlement Mirror`
- `Customer Balance`

## 7. Recommended Flyer Text

Use short, consistent language across iOS and Android.

### Coming soon

- `Coming Soon`
- `This feature will return in a future release.`

### Not supported for now

- `Not Supported For Now`
- `This release supports direct bank and mobile-money transfers only.`

### Wallet-related message

- `Stored wallet balances are not available in this release.`

### Agent-related message

- `Agent-assisted cash services are under review and not active in this release.`

## 8. Implementation Order

Use this order so the app remains stable while features are narrowed.

1. Replace wallet product language with direct-transfer language
2. Hide or disable wallet balance, top-up, withdraw, and pickup features
3. Keep send-money direct flows only
4. Keep beneficiaries, receipts, and history
5. Hide or flyer-lock agent workspace
6. Update admin wording away from customer wallet balance
7. Retest every send lane end to end

## 9. Final Product Statement

Temporary Afriex-safe release model:

- `Users can send directly to bank or mobile money.`
- `Users can save recipients and view receipts and history.`
- `Stored wallet balances, wallet funding, withdrawal, and agent cash services are coming soon.`
