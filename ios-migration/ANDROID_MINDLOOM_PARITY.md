# iOS MindLoom → Android Parity Guide

Date: 2026-07-09

End-to-end spec for implementing **MindLoom** on Android to match the current iOS app. Use the live iOS app in `VolunteersAppiOS/` as the reference implementation, not `ios-migration/starter/`.

**Primary iOS sources**
- `VolunteersAppiOS/Features/Community/MindLoom/MindLoomFeedView.swift`
- `VolunteersAppiOS/Features/Community/MindLoom/MindLoomFeedViewModel.swift`
- `VolunteersAppiOS/Features/Community/MindLoom/MindLoomProfileView.swift`
- `VolunteersAppiOS/Features/Community/MindLoom/MindLoomProfileViewModel.swift`
- `VolunteersAppiOS/Features/Community/MindLoom/MindLoomLiveReplayMediaView.swift`
- `VolunteersAppiOS/Core/Repositories/CommunityRepository.swift`
- `VolunteersAppiOS/Core/Models/CoreModels.swift`
- `VolunteersAppiOS/Core/Services/DeepLinkManager.swift`
- `VolunteersAppiOS/Core/Services/LiveSessionPushRouter.swift`
- Backend: `my-firebase-project/my-firebase-functions/src/index.ts`

**Related docs**
- `ios-migration/ANDROID_LIVE_STREAM_PARITY.md`
- `ios-migration/ANDROID_SOCIAL_INBOX_PARITY.md`
- `ios-migration/FIREBASE_CONTRACT.md`

---

## 1. What MindLoom includes

MindLoom is not just a simple feed. On iOS it includes:

| Area | What it does |
|------|---------------|
| Feed | Realtime post feed with `For You` and `Following` scopes |
| Composer | Text, image, video, document posts |
| Creator search | Search users by name/username |
| Creator profiles | Profile header, posts, media thread, follow state |
| Interactions | Like, comments, share text, bookmark (local only on iOS) |
| Social handoff | Send chat invitation to creator from feed/profile |
| Live integration | Live promo posts (`LIVE_SESSION`) and replay posts (`LIVE_REPLAY`) |
| Media viewing | Inline autoplay video + full-screen vertical viewer |

---

## 2. Data model and paths

### Primary post path

MindLoom posts are stored per-user:

```text
users/{authorUid}/jokes/{postId}
```

The main feed reads them via:

```text
collectionGroup("jokes")
```

If `collectionGroup("jokes")` is blocked by rules, iOS falls back to fetching posts from:
- current user
- followed users

Android should support the same fallback pattern.

### Post fields

From `MindLoomPostRecord`:

| Field | Notes |
|------|------|
| `id` | Plain document id populated after decode |
| `authorId` | Post owner uid |
| `authorName` | Display name snapshot |
| `authorProfileUrl` | Avatar snapshot |
| `text` | Caption / text body |
| `mediaUrl` | Storage download URL or empty for live promo posts |
| `mediaType` | `TEXT`, `IMAGE`, `VIDEO`, `DOCUMENT`, `LIVE_SESSION`, `LIVE_REPLAY` |
| `likes` | `[uid]` array |
| `commentsCount` | Authoritative server-maintained count |
| `sourceType` | Mirrors live source for live/replay posts |
| `sourceLiveSessionId` | Live session id for `LIVE_SESSION` / `LIVE_REPLAY` |
| `sourceLiveHostId` | Host uid for live/replay promo posts |
| `sourceReplayVisibility` | Replay visibility snapshot |
| `sourceLiveShareUrl` | Signed live/replay share link if present |
| `timestamp` | Server timestamp |

### Comment path

```text
users/{authorUid}/jokes/{postId}/comments/{commentId}
```

Comment fields:
- `authorId`
- `authorName`
- `authorProfileUrl`
- `text`
- `isOwnerResponse` (optional)
- `timestamp`

### Follow graph

```text
users/{targetUid}/followers/{currentUid}
users/{currentUid}/following/{targetUid}
```

### Invitations

