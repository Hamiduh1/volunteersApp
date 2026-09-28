# Agent Customer Portal Mobile Money Spec

Current direction note:

- For the recommended product split that supports both app customers and non-app customers through the same phone-first portal, see `docs/AGENT_CUSTOMER_PORTAL_UNIFIED_SPEC.md`.

This document defines the no-app customer flow for agent-assisted wallet cash-out and cash-in.

## Goal

Let an authorized agent serve a customer who does not have the app, using only the customer's phone number and a customer-owned approval step.

The key rule is:

- deposits can be agent-driven
- withdrawals must be customer-approved
- the customer approval secret must never be spoken to or typed into the agent app if a provider-owned channel is available

## Product Decision

For withdrawals, do not rely on phone number plus SMS OTP alone.

Phase 1 should support these authorization modes:

1. `PROVIDER_PUSH_PIN`
- Preferred.
- Agent starts the withdrawal.
- Customer receives a mobile-money prompt on their own phone and enters their provider PIN there.
- Agent app only observes success or failure.

2. `USSD_WITHDRAWAL_PIN`
- Fallback for markets without provider push approval.
- Customer receives an OTP by SMS or voice.
- Customer then completes a USSD or IVR step on their own handset using a platform withdrawal PIN that the agent never sees.

3. `MANUAL_SUPPORT_REVIEW`
- Exception path only.
- High-risk, disputed, or unsupported cases go to support review.

Never support a design where the customer tells the agent their long-lived PIN.

## Wallet Screen

Location:

- `Wallet > Agent Operations > Customer Portal`

Sections:

1. `Customer Lookup`
- Country
- Network
- Phone number
- `Find Customer`

Expected result:

- masked customer name
- masked phone number
- wallet currency
- max withdrawable amount
- auth mode resolved by backend
- risk banner if step-up review is needed

2. `Withdrawal`
- Amount in wallet ledger currency
- local payout preview
- `Send OTP`
- OTP code input
- `Verify OTP`
- `Request Customer Approval`
- status badge
- countdown timer
- `Confirm Cash Given`
- `Cancel Session`

3. `Deposit`
- Phone number
- Amount
- `Complete Cash Deposit`

Expected deposit behavior:

- no customer OTP required
- agent confirms cash received in hand
- funds move to customer wallet immediately
- transaction is tagged as `AGENT_CUSTOMER_DEPOSIT`

## UX Copy

Recommended withdrawal copy:

- `Customer approval is required on the customer's phone before cash can be released.`
- `Do not ask the customer for their mobile money PIN.`
- `Cash must only be handed over after the app shows Approved.`

## Backend Storage

Reuse the existing top-level `payout_requests` collection for phase 1.

Reason:

- mobile-money cash-out already uses it
- agent payout code flows already use it
- admin/support tooling already reads it

Use:

- `type = AGENT_CUSTOMER_MOBILE_MONEY_WITHDRAWAL`
- `status` for high-level lifecycle
- `flowStage` for screen progress

Suggested document shape:

```json
{
  "type": "AGENT_CUSTOMER_MOBILE_MONEY_WITHDRAWAL",
  "status": "PENDING",
  "flowStage": "OTP_SENT",
  "authMode": "PROVIDER_PUSH_PIN",
  "agentId": "agent_uid",
  "customerUserId": "customer_uid",
  "customerPhoneE164": "+2567xxxxxxx",
  "customerMaskedName": "Jo*** Na***",
  "customerMaskedPhone": "+2567***123",
  "country": "Uganda",
  "network": "MTN",
  "amount": 25.00,
  "currency": "USD",
  "localAmount": 91000,
  "localCurrency": "UGX",
  "walletDebitedAmount": 25.00,
  "maxWithdrawableAmount": 57.40,
  "otpSentAt": 1715600000000,
  "otpExpiresAt": 1715600300000,
  "otpVerifiedAt": null,
  "otpAttemptCount": 0,
  "customerApprovalRequestedAt": null,
  "customerApprovedAt": null,
  "providerReference": null,
  "fundsReservedAt": null,
  "fundsReservationExpiresAt": null,
  "cashConfirmedAt": null,
  "completedAt": null,
  "cancelledAt": null,
  "expiredAt": null,
  "reversedAt": null,
  "failureReason": null,
  "riskFlags": [],
  "source": "AGENT_CUSTOMER_PORTAL",
  "createdAt": 1715600000000,
  "updatedAt": 1715600000000
}
```

