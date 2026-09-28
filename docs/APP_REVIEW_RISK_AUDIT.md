# App Review Risk Audit

Audit date: April 9, 2026

This is a repo-level review of likely App Review risks for the first iOS submission.

## Verified Good Signals

- In-app privacy policy screen exists.
- In-app terms screen exists.
- In-app support center exists.
- In-app notification settings exist.
- User issue reporting exists for volunteer flows.
- User blocking control now exists in the user directory and Profile safety area.
- Admin-side review of user reports exists.

## Evidence Found In The Repo

- Volunteer issue reporting writes to `user_reports`.
  - File: `VolunteersAppiOS/Features/Volunteer/VolunteerHomeTabView.swift`
- Admin report review UI exists.
  - File: `VolunteersAppiOS/Features/Admin/Reports/OwnerUserReportsView.swift`
- Blocked users UI exists.
  - Files: `VolunteersAppiOS/Features/Shared/Chat/UserDirectoryView.swift` and `VolunteersAppiOS/Features/Shared/Support/BlockedUsersView.swift`
- Push notification request and APNS registration code exist.
  - File: `VolunteersAppiOS/App/VolunteersAppiOSApp.swift`
- Public privacy and support web pages are prepared locally for publishing.
  - Files: `docs/web/privacy/index.html` and `docs/web/support/index.html`

## Likely Submission Risks

1. Validate the new user-blocking flow on device.
   - The iOS app now includes a visible blocking flow, but it still needs on-device validation before submission.
   - Confirm blocked users disappear from directory and group-pick surfaces and can be unblocked from Profile.

2. Push Notifications capability still needs Apple-side setup.
   - The entitlement file is still empty.
   - Apple Developer and Xcode capability setup are still required if push ships in version `1.0`.

3. Public App Store Connect URL fields still require publishing.
   - The web pages are drafted locally, but they still need to go live at public URLs before submission.

4. Wallet and marketplace flows still need policy confirmation.
   - Before submission, confirm these flows are limited to allowed real-world payments, transfers, tickets, or services rather than digital unlocks that would require Apple In-App Purchase.

## Recommended Next Actions

1. Publish the support and privacy pages from `docs/web/`.
2. Validate the visible user-blocking control on device before first submission.
3. Configure Push Notifications capability only if push is part of version `1.0`.
4. Prepare review credentials and seeded data using `docs/APP_REVIEW_PACKET_TEMPLATE.md`.
