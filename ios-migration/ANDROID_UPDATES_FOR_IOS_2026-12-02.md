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

## 7. Not part of this handoff

Whitespace/line-ending-only edits in several Android files and `.idea/`
changes carry no behavior change.
