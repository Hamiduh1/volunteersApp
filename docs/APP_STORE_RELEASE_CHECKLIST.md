# App Store Release Checklist

This checklist is tailored to the current `VolunteersAppiOS` project so we can track first-submission work in one place.

## Current App Snapshot

- App name: `Volunteers App`
- Bundle ID: `com.softsolutionstechnologies.volunteersapp.ios`
- Marketing version: `1.0`
- Build number: `1`
- Team ID: `HTS7Y3NUT6`
- Firebase config present: `VolunteersAppiOS/GoogleService-Info.plist`
- App icon set includes marketing icon: `VolunteersAppiOS/Assets.xcassets/AppIcon.appiconset`

## Safe Project Fixes Already Applied

- Added missing usage descriptions for:
  - camera
  - microphone
  - location when in use
- Verified in-app surfaces already exist for:
  - privacy policy
  - support center
  - notification settings
  - blocked users management

The usage descriptions were added to the generated Info.plist build settings in `VolunteersAppiOS.xcodeproj/project.pbxproj`.
The verified privacy, support, notification, and blocking surfaces were reviewed in the app codebase.

## Apple Account And App Store Connect

- Confirm the Apple Developer Program membership is active.
- In App Store Connect, create the app record with:
  - name
  - primary language
  - bundle ID
  - SKU
- If the app will use paid distribution or Apple-managed purchases, complete:
  - agreements
  - tax
  - banking
- Fill in App Store metadata:
  - subtitle
  - description
  - keywords
  - categories
  - age rating
  - support URL: `https://softsolutionstech.com`
  - marketing URL if desired: `https://softsolutionstech.com`
  - privacy policy URL: `https://volunteersapp-968b2.web.app/privacy.html`
- Publish public web pages for:
  - privacy policy: `https://volunteersapp-968b2.web.app/privacy.html`
  - support: `https://softsolutionstech.com`
  - terms if you want a public legal page beyond the in-app screen
  - Note: the current in-app Privacy Policy and Terms views are useful, but they do not replace the App Store Connect URL fields.
- Prepare screenshots for the required iPhone and iPad sizes you plan to ship.
- Complete the App Privacy questionnaire for data collection, tracking, diagnostics, and third-party SDK behavior.
- Answer export compliance questions during submission.

## Project And Capability Checks

- Confirm Release signing works with the production App ID and provisioning.
- Enable Push Notifications in the Apple Developer portal and Xcode capabilities if push is part of the shipped feature set.
  - The app requests notification authorization in `VolunteersAppiOS/App/VolunteersAppiOSApp.swift`.
  - The current entitlements file is empty, so this still needs account/capability setup.
- Confirm Associated Domains if universal links are intended.
  - The app handles `NSUserActivityTypeBrowsingWeb`, but there is no associated-domains entitlement configured yet.
- Verify production Firebase resources are ready:
  - Authentication
  - Firestore
  - Storage
  - Functions
  - Messaging
  - App Check
- Verify Agora production setup:
  - SDK resolves
  - App ID is available from server or build setting
  - review/demo account can enter a live session successfully

## App Review Risk Checks For This App

- Community, live, marketplace, and dating features mean App Review will likely look closely at user-generated content safeguards.
- A user reporting path exists, but I did not find an obvious user-blocking control in the iOS app yet.
  - Review Apple guideline 1.2 carefully before submission.
- Wallet, transfer, event payment, and marketplace flows need a payment-policy review.
  - Confirm the app is not selling digital-only content or app features outside Apple In-App Purchase.
  - If payments are for person-to-person transfers, real-world services, event tickets, or physical goods, document that clearly in review notes.
- Login-required flows mean App Review will need:
  - working demo credentials
  - any required OTP or test environment instructions
  - notes for role-based areas such as volunteer, organizer, employer, admin, and support

## Release Build Checklist

- Bump `MARKETING_VERSION` for the public version.
- Bump `CURRENT_PROJECT_VERSION` for every upload.
- Build and test on real devices.
- Archive using the `Release` configuration.
- Upload the archive from Xcode Organizer.
- Wait for App Store Connect processing to finish.
- Start with internal TestFlight testing.
- Fix any crash, backend, entitlement, or review-note issues found during TestFlight.

## Submission Checklist

- Attach the processed build to the app version in App Store Connect.
- Add review notes for:
  - login steps
  - test credentials
  - how to reach live/community/wallet flows
  - any features that depend on region, role, or backend approval
- Choose manual release or automatic release after approval.
- Submit for review.

## Recommended Next Work

1. Create the App Store Connect app record using `docs/APP_STORE_CONNECT_ENTRY_GUIDE.md`.
2. Publish the privacy and support web pages using the drafts in `docs/PRIVACY_POLICY_WEB_DRAFT.md` and `docs/SUPPORT_PAGE_WEB_DRAFT.md`.
3. Add Push Notifications capability if push is required for launch using `docs/PUSH_NOTIFICATIONS_SETUP.md`.
4. Decide whether universal links are required for launch and add Associated Domains if yes.
5. Verify user-generated content compliance on device, especially blocking, reporting, and moderation flows.
6. Verify the app builds cleanly in Debug and Release, then run a TestFlight round before first review submission.
