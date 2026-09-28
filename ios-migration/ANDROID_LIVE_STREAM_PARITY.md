# iOS Live Stream → Android Parity Guide

Date: 2026-07-08

End-to-end spec for implementing **Live Studio** on Android to match iOS. Use the live iOS app as reference, not `ios-migration/starter/`.

**Primary iOS sources:**
- `VolunteersAppiOS/Core/Repositories/LiveRepository.swift`
- `VolunteersAppiOS/Features/Shared/Live/LiveSessionsView.swift` (includes `MindLoomLiveRoomView`, `LiveAgoraRoomViewModel`, `LiveRoomRealtimeViewModel`)
- `VolunteersAppiOS/Features/Shared/Live/LiveSessionsViewModel.swift`
- `VolunteersAppiOS/Core/Services/LiveBroadcastPrecheckService.swift`
- `VolunteersAppiOS/Core/Services/LiveSessionPushRouter.swift`
- `VolunteersAppiOS/Core/Services/DeepLinkManager.swift`
- Backend: `my-firebase-project/my-firebase-functions/src/index.ts`

**Related:** `ios-migration/ANDROID_SOCIAL_INBOX_PARITY.md` (calls use same `getAgoraRtcToken` with `call_sessions`).

---

## 1. End-to-end loop (high level)

```mermaid
sequenceDiagram
    participant Host
    participant Firestore
    participant CloudFn
    participant Viewer
    participant Agora

  Host->>Firestore: create live_sessions (status LIVE)
  CloudFn->>CloudFn: onLiveSessionCreatedStartArchive
  CloudFn->>Viewer: notifyFollowers (FCM liveStream)
  Host->>CloudFn: getAgoraRtcToken (publisher)
  Host->>Agora: join channel publish A/V
  Viewer->>CloudFn: getAgoraRtcToken (viewer)
  Viewer->>Agora: join channel subscribe
  Viewer->>Firestore: viewers/{uid} heartbeat
  Host->>Firestore: end session (status ENDED)
  CloudFn->>CloudFn: onLiveSessionEndedFinalizeArchive
  Viewer->>CloudFn: createLiveReplayAccessLink
  Viewer->>Viewer: play signed replay URL
```

| Phase | Who | What happens |
|-------|-----|----------------|
| **Discover** | Viewer | Live Studio list; filters; hosted vs discover feeds |
| **Host precheck** | Host | Camera/mic/network checks before Go Live |
| **Start** | Host | Write `live_sessions`; archive recording starts server-side |
| **Notify** | Server | Push followers (`liveStream` type) if `notifyFollowers` |
| **Join RTC** | All | `getAgoraRtcToken` → Agora join (publisher or viewer) |
| **In-room** | All | Comments, likes, viewer presence, stage requests, host tools |
| **Share** | Host | Signed live/replay links; MindLoom LIVE_SESSION post |
| **Deep link** | Viewer | Push/URL → validate token → open room |
| **End** | Host | `status: ENDED`; archive finalize; replay becomes available |
| **Replay** | Viewer | Signed JWT replay URL via `createLiveReplayAccessLink` |

---

## 2. Firestore data model

### Collection: `live_sessions/{sessionId}`

Written on host start (`LiveRepository.startLiveSession`):

| Field | Example / notes |
|-------|-----------------|
| `agoraChannelName` | `live-{hostUid}-{unixTimestamp}` |
| `channelName` | Same as above (alias) |
| `hostId`, `hostUid` | Broadcaster uid |
| `hostName`, `hostUsername` | Display identity |
| `title` | Max **120** chars |
| `status` | `LIVE` while active; `ENDED` when finished |
| `chatEnabled` | `true` default; host can toggle |
| `viewAccessMode` | See §3 |
| `stageAccessMode` | See §3 |
| `replayVisibility` | See §3 |
| `notifyFollowers` | `true` default |
| `sourceType` | `standalone` \| `organizer_event` \| `mindloom` |
| `sourceId` | Optional linked event id |
| `sharePath`, `shareUrl` | Canonical web/app share paths |
| `createdAt`, `startTime`, `updatedAt` | Server timestamps |
| `endedAt` | Set on end |
| Archive fields | `archiveStatus`, `archivePrimaryFile`, `archiveObjectPrefix`, etc. (server-managed) |