Suggested deposit document shape:

```json
{
  "type": "AGENT_CUSTOMER_MOBILE_MONEY_DEPOSIT",
  "status": "COMPLETED",
  "agentId": "agent_uid",
  "customerUserId": "customer_uid",
  "customerPhoneE164": "+2567xxxxxxx",
  "amount": 10.00,
  "currency": "USD",
  "source": "AGENT_CUSTOMER_PORTAL",
  "cashReceivedByAgentAt": 1715600000000,
  "completedAt": 1715600000000
}
```

## State Machine

High-level `status` values:

- `PENDING`
- `COMPLETED`
- `FAILED`
- `CANCELLED`
- `EXPIRED`
- `REVERSED`

Screen-level `flowStage` values:

1. `PHONE_CAPTURED`
2. `CUSTOMER_VERIFIED`
3. `OTP_SENT`
4. `OTP_VERIFIED`
5. `CUSTOMER_APPROVAL_PENDING`
6. `CUSTOMER_APPROVED`
7. `FUNDS_RESERVED`
8. `CASH_HANDOVER_PENDING`
9. `COMPLETED`
10. `FAILED`
11. `CANCELLED`
12. `EXPIRED`
13. `REVERSED`

Transition rules:

1. `PHONE_CAPTURED -> CUSTOMER_VERIFIED`
- backend finds customer wallet by phone and country/network

2. `CUSTOMER_VERIFIED -> OTP_SENT`
- backend sends OTP

3. `OTP_SENT -> OTP_VERIFIED`
- OTP matches, within TTL, attempt count below limit

4. `OTP_VERIFIED -> CUSTOMER_APPROVAL_PENDING`
- backend triggers provider push approval or USSD/IVR challenge

5. `CUSTOMER_APPROVAL_PENDING -> CUSTOMER_APPROVED`
- trusted callback or backend verification confirms customer-owned approval

6. `CUSTOMER_APPROVED -> FUNDS_RESERVED`
- customer wallet is debited into a reserved state
- agent wallet is not credited yet

7. `FUNDS_RESERVED -> CASH_HANDOVER_PENDING`
- app is waiting for the agent to confirm physical cash handover

8. `CASH_HANDOVER_PENDING -> COMPLETED`
- agent confirms cash given
- reserved funds settle into agent wallet

9. `FUNDS_RESERVED -> REVERSED`
- timeout, dispute, or support cancellation before cash handover

10. Any active stage -> `FAILED`, `CANCELLED`, or `EXPIRED`
- terminal outcome with reversal if funds were already reserved

## API Contract

All calls require:

- signed-in agent
- App Check
- device fingerprint
- server-side agent role check

### 1. `agentLookupCustomerByPhone`

Purpose:

- find the wallet owner
- determine if no-app withdrawal is allowed
- return max withdrawable amount and auth mode

Request:

```json
{
  "country": "Uganda",
  "network": "MTN",
  "phoneNumber": "+2567xxxxxxx"
}
```

Response:

```json
{
  "success": true,
  "customerUserId": "uid_123",
  "maskedName": "Jo*** Na***",
  "maskedPhoneNumber": "+2567***123",
  "walletCurrency": "USD",
  "maxWithdrawableAmount": 57.40,
  "withdrawalEnabled": true,
  "authMode": "PROVIDER_PUSH_PIN",
  "riskFlags": []
}
```

### 2. `agentStartCustomerWithdrawal`

Purpose:

- create a `payout_requests` session
- send OTP to the customer

Request:

```json
{
  "customerUserId": "uid_123",
  "country": "Uganda",
  "network": "MTN",
  "phoneNumber": "+2567xxxxxxx",
  "amount": 25.00,
  "currency": "USD"
}
```

Response:

