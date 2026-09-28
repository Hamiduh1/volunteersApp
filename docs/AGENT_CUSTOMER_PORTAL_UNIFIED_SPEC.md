# Agent Customer Portal Unified Spec

This spec unifies the customer portal around a `phone-first` service model.

The customer may:

- already have the app and wallet
- have the app but prefer agent-assisted cash service
- have no app at all

In all cases, the agent should be able to start with the customer's phone number.

## 1. Core Product Rule

The agent experience should be:

1. capture customer phone number
2. identify the customer or session type
3. choose the correct money path
4. complete customer-owned verification
5. release or receive cash only after the backend says it is safe

The customer does **not** need to open the app during service if the backend can verify them by phone and a customer-owned approval channel exists.

## 2. Customer Types

### A. Existing Wallet Customer

This customer already has an app account and wallet balance.

Possible behavior:

- may have the app installed
- may not open the app during the transaction
- may still prefer agent-assisted withdrawal by phone number only

This is still valid as long as:

- the backend finds the wallet owner by phone
- the customer completes a secure approval step on their own phone

### B. Walk-In Mobile-Money Customer

This customer may not have an app wallet balance for the current transaction.

Possible behavior:

- wants to withdraw or convert money directly from MTN/Airtel mobile-money balance
- may not have an app account at all
- may later create an app account, but that is not required to start service

This requires an external collection rail or manual settlement rail.

## 3. Product Split

We should split the portal into two explicit service modes.

### Mode 1. Wallet Withdrawal

Use when:

- the customer already has app wallet balance

Agent flow:

1. enter phone number
2. backend finds wallet customer
3. agent enters requested local payout amount or wallet amount
4. backend computes local preview and checks max withdrawable
5. customer verifies on phone
6. backend reserves wallet funds in USD
7. agent gives cash
8. backend credits agent wallet in USD after confirmation

Important notes:

- the customer may have the app, but does not need to open it
- the approval step should still be customer-owned
- no provider collection from the customer's telecom balance is needed

### Mode 2. Mobile-Money Collection

Use when:

- the customer wants to pay from real MTN/Airtel balance
- the current transaction is funded by mobile money, not existing wallet balance

Agent flow:

1. enter phone number, country, network, and local amount, for example `50,000 UGX`
2. backend computes the USD equivalent and locks an FX quote for a short TTL
3. backend starts a mobile-money collection request
4. customer approves on their own phone
5. provider or settlement callback confirms collection
6. backend credits agent wallet in USD
7. agent gives cash and confirms handover

Important notes:

- OTP alone is not enough to move money
- the customer must approve a real debit/collection event
- the agent wallet must not be credited until collection succeeds

## 4. Customer Portal UI Recommendation

Top-level portal selector:

- `Wallet Withdrawal`
- `Mobile-Money Collection`

Shared first section:

- phone number
- country
- network
- `Find Customer`

Lookup result should return one of:

1. `wallet_customer`
- existing account found
- show masked name
- show wallet currency
- show max withdrawable
- enable `Wallet Withdrawal`

2. `walk_in_customer`
- no wallet account found, or wallet is not usable for this flow
- enable `Mobile-Money Collection`

3. `review_required`
- high risk, blocked, or unsupported
- support/manual review only

## 5. Approval Rules

For both modes, customer approval must be owned by the customer.

Preferred order:

1. provider push / STK / handset collection approval
2. USSD or IVR approval on customer phone
3. one-time OTP plus additional support controls only when stronger rails are unavailable

Never allow:

- customer sharing long-lived provider PIN with agent
- agent manually entering the customer's provider PIN

## 6. Backend Session Types

Reuse `payout_requests`, but separate the session types clearly.

### A. Wallet Withdrawal Session