**Do not** write archive playback URLs on the parent doc from client — server stores private copy under `server_archive/runtime`.

### Subcollections under `live_sessions/{sessionId}`

| Path | Purpose |
|------|---------|
| `comments/{commentId}` | Live room chat overlay |
| `likes/{uid}` | Per-user like |
| `viewers/{uid}` | Presence heartbeat (`lastSeenAt`, `displayName`, `role`, visibility) |
| `blocked_users/{uid}` | Host-blocked viewers |
| `server_archive/runtime` | **Server only** — private archive metadata |

### Collection: `join_requests/{docId}`

Doc id pattern: `{sessionId}_{userId}` (iOS helper `liveJoinRequestDocumentId`).

| Field | Notes |
|-------|-------|
| `streamId` | Live session id |
| `hostId` | Host uid |
| `volunteerId` | Requesting viewer uid |
| `volunteerName` | Display name |
| `status` | `pending` \| `accepted` \| `rejected` \| `canceled` |

Used for **invite-only** watch access and **stage** approval flows.

### Discovery queries (iOS)

Multiple Firestore queries merged client-side (respect **30 disjunction limit**):
- Host's own sessions (`hostId == me`)
- Public live sessions
- Followers-only for followed hosts
- Status filters: `LIVE`/`live`/`active` and ended variants

Android should mirror merge + sort by `startTime`/`createdAt` desc.

---

## 3. Access control enums

### `viewAccessMode` — who can **watch**

| Value | Rule |
|-------|------|
| `public` | Any signed-in user |
| `followers_only` | User follows host |
| `invite_only` | User has **accepted** join request |
| `accepted_event_volunteers` | Approved event application (server checks `events/{id}/applications`) |

### `stageAccessMode` — who can **publish** A/V on stage

| Value | Rule |
|-------|------|
| `host_only` | Only host publishes |
| `request_to_join` | Viewer requests; host accepts |
| `approved_volunteers` | Host-approved guests |
| `open_to_accepted_volunteers` | Event guests + accepted requests |

Server enforces in `getAgoraRtcToken`: `requestedRole: "publisher"` only if `canUserJoinLiveStage`.

### `replayVisibility` — who can **watch replay** after end

| Value | Rule |
|-------|------|
| `owner_only` | Host only |
| `shared_link` | JWT share link only (not open listing) |
| `followers_only` | Followers |
| `public` | Any signed-in user |

### Share-link bypass

Signed JWT from `createLiveShareAccessLink` / URL `?token=` bypasses normal watch rules when passed as `shareAccessToken` to:
- `getAgoraRtcToken`
- Client access checks (`hasValidatedShareToken`)

---

## 4. Cloud Functions (required)

| Callable / trigger | Role |
|--------------------|------|
| `getAgoraRtcToken` | RTC token; enforces watch/stage/block rules; renew on expiry |
| `createLiveShareAccessLink` | Signed live invite URL (`kind: live`) |
| `createLiveReplayAccessLink` | Signed replay playback URL (`purpose: playback` \| `share`) |
| `resolveLiveShareAccess` | HTTP validate share JWT (used by deep links) |
| `onLiveSessionCreatedStartArchive` | Start Agora cloud recording |
| `onLiveSessionEndedFinalizeArchive` | Stop recording; set archive ready |
| `onLiveSessionStartedNotifyFollowers` | FCM to followers when status becomes live |
| `reconcileStaleLiveSessions` | Scheduled — ends ghost streams (5 min stale) |
| `notifyFollowers` (internal) | Used for live + MindLoom live posts |

All callables use **App Check** enforcement on iOS — Android must match.

### `getAgoraRtcToken` payload (live)

