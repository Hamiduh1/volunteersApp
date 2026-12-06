# MindLoom and live-session review

The changes in this workspace are local. Carry the matching Functions and Firestore rules to the active Android deployment workspace and test them together.

- A live session must have an explicit `LIVE`, `ACTIVE` or `STARTED` status (case insensitive) before the server issues live RTC access or grants a share-link viewer access. Values such as `INACTIVE` and `NOT_LIVE` are not active.
- Follow and unfollow must update `users/{creator}/followers/{viewer}` and `users/{viewer}/following/{creator}` together. iOS now uses a batch and reports failure instead of silently leaving half a follow. The rules reject follows when either member has blocked the other, including blocks in `settings/chat_privacy`.
- Like updates must add or remove only the caller's UID. Comments and likes are rejected for hidden posts and when either person has blocked the other. Test legacy posts and Android `arrayUnion`/`arrayRemove` behavior against the updated rules.
- Follower notifications now check blocks in both directions, and the notification title uses the creator's account name rather than a name supplied in the post.

Known limitations: MindLoom's collection-group read still permits signed-in users to fetch hidden post documents directly, even though clients hide them. Restricting that safely needs a feed-query and legacy-data migration across both apps. Comment-count triggers are not idempotent for repeated or out-of-order events and may need reconciliation/backfill. Post creation has no durable retry identity, so a lost response can lead to a duplicate post. The iOS terms acceptance flag is local to the device and is not a server-enforced consent record.

Test public and restricted live rooms, blocked members, share links, follow/unfollow with an existing half-follow, concurrent likes, hidden posts, comments, delete and replay visibility. The Firestore emulator could not be started in this workspace because a Java runtime is unavailable.
