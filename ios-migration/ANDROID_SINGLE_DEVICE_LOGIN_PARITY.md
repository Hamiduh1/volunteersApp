# Single-device login (Android + iOS)

One VolunteersApp account may be actively signed in on **one phone at a time**, across Android and iOS. Signing in on a second phone replaces the first.

## Shared backend

| Piece | Detail |
| --- | --- |
| Callable | `claimAccountDeviceSession` — interactive login takes the lease |
| Callable | `releaseAccountDeviceSession` — voluntary logout clears this phone’s lease only |
| Callable | `registerUserPushTokens` — must send `deviceId` + `platform` so only the active phone keeps FCM/VoIP |
| Lease doc | `users/{uid}/account_security/active_device` (`deviceId`, `platform`, timestamps) |
| Routing fields | Same claim also sets `users/{uid}.activeDeviceId` and clears prior push tokens on takeover |
| Rules | Clients may `get` the lease; only callables may create/update/delete it |

`deviceId` must match `^[a-zA-Z0-9_-]{16,128}$` (UUID strings are fine).

## Client contract

1. **After a successful interactive login** → call `claimAccountDeviceSession` with this install’s `deviceId` and `platform` (`android` / `ios`).
2. **On cold start / restored Auth session** → read the lease; if another `deviceId` owns it, sign out locally and show that the account is active on another phone. If the lease is empty, claim once (migration).
3. **While signed in** → listen to `account_security/active_device`; if `deviceId` changes away from this install, sign out immediately.
4. **On voluntary logout** → call `releaseAccountDeviceSession` **before** Firebase `signOut`, then sign out.
5. **Push registration** → always include the same `deviceId` with `registerUserPushTokens`.

Do **not** claim during temporary Auth sessions used only for email/SMS verification helpers.

## Android reference

- `AccountDeviceSessionManager.kt`
- `LoginViewModel` (claim after password login; ensure on auto-login)
- `MainViewModel` (ensure when binding the main session; release on logout)
- `PushTokenRegistrar.kt` (passes `deviceId`)

## iOS starter reference

- `starter/Core/Services/AccountDeviceSessionManager.swift`
- `LoginViewModel` / `SessionManager` / `AuthService` / `PushTokenRegistrar`

## Acceptance checks

- Sign in on Android → open the same account on iOS → Android is signed out (and the reverse).
- Logout on the active phone → the other phone can sign in without fighting a stale lease.
- After takeover, calls/push reach only the new phone.
