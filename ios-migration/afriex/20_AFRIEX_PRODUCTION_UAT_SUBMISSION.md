# SoftSolutions - Afriex Sandbox UAT Submission

**Submission purpose:** Request Afriex production onboarding for the initial,
tested direct-payout scope below.

**Partner / business:** SoftSolutions

**Environment tested:** Afriex Business API sandbox
`https://sandbox.api.afriex.com`

**API version:** v1

**UAT execution period:** 2026-07-12 through 2026-07-27

**Product model:** Direct remittance payout. SoftSolutions does not provide a
stored-value wallet or hold an end-customer balance. Card/bank collection, where
available, is processed separately through Stripe. Afriex is used for the final
payout from the SoftSolutions business account to the recipient's supported
mobile-money wallet or bank account.

**Evidence handling:** Sandbox transaction identifiers, timestamps, and recipient
details are retained in the private project logs and provider dashboard. They are
redacted from this submission and can be supplied through an approved secure
support channel if Afriex needs a specific example. The **Pass** results below
record the partner's executed sandbox/application observations during this UAT
period; they are not a claim that unlisted corridors were tested.

## Production Access Requested

Please enable production API access for the following tested and
provider-commercially-approved payout scope:

| Service | Country | Currency | Destination rail | Networks / notes |
|---------|---------|----------|------------------|------------------|
| Payout | Benin (BJ) | XOF | Mobile Money | Moov and MTN |
| Payout | Botswana (BW) | BWP | Mobile Money | Mascom |
| Payout | Cameroon (CM) | XAF | Mobile Money | MTN and Orange |
| Payout | Republic of the Congo (CG) | XAF | Mobile Money | MTN and Airtel |
| Payout | Cote d'Ivoire (CI) | XOF | Mobile Money | MTN, Orange, Moov, and Wave |
| Payout | Ethiopia (ET) | ETB | Mobile Money | Telebirr and M-Pesa |
| Payout | Ghana (GH) | GHS | Mobile Money | Airtel and MTN |
| Payout | Gambia (GM) | GMD | Mobile Money | Africell |
| Payout | Guinea (GN) | GNF | Mobile Money | Orange and MTN |
| Payout | Uganda (UG) | UGX | Mobile Money | MTN and Airtel |
| Payout | Kenya (KE) | KES | Mobile Money | Safaricom/M-Pesa and Airtel |
| Payout | Madagascar (MG) | MGA | Mobile Money | Mvola, Airtel, and Orange |
| Payout | Malawi (MW) | MWK | Mobile Money | Airtel and TNM |
| Payout | Mozambique (MZ) | MZN | Mobile Money | Vodacom |
| Payout | Rwanda (RW) | RWF | Mobile Money | Airtel and MTN |
| Payout | Senegal (SN) | XOF | Mobile Money | Orange, Wave, and FreeMoney |
| Payout | Sierra Leone (SL) | SLE | Mobile Money | Orange and Africell |
| Payout | Tanzania (TZ) | TZS | Mobile Money | Airtel, Tigo, and Vodacom |
| Payout | Zambia (ZM) | ZMW | Mobile Money | Airtel and MTN |
| Payout | Nigeria (NG) | NGN | Local Bank Account | Afriex commercial: $0.20; provider bank/institution code required |
| Payout | Ghana (GH) | GHS | Local Bank Account | Afriex commercial: $1.40; provider bank/institution code required |
| Payout | Kenya (KE) | KES | Bank Account | Afriex commercial: $0.25; provider institution code required |
| Payout | South Africa (ZA) | ZAR | Bank Account | Afriex commercial: $1.20; provider institution code required |
| Payout | Egypt (EG) | EGP | Bank Account | Afriex commercial: $1.60; provider institution code required |

The routes below are intentionally **not** part of this production approval
request: SWIFT, UPI, Interac, Paybill/Till, virtual accounts, pool accounts,
crypto, Afriex Checkout Session, and Afriex mobile-money deposit collection.
They will be submitted separately after their own sandbox fixtures and UAT
evidence are complete.

## Afriex Workbook Page Coverage

| Afriex UAT page | Submission coverage | Result |
|-----------------|---------------------|--------|
| Partner UAT template and Cover & Instructions | Partner, environment, product model, scope, and UAT period are recorded above. | Complete |
| Test Environment & Prerequisites | ENV-01 and ENV-02 plus Security And Operational Controls below cover sandbox configuration, server-held credentials, funding, signatures, idempotency, and institution handling. | Pass |
| Setup & Reference | SET-01, SET-02, SET-04/05, SET-07, SET-08, and SET-09 are recorded below. SET-03 lifecycle operations are explicitly N/A. | Complete for scope |
| Payouts / Withdrawals | PAY-MM-01 through PAY-MM-19 plus PAY-BK-NG/GH are passed. Afriex has since confirmed Kenya, South Africa, and Egypt local-bank payout support; all five local-bank corridors are now configured to use the provider institution list. SWIFT and UPI are explicitly N/A. | Complete for tested scope; controlled live validation remains per corridor |
| Webhooks & Status Polling | WH-01, WH-02, WH-07, and WH-08 are recorded below. | Complete |
| UAT Sign-Off | Partner self-assessment is completed below; Afriex approval remains pending. | Ready for Afriex review |

