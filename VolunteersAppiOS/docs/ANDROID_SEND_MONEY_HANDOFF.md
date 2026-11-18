# Android handoff — Send Money second-eye (MM pending + rails)

Backend shipped Nov 2026. Deploy functions from the Android `.env` machine (not the Mac). Full notes: `SEND_MONEY_SECOND_EYE.md`.

## What changed server-side

1. **MM resolve outage → pending, not verified**  
   When Afriex resolve is unavailable, recipients are saved with:
   - `isVerified: false`
   - `accountRouteVerified: false`
   - `verificationStatus: PENDING_AFRIEX_ROUTE_RESOLUTION`
   - `providerRouteValidation: PENDING_AFRIEX_PAYOUT_VALIDATION`  

   Quote/send **reject** these until a successful resolve. Registration may still save a draft.

2. **Transfer verification** rejects resolve outages for **all** MM countries (not only NG/GH).

3. **Production rail flags** are documented in `.env.example`. Live quotes fail closed without them.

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

### P2 — Do not regress

8. Never unlock send from a soft “catalog confirmed” client flag while `accountRouteVerified` is false.  
9. Keep rails independent (MM / bank / SWIFT / App User).  
10. Card consent (`offSessionConsentAccepted` + version `2026-11-17.v1`) still required — see `PAYMENT_RELEASE_BLOCKERS.md`.

## Quick tests (Android)

- [ ] Save MM recipient during simulated Afriex resolve 500 → UI shows pending; Quote/Send disabled  
- [ ] After resolve recovers + refresh → verified; Quote/Send enabled  
- [ ] Pending MM cannot start a funded send  
- [ ] Production without rail flags → friendly fail-closed message (not a crash)