```json
{
  "sessionId": "live_session_doc_id",
  "channelName": "live-uid-timestamp",
  "uid": 0,
  "requestedRole": "viewer" | "publisher",
  "shareAccessToken": "optional_jwt"
}
```

Response: `token`, `appId`, `requestedRole`, `canPublish`.

Server checks:
- Session exists and status is live-like
- `channelName` matches session (max 64 chars)
- Not blocked (`blocked_users`, user block lists)
- `canUserWatchLiveSessionWithShareToken` for subscribers
- `canUserJoinLiveStage` for publishers

---

## 5. Host flow (Go Live)

### 5.1 Live Studio UI

- **Hero** + stats (live count, hosting status, replays ready)
- **Host settings** before broadcast:
  - Title
  - View access mode
  - Stage access mode
  - Replay visibility
  - Notify followers toggle
- **Precheck sheet** (`LiveBroadcastPrecheckService`):
  - Camera permission + preview
  - Microphone permission
  - Network reachability (3s timeout)
- **Go Live** → `startLiveSession` → auto-open full-screen room

### 5.2 Start session rules

- One active live per host (reuse existing if host presence fresh; else end stale)
- Channel name: `live-{hostUid}-{unixTime}`
- Title empty → `"Live Session"`
- Event-only modes (`accepted_event_volunteers`) blocked from generic in-app launch on iOS — needs event-linked path

### 5.3 In-room (host)

- Agora **publisher** role (camera + mic)
- Right icon rail (always visible): like, comment, tools, invite, MindLoom, mic, camera, flip, chat toggle, end stream
- Host tools sheet: access modes, replay visibility, join requests, blocked viewers, share live/replay, MindLoom
- Network quality banner (host)
- End stream confirmation → `endLiveSession` + leave Agora

---

## 6. Viewer flow (Watch Live)

### 6.1 Discovery

- Open Live Studio → see live + ended sessions
- Filter: All / Live / Scheduled / Ended
- Search title, host name, channel
- Hide blocked hosts; apply `viewAccessMode` client-side for list badges

### 6.2 Join room

1. Tap **Open Studio** / session card → full-screen `MindLoomLiveRoomView`
2. `LiveRoomRealtimeViewModel.connect` — listeners for session, comments, likes, viewers, join requests
3. **Auto-join** after ~350ms if session active and user not blocked
4. `getAgoraRtcToken` with `requestedRole: viewer` (+ `shareAccessToken` if from link)
5. Agora **subscriber** — remote video grid + host audio
6. Viewer heartbeat: write `viewers/{uid}` with `lastSeenAt` every few seconds

### 6.3 Viewer actions

- Like (toggle `likes/{uid}`)
- Comment (≤ **500** chars) if `chatEnabled`
- Request stage / join stage / leave stage (per `stageAccessMode`)
- Mute stream audio / speaker route
- Leave channel

---

## 7. Agora integration (Android)

| Concern | iOS behavior | Android equivalent |
|---------|--------------|-------------------|
| SDK | `AgoraRtcKit` SPM | Agora RTC SDK for Android |
| Token | `getAgoraRtcToken` | Same callable |
| Host role | Publisher, mic+cam on | `CHANNEL_PROFILE_LIVE_BROADCASTING` + broadcaster |
| Viewer role | Subscriber | Audience |
| Stage guest | Re-join as publisher | Re-request token with `publisher` |
| Token renewal | `tokenPrivilegeWillExpire` → refresh | `onTokenPrivilegeWillExpire` |
| Reconnect | Max 2 attempts if dropped | Mirror reconnect policy |
| Leave | `suppressReconnect` on intentional leave | Same flag pattern |
| End stream | Host ends → destroy engine | `leaveChannel` + release |

**Critical:** Pass `shareAccessToken` into token request when user arrived via invite link — server denies watch without it for `invite_only` sessions.

---

## 8. In-room realtime (Firestore listeners)

