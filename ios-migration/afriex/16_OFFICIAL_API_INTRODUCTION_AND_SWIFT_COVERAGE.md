# Official Afriex API And SWIFT Coverage Reference

Captured: 2026-07-22

Primary sources:

- https://docs.afriex.com/api-reference/introduction
- https://docs.afriex.com/api-reference/supported-currencies

Partner confirmation captured: 2026-07-22

Related implementation reference:

- `14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md`
- `15_OFFICIAL_PAYMENT_METHOD_INSTITUTIONS_AND_BANK_CODES.md`

## API Introduction

### Environments

```text
Sandbox:    https://sandbox.api.afriex.com
Production: https://api.afriex.com
```

Every request uses the `x-api-key` header. API keys are permission-scoped in the Afriex Business dashboard, so the deployed key needs the permissions required for customers, payment methods, transactions, and webhook-related operations.

Some businesses also have request signing enabled. In that case Afriex expects `x-api-signature`; it is not required unless Afriex enables signing for the business.

The documented version header is `x-api-version`. If omitted, Afriex uses its latest stable version. Pin a version only after Afriex confirms the compatibility window for the deployed integration.

### Core Resource Flow

1. Create or reuse a customer.
2. Create or reuse a destination payment method.
3. Create a `WITHDRAW` transaction using the payment method ID as `destinationId`.
4. Reconcile the resulting transaction ID through webhooks and status polling.

Transaction requests need a unique `meta.idempotencyKey` and the app's own `meta.reference`. Do not reuse an idempotency key for a different transfer attempt.

### Webhook Network Reference

```text
Sandbox webhook source IP:    34.234.189.210
Production webhook source IP: 34.197.33.100
```

Allowlist these only where the webhook infrastructure uses an IP firewall. Signature verification and the application's existing event/idempotency checks remain required.

## Supported Rails And SWIFT-100

Afriex documents separate channels for local `BANK_ACCOUNT`, `MOBILE_MONEY`, and international `SWIFT` payouts. They must not be treated as one generic bank route.

- Local bank coverage and local currencies are documented per country in `14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md`.
- USD SWIFT is documented for 100 countries, including Australia, the United States, Europe, Africa, and Asia-Pacific.
- The full ISO2 SWIFT-100 configuration and regional list are preserved in `14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md` and `15_OFFICIAL_PAYMENT_METHOD_INSTITUTIONS_AND_BANK_CODES.md`.
- Use `GET /api/v1/payment-method/institution?channel=SWIFT&countryCode=<ISO2>` to look up an institution/BIC for the selected destination country. Treat this as a lookup, not the final proof that the business account is enabled for the route.

## Current SWIFT Payload Contract

The official payment-method guide gives this SWIFT-specific shape:

```json
{
  "type": "WITHDRAW",
  "channel": "SWIFT",
  "institution": {
    "institutionCode": "SWIFT_OR_BIC",
    "institutionName": "Bank name",
    "institutionAddress": "Bank address"
  },
  "recipient": {
    "recipientAddress": "Recipient address"
  }
}
```

The app sends those documented nested keys. The SWIFT UI collects recipient email, recipient address, bank address, account number or IBAN, and SWIFT/BIC. The backend creates the per-transfer invoice reference so customers never need to enter a URL.

## Partner Confirmation

Afriex confirmed the following for this integration on 2026-07-22:

- The published USD SWIFT coverage, including Australia and the listed European countries, is supported through `channel: SWIFT`.
- The SWIFT payment-method payload supports `institution.institutionAddress` and `recipient.recipientAddress`.
- SWIFT requires recipient email, recipient address, SWIFT/BIC, and a transaction invoice.
- `customerId` must represent the sender/originator, not the recipient.
- Transaction lifecycle events are delivered through `TRANSACTION.CREATED` and `TRANSACTION.UPDATED`.
- Afriex confirmed production USD SWIFT pricing at 0.25%, real-time FX quoting, and a 3-5 working-day settlement target. Correspondent or intermediary bank charges can affect the final amount received.
- Afriex may separately provide sandbox SWIFT beneficiary fixtures. Those fixtures are useful for UAT evidence but do not change the configured production country coverage.

## Documentation Difference To Confirm

The Supported Currencies page says SWIFT transfers require recipient email, recipient address, SWIFT/BIC code, and a transaction invoice. The detailed payment-method guide lists the payment-method fields above and describes `meta.invoice` as an optional base64-encoded transaction attachment.

Afriex confirmed that recipient email and a transaction invoice are required. The reference pages do not define an invoice JSON schema. Until Afriex confirms otherwise, the backend generates an HTTPS invoice URL protected by an unguessable token and sends that URL only on the SWIFT `WITHDRAW` request as `meta.invoice`; it does not send a plain-text purpose or a local-device file path. The URL is reachable by Afriex but is not displayed in the client UI.

Production SWIFT is configured for the documented 100-country allowlist. Keep the following items as controlled-validation evidence rather than treating the public country list as a completed UAT result:

1. The required base64 invoice file format, size limit, and transaction key.
2. Which sandbox SWIFT beneficiary fixtures are valid for Australia and at least one European corridor.
3. Whether the deployed API key has SWIFT payment-method and `WITHDRAW` transaction permissions for the selected production corridor.

## Product Guardrails

- Keep working NG/GH local bank routes on `BANK_ACCOUNT`.
- Use `SWIFT` only for a country in the 100-country production allowlist and after the selected institution has passed provider lookup.
- For SWIFT, use the sender/originator as `customerId`; destination payment methods are sender-scoped and must not be reused across different senders.
- A documented country is eligibility information, not a guarantee of a sandbox fixture, local-currency settlement, cost, or production approval.
- Keep customer receipts provider-neutral and update them only from confirmed provider status/webhooks.
