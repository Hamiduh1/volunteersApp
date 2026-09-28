# Agent Customer Portal Collection Architecture

Current direction note:

- For the unified phone-first product definition that covers both app customers and non-app customers, see `docs/AGENT_CUSTOMER_PORTAL_UNIFIED_SPEC.md`.

This note clarifies the money path for the no-app customer flow and proposes an Afriex-free fallback design.

## 1. Important Clarification

There are two different products that can look similar in the UI:

1. `Customer wallet -> agent cash`
- Customer already has balance in the app wallet.
- Agent verifies the customer and pays out cash.
- No external mobile-money collection is needed at that moment.

2. `Customer mobile-money account -> agent wallet -> agent cash`
- Customer does **not** already have app wallet balance for this transaction.
- The system must first collect money from the customer's real mobile-money account.
- Only after that collection succeeds should the agent wallet be credited and cash released.

The second model is what needs a mobile-money provider or a manual settlement process.

## 2. What the Current Code Already Supports

### A. Mobile-money cash-in to wallet

Current backend flow:

- `requestMobileMoneyCashIn` creates a `CASH_IN` request using the customer's verified mobile-money method.
- Provider processing runs through the shared mobile-money provider pipeline.
- When provider collection completes, the backend settles the request and credits the user's USD wallet.

Relevant code:

- `requestMobileMoneyCashIn` in `my-firebase-project/my-firebase-functions/src/index.ts`
- `processPendingMobileMoneyProviderPayout`
- `settleMobileMoneyCashInToWallet`

### B. Direct mobile-money funding that chains into a payout

The backend also already has a path where:

- money is collected from one mobile-money account
- then a second payout request is queued automatically after collection succeeds

Relevant code:

- `initiateTransfer` branch for `EXTERNAL_MOBILE_MONEY`
- `transferIntent.mode = "MM_TO_MM"`
- `settleMobileMoneyCashInToWallet`

This proves the architecture can support:

- collect local mobile-money funds first
- convert into USD ledger value
- then continue into another settlement step

## 3. What OTP Alone Does Not Do

If the customer only receives an OTP and reads it back to the agent:

- that may prove phone possession
- it does **not** move money out of the mobile-money account by itself
- it is not enough to authorize collection safely

To actually debit the customer's mobile-money account, one of these must happen:

1. provider push / STK / collection prompt to the customer's phone
2. USSD or IVR approval on the customer's phone
3. manual transfer from the customer to a merchant/till number

The customer should never tell the agent their long-lived provider PIN.

## 4. Is Afriex Doing This Today?

Partly.

- The repo defaults the mobile-money provider name to `AFRIEX`.
- Payout handling is heavily Afriex-specific today.
- Collection / `CASH_IN` is more generic than payout and already goes through the provider abstraction.

That means:

- `customer mobile-money account -> platform collection` can be implemented without being locked to Afriex
- `platform -> mobile-money payout` is currently more Afriex-coupled in this codebase

## 5. Recommended Product Split

We should support two explicit agent-customer flows.

### Flow A. Wallet Withdrawal

Use this when the customer already has app wallet balance.

Steps:

1. Agent enters phone number.
2. Backend finds customer wallet.
3. Customer verifies on phone.
4. Backend reserves customer wallet funds in USD.
5. Agent hands over local cash.
6. Backend credits agent wallet in USD after confirmation.

Notes:

- No external mobile-money provider collection is needed.
- FX is only needed for the displayed local cash amount, not for actual collection.

### Flow B. Mobile-Money Collection for Walk-In Customer

Use this when the customer is paying from their real mobile-money account for this transaction.

Steps:

1. Agent enters customer phone, country, network, and requested local amount, for example `50,000 UGX`.
2. Backend computes the USD ledger value and locks an FX quote for a short TTL.
3. Backend starts a provider collection request to the customer's mobile-money phone.
4. Customer approves on their own phone.
5. Provider callback confirms the collection.
6. Backend credits the agent wallet in USD.
7. Agent gives cash and confirms handover.