MindLoom creator invite UI reuses the social inbox invite flow. Android should keep using the shared invitation paths already documented in the Social Inbox parity guide.

---

## 3. Feed loop end to end

### 3.1 Feed entry

`MindLoomFeedView`:
- hides nav bar
- shows custom top bar
- restores last scope from local storage:
  - `For You`
  - `Following`

### 3.2 Startup / refresh

`MindLoomFeedViewModel.refresh(for:)` does:
1. fetch feed posts
2. fetch following ids
3. fetch blocked user ids
4. fetch sent invitation ids

### 3.3 Realtime updates

`startObservers(for:)` sets:
- realtime listener for MindLoom posts
- realtime listener for sent invitations

Android should mirror this with a live feed listener instead of manual polling.

### 3.4 Feed filtering

Displayed posts on iOS:
- remove posts from blocked authors
- if scope is `Following`, only keep authors in `followingIds`

### 3.5 Sort order

Feed is newest first by `timestamp`.

---

## 4. Composer / create post flow

### 4.1 Allowed post types

`CommunityAttachmentType`:
- `image`
- `video`
- `document`

Text-only posts are also allowed.

### 4.2 Create rules

At least one of:
- non-empty text
- attachment

Otherwise reject.

### 4.3 Upload behavior

MindLoom attachments are uploaded to Storage using `CommunityRepository.uploadMindLoomAttachment`.

Storage folders:
- images → `joke_images/{uid}/...`
- videos → `joke_videos/{uid}/...`
- documents → `joke_docs/{uid}/...`

Upload details:
- App Check preflight before upload
- video uploads prefer `putFile(...)` from temp file to avoid huge in-memory `Data`
- upload can be cancelled by repository instance

### 4.4 Created post payload

Base payload:

```text
authorId
authorName
authorProfileUrl
text
mediaUrl
mediaType
status = ACTIVE
likes = []
commentsCount = 0
timestamp = serverTimestamp
```

### 4.5 User feedback

On success:
- `statusMessage = "Post shared to MindLoom."`

Android should show visible success feedback, not silently dismiss.

---

## 5. Feed post UI behavior

Each post card includes:

### Header
- avatar
- display name
- derived handle
- relative timestamp
- follow/following button for non-owner
- owner menu: edit / delete

### Body

Supported post render modes:

| Type | iOS behavior |
|------|--------------|
| `TEXT` | Text card |
| `IMAGE` | Inline image preview |
| `VIDEO` | Inline autoplay video |
| `DOCUMENT` | Document preview / open flow |
| `LIVE_SESSION` | Live promo card with `Watch Live` CTA |
| `LIVE_REPLAY` | Replay placeholder / playback preview |

### Actions
- like
- comment
- share text
- bookmark (currently local-only visual state on iOS)

### Footer
- like count
- comment count
- caption snippet
- `Open full screen` for media/live/replay posts

---

## 6. Likes

### Client behavior

iOS does optimistic like toggling:
1. update local `likes`
2. call repository
3. revert on failure

### Storage

Like update is simple array mutation on the post doc:
- add uid with `FieldValue.arrayUnion`
- remove uid with `FieldValue.arrayRemove`

### User feedback
- `"Post liked."`
- `"Like removed."`

Android should keep the optimistic feel and revert on failure.

---

## 7. Comments

### Load comments

Comments are fetched on demand:

```text
users/{authorUid}/jokes/{postId}/comments
order by timestamp ascending
limit 250
```

### Post comment

Flow on iOS:
1. optimistic local comment inserted
2. increment local `commentsCount`
3. write comment doc
4. reload comments from server
5. revert optimistic row on failure

### Important backend rule

Clients do **not** mutate `commentsCount` on the parent post.

Cloud Function:
- `onMindLoomCommentCreated`
- increments `commentsCount` on parent joke doc

Android must follow the same rule.

### User feedback
- `"Comment posted."`

---

## 8. Follow / unfollow

### Storage writes

Follow creates two docs:

