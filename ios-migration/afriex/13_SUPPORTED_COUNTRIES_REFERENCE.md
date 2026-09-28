# Afriex Supported Countries Reference

Date captured: 2026-07-17

Source: Afriex support reply shared by SoftSolutions. This file is the route reference for VolunteersApp mobile-money and bank-account payout rollout.

See [14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md](./14_OFFICIAL_SUPPORTED_CURRENCIES_AND_PAYMENT_RAILS.md) for the official Afriex docs snapshot. This file preserves the SoftSolutions business-account rollout gate, including routes paused until Afriex confirms they are enabled for the account.

> **Current runtime source:** use [17_CONFIRMED_PAYOUT_COMMERCIALS_AND_NETWORKS.md](./17_CONFIRMED_PAYOUT_COMMERCIALS_AND_NETWORKS.md) for the 2026-07-25 commercial mobile-money allowlist and network labels. It supersedes the older live mobile-money list below where the two documents differ; it does not remove broader bank or SWIFT coverage.

## Routing Summary

Live mobile-money payout countries:

| ISO2 | Country | Currency |
|------|---------|----------|
| BJ | Benin | XOF |
| BW | Botswana | BWP |
| CM | Cameroon | XAF |
| CG | Republic of the Congo | XAF |
| CI | Cote d'Ivoire | XOF |
| EG | Egypt | EGP |
| ET | Ethiopia | ETB |
| GA | Gabon | XAF |
| GM | Gambia | GMD |
| GH | Ghana | GHS |
| GN | Guinea | GNF |
| GW | Guinea-Bissau | XOF |
| KE | Kenya | KES |
| MG | Madagascar | MGA |
| MW | Malawi | MWK |
| MZ | Mozambique | MZN |
| RW | Rwanda | RWF |
| SN | Senegal | XOF |
| SL | Sierra Leone | SLE |
| TZ | Tanzania | TZS |
| UG | Uganda | UGX |
| ZM | Zambia | ZMW |

Mobile-money payout coming soon:

| ISO2 | Country | Currency |
|------|---------|----------|
| BF | Burkina Faso | XOF |
| CF | Central African Republic | XAF |
| CD | DR Congo | CDF |
| ML | Mali | XOF |
| MA | Morocco | MAD |
| SS | South Sudan | SSP |
| TG | Togo | XOF |

Bank-account payout supported by Afriex:

| ISO2 | Country | Currency |
|------|---------|----------|
| CM | Cameroon | XAF |
| CI | Cote d'Ivoire | XOF |
| EG | Egypt | EGP |
| ET | Ethiopia | ETB |
| GH | Ghana | GHS |
| KE | Kenya | KES |
| NG | Nigeria | NGN |
| RW | Rwanda | RWF |
| SN | Senegal | XOF |
| ZA | South Africa | ZAR |
| UG | Uganda | UGX |

Nigeria and South Africa are bank-account payout only in this Afriex reference. They should not be enabled as mobile-money payout corridors.

## Full Africa Table

| Country | Currency | Deposit Rails | Payout Rails | VolunteersApp status |
|---------|----------|---------------|--------------|----------------------|
| Benin | XOF | Mobile Money | Mobile Money | Mobile money live |
| Botswana | BWP | - | Mobile Money | Mobile money live |
| Burkina Faso | XOF | Mobile Money coming soon | Mobile Money coming soon | Coming soon |
| Cameroon | XAF | Mobile Money | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Central African Republic | XAF | - | Mobile Money coming soon | Coming soon |
| Republic of the Congo | XAF | Mobile Money coming soon | Mobile Money | Mobile money live |
| Cote d'Ivoire | XOF | Mobile Money | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| DR Congo | CDF | - | Mobile Money coming soon | Coming soon |
| Egypt | EGP | - | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Ethiopia | ETB | Mobile Money | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Gabon | XAF | Mobile Money coming soon | Mobile Money | Mobile money live |
| Gambia | GMD | - | Mobile Money | Mobile money live |
| Ghana | GHS | Mobile Money coming soon, Virtual Account coming soon | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Guinea | GNF | - | Mobile Money | Mobile money live |
| Guinea-Bissau | XOF | - | Mobile Money | Mobile money live |
| Kenya | KES | Mobile Money, Virtual Account | Bank Account, Mobile Money, Paybill / Till | Mobile money live; bank supported by Afriex |
| Madagascar | MGA | - | Mobile Money | Mobile money live |
| Malawi | MWK | Mobile Money coming soon | Mobile Money | Mobile money live |
| Mali | XOF | - | Mobile Money coming soon | Coming soon |
| Morocco | MAD | - | Mobile Money coming soon | Coming soon |
| Mozambique | MZN | Mobile Money coming soon | Mobile Money | Mobile money live |
| Nigeria | NGN | Virtual Account | Bank Account | Bank payout only |
| Rwanda | RWF | Mobile Money coming soon | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Senegal | XOF | - | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Sierra Leone | SLE | Mobile Money coming soon | Mobile Money | Mobile money live |
| South Africa | ZAR | - | Bank Account | Bank payout only |
| South Sudan | SSP | - | Mobile Money coming soon | Coming soon |
| Tanzania | TZS | Mobile Money | Mobile Money | Mobile money live |
| Togo | XOF | - | Mobile Money coming soon | Coming soon |
| Uganda | UGX | Mobile Money | Bank Account, Mobile Money | Mobile money live; bank supported by Afriex |
| Zambia | ZMW | Mobile Money coming soon | Mobile Money | Mobile money live |

## Runtime Values

Use these values for mobile-money payout gating:

```dotenv
AFRIEX_SUPPORTED_COUNTRIES=BJ,BW,CM,CG,CI,EG,ET,GA,GM,GH,GN,GW,KE,MG,MW,MZ,RW,SN,SL,TZ,UG,ZM
AFRIEX_PAYOUT_PAUSED_COUNTRIES=BF,CF,CD,ML,MA,SS,TG
AFRIEX_PAYOUT_UAT_COUNTRIES=
```

Keep bank-account payout controlled separately from mobile-money payout. The current bank payout phase has commercials for Nigeria, Ghana, Kenya, South Africa, and Egypt; expand additional Afriex bank countries only after fee/commercial confirmation.