| Listener | Path | UI use |
|----------|------|--------|
| Session doc | `live_sessions/{id}` | LIVE/ENDED badge, settings |
| Comments | `.../comments` | Overlay + sheet |
| Likes | `.../likes` | Heart count |
| Viewers | `.../viewers` | Viewer count, audience strip (host) |
| Blocked | `.../blocked_users` | Moderation |
| Join requests | `join_requests` where `streamId` + `hostId` | Host approval queue |
| User's request | `join_requests` where `streamId` + `volunteerId` | Pending/accepted UI |

Viewer presence stale threshold: **90 seconds** (same as iOS).

---

## 9. Push notifications & deep links

### Follower push (`type: liveStream`)

Triggered when `live_sessions` status transitions to live and `notifyFollowers != false`.

Payload should include:
- `type`: `liveStream`
- `sessionId` / `referenceId`
- `hostId` / `actorId`

### MindLoom live post push

When host shares to MindLoom (`mediaType: LIVE_SESSION`), followers get `liveStream` push with `sessionId`.

### Android FCM handling

1. `FirebaseMessagingService` receives data message
2. Route to `LiveSessionPushRouter` equivalent
3. Extract `sessionId`, `hostId`, optional `token`
4. Open Live Studio or directly open room

### Deep link URLs

Custom scheme: `volunteersapp://live?sessionId=...&hostId=...&token=...`

Universal links: `https://softsolutionstech.com/live?...` (see `DeepLinkManager`)

**Signed-token rule:** Android must preserve the exact `token` query value when
opening either the custom-scheme or HTTPS link. It must forward that value as
`shareAccessToken` to `getAgoraRtcToken`. Do not replace the token with a media
URL and do not persist it in Firestore; the server validates it and it expires.

### Android App Links deployment (required for iOS-shared URLs)

The same `https://softsolutionstech.com/live?...` URL is shared by iOS, Android,
and web. Android must claim it with a verified App Link:

1. Add an Android intent filter for `https`, host `softsolutionstech.com`, path `/live`, and enable `android:autoVerify="true"`.
2. Copy `ios-migration/android-assetlinks.softsolutionstech.com.json.example` to `public/.well-known/assetlinks.json`.
3. Replace both placeholders with the final Android `applicationId` and the **Google Play app-signing** SHA-256 certificate fingerprint (not the debug fingerprint).
4. Deploy Firebase Hosting, then verify `https://softsolutionstech.com/.well-known/assetlinks.json` returns JSON without a redirect.
5. Test an iOS-generated live and replay link on a physical Android release build. It must open the Android room, retain `token`, and use the same server authorization path as iOS.

Until those two Android release values are supplied, the link safely remains
web-first on Android. It can still play browser-ready live/replay links, but it
cannot auto-open the Android app as a verified App Link.

iOS claims the same host through `applinks:softsolutionstech.com`; install a
build containing that entitlement after deploying the matching Apple association
file. This keeps both platforms on one canonical share URL rather than creating
platform-specific links.

### Open from push (iOS logic to mirror)

1. Refresh session list
2. If `token` present → `resolveShareAccessToken` (HTTP)
3. Fetch session or build stub from resolution if Firestore fetch fails
4. Validate host id matches
5. If still live → open room with `shareAccessToken`
6. If ended + replay ready → open signed replay player

---

## 10. Share & MindLoom

### Invite audience (live)

Host calls `createLiveShareAccessLink(sessionId, kind: live)` → signed URL in share sheet.

### Share to MindLoom (while live)

1. `createShareAccessLink` → signed URL
2. `createMindLoomLiveSessionPost` writes to `users/{uid}/jokes/{postId}`:
   - `mediaType`: `LIVE_SESSION`
   - `sourceLiveSessionId`, `sourceLiveHostId`, `sourceLiveShareUrl`
3. Show success toast: **"Shared to MindLoom."**
4. Updates existing post if same `sourceLiveSessionId`

### Replay share

After end + `archiveStatus == READY`:
- `createLiveReplayAccessLink` for playback/share
- Post replay to MindLoom (`createMindLoomReplayPost`) with signed URL

