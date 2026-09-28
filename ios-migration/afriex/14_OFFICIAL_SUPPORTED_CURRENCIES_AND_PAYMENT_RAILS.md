# Afriex Official Supported Currencies And Payment Rails

Date captured: 2026-07-18

Source URL: https://docs.afriex.com/guides/supported-currencies

This file mirrors the official Afriex Business API supported-currencies page in a repo-friendly format. Use it to separate collection/deposit rails from payout rails. Stripe card and bank collection remains separate from Afriex mobile-money collection.

## Rail Reference

| Rail | API channel | Use |
|------|-------------|-----|
| Bank Account | BANK_ACCOUNT | Local bank account transfer |
| Virtual Account | VIRTUAL_BANK_ACCOUNT | System-generated account number for inbound deposits |
| Pool Account | POOL_ACCOUNT | Shared pool account for multiple users |
| Mobile Money | MOBILE_MONEY | Mobile-money wallets such as M-Pesa, MTN MoMo, Airtel |
| SWIFT | SWIFT | International SWIFT wire transfer |
| Interac | INTERAC | Canada Interac e-Transfer |
| UPI | UPI | India Unified Payments Interface |
| WeChat Pay | WE_CHAT | China WeChat Pay |
| Alipay | ALIPAY | China Alipay |
| Crypto | CRYPTO | USDC / USDT crypto wallet |
| Paybill / Till | PAYBILL_TILL | Kenya M-Pesa Paybill or Till |

## Africa

| Country | Currency | Deposit rails | Payout rails |
|---------|----------|---------------|--------------|
| Benin | XOF | Mobile Money | Mobile Money |
| Botswana | BWP | - | Mobile Money |
| Burkina Faso | XOF | Mobile Money coming soon | Mobile Money |
| Cameroon | XAF | Mobile Money | Bank Account, Mobile Money |
| Central African Republic | XAF | - | Mobile Money |
| Republic of the Congo | XAF | Mobile Money coming soon | Mobile Money |
| Cote d'Ivoire | XOF | Mobile Money | Bank Account, Mobile Money |
| DR Congo | CDF | - | Mobile Money |
| Egypt | EGP | - | Bank Account, Mobile Money |
| Ethiopia | ETB | Mobile Money | Bank Account, Mobile Money |
| Gabon | XAF | Mobile Money coming soon | Mobile Money |
| Gambia | GMD | - | Mobile Money |
| Ghana | GHS | Mobile Money coming soon, Virtual Account coming soon | Bank Account, Mobile Money |
| Guinea | GNF | - | Mobile Money |
| Guinea-Bissau | XOF | - | Mobile Money |
| Kenya | KES | Mobile Money, Virtual Account | Bank Account, Mobile Money, Paybill / Till |
| Madagascar | MGA | - | Mobile Money |
| Malawi | MWK | Mobile Money coming soon | Mobile Money |
| Mali | XOF | - | Mobile Money |
| Morocco | MAD | - | Mobile Money |
| Mozambique | MZN | Mobile Money coming soon | Mobile Money |
| Nigeria | NGN | Virtual Account | Bank Account |
| Rwanda | RWF | Mobile Money coming soon | Bank Account, Mobile Money |
| Senegal | XOF | - | Bank Account, Mobile Money |
| Sierra Leone | SLE | Mobile Money coming soon | Mobile Money |
| South Africa | ZAR | - | Bank Account |
| South Sudan | SSP | - | Mobile Money |
| Tanzania | TZS | Mobile Money | Mobile Money |
| Togo | XOF | - | Mobile Money |
| Uganda | UGX | Mobile Money | Bank Account, Mobile Money |
| Zambia | ZMW | Mobile Money coming soon | Mobile Money |

## Americas

| Country | Currency | Deposit rails | Payout rails |
|---------|----------|---------------|--------------|
| Canada | CAD | Interac coming soon | Interac coming soon |
| United States | USD | Virtual Account | Bank Account, SWIFT |

## Europe