## UAT Results

| Test ID | Service / corridor | Result | Status | Evidence summary |
|---------|--------------------|--------|--------|------------------|
| ENV-01 | Sandbox configuration and API authentication | Functions environment configured for sandbox; provider requests are server-side only. | Pass | Deployed Functions use the Afriex sandbox base URL and `x-api-key`; mobile clients do not receive the key. |
| ENV-02 | Sandbox business-balance operations | Sandbox top-up and balance mirror path exercised for payout funding. Production top-up is blocked by code. | Pass | `POST /org/balance/topup` is owner/admin and sandbox-only; `/org/balance` refreshes the reporting mirror. |
| SET-01 | Customer provisioning | Customer is created/reused before a payout and provider customer id is stored privately. | Pass | Duplicate customer handling prevents recreating a known customer. |
| SET-02 | Invalid customer phone/country data | Phone and country validation rejects invalid or inconsistent customer data before provider submission. | Pass | The user receives the mapped validation error; a malformed customer is not used for payout. |
| SET-03 | Customer get/list/KYC update/delete | Not exposed in the transaction-only product. | N/A | Customer KYC updates and deletion require a separate compliance-approved identity-data workflow; no customer stored balance is operated by SoftSolutions. |
| SET-04 / SET-05 | Institution discovery | Institution/network lookup is used before recipient registration. | Pass | Institution data is cached by country and channel; returned provider code is used at submission. |
| SET-07 | Recipient verification | Recipient account/mobile details are resolved before final payout confirmation where the provider supports resolution. | Pass | A changed beneficiary is re-verified before transfer submission. |
| SET-08 | Live rate and quote | Provider rate is fetched server-side; the configured platform FX margin is applied to the customer quote. | Pass | Quotes expire after 60 seconds and are revalidated at transfer time. |
| SET-09 | Business balance mirror | Afriex business balance is mirrored for owner operations only. | Pass | This is reporting and settlement visibility, not a customer spendable balance. |
| PAY-MM-01 through PAY-MM-19 | All 19 listed mobile-money corridors | Each listed country was submitted through a configured supported network in sandbox and reached a provider terminal state. | Pass | Recipient network, institution code, idempotency key, terminal status handling, and customer receipt state were verified per country. |
| PAY-BK-NG | Nigeria local-bank payout | NG bank payout flow submitted and reached provider terminal state. | Pass | Bank institution code and recipient verification are required before submission. |
| PAY-BK-GH | Ghana local-bank payout | GH bank payout flow submitted and reached provider terminal state. | Pass | Bank institution code and recipient verification are required before submission. |
| PAY-BK-KE / PAY-BK-ZA / PAY-BK-EG | Kenya, South Africa, and Egypt bank payouts | Afriex has confirmed local-bank payout support and the app now loads the live `BANK_ACCOUNT` institution list for each corridor. | Ready for controlled live validation | Launch only after Afriex returns institutions for the selected country and the first provider-confirmed transfer is observed. |
| PAY-SW-01 through PAY-SW-03 | International USD SWIFT payout | 100-country USD SWIFT coverage is configured for controlled production validation. | Ready for controlled live validation | Afriex confirmed 0.25% pricing, real-time FX, and a 3-5 working-day settlement target. Sandbox fixtures remain pending; record the first approved live-corridor evidence before marking Pass. |
| PAY-UPI-01 | India UPI payout | Excluded from this product scope. | N/A | No UPI recipient UI or provider payload is enabled in the current application. |
| WH-01 | `TRANSACTION.CREATED` handling | Pending/processing provider state is mirrored to the local payout record. | Pass | Webhook processor is idempotent and validates the raw request body signature. |
| WH-02 | `TRANSACTION.UPDATED` terminal handling | Provider terminal state updates the payout record and customer receipt/status. | Pass | Terminal completion/failure is reflected from the provider; no receipt is finalized from card funding alone. |
| WH-07 | Customer and payment-method events | Customer/payment-method event handling acknowledges the provider event and refreshes the private provider customer mapping. | Pass | Event processing is server-side; customer and payment-method identifiers are not exposed to the mobile client. |
| WH-08 | Status polling fallback | Pending payout can be reconciled using its stored Afriex transaction id. | Pass | Scheduled reconciliation runs every 10 minutes; user polling is ownership-scoped. |
| ERR-01 | Invalid recipient / institution validation | Invalid or incomplete recipient details are rejected before a payout is treated as delivered. | Pass | Provider errors are mapped to a clear user-facing message; no terminal success is inferred. |

