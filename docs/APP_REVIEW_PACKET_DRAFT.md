# App Review Packet Draft

This draft is prefilled from the current iOS project and should be completed before the first App Store submission.

## App Identity

- App name: `Volunteers App`
- Bundle ID: `com.softsolutionstechnologies.volunteersapp.ios`
- Version: `1.0`
- Build: `1`
- Developer: `SoftSolutions Technologies LLC`

## Review Contact

- Name:
- Email: `support@softsolutionstech.com`
- Phone: `(614) 380-8065`

## Demo Credentials

- Volunteer account:
- Organizer account:
- Employer account:
- Admin account:
- Support account:

## Login Instructions

- OTP required:
- OTP bypass or test code:
- Email verification required:
- Special role approval steps:

## Reviewer Walkthrough

Ask App Review to validate these flows:

1. Sign in with the provided role-based account.
2. Open the role home/dashboard.
3. Open `Profile`.
4. Review:
   - `Notification Settings`
   - `Blocked Users`
   - `Privacy Policy`
   - `Terms & Conditions`
   - `Support Center`
5. Open `Community Hub`.
6. Review:
   - `User Directory`
   - `Conversations`
   - `Marketplace`
   - `Date` or community connection features if enabled
7. Review wallet or payment tools only with safe demo data.
8. Review live sessions only with seeded/demo content.

## Review Notes Draft

`This app uses role-based experiences for volunteers, organizers, employers, admins, and support staff.`

`Please use the provided demo credentials for the role-based areas under review.`

`The app includes in-app privacy, support, notifications, issue reporting, and user-blocking safety controls.`

`Live, marketplace, wallet, and community features depend on server-backed data and permissions.`

`If OTP, email verification, seeded data, or role approval are required, exact test steps are included below.`

## Safety And Moderation Notes

- User issue reporting is available in the app.
- User blocking is available from the user directory and can be managed from `Profile > Blocked Users`.
- Admin-side user report review is present in the admin area.

Still validate before submission:

- blocked users are hidden from directory and group-pick flows
- unblock restores visibility
- report flow reaches reviewable backend data

## Payments Clarification

Confirm these answers before submission:

- wallet flow type:
- real-world goods/services only:
- person-to-person transfers:
- any digital unlocks or subscriptions:

## Push Notifications

Current known status:

- app requests notification permission at launch
- app registers for APNS and forwards token to Firebase Messaging
- entitlements file exists but is still empty
- Apple Developer portal setup still required if push is included in version `1.0`

## Universal Links

Current known status:

- app handles browsing web activities in code
- associated-domains entitlement is not configured yet
- enable only if universal links are part of version `1.0`

## Public URLs

- Support URL target: `https://softsolutionstech.com`
- Privacy Policy URL target: `https://volunteersapp-968b2.web.app/privacy.html`
- Marketing URL target: `https://softsolutionstech.com`

## Seed Data Checklist

- community feed has visible content:
- events list has test events:
- wallet has safe demo data:
- live sessions can be entered:
- support flows are reachable:
- user directory has at least two test users:
