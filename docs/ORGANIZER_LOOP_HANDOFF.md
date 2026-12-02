# Organizer loop handoff (iOS ↔ Android)

Audit + harden pass: Nov 2026. Closes unverified self-grant of organizer + event posting. Aligns with employer enroll pattern.

## What changed (backend — deploy from Android `.env` machine)

1. **`enrollAsOrganizer` callable** (already existed; App Check + `assertAccountVerified`)  
   Sets `users.role/userType/userRole = organizer` and creates `organizers/{uid}`.

2. **Firestore rules** (`my-firebase-project/firestore.rules`)  
   - `organizers` **create: false** (Admin SDK / enroll only)  
   - `isOrganizer()` = verified account **and** `users.role == organizer` **and** `organizers/{uid}` exists  
   - Organizer profile **update** still allowed for owner when verified (wallet transfer fields remain server-only)

3. **Callables**  
   - `applyForEvent` and `deleteOrganizerEvent` now require `assertAccountVerified`

4. **iOS**  
   - No client `organizers` create at signup; enroll after verify/login via `enrollRoleCompanionIfNeeded`  
   - Profile setup enrolls if companion doc missing, then merges profile fields  
   - Event create refuses without `organizers/{uid}`; title/description/location validated  
   - `UserRoleResolver` no longer elevates from hosted-events / events ownership alone  
   - Paid events still require Stripe Seller earnings (`PAID_EVENTS` Connect destination)

## Earnings path (do not confuse with Send Money)

| Flow | Rail |
| --- | --- |
| Paid event tickets | Stripe Connect destination service `PAID_EVENTS` → Seller earnings payout |
| Marketplace / Garage | Stripe Connect (`MARKETPLACE` / `GARAGE_SALE`) |
| Send Money receive | Afriex MM / local bank (not event earnings) |
| Legacy organizer wallet transfer | **Disabled** server-side (`legacyWalletCustodyDisabledError`) |

Creating a paid event without Connect is blocked in the iOS composer. Applying to a paid event fails server-side if the organizer has no verified Connect destination for `PAID_EVENTS`.

## Android must implement

### P0 — security

1. **Shell verification gate** before organizer home (same as employer / auth handoff).

2. **Stop creating `organizers/{uid}` from the client**  
   - `OrganizerProfileViewModel` batch `set` on a missing doc will **PERMISSION_DENIED** after rules deploy  
   - After email/phone verify (and on login when `role == organizer`), call:

```kotlin
FunctionsClient.callMap(
  CallableFunction.ENROLL_AS_ORGANIZER,
  mapOf(
    "organizationName" to organizationName,
    "email" to email
  )
)
```

3. **`ENROLL_AS_ORGANIZER` / `enrollAsOrganizer`** is already in `FirebaseContract` — wire it from Login / EmailVerification / profile save when the companion doc is missing.

4. **Deploy** functions + rules together:

```bash
firebase deploy --only functions:applyForEvent,functions:deleteOrganizerEvent,functions:enrollAsOrganizer,firestore:rules
# or full functions + rules deploy
```

Until rules deploy, old clients can still self-create organizers. Until functions deploy, unverified users can still apply/delete via old callables.

### P1 — product parity

5. Event create: require `organizers/{uid}`; title 2–160; non-empty description/location; `eventFee`/`payment` ≥ 0 and equal.  
6. Paid events: block create/edit when Stripe Seller earnings lane is missing (same copy as iOS — MM receive ≠ event payout).  
7. Do not treat owned events / `hostedEvents` as proof of organizer role for shell routing.  
8. Prefer staying signed in after verify.

### P2

9. Organizer wallet UI transfers stay disabled; do not re-enable against legacy custody.  
10. Confirm profile image merge update works only after enroll (update, not create).

## Organizer loop (expected after deploy)

| Step | Behavior |
| --- | --- |
| Create account (organizer) | Auth + `users` with role organizer + org fields; **no** `organizers` doc yet |
| Verify email or profile phone | Required before home |
| Enroll | `enrollAsOrganizer` → `organizers/{uid}` |
| Home | Hosted events / applications / wallet mirror / profile |
| Create free event | Verified + enrolled; rules `isOrganizer()` |
| Create paid event | Same + Stripe Seller earnings (`PAID_EVENTS`) |
| Volunteer applies (paid) | `applyForEvent` → Stripe Checkout → Connect transfer to organizer |
| Forgot password | Shared `requestPasswordResetLink` |

## Quick tests

- [ ] Unverified user cannot create `organizers/{uid}` (PERMISSION_DENIED)  
- [ ] Unverified / volunteer cannot create `events/{id}`  
- [ ] Verified organizer enroll → create free event succeeds  
- [ ] Paid event create without Connect → blocked with Seller earnings message  
- [ ] Paid apply without organizer Connect → server `failed-precondition`  
- [ ] Hosted-events ownership alone does not open organizer shell for a volunteer  
- [ ] Android FCM open while unverified → verification screen, not organizer shell  