```text
users/{targetUid}/followers/{currentUid}
users/{currentUid}/following/{targetUid}
```

Unfollow deletes both.

### UI behavior

- optimistic button state
- profile and feed both use same repository methods
- `"Following."` / `"Unfollowed."`

### Feed scope dependency

`Following` feed depends on `followingIds`, so Android should refresh that set immediately after follow/unfollow.

---

## 9. Creator search

Search is not limited to existing feed authors.

`searchMindLoomCreators`:
- minimum 2 chars
- queries `users` by:
  - `name`
  - `username`
- tries variants:
  - raw query
  - lowercase
  - title-cased
- excludes:
  - current user
  - blocked users

iOS merges:
- remote user search
- local creators already present in feed

Android should debounce similarly (~350ms on iOS).

---

## 10. Creator profile flow

Profile screen includes:
- profile summary
- follow/unfollow
- chat invitation
- creator posts
- media thread/grid
- comment/like actions

### Data loaded

`MindLoomProfileViewModel.refresh(authorId, currentUserId)`:
1. fetch profile summary
2. fetch author posts
3. fetch follow state
4. fetch sent invitation ids

### Profile summary fields

From `MindLoomProfileSummary`:
- `authorId`
- `authorName`
- `authorEmail`
- `authorProfileUrl`
- `followersCount`
- `followingCount`
- `likesCount`

### Media thread

Only includes posts with:
- non-empty `mediaUrl`
- type `IMAGE`, `VIDEO`, or `DOCUMENT`

Live session promo posts do not count as media thread items unless they are replay media handled by dedicated live/replay views.

---

## 11. Edit / delete post

### Edit
- owner only
- text must remain non-empty
- updates only the `text` field
- local post array is updated after success

### Delete
- owner only
- iOS currently hard-deletes the post doc
- local post + cached comments are removed from UI

Android should match current backend behavior unless you intentionally move both platforms to soft delete later.

---

## 12. Chat invitation from MindLoom

MindLoom includes a social handoff into Social Inbox.

From feed/profile/search:
- invite creator to chat
- prevent duplicate invitation
- show status

Repository call:
- `sendSponsoredChatInvitation(... contextLabel: "MindLoom")`

Android should reuse the same invitation backend as Social Inbox and present:
- `Invitation already sent.`
- success message from server

---

## 13. Live and replay integration

MindLoom is tightly connected to Live Studio.

### `LIVE_SESSION` post

Generated from live share flow:
- host creates signed live share link
- `createMindLoomLiveSessionPost(...)`

Post payload:
- `mediaType = LIVE_SESSION`
- `sourceType = LIVE_SESSION`
- `sourceLiveSessionId`
- `sourceLiveHostId`
- `sourceLiveShareUrl`
- no `mediaUrl`

UI render:
- `MindLoomLiveSessionPromoView`
- `LIVE NOW` badge
- `Watch Live` button

Tap behavior:
- routes into `LiveSessionsView`
- consumes pending live deep link if needed

### `LIVE_REPLAY` post

Generated after stream end:
- host creates replay post with optional signed share URL
- `createMindLoomReplayPost(...)`

Post payload:
- `mediaType = LIVE_REPLAY`
- `sourceType = LIVE_REPLAY`
- `sourceLiveSessionId`
- `sourceLiveHostId`
- `sourceReplayVisibility`
- optional `sourceLiveShareUrl`

UI render:
- `MindLoomLiveReplayMediaView`
- lazy resolve replay playback URL via `createReplayAccessLink(sessionId, purpose: playback)`
- show placeholder + retry if needed

### Android rule

Do not treat live/replay promo posts like normal image/video posts.
They need their own render + navigation logic.

---

## 14. Media playback behavior

### Inline video

iOS inline video behavior:
- autoplay only for the most visible post
- muted by default
- tap opens full screen
- double-tap likes
- loop playback

Visibility logic uses the most visible post in viewport.

Android should mirror this with a single active inline player at a time in the feed.

### Full-screen viewer

Used for:
- images
- videos
- document-linked media
- media threads from profile/feed

