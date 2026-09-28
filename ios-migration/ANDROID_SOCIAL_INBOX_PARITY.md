# iOS Social Inbox → Android Parity Guide

Date: 2026-07-06

Use this document as the **behavior spec** when updating the native Android app (`volunteersApp`). iOS is the reference implementation; Firebase is the shared contract.

**Primary iOS sources:**
- `VolunteersAppiOS/Core/Repositories/ChatRepository.swift`
- `VolunteersAppiOS/Core/Repositories/CallsRepository.swift`
- `VolunteersAppiOS/Features/Shared/Chat/ConversationsListView*.swift`
- `VolunteersAppiOS/Features/Shared/Chat/ConversationDetailView*.swift`
- `VolunteersAppiOS/Features/Shared/Calls/CallHistoryView*.swift`
- `VolunteersAppiOS/Core/Services/SessionManager.swift`
- Push/call: `IncomingPushDispatchCoordinator`, `CallKitIncomingCallCoordinator`, `VolunteersAppDelegate`

**Related docs:**
- `ios-migration/ANDROID_UI_UX_HANDOFF.md` (earlier handoff; this doc supersedes for Social Inbox depth)
- `ios-migration/FIREBASE_CONTRACT.md`
- Backend: `my-firebase-project/my-firebase-functions/src/index.ts`

---

## 1. What “Social Inbox” includes

Three tabs in one hub:

| Tab | Purpose |
|-----|---------|
| **Chats** | Conversation list + search + new group |
| **Invitations** | Pending/accepted chat invitations from User Directory |
| **Calls** | Call history (audio/video/missed filters) |

Also:
- **User Directory** — find users, send chat invitations, block/unblock
- **Conversation detail** — messages, media, reply, delete, audio/video call buttons
- **Active call UI** — Agora audio/video (`ChatCallView`)
- **Background plumbing** — push tokens, incoming call wake, listeners even when inbox isn’t open

---

## 2. Firestore & Storage paths

| Path | Use |
|------|-----|
| `chats/{chatId}` | Conversation doc |
| `chats/{chatId}/messages/{messageId}` | Messages |
| `chats/{chatId}/call_logs/{callLogId}` | Per-chat call log (server also writes user feed) |
| `call_sessions/{sessionId}` | Live ringing/accepted call session |
| `users/{uid}/call_history/{callLogId}` | Denormalized call feed (**read this first**) |
| `users/{uid}/call_history_hidden/{callLogId}` | User hid a call row |
| `chat_invitations` / user invitations | Directory invite flow |
| Storage: `chat_attachments/{chatId}/{messageId}.{ext}` | Media |

### Key `chats/{chatId}` fields

- `chatType`: `"direct"` \| `"group"`
- `participants`: `[uid, ...]`
- `exitedParticipantIds`: users who left group
- `groupName`, `groupCreatorId` (groups)
- Last message summary: `lastMessageText`, `lastMessageSenderId`, `lastMessageTimestamp`, `lastMessageType`, etc.

### Key message fields (write **both** aliases where noted)

- Text: `messageText` + `text`
- Sender: `senderId`, `senderDisplayName`
- `timestamp`
- Read/delivery: `deliveredTo.{uid}`, `readBy.{uid}`
- Media: `mediaUrl`, `mediaType`, `mediaStoragePath`
- Reply: `replyToMessageId`, `replyToText`, `replyToSenderId`, `replyToSenderName`
- Soft delete: `isDeleted`, `deletedAt`, `deletedBy` → render **"Message deleted"**

### Key `call_sessions` fields

- `chatId`, `callerId`, `receiverId`, `participantIds`
- `callType`: `"audio"` \| `"video"`
- `status`: `"ringing"` → `"accepted"` / `"declined"` / ended
- `agoraChannelName` (pattern: `call_{sessionId}`, max 64 chars)
- `callerName`, `createdAt`, `updatedAt`
- `acceptedParticipantIds`, `declinedParticipantIds`, `endedParticipantIds`

---

## 3. Cloud Functions Android must use

| Callable | When |
|----------|------|
| `registerUserPushTokens` | Save `fcmToken` on sign-in / refresh |
| `getConversationMessagingAvailability` | Before send/upload if blocked/exited |
| `getConversationCallAvailability` | Before placing call (blocked, in-call, push reachability) |
| `getAgoraRtcToken` | Join Agora channel (`sessionId`, `channelName`, role) |
| `getSocialInboxPushDiagnostics` | Optional push setup screen |

**Server triggers (no client code):**

