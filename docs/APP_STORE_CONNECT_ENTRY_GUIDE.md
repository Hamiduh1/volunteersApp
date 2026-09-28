# App Store Connect Entry Guide

This guide is the next operational step after the in-app privacy, support, and notification surfaces were verified.

## Step 1: Create The App Record

Use these values in App Store Connect:

- Name: `Volunteers App`
- Primary language: choose your main customer-facing language
- Bundle ID: `com.softsolutionstechnologies.volunteersapp.ios`
- SKU: `volunteersapp-ios-001`

## Step 2: Fill App Information

Use the following store listing draft:

- Subtitle: `Community, events, jobs, and wallet tools`
- Promotional text: `Connect with your community, discover opportunities, join events, manage activity, and stay updated in one app.`
- Keywords: `volunteer,community,events,jobs,marketplace,live,wallet,networking`
- Primary category: `Social Networking`
- Secondary category: `Lifestyle`

Description draft:

`Volunteers App brings community activity, opportunities, and communication into one place. Users can discover events, explore community features, connect through messaging and live sessions, manage profile activity, and access wallet-related tools from a role-based experience. The app supports volunteers, organizers, employers, and support staff with tailored experiences for community participation, listings, alerts, and account management. Key features include role-based dashboards, event participation, community feeds, live sessions, marketplace activity, profile tools, support access, and notification controls.`

## Step 3: Set Public URLs

App Store Connect will require public website URLs, not just in-app screens.

Recommended final URLs:

- Support URL: `https://softsolutionstech.com`
- Privacy Policy URL: `https://volunteersapp-968b2.web.app/privacy.html`
- Marketing URL: `https://softsolutionstech.com`

The text drafts for those pages already exist in:

- `docs/SUPPORT_PAGE_WEB_DRAFT.md`
- `docs/PRIVACY_POLICY_WEB_DRAFT.md`

Publishable static page files are also prepared in:

- `docs/web/support/index.html`
- `docs/web/privacy/index.html`

## Step 4: Age Rating

Recommended starting point:

- Age rating: `17+`

Reason to review conservatively:

- user-generated content
- live sessions
- marketplace/community interactions
- dating-related surfaces

## Step 5: App Review Information

Prepare these items before submission:

- review contact name
- review contact email: `support@softsolutionstech.com`
- review contact phone: `(614) 380-8065`
- demo credentials for each role you want reviewed
- OTP bypass or test-code instructions if login requires them
- seeded data so App Review can see community, wallet, live, and support flows

Review notes draft:

- `This app uses role-based experiences for volunteers, organizers, employers, admins, and support staff.`
- `Please use the provided demo credentials for the role-based areas under review.`
- `Live, marketplace, wallet, and community features depend on server-backed data and permissions.`
- `If OTP, email verification, seeded data, or role approval are required, exact test steps are provided in the review notes.`

## Step 6: Items That Still Need Owner Confirmation

These should be confirmed before final submission:

- whether the app is free at launch or paid
- whether wallet flows are only for real-world payments, transfers, tickets, or services
- whether universal links are included in version `1.0`
- whether Push Notifications are required for version `1.0`
- whether App Review should test volunteer, organizer, employer, admin, or support areas