```json
{
  "type": "AGENT_CUSTOMER_WALLET_WITHDRAWAL",
  "status": "PENDING",
  "flowStage": "CUSTOMER_VERIFIED",
  "agentId": "agent_uid",
  "customerUserId": "customer_uid",
  "customerPhoneE164": "+2567xxxxxxx",
  "customerMaskedName": "Jo*** Na***",
  "walletCurrency": "USD",
  "walletDebitAmount": 13.45,
  "localPayoutAmount": 50000,
  "localCurrency": "UGX",
  "quoteRate": 3716.12,
  "quoteExpiresAt": 1715600300000,
  "approvalMode": "PHONE_OTP_OR_PUSH",
  "fundsReservedAt": null,
  "cashHandoverConfirmedAt": null,
  "completedAt": null,
  "failureReason": null,
  "source": "AGENT_CUSTOMER_PORTAL"
}
```

### B. Mobile-Money Collection Session

```json
{
  "type": "AGENT_CUSTOMER_MM_COLLECTION",
  "status": "PENDING_PROVIDER",
  "flowStage": "COLLECTION_REQUESTED",
  "agentId": "agent_uid",
  "customerUserId": null,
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
  "agentWalletCreditAmount": 13.45,
  "collectionConfirmedAt": null,
  "cashHandoverConfirmedAt": null,
  "completedAt": null,
  "failureReason": null,
  "source": "AGENT_CUSTOMER_PORTAL"
}
```

## 7. Recommended API Contracts

### Shared lookup

`agentLookupCustomerByPhone`

Purpose:

- identify whether this phone belongs to a wallet customer
- determine which service modes are allowed

Suggested response:

```json
{
  "success": true,
  "customerType": "wallet_customer",
  "customerUserId": "uid_123",
  "maskedName": "Jo*** Na***",
  "maskedPhoneNumber": "+2567***123",
  "walletCurrency": "USD",
  "maxWithdrawableAmount": 57.40,
  "allowedModes": ["WALLET_WITHDRAWAL", "MM_COLLECTION"],
  "riskFlags": []
}
```

### Wallet Withdrawal callables

1. `agentStartWalletWithdrawal`
2. `agentVerifyWalletWithdrawalOtp`
3. `agentRequestWalletWithdrawalApproval`
4. `agentGetWalletWithdrawalSession`
5. `agentConfirmWalletCashHandover`
6. `agentCancelWalletWithdrawal`

### Mobile-Money Collection callables

1. `agentQuoteMobileMoneyCollection`
2. `agentStartMobileMoneyCollection`
3. `agentGetMobileMoneyCollectionSession`
4. `agentConfirmCollectionCashHandover`
5. `agentCancelMobileMoneyCollection`

Optional later:

6. `agentVerifyManualTillCollection`

## 8. How This Serves Both App and Non-App Customers

### App customer who does not want to open the app

Allowed path:

- agent enters phone number
- backend finds wallet
- customer confirms through phone-owned verification
- agent completes `Wallet Withdrawal`

### App customer who wants self-service

Allowed path:

- the customer can still use wallet screens directly without agent help

### Non-app customer

Allowed path:

- if no wallet exists, use `Mobile-Money Collection`
- if provider collection is unavailable, use manual till fallback

## 9. Provider Strategy

Do not bind the product definition to Afriex.

Design rule:

- keep provider operations behind an adapter interface

Suggested provider capabilities:

1. `quoteCollection`
2. `startCollection`
3. `getCollectionStatus`
4. `startPayout`
5. `getPayoutStatus`

Afriex can be one adapter.
Another aggregator can be another adapter.
Manual till verification can be another settlement mode.

## 10. Recommended Build Order

### Phase 1

Implement `Wallet Withdrawal`.

Reason:

- safest first release
- works for existing wallet customers
- customers with the app still do not need to open it during service

### Phase 2

Implement `Mobile-Money Collection` with provider-backed collection.

Reason:

- supports walk-in and non-app customers
- extends the same portal without changing the operator habit

### Phase 3

Implement `manual till fallback`.

Reason:

- gives coverage where provider APIs are weak
- avoids blocking rollout in unsupported markets

## 11. Final Recommendation

The correct product direction is:

- one `Customer Portal`
- two money modes
- one shared phone-first lookup
- customer-owned approval in both paths
- provider abstraction underneath

This satisfies:

- customers with app
- customers with app who do not want to use the app during service
- customers without app
- future migration away from Afriex if needed
