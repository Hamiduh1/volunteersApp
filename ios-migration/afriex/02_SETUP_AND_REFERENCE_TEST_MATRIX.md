# Setup & Reference — Customers, Institutions, Resolve, Rates, Balance

Tab: **Setup & Reference**  
Flow: Core setup and reference APIs used before payouts/collections.

Record **Actual Result**, **Status**, **Severity**, **Date Tested**, and **Notes** when executing each test.

| Test ID | Channel / Rail | Service | Country (ex.) | Currency | Test Scenario | Preconditions | Steps / API Call | Expected Result | Actual Result | Status | Severity | Date Tested | Notes |
|---------|----------------|---------|---------------|----------|---------------|---------------|------------------|-----------------|---------------|--------|----------|-------------|-------|
| SET-01 | Core | Setup | — | — | Create a customer with valid KYC fields | Valid sandbox API key | `POST /api/v1/customer` with `fullName`, `email`, `phone` (E.164), `countryCode` | 201 Created; response returns `customerId`; record stored for later steps | | Not Started | High | | |
| SET-02 | Core | Setup | — | — | Create customer with phone/country mismatch | Valid API key | `POST /api/v1/customer` with phone country not matching `countryCode` | 400 with code `INVALID_BUSINESS_CUSTOMER_REQUEST` and `friendlyMessage` about phone/country mismatch | | Not Started | Medium | | |
| SET-03 | Core | Setup | — | — | Retrieve, list, update KYC and delete a customer | Customer exists | `GET /customer/{id}`; `GET /customer?page=0&limit=10`; `PATCH` KYC; `DELETE /customer/{id}` | 200 on get/list/update; list paginated with `page`/`total`/`data`; 204 on delete | | Not Started | Medium | | |
| SET-04 | Core | Reference | NG | NGN | List institutions for a bank channel & country | Valid API key | `GET /payment-method/institution?channel=BANK_ACCOUNT&countryCode=NG` | 200 with list of institutions, each with `institutionCode` and `institutionName` | | Not Started | High | | |
| SET-05 | Core | Reference | GH | GHS | List institutions for mobile money channel | Valid API key | `GET /payment-method/institution?channel=MOBILE_MONEY&countryCode=GH` | 200 with mobile money providers (e.g. MTN) and their codes | | Not Started | High | | |
| SET-06 | Core | Reference | DE | EUR | Resolve SWIFT/BIC code to institution name | Valid API key | `GET /payment-method/institution/codes` with a known SWIFT/BIC or US routing number | 200 resolving the code to the correct bank/institution name | | Not Started | Medium | | |
| SET-07 | Core | Reference | NG | NGN | Resolve bank account holder name before payout | Institution code known | Call Resolve Payment Method for a bank account/mobile money | 200 returning the resolved account holder name for verification | | Not Started | Medium | | |
| SET-08 | Core | Reference | — | USD/NGN | Get real-time exchange rate | Valid API key | `GET /api/v1/org/rates?fromSymbols=USD&toSymbols=NGN` | 200 with current rate and `updatedAt`; server returns a 60-second quote TTL | | Not Started | Medium | | |
| SET-09 | Core | Reference | — | Multi | Get business wallet balance | Valid API key | `GET /api/v1/org/balance` with requested currencies | 200 with balances for each requested currency | | Not Started | High | | |
| SET-10 | Core | Setup | — | USD | Top up sandbox balance (sandbox only) | Sandbox API key | `POST /api/v1/org/balance/topup` with amount + currency | Wallet credited in sandbox; same call returns 403 in production | | Not Started | High | | |

---

## Implementation notes (VolunteersApp)

### Customer lifecycle (SET-01 … SET-03)

- Map Afriex `customerId` to private user fields in Firestore (server-only).
- Create customer on first Afriex-funded flow or explicit onboarding — not on every app sign-in.
- Phone must be E.164 and consistent with `countryCode` (SET-02 is a required negative test).
- **SET-03 scope:** Customer creation and private `afriexCustomerId` mapping are implemented. Provider customer get/list/KYC-update/delete are not exposed by the app because KYC and deletion require a separate compliance-approved workflow. Mark those operations **N/A** for this product, not Pass.

### Reference data (SET-04 … SET-08)

- Cache institution lists per `channel + countryCode` with TTL (e.g. 24h).
- Resolve account name (SET-07) before showing final payout confirmation.
- Rates (SET-08): show quote in UI before submit; re-validate rate at transaction time if Afriex requires freshness.

### Balance (SET-09, SET-10)

- SET-10 is **sandbox only** — automate in CI/UAT scripts, not production.
- Balance display in app should read mirrored server state after `GET /balance` + webhook updates, per [WALLET_PROVIDER_MATRIX_AFRIEX_FIRST.md](../../docs/WALLET_PROVIDER_MATRIX_AFRIEX_FIRST.md).

## Current Implementation Coverage

| Test ID | Repository coverage | UAT state |
|---------|---------------------|-----------|
| SET-01 | `ensureAfriexCustomer` plus private `afriexCustomerId` storage | Implemented; execute against sandbox |
| SET-02 | Provider error mapping preserves the Afriex validation message | Implemented negative-path handling; execute with an approved sandbox fixture |
| SET-03 | Creation/mapping only; no customer KYC, list, or delete user feature | N/A for current product |
| SET-04 / SET-05 | `getAfriexInstitutions` cache with 24-hour TTL | Implemented; execute per channel/country |
| SET-06 | `resolveAfriexInstitutionCode` validates US routing and SWIFT/BIC formats | Implemented; needs an Afriex sandbox code fixture |
| SET-07 | `resolveAfriexAccount` before recipient confirmation | Implemented where Afriex supports account resolution |
| SET-08 | `getAfriexRates` calls `/org/rates`; payout quotes use the provider rate plus configured owner margin | Implemented; execute against sandbox |
| SET-09 | Owner/admin `getAfriexBalance` and business-wallet mirror | Implemented; execute against sandbox |
| SET-10 | Owner/admin sandbox-only top-up and mirror refresh | Implemented; execute against sandbox |
