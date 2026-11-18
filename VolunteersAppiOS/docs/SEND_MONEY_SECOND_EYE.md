# Send Money second-eye follow-up

Date: Nov 2026.

## P1 — MM verified during resolve outage — fixed

Previously, `verifyBeneficiaryForServerSave` / refresh / `applyApprovedBeneficiaryVerification` could persist `isVerified: true` when `accountRouteVerified` was false (Afriex resolve outage). Non–name-enquiry corridors could also pass `hasServerIssuedBeneficiaryProof` while pending.

**Now:**
- Outage saves use `isVerified: false`, `verificationStatus: PENDING_AFRIEX_ROUTE_RESOLUTION`, `providerRouteValidation: PENDING_AFRIEX_PAYOUT_VALIDATION`
- Transfer/send verification rejects resolve outages for **all** MM countries
- Registration may still save a **pending** draft; quote/send stay blocked until a successful resolve
- Shared helper: `transferRecipientSafety.ts` (+ `npm test`)

## P1 — Live rail flags — documented (ops verify on deploy)

Code already fails closed without production enablement. `.env.example` now lists:

| Flag | Purpose |
| --- | --- |
| `AFRIEX_MOBILE_MONEY_PAYOUTS_PRODUCTION_ENABLED` + `…_PAYOUT_PRODUCTION_COUNTRIES` | Live MM payouts |
| `AFRIEX_MOBILE_MONEY_COLLECTIONS_PRODUCTION_ENABLED` + `…_COLLECTION_PRODUCTION_COUNTRIES` | Live MM collections |
| `AFRIEX_LOCAL_BANK_PAYOUTS_PRODUCTION_ENABLED` + `AFRIEX_LOCAL_BANK_PRODUCTION_COUNTRIES` | Live local bank |
| `AFRIEX_SWIFT_PAYOUTS_PRODUCTION_ENABLED` (+ optional country list) | Live SWIFT |
| `AFRIEX_BANK_SWIFT_PAYOUTS_ENABLED` | Sandbox/UAT bank+SWIFT gate only |

**Before release:** confirm these exist on the **deployed** Functions revision (Secret Manager / runtime env), not only in a local `.env`.

## P2 — Automated transfer tests — started

`npm test` in `my-firebase-functions` covers MM pending/outage decision helpers. Still recommended later: recipient-changed-after-quote, duplicate taps, webhook ordering, failed delivery/refund, bank/SWIFT required fields (emulator or integration suite).

## Verified controls (unchanged)

Independent rails, server-bound quotes, MM funding ≠ bank/SWIFT delivery, server-reloaded bank/SWIFT recipients, fee separation, webhook+reconciler finality, Stripe refund (no app-wallet credit), Firestore custody write blocks.
