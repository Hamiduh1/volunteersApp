# Email To Afriex - Production UAT Submission

**Subject:** SoftSolutions sandbox UAT submission and production access request

Hello Afriex Team,

We have completed sandbox UAT for our initial direct-payout integration and are
ready for your review. Our model is transaction-only: SoftSolutions does not
hold an end-customer stored balance. Afriex is used for the final payout from
our business account, while card/bank collection remains separate.

Our production request covers the tested payout routes below:

- Mobile money: Benin, Botswana, Cameroon, Republic of the Congo, Cote d'Ivoire,
  Ethiopia, Ghana, Gambia, Guinea, Kenya, Madagascar, Malawi, Mozambique,
  Rwanda, Senegal, Sierra Leone, Tanzania, Uganda, and Zambia, using the
  documented supported networks for each country
- Bank payouts: Nigeria, Ghana, Kenya, South Africa, and Egypt. Nigeria and
  Ghana have completed sandbox payout evidence in the attached UAT; for Kenya,
  South Africa, and Egypt, please confirm the live institution entitlement and
  any additional sandbox evidence you require before launch.

The attached UAT submission documents customer provisioning, institution and
recipient verification, live-rate quoting, business-balance reconciliation,
payout state handling, webhook processing, idempotency, and polling fallback.
We have intentionally excluded SWIFT, collections, virtual accounts, and other
untested rails from this request.

Please review the attached UAT and let us know the remaining production
onboarding steps. In particular, please confirm the enabled live permissions,
production webhook public key/configuration, any KYC or limits that apply, and
whether any listed country/network needs a separate production approval.

We can provide redacted sandbox transaction identifiers and timestamps through a
secure channel if needed.

Kind regards,

SoftSolutions Team