- `onCallSessionCreated` → `notifyIncomingCall` (FCM; iOS also uses APNs VoIP)
- `onCallSessionUpdated` → call cancel push
- `onChatMessageCreatedNotifyRecipients` → message push

Deploy from `VolunteersAppiOS/my-firebase-project/`.

---

## 4. Inbox UI (Android Compose equivalent)

### Chats tab

- Realtime or refresh conversation list for current user (`participants` array-contains uid)
- Search by name, last message, group name
- Show last message preview, timestamp, unread hints
- Presence: `users/{uid}.presenceState` + `lastActiveAt` (online if active within ~90s server-side)
- Actions: open chat, start call, create group

### Invitations tab

- Filters: All / Pending / Accepted / Declined
- **Pending** → Accept / Decline
- **Accepted** → Open chat (use `matchedChatId` or find/create direct chat)
- Badge count on tab for pending invitations

### Calls tab

- Load from `users/{uid}/call_history` (fallback: scan `chats/*/call_logs`)
- Filters: type (all/audio/video/missed) + direction (incoming/outgoing/missed)
- Search by peer name
- Swipe/delete → write `call_history_hidden` tombstone + delete from `call_history`
- Tap row → open chat or redial

---

## 5. Conversation detail (core chat UX)

### Realtime messages

```
chats/{chatId}/messages
  .orderBy("timestamp", DESC)
  .limit(150)
```

- Query **descending**, render **ascending** (oldest at top).
- Use a **snapshot listener**, not manual refresh after send.
- Composer fixed at bottom; list scrolls above keyboard.

### Send text

- Batch: create message doc + merge chat summary patch (preview text, sender, timestamp).
- Support **reply**: include reply fields from quoted message.
- Validate access: user in `participants`, not in `exitedParticipantIds`, not blocked.

### Media upload

1. Pick photo or video (`+` menu).
2. Show pending preview before send; disable send while uploading.
3. **Limits:** images ≤ **8 MB** (normalize to JPEG); videos ≤ **20 MB**.
4. Reserve `messageId` first; upload to  
   `chat_attachments/{chatId}/{messageId}.jpg|mp4|mov...`
5. Storage metadata: `chatId`, `messageId`, `uploaderUid`
6. Write Firestore message with `mediaUrl`, `mediaType`, `mediaStoragePath`
7. App Check token refresh before Storage upload (same as iOS)

### Delete / reply / share

- Long-press menu: **Reply**, **Share**, **Delete** (sender only)
- Delete labels: `Delete Photo` / `Delete Video` / `Delete Message`
- Soft delete in Firestore; best-effort Storage delete
- Deleted bubble: **"Message deleted"** (keep order)
- Share disabled for deleted messages

### Read receipts

- When conversation open: mark others’ messages **delivered** and **read** via `deliveredTo` / `readBy` maps
- Show ticks on sent messages (coalesce writes; don’t spam Firestore)

### Group chat

- Create: name + members + optional seed message
- **Exit group** → add uid to `exitedParticipantIds`; block send/upload after exit
- Respect exited users in availability checks

### Bubble layout

- Max bubble width ~**78%** of screen, cap ~**460dp** on tablets
- Responsive padding on phones/tablets/foldables

---

## 6. User Directory

- List/search users (name, email, username, phone)
- **Send chat invitation** (not silent add to group)
- Track sent invitations (listener on sent invites)
- Block/unblock users
- Accepted invitation → open or create direct `chats` doc

---

## 7. Calls (audio/video)

### Outbound (caller)

1. Call `getConversationCallAvailability(chatId, receiverId)`.
2. Handle reasons: `BLOCKED`, `CALL_IN_PROGRESS`, `RECIPIENT_EXITED`, push warning if offline.
3. Create `call_sessions/{id}` with `status: "ringing"` + `call_logs` entry (batch).
4. Server sends push to receiver.
5. **Caller only:** auto-open call UI when session is `ringing` or `accepted` (Firestore listener on `chatId`).
6. Fetch Agora token via `getAgoraRtcToken`; join channel.

### Inbound (receiver) — critical Android gap

iOS uses PushKit + CallKit. Android equivalent:

| iOS | Android |
|-----|---------|
| VoIP push → CallKit ring | **High-priority FCM** + **full-screen incoming call Activity** |
| System ringtone | Notification channel with ringtone + `CATEGORY_CALL` |
| Answer → call screen | `PendingIntent` → call Activity |
| Decline | Update `call_sessions` (`declinedParticipantIds`, status) |

