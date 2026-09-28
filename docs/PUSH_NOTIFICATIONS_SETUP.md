# Push Notifications Setup

This project already includes notification permission and Firebase Messaging code. The remaining work is Apple capability setup and production validation.

## Current Repo Status

- The app requests notification permission at launch.
- The app registers for APNS and passes the token to Firebase Messaging.
- The entitlement file is still empty, so Push Notifications capability is not fully configured yet.

Relevant files:

- `VolunteersAppiOS/App/VolunteersAppiOSApp.swift`
- `VolunteersAppiOS/VolunteersAppiOS.entitlements`

## What To Configure In Apple Developer

1. Sign in to the Apple Developer portal.
2. Open `Certificates, Identifiers & Profiles`.
3. Open the App ID for `com.softsolutionstechnologies.volunteersapp.ios`.
4. Enable `Push Notifications`.
5. Save the App ID changes.
6. Regenerate or refresh the provisioning profile if Apple requires it.

## What To Configure In Xcode

1. Open the `VolunteersAppiOS` target.
2. Go to `Signing & Capabilities`.
3. Add the `Push Notifications` capability.
4. Confirm the entitlement file is updated with the APNS environment entry.
5. Keep automatic signing enabled unless you intentionally manage profiles manually.

Optional:

- Add `Background Modes` with `Remote notifications` only if you need silent/background pushes for shipped behavior.

## What To Configure In Firebase

1. In Firebase Console, open the iOS app settings.
2. Upload an APNS authentication key or APNS certificate for the production app.
3. Verify Firebase Messaging is linked to the same bundle ID.
4. Send a test push after the next archived build is installed on a real device.

## Validation Checklist

- build installs on a physical iPhone
- notification permission prompt appears
- app receives an APNS token
- Firebase receives an FCM token
- foreground notifications display correctly
- background or tapped notifications open the expected app flow

## Submission Notes

- If push notifications are part of the shipped feature set, configure this before the first App Store submission.
- If push is not ready for version `1.0`, remove or delay notification-dependent marketing claims until the capability is fully configured.
