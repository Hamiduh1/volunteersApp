# Android handoff — Send Money second-eye (MM pending + rails)

## Transfer ID and receipt follow-up

The Android copy in this workspace discards the `payoutRequestId` returned by `initiateTransfer` and reports a success message instead. Check the active Android repository: retain the non-empty app payout request ID from both `initiateTransfer` and `sendToAppUser`, associate it with the reviewed transfer, and use it for `getWalletTransferReceipt` and `pollAfriexTransactionStatus`. A mobile-money-funded send initially returns the collection request ID; keep it as the customer reference while the server follows its linked delivery request. Do not substitute a provider transaction ID or a client-generated ID.

If a submission returns no ID or its response is lost, treat the outcome as uncertain and direct the customer to Activity or support before sending again. Show pending or in-progress until delivery is confirmed. Test app restart and delayed collection/delivery as well as a missing response; confirm the transfer can actually be recovered from Activity in the deployed version.

The Functions receipt mapping correction in this workspace is local and requires inclusion in the separately managed Functions deployment.

Backend shipped Nov 2026. Deploy functions from the Android `.env` machine (not the Mac). Full notes: `SEND_MONEY_SECOND_EYE.md`.

## What changed server-side

1. **MM name-lookup unavailable (non-NG/GH) → route verified**  
   Afriex name enquiry is **NG/GH only**. For other MM countries, resolve returns 400 “account name lookup is not available”. That is **not** an outage: save as verified route with customer-confirmed name (`VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED`, `accountRouteVerified: true`), matching local-bank parity. Do not treat those recipients as pending.

1b. **MM resolve outage + sender confirmation (non-NG/GH) → sendable**  
   When Afriex resolve is down outside NG/GH and the sender confirms details, save with  
   `providerRouteValidation: AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED` and  
   `accountRouteVerified: true`. Quote/Send stay allowed; payout still validates.  
   **Do not** treat this marker as pending. NG/GH stay pending until name enquiry succeeds.

2. **True MM resolve outage (NG/GH, or no confirmation) → pending, not verified**  
   When Afriex resolve is actually unavailable and customer confirmation is not accepted, recipients may be saved with:
   - `isVerified: false`
   - `accountRouteVerified: false`
   - `verificationStatus: PENDING_AFRIEX_ROUTE_RESOLUTION`
   - `providerRouteValidation: PENDING_AFRIEX_PAYOUT_VALIDATION`  

   Quote/send **reject** these until a successful resolve / Check again.

3. **Transfer verification** rejects true resolve outages for **all** MM countries (not only NG/GH).

4. **Production rail flags** are documented in `.env.example`. Live quotes fail closed without them.

## Android must implement

### P0 — UI / routing for pending MM recipients

1. Treat a beneficiary as **not ready to send** when any of:
   - `isVerified != true`
   - `accountRouteVerified != true`
   - `providerRouteValidation == PENDING_AFRIEX_PAYOUT_VALIDATION`
   - `verificationStatus` in `PENDING_AFRIEX_ROUTE_RESOLUTION`, `PENDING_PROVIDER_VERIFICATION`

2. **Do not** offer Quote / Send for pending MM recipients. Show copy like:  
   “This mobile money recipient is pending provider confirmation. Try again when Afriex is available.”

3. After save/verify, read **server** fields from the callable response / Firestore — do not force `isVerified = true` client-side when resolve was pending.

4. Offer a **Retry verification / Refresh recipient** action that re-calls the existing verify/refresh callable so a later successful resolve can promote the draft to verified.

### P0 — App User receive MM (Payment Methods)

5. Same pending rules for receive routes: if `appUserReceiveRouteVerified != true` or `accountRouteVerified != true`, do not present the method as ready to receive. Align with existing iOS pending handling after OTP + resolve outage.

### P1 — Deploy / env (ops on Android machine)

6. Confirm on the **deployed** Functions revision (not only local `.env`):

```bash
# Examples — set true + country lists only after Afriex MSA approval
AFRIEX_MOBILE_MONEY_PAYOUTS_PRODUCTION_ENABLED=true
AFRIEX_MOBILE_MONEY_PAYOUT_PRODUCTION_COUNTRIES=NG,GH,...   # approved list
AFRIEX_MOBILE_MONEY_COLLECTIONS_PRODUCTION_ENABLED=...
AFRIEX_MOBILE_MONEY_COLLECTION_PRODUCTION_COUNTRIES=...
AFRIEX_LOCAL_BANK_PAYOUTS_PRODUCTION_ENABLED=...
AFRIEX_LOCAL_BANK_PRODUCTION_COUNTRIES=...
AFRIEX_SWIFT_PAYOUTS_PRODUCTION_ENABLED=false              # until SWIFT UAT sign-off
```