Notes:

- This is the cleanest design if a provider is available.
- The agent should not need to type the customer's approval secret.

## 6. How to Do It Without Afriex

There are three viable options.

### Option 1. Keep the provider abstraction, replace Afriex

Best long-term option.

Idea:

- Keep the current `MOBILE_MONEY_PROVIDER_*` environment contract.
- Introduce a provider adapter layer with:
  - `startCollection`
  - `checkCollectionStatus`
  - `startPayout`
  - `checkPayoutStatus`
- Implement adapters for another provider instead of Afriex.

Examples of non-Afriex provider classes we could support later:

- direct telco integrations
- MFS Africa
- Flutterwave mobile money collection
- Hub2
- CinetPay
- local aggregator per country

Best use:

- real-time collection from customer MM account
- clean audit trail
- no dependence on agent personal number

### Option 2. Merchant Till / Agent Till Manual Settlement

Best low-tech fallback when provider APIs are unavailable.

Idea:

- Customer sends UGX directly to:
  - a company merchant/till number, or
  - an assigned agent/till number
- Agent enters the transfer reference in the app.
- Backend verifies incoming payment manually or by statement/webhook import.
- After verification, backend credits agent wallet in USD.

Best use:

- countries where provider collection API is not available
- pilot launch

Tradeoffs:

- slower
- more fraud risk
- more back-office work
- reconciliation becomes critical

### Option 3. Agent Float First, Settlement Later

Best temporary hybrid for operations teams.

Idea:

- Company pre-funds agent USD wallet or float.
- Agent gives cash immediately after customer approval step.
- Customer then pays the company/agent MM number.
- If payment is not confirmed before TTL, the agent gets a negative adjustment or suspension.

Best use:

- urgent field rollout
- strong internal ops team

Tradeoffs:

- highest operational risk
- requires agent limits, holds, and strong audit rules

## 7. Recommended Build Order

### Phase 1

Ship `Flow A. Wallet Withdrawal` first.

Reason:

- safer
- simpler
- no dependence on mobile-money collection APIs
- matches the existing customer-portal spec more closely

### Phase 2

Add `Flow B. Mobile-Money Collection for Walk-In Customer` using the existing provider pipeline.

Reason:

- current backend already has the right building blocks for `CASH_IN`
- collection is less tightly coupled to Afriex than payout is

### Phase 3

Add a providerless fallback:

- merchant/till manual settlement
- receipt/reference verification
- delayed wallet credit

## 8. Recommended Data Model for Flow B

Use a dedicated collection session document, for example in `payout_requests`:

```json
{
  "type": "AGENT_CUSTOMER_MM_COLLECTION",
  "status": "PENDING_PROVIDER",
  "agentId": "agent_uid",
  "customerPhoneE164": "+2567xxxxxxx",
  "country": "Uganda",
  "network": "MTN",
  "requestedLocalAmount": 50000,
  "requestedLocalCurrency": "UGX",
  "quotedUsdAmount": 13.45,
  "quoteRate": 3716.12,
  "quoteExpiresAt": 1715600300000,
  "providerName": "AFRIEX_OR_OTHER",
  "providerReference": null,
  "collectionMode": "PROVIDER_PUSH",
  "source": "AGENT_CUSTOMER_PORTAL",
  "cashHandoverConfirmedAt": null,
  "completedAt": null,
  "failedAt": null,
  "failureReason": null
}
```

Important rule:

- agent wallet must not be credited until collection is confirmed

## 9. Recommendation

Recommended answer to the business question:

- Yes, Afriex can be used for this today as the mobile-money provider.
- No, we do not need to be permanently dependent on Afriex.
- The clean design is to keep the provider interface generic and treat Afriex as one adapter.
- For launch safety, build wallet-withdrawal first, then add provider-backed collection, then add manual till fallback where provider coverage is weak.
