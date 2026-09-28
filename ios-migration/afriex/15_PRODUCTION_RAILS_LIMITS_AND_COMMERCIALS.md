# Afriex Production Rails, Limits, And Commercials

Source: Afriex production onboarding response received August 2026.

## Production Configuration

- `AFRIEX_ENV=live` selects `AFRIEX_LIVE_API_BASE_URL` and `AFRIEX_LIVE_API_KEY`.
- All live requests use the Afriex `/api/v1` endpoint.
- `AFRIEX_LIVE_WEBHOOK_PUBLIC_KEY` verifies the raw signed webhook body.
- Soft webhook verification is sandbox-only and must remain disabled in production.
- The Firebase project environment must contain the same live-only settings as the base Functions environment because the project file takes precedence during deployment.

## Payout Limits

- Mobile money and bank payouts are capped by Afriex at USD 2,000 equivalent per transaction.
- The Afriex business account is capped at USD 5,000 equivalent per day.
- The app preflights USD transfer requests above `AFRIEX_LIVE_MAX_PAYOUT_USD=2000` before collecting customer funds. Afriex remains the final enforcement point for its business-wide daily limit and non-USD equivalents; the app surfaces its response and never retries a declined payout with a new payment or provider reference.

## Mobile Money

- Availability is corridor-specific and only applies to services Afriex has enabled in the business agreement.
- Ghana and Kenya mobile-money pricing is governed by the MSA and is separate from bank-account pricing.
- Standard customer onboarding information is required; full end-customer KYC is not generally required unless Afriex requests it for a corridor or transaction.

## Bank Payouts

The approved bank-account payout corridors and provider costs are:

| Country | Currency | Provider fee |
| --- | --- | --- |
| Nigeria | NGN | USD 0.20 |
| Ghana | GHS | USD 1.40 |
| Kenya | KES | USD 0.25 |
| South Africa | ZAR | USD 1.20 |
| Egypt | EGP | USD 1.60 |

These are provider costs, not automatically customer-facing fees. The backend must preserve the provider cost separately from the configurable owner fee while customers see one total platform fee.

The local-bank picker is enabled for all five corridors. It queries Afriex's
`BANK_ACCOUNT` institution endpoint for the selected country and requires the
recipient to choose a returned institution code. The app does not maintain a
static bank directory or accept a manually guessed local-bank code; the backend
fetches and validates the code again before it creates a provider payment method.

## Stripe Card-Funded Collection

- `STRIPE_CARD_COLLECTION_COUNTRIES=STRIPE` removes the previous application-level US issuer-country allowlist.
- The backend records the issuing country returned by the saved Stripe payment method, but Stripe remains authoritative for card acceptance, supported currencies, fraud controls, authentication, and authorization.
- `STRIPE_REMITTANCE_COLLECTION_APPROVED=true` is enabled only because Stripe has approved the disclosed card-funded Afriex transfer use case. If Stripe changes that approval, this flag must be set back to `false` before further card-funded payouts.

## USD SWIFT Payouts

- Provider charge: 0.25%.
- FX quote: real time from Afriex.
- Expected settlement: 3-5 working days.
- Correspondent and intermediary banks can reduce the final amount received. The receipt must state that delivery is complete only after provider settlement.
- Required beneficiary data remains recipient email, address, valid BIC/SWIFT code, and an invoice.

## Business Balance Funding

- Afriex business balance is funded by USD, GBP, or EUR sent to the designated Afriex bank account.
- Afriex applies the agreed FX rate and credits the corresponding balance.
- A card processor can settle funds only where it has explicitly approved third-party payments to Afriex.
- SoftSolutions stores only provider mirrors and settlement/revenue ledgers. It does not maintain customer stored-value balances.
