# Confirmed Payout Commercials And Networks

Date captured: 2026-07-25

Source: Afriex commercial and network list supplied by SoftSolutions.

This is the current runtime source for the **Mobile Money** send-money lane. The listed dollar amounts are Afriex provider costs, not the customer-facing fee. The customer sees one total transfer fee; the owner can add a separate corridor top-up in Fee Settings.

## Mobile Money Payouts

| ISO2 | Country | Currency | Supported networks | Afriex cost (USD) |
|---|---|---|---|---:|
| GH | Ghana | GHS | Airtel, MTN | 0.70 |
| KE | Kenya | KES | M-Pesa (Safaricom), Airtel | 0.75 |
| RW | Rwanda | RWF | Airtel, MTN | 0.15 |
| CM | Cameroon | XAF | MTN, Orange | 1.63 |
| CI | Cote d'Ivoire | XOF | MTN, Orange, Moov, Wave | 1.20 |
| SN | Senegal | XOF | Orange, Wave, FreeMoney | 1.20 |
| GM | Gambia | GMD | Africell | 1.20 |
| GN | Guinea (Conakry) | GNF | Orange, MTN | 1.80 |
| MG | Madagascar | MGA | Mvola, Airtel, Orange | 1.95 |
| MW | Malawi | MWK | Airtel, TNM | 1.35 |
| MZ | Mozambique | MZN | Vodacom | 1.65 |
| SL | Sierra Leone | SLE | Orange, Africell | 1.20 |
| TZ | Tanzania | TZS | Airtel, Tigo, Vodacom | 1.80 |
| UG | Uganda | UGX | Airtel, MTN | 0.75 |
| ZM | Zambia | ZMW | Airtel, MTN | 1.65 |
| BW | Botswana | BWP | Mascom | 1.50 |
| BJ | Benin | XOF | Moov, MTN | 1.80 |
| CG | Republic of the Congo (Brazzaville) | XAF | MTN, Airtel | 1.80 |
| ET | Ethiopia | ETB | Telebirr, M-Pesa | 1.20 |

**CG** is Republic of the Congo (Brazzaville, dial code **+242**), not **CD** Democratic Republic of the Congo / DRC.

## Bank Payout Commercials

| ISO2 | Country | Afriex cost (USD) |
|---|---|---:|
| NG | Nigeria | 0.20 |
| GH | Ghana | 1.40 |
| KE | Kenya | 0.25 |
| ZA | South Africa | 1.20 |
| EG | Egypt | 1.60 |

Egypt is therefore a bank-payout fee route in the owner dashboard. It is not exposed as a current mobile-money payout corridor.

## Runtime Rules

- **AFRIEX_MOBILE_MONEY_PAYOUT_COUNTRIES** contains only the 19 ISO2 countries in the first table.
- Pakistan is not a mobile-money payout country and must not appear in the Mobile Money picker. It can remain in separate bank/SWIFT country metadata where Afriex documents those rails.
- The app uses the Afriex institution lookup before creating a payout payment method. The curated network list is a UI/validation guide; the returned institution code remains the authoritative submission value.
- Provider fees are saved separately from owner top-ups and FX margin. Do not book provider cost as platform revenue.
