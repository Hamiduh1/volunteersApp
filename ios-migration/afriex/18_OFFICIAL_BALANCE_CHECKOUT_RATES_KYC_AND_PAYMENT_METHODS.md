# Official Balance, Checkout, Rates, KYC, And Payment-Method References

Date captured: 2026-07-26

This reference records the official Afriex API contracts reviewed for the current
transaction-only wallet implementation. It is not permission to enable a new
collection or custody product without Afriex approval and legal review.

## Official Sources

- [Top Up Sandbox Balance](https://docs.afriex.com/api-reference/endpoint/balance/topup)
- [Create Checkout Session](https://docs.afriex.com/api-reference/endpoint/checkout-sessions/create)
- [Get Exchange Rates](https://docs.afriex.com/api-reference/endpoint/rates/get)
- [Update Customer KYC](https://docs.afriex.com/api-reference/endpoint/customers/update-kyc)
- [List Payment Methods](https://docs.afriex.com/api-reference/endpoint/payment-methods/list)
- [Institution Codes](https://docs.afriex.com/api-reference/endpoint/payment-methods/institution-codes)
- [Afriex documentation index](https://docs.afriex.com/llms.txt)

## Current Server Integration

### Sandbox Business Balance Top-up

Endpoint:

```http
POST /api/v1/org/balance/topup
```

The implementation is intentionally limited to the owner/admin callable
`topupAfriexSandboxBusinessWallet` and only operates when the configured Afriex
base URL is sandbox/staging. The caller must supply a positive amount and an
uppercase three-letter ISO 4217 currency. Afriex documents this endpoint as
sandbox/staging only; production returns `403`.

The result only refreshes `system/afriex_business_wallet`, which is an owner
reporting mirror. It never credits a customer wallet or creates a customer
balance in SoftSolutions.

### Live Rates

Endpoint:

```http
GET /api/v1/org/rates?fromSymbols=USD,EUR&toSymbols=NGN,UGX
```

The server-only `getAfriexRates` callable now normalizes comma-separated ISO
symbols to uppercase and rejects malformed values before calling Afriex. It
returns the provider matrix and `updatedAt` timestamp with a 60-second quote
TTL. The payout quote path uses the same server client and applies the configured
owner FX margin after resolving the provider rate.

The client must never call this endpoint directly or calculate a final payout
from a stale quote. A quote is still subject to final provider validation at
transaction creation.

### Institution Codes And Payment-Method Resolution

The existing server client uses:

```http
GET /api/v1/payment-method/institution/codes
  ?searchTerm=<routing-number-or-SWIFT-BIC>
  &country=<ISO2>
  &codeType=routing_number|swift_code

GET /api/v1/payment-method/resolve
  ?channel=<MOBILE_MONEY-or-BANK_ACCOUNT>
  &countryCode=<ISO2>
  &accountNumber=<destination>
  &institutionCode=<when-required>
```

These lookups remain backend-only. The recipient UI can display a resolved bank
name, but should not log or expose full bank-account details. The institution
list and code resolver are helpers; a successful lookup is not itself a payout
guarantee.

### API Version Header

`AFRIEX_API_VERSION` is optional. When Afriex asks SoftSolutions to pin a
specific version, set the value in the deployed Functions environment and the
server client will send `x-api-version`. Leave it empty otherwise. API keys and
all headers stay in Firebase Functions and are never included in iOS or Android.

## Intentionally Not Enabled In Customer Send Money

### Hosted Checkout Sessions

The current wallet uses its existing approved collection path and Afriex payout
transactions. Afriex Checkout Session is not wired into the customer send-money
flow, because enabling a second collection route without a full settlement and
webhook design could create a duplicate charge or an apparent in-app balance.

Before enabling Checkout Session, require a separate approved design with a
unique merchant reference, an allowlisted redirect URL, signed webhook handling,
idempotent settlement, and a rule that the customer receipt becomes final only
after the provider reports a terminal transaction state. Do not call Checkout
Session directly from iOS or Android.

### Customer KYC Update

No customer KYC update is performed automatically today. Do not collect or send
additional identity documents merely because the endpoint exists. Before adding
this route, obtain Afriex's exact live KYC requirements, retention expectations,
customer consent copy, and a reviewed privacy/compliance design. The eventual
call must be a privileged backend operation with field-level audit logging and
no sensitive KYC payload in app logs or receipts.

### List Payment Methods

`GET /api/v1/payment-method` is not a customer-facing recipient source. It
lists payment methods associated with the business and may contain sensitive
account information. If owner reconciliation needs it later, expose a
server-only, paginated diagnostic that masks account numbers and never returns
the raw provider response to a mobile client.

## Required Afriex Key Permissions

Use a server-held Afriex key with only the endpoint permissions needed by the
deployed product:

- rates, institutions, institution codes, payment-method resolution, customer,
  payment-method creation, transactions, balance, and webhook verification;
- sandbox top-up only for non-production test keys;
- Checkout Session and KYC update only after their dedicated flows are approved.

Recheck these permissions with Afriex before moving from sandbox to live. A
provider `403`, `422`, or validation error must be kept in secure server logs
with its request correlation ID, not copied into customer receipts.