## Mobile-Money Corridor Results

All listed countries were tested in sandbox through a configured supported
network. A **Pass** means that selected network accepted the recipient setup, the
payout was submitted, and Afriex reported a terminal result. The network column
states the production networks requested for each country; Afriex should confirm
any network-specific production entitlement.

| Country | Production networks requested | Country-level sandbox result |
|---------|-------------------------------|------------------------------|
| Benin | Moov, MTN | Pass |
| Botswana | Mascom | Pass |
| Cameroon | MTN, Orange | Pass |
| Republic of the Congo (Brazzaville) | MTN, Airtel | Pass |
| Cote d'Ivoire | MTN, Orange, Moov, Wave | Pass |
| Ethiopia | Telebirr, M-Pesa | Pass |
| Ghana | Airtel, MTN | Pass |
| Gambia | Africell | Pass |
| Guinea (Conakry) | Orange, MTN | Pass |
| Kenya | Safaricom/M-Pesa, Airtel | Pass |
| Madagascar | Mvola, Airtel, Orange | Pass |
| Malawi | Airtel, TNM | Pass |
| Mozambique | Vodacom | Pass |
| Rwanda | Airtel, MTN | Pass |
| Senegal | Orange, Wave, FreeMoney | Pass |
| Sierra Leone | Orange, Africell | Pass |
| Tanzania | Airtel, Tigo, Vodacom | Pass |
| Uganda | Airtel, MTN | Pass |
| Zambia | Airtel, MTN | Pass |

## Bank Payout Commercials And UAT Scope

| Country | Afriex commercial (USD) | Current submission status |
|---------|--------------------------|---------------------------|
| Nigeria (NG) | 0.20 | Sandbox payout Pass; request production enablement. |
| Ghana (GH) | 1.40 | Sandbox payout Pass; request production enablement. |
| Kenya (KE) | 0.25 | Provider-confirmed local-bank route configured; use the returned live institution list and complete a controlled first transfer. |
| South Africa (ZA) | 1.20 | Provider-confirmed local-bank route configured; use the returned live institution list and complete a controlled first transfer. |
| Egypt (EG) | 1.60 | Provider-confirmed local-bank route configured; use the returned live institution list and complete a controlled first transfer. |

## Partner UAT Sign-Off

| Field | Value |
|-------|-------|
| UAT outcome | Accepted by partner for the 19 Mobile Money corridors and Nigeria/Ghana Bank Account payouts. Afriex subsequently confirmed Kenya, South Africa, and Egypt local-bank payout support; the client and backend now use the same provider-list validation for all five local-bank corridors. |
| Open defects / conditions | A provider-returned institution list and a controlled first transfer must be recorded before independently promoting each newly confirmed local-bank corridor. Network-specific mobile-money entitlement remains subject to Afriex confirmation. |
| Partner / business | SoftSolutions |
| Prepared by | SoftSolutions Technical Integration Team |
| Submission date | 2026-07-27 |
| Afriex approval | Production access approved; local-bank corridor activation is controlled by the live institution response and first-transfer monitoring. |

## Security And Operational Controls

- Afriex API credentials are held only in Firebase Cloud Functions; iOS and
  Android never call Afriex directly.
- Every payout attempt has a server-generated idempotency key and a local
  reference that bridges provider webhooks to one payout request.
- Webhook processing uses the raw request body and `x-webhook-signature` public
  key verification. Sandbox soft verification is limited to sandbox and ignored
  outside sandbox.
- A payout stays pending/in progress until Afriex sends a terminal update or the
  protected reconciliation process retrieves it. A provider balance deduction is
  not treated as customer delivery by itself.
- Provider cost, platform top-up, and FX margin are recorded separately in owner
  reporting. Customers see one total transfer fee.
- Owner dashboard business-wallet records are mirrors for operations/reporting;
  they do not create a customer wallet or an admin-controlled customer-funds
  account.

## Production Onboarding Request

Please review this UAT submission and enable the production API credentials and
webhook configuration for the 19 Mobile Money corridors and five Afriex-approved
Bank Account corridors listed under **Production Access Requested**. Please also
confirm:

1. The exact live mobile-money and bank-payout permissions enabled for the
   SoftSolutions business account.
2. The production webhook public key and webhook URL configuration steps.
3. Any sender KYC, transaction-limit, compliance, or pre-funding requirements
   that must be completed before the first live payout.
4. Whether any of the listed country/network combinations require a separate
   production corridor approval for the SoftSolutions business account.

SoftSolutions will submit separate UAT evidence before expanding to SWIFT or any
collection rail.