| Country | Currency | Deposit rails | Payout rails |
|---------|----------|---------------|--------------|
| Austria | EUR | Virtual Account coming soon | Bank Account |
| Belgium | EUR | Virtual Account coming soon | Bank Account |
| Bulgaria | EUR | Virtual Account coming soon | Bank Account |
| Croatia | EUR | Virtual Account coming soon | Bank Account |
| Cyprus | EUR | Virtual Account coming soon | Bank Account |
| Czech Republic | EUR | Virtual Account coming soon | Bank Account |
| Denmark | EUR | Virtual Account coming soon | Bank Account |
| Estonia | EUR | Virtual Account coming soon | Bank Account |
| Finland | EUR | Virtual Account coming soon | Bank Account |
| France | EUR | Virtual Account coming soon | Bank Account |
| Germany | EUR | Virtual Account coming soon | Bank Account |
| Greece | EUR | Virtual Account coming soon | Bank Account |
| Hungary | EUR | Virtual Account coming soon | Bank Account |
| Ireland | EUR | Virtual Account coming soon | Bank Account |
| Italy | EUR | Virtual Account coming soon | Bank Account |
| Latvia | EUR | Virtual Account coming soon | Bank Account |
| Lithuania | EUR | Virtual Account coming soon | Bank Account |
| Luxembourg | EUR | Virtual Account coming soon | Bank Account |
| Malta | EUR | Virtual Account coming soon | Bank Account |
| Netherlands | EUR | Virtual Account coming soon | Bank Account |
| Norway | EUR | Virtual Account coming soon | Bank Account |
| Poland | EUR | Virtual Account coming soon | Bank Account |
| Portugal | EUR | Virtual Account coming soon | Bank Account |
| Romania | EUR | Virtual Account coming soon | Bank Account |
| Slovakia | EUR | Virtual Account coming soon | Bank Account |
| Slovenia | EUR | Virtual Account coming soon | Bank Account |
| Spain | EUR | Virtual Account coming soon | Bank Account |
| Sweden | EUR | Virtual Account coming soon | Bank Account |
| Ukraine | EUR | Virtual Account coming soon | Bank Account |
| United Kingdom | GBP | Virtual Account coming soon | Bank Account |

EUR bank payouts use SEPA and require a valid IBAN. GBP payouts use Faster Payments.

## Asia And Pacific

| Country | Currency | Deposit rails | Payout rails |
|---------|----------|---------------|--------------|
| China | CNY | - | Bank Account, WeChat Pay, Alipay |
| India | INR | - | Bank Account, UPI |
| Pakistan | PKR | - | Bank Account, Mobile Money |

## Digital Assets

| Asset | Supported countries | Deposit rails | Payout rails |
|-------|---------------------|---------------|--------------|
| USDC | 100+ countries globally | Crypto | - |
| USDT | 100+ countries globally | Crypto | - |

## Mobile-Money Deposit Routing

Live Afriex mobile-money deposit countries:

```dotenv
AFRIEX_MOBILE_MONEY_DEPOSIT_COUNTRIES=BJ,CM,CI,ET,KE,TZ,UG
```

Afriex mobile-money deposit countries listed as coming soon:

```dotenv
AFRIEX_MOBILE_MONEY_DEPOSIT_PAUSED_COUNTRIES=BF,CG,GA,GH,MW,MZ,RW,SL,ZM
AFRIEX_MOBILE_MONEY_DEPOSIT_UAT_COUNTRIES=
```

Countries where mobile-money collection is not currently published are shown as **Coming soon** in the client; they are not sent to the collection API:

```text
BW,CF,CD,EG,GM,GN,GW,MG,ML,MA,SN,SS,TG
```

## Payout Route Routing

Live Afriex mobile-money payout countries:

```dotenv
AFRIEX_MOBILE_MONEY_PAYOUT_COUNTRIES=BJ,BW,CM,CG,CI,EG,ET,GA,GM,GH,GN,GW,KE,MG,MW,MZ,PK,RW,SN,SL,TZ,UG,ZM
```

Official Afriex bank payout countries listed in the public docs:

```dotenv
AFRIEX_BANK_PAYOUT_COUNTRIES=US,AT,BE,BG,CM,CN,HR,CY,CZ,CI,DK,EG,EE,ET,FI,FR,DE,GH,GR,HU,IN,IE,IT,KE,LV,LT,LU,MT,NL,NG,NO,PK,PL,PT,RO,RW,SN,SK,SI,ZA,ES,SE,UA,UG,GB
```

Afriex USD `SWIFT` payout coverage reference:

```dotenv
AFRIEX_SWIFT_PAYOUT_COUNTRIES=DZ,BJ,BW,BF,CM,CF,CG,CI,CD,EG,ET,GA,GM,GH,GN,GW,KE,MG,MW,ML,MA,MZ,NA,NE,NG,RW,SN,SL,ZA,SS,TZ,TG,TN,UG,ZM,ZW,AR,BR,CA,CL,CO,HT,MX,PE,US,UY,AT,BE,BG,HR,CY,CZ,DK,EE,FI,FR,DE,GI,GR,HU,IE,IT,LV,LI,LT,LU,MT,NL,NO,PL,PT,RO,RU,SK,SI,ES,SE,CH,UA,GB,AU,BD,CN,HK,ID,IN,JP,KR,KW,MY,NZ,PH,PK,QA,SA,SG,TH,TR,AE,VN
```

SWIFT coverage by region:

