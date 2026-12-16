# US Afriex-funded mobile-money remittances

Status: **preparation only; not connected or enabled**. The existing Stripe
funding path remains active. Do not create a live Afriex customer checkout for
this flow until the entire collection-to-payout path and its failure handling
are implemented and approved. Deploy shared Functions from the Android-owned
workspace after reconciling source and environment configuration.

## Customer checkout experiment

The debug iOS mobile-money screen can open a checkout for a selected saved
recipient through `createUsCardRemittanceSandboxCheckout`. The callable requires
App Check, a verified signed-in account with a US profile, a saved eligible
mobile-money recipient, and Afriex sandbox. It uses the configured test amount,
not the transfer amount or quote. It does not create a real remittance, move live
money, or launch a provider payout. A separate mock lets the signed-in user
simulate collection success/failure and delivery success/failure and displays a
simulated receipt. These button-controlled outcomes do not verify or depend on
Afriex checkout. The authenticated provider event is currently only recorded;
it does not establish settlement or release a payout. The mock receipt is not a
real transfer receipt and the simulation is not connected to production logic.
The callable must be deployed to the separate sandbox Functions project and the
debug iOS app must use that same project. It is unavailable in Release builds.

## Owner-only US card sandbox test

The local iOS owner dashboard offers **Test US card checkout** when the
provider mirror reports sandbox. It calls the existing
`createAfriexSandboxCheckoutSession` with `usCardTest: true`; the server
independently requires an authenticated owner, App Check, sandbox configuration,
and a US owner profile. This preset fixes currency to USD and channel to CARD.
The existing `AFRIEX_CHECKOUT_TEST_AMOUNT_MINOR` (defaults to 100) and HTTPS
`AFRIEX_CHECKOUT_REDIRECT_URL` must be configured for the sandbox deployment.
This is a checkout-only test: it does not initiate or simulate a remittance
payout, prove that funds can fund one, or move real money. Provider events are
currently retained only as reconciliation evidence.

The iOS button requires the updated callable deployed from the Android Functions
workspace, plus an updated iOS build. A live-configured Functions deployment
rejects this callable; do not point the live deployment at sandbox merely to
perform the test. Use a separate sandbox project or deployment.

Scope: US senders, USD collection, mobile-money payout. Afriex card is a hosted
checkout; a virtual bank account may support ACH/wire only if Afriex confirms
the account and scheme for this business. Saved Stripe payment methods cannot
be used as if they were Afriex payment credentials.

The local `afriexUsRemittanceCollection.ts` provides an isolated scope and
evidence-matching primitive and tests. It does not authenticate callers or
events, create sessions, release a payout, replace Stripe, verify provider
settlement, or establish that funds are available in the payout wallet.

Before wiring or switching the route:

1. Obtain Afriex's written production confirmation of eligible US collection
   methods and remittance use, payout-wallet funding/sweep, fees, settlement
   and return/dispute handling, and the binding FX/rate-change policy.
2. Define server-owned, durable transfer and collection records, server-validated
   US eligibility, recipient/quote binding, authenticated webhooks and provider
   transaction lookup. Reconcile event ID, reference, amount, currency, payer,
   collection status, and payout-wallet availability. Treat browser returns,
   duplicate events, mismatches and unknown results as non-authoritative.
3. Design an idempotent, recoverable collection-to-payout handoff, exactly one
   collection attempt and payout per transfer, with durable locks, reconciliation
   after crashes, and no Stripe retry after any uncertain Afriex collection.
4. Implement and test cancellation, refunds, ACH returns and card disputes,
   quote expiration or rate change after collection, and compliant customer
   disclosures and support procedures. Agree on rate-change handling before
   changing shared payout or refund logic.
5. Build iOS and Android checkout, return and receipt flows with authenticated
   status refresh. Keep the receipt pending until provider-confirmed delivery.
   Release by server-controlled scope only after sandbox and controlled live
   UAT, and verify the deployed Android Functions revision and configuration.