---

## 11. Archive & replay

| Step | Owner |
|------|-------|
| Session created | `onLiveSessionCreatedStartArchive` starts Agora cloud recording |
| Session ended | `onLiveSessionEndedFinalizeArchive` stops + uploads |
| Parent doc | `archiveStatus: READY` when playable |
| Private URL | `live_sessions/{id}/server_archive/runtime` (server only) |
| Client playback | **Always** use `createLiveReplayAccessLink` — never raw storage URL |

Replay player: full-screen video (iOS `LiveArchivePlayerView`) with signed URL.

---

## 12. Reliability & edge cases

| Case | Behavior |
|------|----------|
| Ghost live session | Server `reconcileStaleLiveSessions` ends stale host streams |
| Host relaunch | End stale session if host heartbeat old |
| Token expires mid-stream | Renew via `getAgoraRtcToken` before expiry |
| Network drop | Reconnect up to 2 times (viewer + host) |
| Blocked viewer | Removed from RTC authorization |
| Invite-only without token | Deny watch in UI + server |
| Session ended while in room | `handleSessionEndedRemotely` → leave Agora |
| Fetch session fails on deep link | Build stub from `resolveShareAccessToken` response |

---

## 13. Suggested Android module map

| Android | iOS reference |
|---------|---------------|
| `LiveStudioScreen` | `LiveSessionsView` |
| `LiveRoomActivity` / Compose | `MindLoomLiveRoomView` |
| `LiveRepository` | `LiveRepository.swift` |
| `LiveBroadcastPrecheck` | `LiveBroadcastPrecheckService` |
| `LiveAgoraManager` | `LiveAgoraRoomViewModel` |
| `LiveRoomRealtimeViewModel` | `LiveRoomRealtimeViewModel` (in LiveSessionsView.swift) |
| `LivePushRouter` | `LiveSessionPushRouter` |
| `LiveDeepLinkHandler` | `DeepLinkManager` |
| `LiveArchivePlayer` | `LiveArchivePlayerView` |

---

## 14. Android acceptance checklist

### Host
- [ ] Precheck (camera, mic, network) before Go Live
- [ ] Create `live_sessions` with correct access modes
- [ ] Publish A/V via Agora as host
- [ ] Toggle chat, moderate viewers, approve join requests
- [ ] Share live link + Share to MindLoom with success toast
- [ ] End stream → status ENDED → leave channel

### Viewer
- [ ] Discover live sessions with access rules
- [ ] Auto-join Agora as subscriber in room
- [ ] Comments, likes, stage request flow
- [ ] Open from FCM `liveStream` notification
- [ ] Open from share link with `token` query param
- [ ] Watch replay via signed URL after end

### Server integration
- [ ] `getAgoraRtcToken` with `shareAccessToken` for invite-only
- [ ] Archive becomes READY after end
- [ ] Follower push on go-live
- [ ] App Check on all callables
- [ ] Firebase App Check registered for the Android release build
- [ ] Android App Link verified with `assetlinks.json` and physical-device test

---

## 15. Deploy reminder

```bash
cd VolunteersAppiOS/my-firebase-project
firebase deploy --only functions:getAgoraRtcToken,functions:createLiveShareAccessLink,functions:createLiveReplayAccessLink,functions:resolveLiveShareAccess,functions:onLiveSessionCreatedStartArchive,functions:onLiveSessionEndedFinalizeArchive,functions:onLiveSessionStartedNotifyFollowers,functions:reconcileStaleLiveSessions
firebase deploy --only firestore:rules,storage:rules
```

---

## 16. What NOT to do

- Do not store or play raw archive URLs from Firestore parent doc
- Do not skip `shareAccessToken` for invite-only viewers
- Do not allow publisher role without server `canPublish` approval
- Do not use `ios-migration/starter/` as implementation source
- Do not conflate **live_sessions** with **call_sessions** (same token function, different rules)
