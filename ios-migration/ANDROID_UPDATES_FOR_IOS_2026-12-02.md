# Android updates for iOS (2026-12-02)

Who updated last: **Android.** The newest iOS commit known to this repo is
`77e6e23` (2026-11-18, `VolunteersAppIOS` `recovery-deployed-functions-source`;
`main` is 2026-11-14). All Android changes below were made 2026-11-24 to
2026-12-02, after that.

Cloud Functions and `firestore.rules` in `my-firebase-project/` are shared by
both apps. Items marked **shared backend** affect iOS even if iOS code does
not change.

## 1. Afriex payments (details in `afriex/14_...` and `afriex/17_...`)

| Item | iOS action |
| --- | --- |
| New `providerRouteValidation` value `AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED` | Treat as "confirmed, will be checked when you send". Show: "Recipient details confirmed. The number will be checked when you send." |
| `refreshSavedBeneficiaryVerification` can now return a recipient that is still **pending** (NG/GH while Afriex resolve is down) | Do not open the send screen with a pending recipient. Keep it saved and show: "Afriex could not check this mobile money number right now. The recipient stays saved as pending and was not changed. Try Confirm again later." |
| Ready-to-send test | `accountRouteVerified == true` and no pending marker (`PENDING_AFRIEX_PAYOUT_VALIDATION` / `PENDING_AFRIEX_ROUTE_RESOLUTION`). Android: `MobileMoneyRouteReadiness.kt`. |
| Customer match / create | Server only (`afriexUserCustomer.ts`). No iOS change. |
| Transfer path | Still fail-closed for pending recipients. No iOS change. |

## 2. My Events / My Jobs (Android now matches iOS, plus retry UI)

iOS already reads applications by `volunteerUid` and `volunteerId`
(`MyActivityRepository`, `JobsRepository`). Android now reads all three owner
fields (`userId`, `volunteerUid`, `volunteerId`) as well.

Android-only additions iOS may want:

- A load error is shown only when **all three** queries fail. One failing
  query no longer blanks the list.
- Error state has a **Try again** button.

## 3. Firestore rules (shared backend)

`my-firebase-project/firestore.rules`, `match /{path=**}/applications/{appId}`:

```
allow list: if isSignedIn() && isApplicationOwnerFromData(resource.data);
```

Collection-group queries cannot constrain the parent path, so `list` was
denied. This allows only queries whose every result is the signed-in
applicant's own record. It grants no manager access and no client writes.
Emulator test: `my-firebase-project/tests/my-activity-rules-emulator.test.cjs`.

Needs `firebase deploy --only firestore:rules`. iOS My Activity
collection-group queries depend on it.

## 4. Marketplace seller readiness (Android now matches iOS)

`getConnectAccountStatus` readiness is now
`commerceReady == true && "MARKETPLACE" in commerceServices`, the same
signal iOS reads in `PaymentsRepository` / `PaymentMethodsViewModel`.

## 5. Gallery (Android-only redesign)

Search by event name, an upload bottom sheet (event name then pick photo),
full-screen photo viewer, empty and error states. The Firestore listener is
now removed on `onCleared`. Data contract (`galleryUploads`, `ImgUpload`) is
unchanged. iOS parity is optional.

## 6. Organizer profile (Android updated to match iOS)

From `docs/ORGANIZER_LOOP_HANDOFF.md`: clients must not create
`organizers/{uid}` (rules `create: false`). Android
`OrganizerProfileViewModel` now calls `enrollAsOrganizer` first when the doc
is missing, then merge-updates profile fields and image.

Still open on Android from that handoff (not changed in this pass):
shell verification gate before organizer home, event-create validation
(title 2-160, `eventFee` / `payment` rules), paid-event Seller-earnings
block, and not treating hosted events as proof of organizer role.

## 7. App User loop and bank-fee backend changes (shared Cloud Functions)

These are server-side, so iOS gets them on deploy with no code change:

- **Bank quote fee.** `getWalletTransferQuote` (BANK route) falls back to the
  live Afriex `GET /transaction/quote` fee for bank countries without a
  Schedule 1 fee. Fail closed if the call fails; the quote stores
  `providerFeeSource`. Kill switch `AFRIEX_BANK_QUOTE_FEE_LOOKUP_DISABLED=true`.
  Detail in `afriex/06_SCHEDULE1_TRANSFER_FEES.md`.
- **Receive-route listing is scope-filtered.** `getRecipientPayoutMethods`
  now omits verified routes whose country is outside the production payout
  scope, so a sender is never offered a route the quote would reject.
- **Mobile-money receive routes during an Afriex route-check outage.**
  In corridors without name enquiry (everything except NG/GH), saving a
  receive route and sending to one accept the member's OTP-proven number while
  Afriex resolve is down (previously pending / blocked). Routes saved that way
  carry `providerRouteValidation = AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED`.
  NG/GH still require a live name lookup at send time.
- **`syncAfriexPayoutMethods` accepts `PENDING_PROVIDER_VERIFICATION`** when
  `phoneOwnershipVerified` is true, so it can activate a number that was saved
  during an outage. Before, it rejected those routes with "Verify phone
  ownership".

Android now calls `syncAfriexPayoutMethods` like iOS: on `refresh()` when a
number is OTP-verified but not yet a receive route, and from the per-route
"Verify now" button.

## 8. Cloud Functions modules missing from the iOS tree (copy pack)

The iOS functions tree
(`my-firebase-project/my-firebase-functions/src/`) still has
`transferRecipientSafety.ts` but is missing these Android-extracted helpers.
They are **not** required for the pending/outage recipient *client* loop, but
without them the iOS functions source cannot match Android `index.ts`.

**Copy pack (exact files + tests + import list):**
[`cloud-functions-parity/`](./cloud-functions-parity/README.md)

| Module | Purpose |
| --- | --- |
| `afriexBankQuoteFee` | Live bank quote fee from Afriex Quote endpoint |
| `afriexUserCustomer` | Create-or-match Afriex customer / BVN |
| `afriexMobileMoneyPhone` | E.164 + Afriex account phone format |
| `afriexRequestId` | Opaque Afriex request id from errors |
| `transferQuoteSafety` | Quoted vs live FX rate match |
| `transferReceiptSafety` | Transfer collection receipt helpers |
| `stripeRemittanceScope` | Card remittance destination country gate |
| `stripeConnectReadiness` | Stripe Connect transfer capability check |

iOS action: copy `cloud-functions-parity/src/*.ts` → iOS
`my-firebase-project/my-firebase-functions/src/`, and
`cloud-functions-parity/test/*.test.js` → iOS `test/`. Then wire the imports
listed in that README (or sync Android `index.ts` at the same tip).

Also absent on iOS (not in the original audit list): `afriexCustomerReuse.ts`.
Copy from Android `src/` if iOS `index.ts` imports it after a full sync.

Production already runs these modules via Android deploys to
`volunteersapp-968b2`. This pack is for **iOS source-tree parity**.

## 9. Not part of this handoff

Whitespace/line-ending-only edits in several Android files and `.idea/`
changes carry no behavior change.
