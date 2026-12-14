# iOS Migration Kickoff (No Android Disruption)

This folder starts iOS migration without changing your current Android structure.

## Non-Interference Rules
- Keep `app/` (Android) unchanged while bootstrapping iOS.
- Add iOS work in a separate branch first (`ios-migration-kickoff`).
- Treat backend schema as a contract: additive changes only, no breaking field renames.
- Reuse existing Firebase project/backend (`volunteersapp-968b2`).

## What We Reuse Directly
- Firebase Auth + Firestore + Storage + Cloud Functions backend.
- Existing collection design and role model (`users`, `organizers`, `employers`, `owner/admin`).
- Existing callable function APIs.
- Existing business behavior (applications, wallet flows, status transitions).

## What We Rebuild for iOS
- UI, navigation, and screen components (SwiftUI).
- iOS media picker/camera and file handling.
- APNs/FCM iOS notification plumbing.
- iOS-specific call/media SDK integration and app lifecycle handling.

## Files In This Pack
- `ios-migration/FIREBASE_CONTRACT.md`:
  Canonical backend contract to follow in iOS.
- `ios-migration/PHASED_ROLLOUT.md`:
  Execution order, effort, and acceptance criteria.
- `ios-migration/ANDROID_SOCIAL_INBOX_PARITY.md` / `ANDROID_LIVE_STREAM_PARITY.md`:
  Feature parity notes for Android ↔ iOS.
- `ios-migration/ANDROID_SINGLE_DEVICE_LOGIN_PARITY.md`:
  One account / one active phone across Android and iOS (`claimAccountDeviceSession`,
  `releaseAccountDeviceSession`, lease listener, push `deviceId`). Starter Swift
  lives under `starter/Core/Services/`.
- `ios-migration/ANDROID_AFRIEX_LIVE_MODE_PARITY.md`:
  Afriex live/sandbox parity rules (callable-only apps).
- `ios-migration/AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md`:
  Transaction-only Transfers hub rollout while Afriex UAT completes.
- `ios-migration/afriex/`:
  Afriex Business API Partner Integration **UAT workbook** (prerequisites, SET/PAY/WH cases, sign-off) + Android wallet workflow map + **supported currencies / deposit & payout rails** ([`05_SUPPORTED_CURRENCIES_AND_RAILS.md`](./afriex/05_SUPPORTED_CURRENCIES_AND_RAILS.md) — local bank + SWIFT 100 countries per [Afriex docs](https://docs.afriex.com/guides/supported-currencies)).
  The shared [runtime configuration and key-hygiene reference](./afriex/10_RUNTIME_CONFIGURATION_AND_KEY_HYGIENE.md) keeps all provider credentials in Cloud Functions, never in Android or iOS source.
- `ios-migration/cloud-functions-parity/`:
  Extracted Cloud Functions helper modules present on Android but missing from
  the iOS functions `src/` tree (`afriexBankQuoteFee`, `afriexUserCustomer`,
  `afriexMobileMoneyPhone`, `afriexRequestId`, `transferQuoteSafety`,
  `transferReceiptSafety`, `stripeRemittanceScope`, `stripeConnectReadiness`).
  Copy into iOS `my-firebase-project/my-firebase-functions/` for source parity;
  see that folder's README and [`ANDROID_UPDATES_FOR_IOS_2026-12-02.md`](./ANDROID_UPDATES_FOR_IOS_2026-12-02.md) §8.
- `ios-migration/starter/FirebaseContract.swift`:
  Compile-ready enums/path helpers for collections/functions.
- `ios-migration/starter/CoreModels.swift`:
  Starter Firestore models with status normalization for iOS.

## Immediate Next Steps
1. Create iOS project target in Xcode (SwiftUI, iOS 16+ recommended).
2. Add Firebase iOS SDK (Auth, Firestore, Storage, Functions, Messaging).
3. Add `GoogleService-Info.plist` for `volunteersapp-968b2`.
4. Copy starter Swift files from `ios-migration/starter/` into your iOS target.
5. Implement auth + role bootstrap first, then MVP screens from `PHASED_ROLLOUT.md`.
