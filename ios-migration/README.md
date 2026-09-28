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
- `ios-migration/PHASE26_FINAL_HARDENING.md`:
  Final build-fix, QA, and TestFlight/App Store readiness checklist.
- `ios-migration/SCREENSHOT_PIXEL_PARITY_CHECKLIST.md`:
  Final screenshot-by-screenshot UI parity checklist (Android vs iOS).
- `ios-migration/ANDROID_UI_UX_HANDOFF.md`:
  Recent iOS UI/UX behavior that Android should mirror, including social inbox media, calls, payment methods, deposits, and send-money conversion rules.
- `ios-migration/ANDROID_SOCIAL_INBOX_PARITY.md`:
  End-to-end Android parity spec for chats, invitations, call history, media upload, and incoming call handling.
- `ios-migration/ANDROID_LIVE_STREAM_PARITY.md`:
  End-to-end Android parity spec for Live Studio, Agora roles, share links, archive/replay, and live push routing.
- `ios-migration/ANDROID_MINDLOOM_PARITY.md`:
  End-to-end Android parity spec for MindLoom feed, creator profiles, comments, likes, follows, live/replay promo posts, and media playback.
- `ios-migration/afriex/`:
  Afriex UAT workbook reference (env/prerequisites, setup, payouts/withdraw, webhooks, sign-off), sandbox implementation recommendation, and Phase 0–5 live-mode notes.
- `ios-migration/ANDROID_AFRIEX_LIVE_MODE_PARITY.md`:
  Android parity summary for Afriex transaction-only live mode (same Cloud Functions as iOS).
- `ios-migration/starter/FirebaseContract.swift`:
  Compile-ready enums/path helpers for collections/functions.
- `ios-migration/starter/CoreModels.swift`:
  Starter Firestore models with status normalization for iOS.
- `ios-migration/scripts/check_target_coverage.ps1`:
  Verifies that all files listed in `starter/README.md` are present in your iOS source tree.
- `ios-migration/scripts/android_ios_contract_diff.ps1`:
  Diffs Android collection/function/storage references against iOS `FirebaseContract.swift`.

## Immediate Next Steps
1. Create iOS project target in Xcode (SwiftUI, iOS 16+ recommended).
2. Add Firebase iOS SDK (Auth, Firestore, Storage, Functions, Messaging).
3. Add `GoogleService-Info.plist` for `volunteersapp-968b2`.
4. Copy starter Swift files from `ios-migration/starter/` into your iOS target.
5. Implement auth + role bootstrap first, then MVP screens from `PHASED_ROLLOUT.md`.