| Region | Countries |
|--------|-----------|
| Africa | Algeria, Benin, Botswana, Burkina Faso, Cameroon, Central African Republic, Republic of the Congo, Cote d'Ivoire, DR Congo, Egypt, Ethiopia, Gabon, Gambia, Ghana, Guinea, Guinea-Bissau, Kenya, Madagascar, Malawi, Mali, Morocco, Mozambique, Namibia, Niger, Nigeria, Rwanda, Senegal, Sierra Leone, South Africa, South Sudan, Tanzania, Togo, Tunisia, Uganda, Zambia, Zimbabwe |
| Americas | Argentina, Brazil, Canada, Chile, Colombia, Haiti, Mexico, Peru, United States, Uruguay |
| Europe | Austria, Belgium, Bulgaria, Croatia, Cyprus, Czech Republic, Denmark, Estonia, Finland, France, Germany, Gibraltar, Greece, Hungary, Ireland, Italy, Latvia, Liechtenstein, Lithuania, Luxembourg, Malta, Netherlands, Norway, Poland, Portugal, Romania, Russia, Slovakia, Slovenia, Spain, Sweden, Switzerland, Ukraine, United Kingdom |
| Asia And Pacific | Australia, Bangladesh, China, Hong Kong, Indonesia, India, Japan, South Korea, Kuwait, Malaysia, New Zealand, Philippines, Pakistan, Qatar, Saudi Arabia, Singapore, Thailand, Turkey, UAE, Vietnam |

Current VolunteersApp implementation:

- Bank Account destination countries use the broader `AFRIEX_BANK_PAYOUT_COUNTRIES` list above.
- US bank recipients require a routing number.
- Non-US bank recipients require a SWIFT/BIC code unless the selected institution list returns a provider-specific code.
- The `/payment-method/institution` endpoint is an optional helper list, not the bank payout allowlist.
- USD SWIFT-100 coverage is configured for production through the separate `SWIFT` channel. Afriex confirmed a 0.25% SWIFT charge, real-time FX quote, and a 3-5 working-day settlement target. Recipient email, recipient address, bank address, SWIFT/BIC code, and a transaction invoice are required. The app collects the first four recipient details; the backend generates the required invoice securely when it submits the transfer.
- Treat the public country list as eligibility, not a guarantee of a local rail, local-currency delivery, or a completed corridor UAT. Confirm the available institution and obtain a first controlled transfer result for each new corridor.

Keep payout route support separate from mobile-money deposit support. A sender may fund through Afriex mobile-money collection only when the funding/source country is in `AFRIEX_MOBILE_MONEY_DEPOSIT_COUNTRIES`; the recipient can then be paid out through `AFRIEX_MOBILE_MONEY_PAYOUT_COUNTRIES` or `AFRIEX_BANK_PAYOUT_COUNTRIES` depending on the selected destination route.

Do not expose non-implemented Afriex route types until payload support is wired and tested. Canada Interac is still coming soon in the official document. China WeChat/Alipay and India UPI require route-specific UI and provider payloads, so this app currently exposes China/India through `BANK_ACCOUNT` only.

Bank or card collection should remain on Stripe where supported by Stripe and by the product flow. Do not route Stripe card/bank funding into Afriex mobile-money deposit APIs.

## Stripe Card Collection To Afriex Payout

Stripe card collection is a source/funding rail, not an Afriex deposit rail. A sender can use a saved Stripe card, including an African-issued debit card where Stripe accepts the card, to fund a remittance. The app must wait for Stripe `PaymentIntent` success before queueing the Afriex payout.

```dotenv
STRIPE_CARD_COLLECTION_COUNTRIES=ALL
```

The valid route chain is:

```text
Stripe card/debit-card collection -> confirmed Stripe success -> Afriex mobile-money or bank payout
```

Do not use `AFRIEX_MOBILE_MONEY_DEPOSIT_COUNTRIES` to decide whether Stripe cards can be collected. That Afriex list applies only to mobile-money cash-in collection.

`ALL` means the app does not pre-block card source countries. Stripe remains the runtime authority for card eligibility, currency, SCA/3DS, issuer declines, Radar, and network rules. Use an explicit ISO2 list only if SoftSolutions later needs a narrower compliance or risk allowlist.

## Notes For VolunteersApp

Afriex public rail support and SoftSolutions business-account enablement can differ. If Afriex docs list a payout rail but the business API returns processor or endpoint errors, keep the route paused until Afriex confirms it is enabled for the SoftSolutions account.

The current send-money model remains: Stripe collects from saved card/bank funding methods where allowed, and Afriex handles supported payout delivery. Afriex mobile-money deposit support should only be used for explicit mobile-money collection flows.