**Do NOT** auto-open call UI for receiver from chat screen listener. iOS explicitly blocks this — receiver must answer via incoming UI.

### Call session listener rules

- Listen `call_sessions` where `chatId == currentChat`
- Show active call if status in `ringing`\|`accepted`, user is participant, **≤ 30 minutes** old
- Caller: auto-present call UI
- Receiver: global incoming flow only (notification / full-screen intent)

### End / cancel

- Hang up updates session status; server sends `call_cancelled` push
- Stop ringtone and dismiss incoming UI

---

## 8. Push notifications (Android)

### Registration

On sign-in + token refresh:

```
registerUserPushTokens({ fcmToken: token })
```

Store on user private fields server-side.

### Message push (`type: chat_message`)

- Data payload with `chatId`, `senderId`, etc.
- Tap → open conversation for that chat
- Optional: in-app beep if app foreground

### Incoming call push (`type: incoming_call`)

- **Foreground service / full-screen intent** for lock screen (WhatsApp-like)
- Data: `chatId`, `callId`, `callerId`, `callerName`, `callType`, `agoraChannelName`
- Must show **ring UI**, not snackbar only
- `type: call_cancelled` → dismiss ring

### Background runtime

iOS: `SocialInboxRuntimeHost` + `SessionManager.ensureRealtimeSocialInboxReady()`

Android: on app start/resume:

- Register FCM token
- Start incoming `call_sessions` listener for current user
- Re-surface missed ringing sessions after unlock

---

## 9. Call history

**Primary:** `users/{uid}/call_history` ordered by `startedAt` desc

**Fallback:** `chats/{chatId}/call_logs`

**Hide:** `users/{uid}/call_history_hidden/{callLogId}`

Parse flexibly: `callerId`, `receiverId`, `callType`, `status`, `direction`, `durationSec`, group flags.

Direction: outgoing if caller == me; missed if status missed and I’m receiver.

---

## 10. Suggested Android module map

| Android module / class | iOS reference |
|------------------------|---------------|
| `SocialInboxScreen` | `ConversationsListView` |
| `ConversationViewModel` | `ConversationDetailViewModel` |
| `ChatRepository` | `ChatRepository.swift` |
| `CallsRepository` | `CallsRepository.swift` |
| `IncomingCallService` | `IncomingPushDispatchCoordinator` + `CallKitIncomingCallCoordinator` |
| `FirebaseMessagingService` | `VolunteersAppDelegate` push handlers |
| `AgoraCallActivity` / call screen | `ChatCallView` |
| `UserDirectoryScreen` | `UserDirectoryView` |

---

## 11. Android acceptance checklist (Sprint 1)

- [ ] Messages update live in open chat (listener, 150 limit)
- [ ] Photo/video send with 8MB/20MB limits; appears without reopening chat
- [ ] Reply preview in composer; soft delete shows "Message deleted"
- [ ] Group create + exit group blocks sending
- [ ] Invitations accept/decline + open chat
- [ ] Outbound call creates `call_sessions` and opens caller UI
- [ ] **Incoming call: full-screen ring on lock screen** (not toast only)
- [ ] Notification tap opens call or chat
- [ ] FCM token registered via `registerUserPushTokens`
- [ ] Call history loads from `users/{uid}/call_history`

---

## 12. What NOT to copy from this repo

| Path | Why |
|------|-----|
| `ios-migration/starter/` | Old iOS bootstrap — outdated |
| `VolunteersAppiOS/app/` (36 `.kt` files) | Incomplete slice, not buildable |
| iOS CallKit / PushKit directly | Use Android full-screen intent + FCM |

---

## 13. Recommended Android implementation order

1. **ChatRepository parity** — listeners, send, media, delete, receipts
2. **SocialInbox UI** — 3 tabs + conversation detail
3. **FCM + incoming call full-screen** — highest user-visible gap vs iOS
4. **Agora call screen** — token, join/leave, audio/video toggle
5. **Call history + directory + invitations**
6. **Push diagnostics screen** (optional, mirrors iOS Notification settings)

---

## 14. Deploy reminder

Before device testing, deploy shared backend from the iOS repo:

```bash
cd VolunteersAppiOS/my-firebase-project
firebase deploy --only functions:onCallSessionCreated,functions:onCallSessionUpdated,functions:onChatMessageCreatedNotifyRecipients,functions:registerUserPushTokens,functions:getConversationCallAvailability,functions:getConversationMessagingAvailability,functions:getAgoraRtcToken,functions:getSocialInboxPushDiagnostics
firebase deploy --only firestore:rules
```