Features:
- vertical paging
- load comments for active post
- toggle like
- post comment
- open creator profile

### Replay playback

Never play raw replay URLs directly from post payload.
Always resolve signed playback URL through live backend first.

---

## 15. Notifications and deep links

### New standard post

Cloud Function watching:

```text
users/{userId}/jokes/{jokeId}
```

If post is a normal post:
- notification type: `jokesPost`

### Live promo post

If `mediaType == LIVE_SESSION` and `sourceLiveSessionId` present:
- title: `{authorName} is live on MindLoom`
- notification type: `liveStream`
- `sessionId` included in extra data

Android should route:
- `jokesPost` → MindLoom feed / specific post if supported
- `liveStream` → Live Studio / live room directly

### Comments count authority

Backend owns `commentsCount`.
Android should not increment parent post counts server-side itself.

---

## 16. Rules / filtering / safety

### Blocked users

MindLoom feed and creator search filter blocked users from results.

Android should:
- exclude blocked authors from feed rendering
- exclude blocked creators from search

### Active-only docs

Repository only decodes active community docs via `isActiveCommunityDoc(...)`.
Android should match the same active filtering logic.

### Permission fallback

If `collectionGroup("jokes")` is denied:
- fallback to current user + following user feeds

Do not let the whole feed fail if one broad query is blocked.

---

## 17. Suggested Android module map

| Android area | iOS reference |
|-------------|---------------|
| `MindLoomFeedScreen` | `MindLoomFeedView` |
| `MindLoomFeedViewModel` | `MindLoomFeedViewModel` |
| `MindLoomProfileScreen` | `MindLoomProfileView` |
| `MindLoomProfileViewModel` | `MindLoomProfileViewModel` |
| `MindLoomRepository` | `CommunityRepository` |
| `MindLoomMediaViewer` | `MindLoomCreatorMediaViewer` |
| `MindLoomReplayCard` | `MindLoomLiveReplayMediaView` |
| `MindLoomLivePromoCard` | `MindLoomLiveSessionPromoView` |

---

## 18. Android acceptance checklist

- [ ] Feed loads via realtime listener on `collectionGroup("jokes")`
- [ ] Fallback feed still works if collection group is denied
- [ ] `For You` and `Following` scopes behave like iOS
- [ ] Create post supports text, image, video, document
- [ ] Upload uses correct storage folders and App Check
- [ ] Likes are optimistic and revert on failure
- [ ] Comments are optimistic; parent `commentsCount` remains server-owned
- [ ] Search creators by name/username with debounce
- [ ] Follow/unfollow updates feed state immediately
- [ ] Profile shows counts, follow state, and media thread
- [ ] Owner can edit and delete own posts
- [ ] Chat invitation from MindLoom works and prevents duplicates
- [ ] `LIVE_SESSION` renders as promo card and opens live room
- [ ] `LIVE_REPLAY` resolves signed replay URL before playback
- [ ] `liveStream` push from MindLoom opens live destination

---

## 19. Recommended Android implementation order

1. **Repository parity**
   - feed fetch/listener
   - create post
   - comments
   - likes
   - follow graph
2. **Feed UI parity**
   - scopes
   - post cards
   - search
3. **Profile parity**
   - profile header
   - media thread
   - follow state
4. **Media parity**
   - inline video autoplay
   - full-screen viewer
5. **Live/replay parity**
   - `LIVE_SESSION`
   - `LIVE_REPLAY`
   - deep link routing
6. **Push parity**
   - `jokesPost`
   - `liveStream`

---

## 20. Deploy / backend reminder

Before Android QA, deploy the shared backend:

```bash
cd VolunteersAppiOS/my-firebase-project
firebase deploy --only functions:onLiveSessionStartedNotifyFollowers,functions:onJokePostedNotifyFollowers,functions:onMindLoomCommentCreated
firebase deploy --only firestore:rules,storage:rules
```

If replay/live posts are part of the sprint, also deploy the live functions from `ANDROID_LIVE_STREAM_PARITY.md`.