```json
{
  "success": true,
  "sessionId": "payout_request_id",
  "status": "PENDING",
  "flowStage": "OTP_SENT",
  "authMode": "PROVIDER_PUSH_PIN",
  "otpExpiresAtMs": 1715600300000,
  "message": "OTP sent to customer phone."
}
```

### 3. `agentVerifyCustomerWithdrawalOtp`

Purpose:

- verify the short-lived OTP the customer received

Request:

```json
{
  "sessionId": "payout_request_id",
  "otpCode": "482911"
}
```

Response:

```json
{
  "success": true,
  "status": "PENDING",
  "flowStage": "OTP_VERIFIED",
  "nextAction": "REQUEST_CUSTOMER_APPROVAL"
}
```

### 4. `agentRequestCustomerWithdrawalApproval`

Purpose:

- trigger the customer-owned approval step
- provider push PIN if available
- otherwise USSD or IVR withdrawal PIN flow

Request:

```json
{
  "sessionId": "payout_request_id"
}
```

Response:

```json
{
  "success": true,
  "status": "PENDING",
  "flowStage": "CUSTOMER_APPROVAL_PENDING",
  "authMode": "PROVIDER_PUSH_PIN",
  "providerReference": "momo_ref_123",
  "message": "Waiting for customer approval on phone."
}
```

### 5. `agentGetCustomerWithdrawalSession`

Purpose:

- poll or refresh the live session state

Request:

```json
{
  "sessionId": "payout_request_id"
}
```

Response:

```json
{
  "success": true,
  "status": "PENDING",
  "flowStage": "FUNDS_RESERVED",
  "authMode": "PROVIDER_PUSH_PIN",
  "cashHandoverRequired": true,
  "cashHandoverExpiresAtMs": 1715600900000,
  "providerReference": "momo_ref_123"
}
```

### 6. `agentConfirmCustomerCashHandover`

Purpose:

- settle reserved customer funds into the agent wallet only after cash is physically handed over

Request:

```json
{
  "sessionId": "payout_request_id"
}
```

Response:

```json
{
  "success": true,
  "status": "COMPLETED",
  "flowStage": "COMPLETED",
  "message": "Withdrawal completed and agent wallet credited."
}
```

### 7. `agentCancelCustomerWithdrawal`

Purpose:

- cancel active sessions
- reverse reserved funds if already held

Request:

```json
{
  "sessionId": "payout_request_id",
  "reason": "CUSTOMER_CANCELLED"
}
```

Response:

```json
{
  "success": true,
  "status": "CANCELLED",
  "flowStage": "CANCELLED",
  "message": "Withdrawal session cancelled."
}
```

### 8. `agentProcessCustomerDepositByPhone`

Purpose:

- simple cash-in for no-app customers

Request:

```json
{
  "country": "Uganda",
  "network": "MTN",
  "phoneNumber": "+2567xxxxxxx",
  "amount": 10.00,
  "currency": "USD"
}
```

Response:

```json
{
  "success": true,
  "transactionId": "tx_123",
  "message": "Deposit completed."
}
```

## Security Rules

1. OTP is not enough for withdrawal.
- OTP only proves handset reachability.
- customer-owned approval must still happen

2. Never store or display customer PIN in the agent app.

3. Reserve funds before cash handover, then settle after confirmation.

4. Rate limit:
- phone lookup
- OTP send
- OTP verify
- provider approval retries
- per-agent daily limits

5. Add step-up review for:
- large withdrawals
- first withdrawal on a phone
- recent SIM swap signal
- new agent device
- repeated failed OTP or approval attempts

6. Store immutable audit fields:
- agent id
- device id
- IP metadata
- customer phone
- approval mode
- provider reference
- timestamps for each stage

## Operational Rules

- If provider approval is unavailable for a market, enable deposit-only until USSD or IVR approval exists.
- If cash handover is not confirmed before TTL, auto-reverse the reservation.
- If provider approval succeeds but settlement fails, mark `FAILED` and create a support task.

## Recommended Implementation Order

1. Add backend callable contracts and `payout_requests` schema extension.
2. Add agent wallet `Customer Portal` screen.
3. Implement `PROVIDER_PUSH_PIN` markets first.
4. Add USSD or IVR withdrawal PIN fallback only after the provider-push flow is stable.
