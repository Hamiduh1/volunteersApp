# Payouts / Withdrawals — Send Funds From Afriex Wallet (WITHDRAW)

Tab: **Payouts (Withdrawals)**  
Flow: Create WITHDRAW payment methods, then pay out via `POST /transaction` with `type=WITHDRAW`.

Record **Request Payload**, **Response**, **Status**, **Date Tested**, and **Notes** when executing.

| Test ID | Channel / Rail | Service | Country (ex.) | Currency | Test Scenario | Preconditions | Steps / API Call | Request Payload | Response | Status | Date Tested | Notes |
|---------|----------------|---------|---------------|----------|---------------|---------------|------------------|-----------------|----------|--------|-------------|-------|
| PAY-BK-01 | Bank Account Payout | NG | NGN | Create WITHDRAW bank payment method (Nigeria) | Customer + institution code (e.g. GTBank) known | `POST /payment-method` `type=WITHDRAW` `channel=BANK_ACCOUNT` `countryCode=NG` | | | Not Started | | |
| PAY-BK-02 | Bank Account Payout | NG | NGN | Pay out to a Nigerian bank account | WITHDRAW bank payment method exists; wallet funded | `POST /transaction` `type=WITHDRAW` `destinationId=paymentMethodId` USD→NGN, `meta` idempotencyKey+reference | | | Not Started | | |
| PAY-MM-01 | Mobile Money Payout | GH | GHS | Create WITHDRAW mobile money method (Ghana MTN) | Customer + provider code known | `POST /payment-method` `type=WITHDRAW` `channel=MOBILE_MONEY` `countryCode=GH` | | | Not Started | | |
| PAY-MM-02 | Mobile Money Payout | GH | GHS | Pay out to a mobile money wallet (Ghana) | WITHDRAW mobile money method exists; wallet funded | `POST /transaction` `type=WITHDRAW` `destinationId=paymentMethodId` USD→GHS | | | Not Started | | |
| PAY-MM-03 | Mobile Money Payout | KE | KES | Pay out to M-Pesa (Kenya) | WITHDRAW mobile money method (KE) exists | `POST /transaction` `type=WITHDRAW` for KES payout | | | Not Started | | |
| PAY-SW-01 | SWIFT Payout | DE | USD | Create SWIFT payment method (full fields) | Customer exists; SWIFT/BIC resolved | `POST /payment-method` `channel=SWIFT` with `institutionAddress` + `recipient.recipientAddress` | | | Not Started | | |
| PAY-SW-02 | SWIFT Payout | DE | USD | International USD SWIFT payout | SWIFT method exists; recipient email + address + invoice ready | `POST /transaction` `type=WITHDRAW` USD via SWIFT | | | Not Started | | |
| PAY-SW-03 | SWIFT Payout | AE | USD | SWIFT payout to a non-US country (coverage check) | SWIFT method exists for an in-coverage country | `POST /transaction` `type=WITHDRAW` USD via SWIFT to UAE | | | Not Started | | |
| PAY-UPI-01 | UPI Payout | IN | INR | Create UPI payment method and pay out | Customer exists; `recipientPhone` available | `POST /payment-method` `channel=UPI` (`accountNumber=VPA`) then `/transaction` WITHDRAW | | | Not Started | | |

---

## Implementation notes (VolunteersApp)

### Two-step payout pattern

1. **Create payment method** (`type=WITHDRAW`, channel-specific fields).
2. **Create transaction** (`type=WITHDRAW`, `destinationId` = payment method id).

Store both Afriex ids on server-side payout/withdrawal records.

### Meta fields

Every transaction should include:

- `meta.idempotencyKey` — fresh UUID v4 per attempt
- `meta.reference` — partner reference (use `fail` in sandbox to test failure path)

### UX alignment

- If following [AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md](../../docs/AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md): frame as **direct send / payout**, not “withdraw from stored wallet” unless wallet custody is explicitly enabled.
- Show resolved account name (SET-07) on confirmation screen before submit.

### Corridors

Mark rows **N/A** for countries/rails VolunteersApp does not launch in v1.

## Current Implementation Coverage

| Test ID | Repository coverage | UAT state |
|---------|---------------------|-----------|
| PAY-BK-01 / PAY-BK-02 | The Bank Account send-money lane creates a destination payment method, stores its provider id privately, submits the withdrawal, and waits for terminal provider state. | Implemented. Local-bank sandbox fixtures are currently provider-specific; record the NG/GH result separately from broader bank/SWIFT routes. |
| PAY-MM-01 / PAY-MM-02 | The Mobile Money lane uses institution lookup, destination verification, idempotent payment-method/transaction creation, webhook updates, and polling fallback. | Implemented for the 19 approved mobile-money corridors. Test each corridor independently. |
| PAY-MM-03 | Kenya uses saved Airtel or Safaricom/M-Pesa institution codes selected at recipient creation. | Implemented; test each network separately. |
| PAY-SW-01 / PAY-SW-02 / PAY-SW-03 | The SWIFT Bank lane captures recipient email/address, bank address, SWIFT/BIC, and invoice/purpose before creating the provider payment method and transaction. | Production coverage is configured for the documented 100-country list. Record controlled live validation separately; sandbox fixtures remain pending if Afriex supplies them. |
| PAY-UPI-01 | No UPI recipient UI or provider payload is enabled. | N/A - intentionally out of current scope. |

Do not mark a route Pass only because payment-method creation succeeded. The terminal
`TRANSACTION.UPDATED` webhook or polling result must show the payout outcome.