7. Deploy functions after pull:

```bash
cd my-firebase-project/my-firebase-functions
npm test   # includes MM pending safety tests
npm run build
# from project root with .env:
firebase deploy --only functions
```

### P1 — Bank / SWIFT / App User client parity (Nov 2026 crosscheck)

11. **Local bank country picker** must trust the server bank allowlist as-is (including empty). Do **not** expand an empty server list into a full institution catalog, and do **not** inject United States unless the server list includes it. Hide **China** from local-bank add (incomplete phone + government ID fields); SWIFT may still apply when allowed.
12. **SWIFT picker is independent** of local-bank countries — do not filter SWIFT options down to “countries without local bank.”
13. **App User sends** must call the `sendToAppUser` callable with `destinationRoute=APP_USER` / `sendLane=APP_USER` (not `initiateTransfer`). Server rejects App User on `initiateTransfer`.
14. **App User receive-route country** comes only from the verified method’s `country` / `countryCode` — never the recipient profile fallback.

### P2 — Do not regress

15. Never unlock send from a soft “catalog confirmed” client flag while `accountRouteVerified` is false.  
16. Keep rails independent (MM / bank / SWIFT / App User).  
17. Card consent (`offSessionConsentAccepted` + version `2026-11-17.v1`) still required — see `PAYMENT_RELEASE_BLOCKERS.md`.
18. Live bank/SWIFT execution no longer requires `AFRIEX_BANK_SWIFT_PAYOUTS_ENABLED`; production uses `AFRIEX_LOCAL_BANK_*` / `AFRIEX_SWIFT_*` rails (master flag remains sandbox/UAT only).
19. **Bank Add Recipient → Resolve SWIFT/BIC** calls `resolveAfriexInstitutionCode`. If Afriex returns `AUTHENTICATION_ERROR` / “Invalid authorization header”, iOS used to show “Direct transfer setup is temporarily unavailable…”. That means the **deployed live API key/host is wrong or missing**, not a bad BIC. Redeploy with `AFRIEX_ENV=live` + `AFRIEX_LIVE_API_KEY=sk_live_…` + `AFRIEX_LIVE_API_BASE_URL=https://api.afriex.com`. Also ensure BIC country (chars 5–6) matches the selected recipient country.
19b. **Mobile money payout create** must send `accountNumber` as MSISDN **digits only** (e.g. `256774150970`), never `+256…`. Afriex returns `INVALID_BUSINESS_PAYMENT_METHOD_REQUEST` / “Account number must not start with +” otherwise (seen on Namusisi Fatumah / payout `GjM39LN77rYHXDnEHAHp`). Card funding was refunded after that decline.
20. **Afriex must be live production for customer Send Money.** On the deploy machine `.env` require:
    - `AFRIEX_ENV=live`
    - `AFRIEX_LIVE_MODE=transaction_only`
    - `AFRIEX_LIVE_API_KEY=sk_live_…`
    - `AFRIEX_LIVE_API_BASE_URL=https://api.afriex.com`
    - Do **not** set `AFRIEX_ALLOW_SANDBOX_TRANSFERS=1` in production.
    - Retained `AFRIEX_API_BASE_URL` / `AFRIEX_API_KEY` sandbox aliases must not win; live key/mode are authoritative.
    - After deploy: Owner → Afriex diagnostics `isSandbox=false`, host `api.afriex.com`. Verify the rate against Afriex's production response; a value near 3496 alone does not identify sandbox (production returned 3496.5 on 2026-11-25).
    - Quotes now stamp `afriexEnvironment` / `afriexApiHost` / `fxRateSource` (`AFRIEX_PRODUCTION_RATE` vs `AFRIEX_SANDBOX_RATE`).
    - Funding lock: prior sandbox attempts must not hard-block new sends (`CLEAR_SANDBOX_OR_STALE_FUNDING_LOCK`). Redeploy this revision if customers still see “previous external funding… reconciled”.

## Quick tests (Android)

- [ ] Save MM recipient during simulated Afriex resolve 500 → UI shows pending; Quote/Send disabled  
- [ ] After resolve recovers + refresh → verified; Quote/Send enabled  
- [ ] Pending MM cannot start a funded send  
- [ ] Production without rail flags → friendly fail-closed message (not a crash)
