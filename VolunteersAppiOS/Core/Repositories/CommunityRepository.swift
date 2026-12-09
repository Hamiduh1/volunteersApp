import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage

enum MindLoomLiveShareError: LocalizedError {
    case notHost
    case missingSession
    case replayNotReady
    case replayNotWatchable(LiveReplayVisibility)
    case liveNotWatchable(LiveViewAccessMode)

    var errorDescription: String? {
        switch self {
        case .notHost:
            return "Only the broadcaster can share this stream to MindLoom."
        case .missingSession:
            return "Live session id is missing."
        case .replayNotReady:
            return "The replay is still processing. Try again when it's ready."
        case .replayNotWatchable(let visibility):
            return "MindLoom viewers can't watch a \(visibility.title) replay. Make the replay Public or Followers first."
        case .liveNotWatchable(let mode):
            return "\(mode.title) streams can't be opened from MindLoom. Use Invite to share a private link instead."
        }
    }
}

final class CommunityRepository {
    private let db = Firestore.firestore()
    private let storage = Storage.storage()
    private let safetyRepository = UserSafetyRepository()

    private let uploadStateLock = NSLock()
    private var activeUploadTask: StorageUploadTask?

    /// Cancels the in-flight Storage upload started by this repository instance (e.g. user tapped Cancel).
    func cancelActiveAttachmentUpload() {
        uploadStateLock.lock()
        let task = activeUploadTask
        activeUploadTask = nil
        uploadStateLock.unlock()
        task?.cancel()
    }

    func fetchUserLocation(uid: String) async throws -> (Double, Double)? {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return nil }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .getDocument()
        let data = snapshot.data() ?? [:]

        if let geoPoint = data["geoPoint"] as? GeoPoint {
            return (geoPoint.latitude, geoPoint.longitude)
        }

        if let lat = MarketplaceItemRecord.parseFirestoreNumeric(data["latitude"]),
           let lng = MarketplaceItemRecord.parseFirestoreNumeric(data["longitude"]) {
            return (lat, lng)
        }

        return nil
    }

    private func decodeMindLoomPost(doc: QueryDocumentSnapshot) -> MindLoomPostRecord? {
        let data = doc.data()
        guard isActiveCommunityDoc(data) else { return nil }
        guard var post = try? doc.data(as: MindLoomPostRecord.self) else { return nil }
        post.id = doc.documentID
        return post
    }

    private func decodeMindLoomComment(doc: QueryDocumentSnapshot) -> MindLoomCommentRecord {
        if var decoded = try? doc.data(as: MindLoomCommentRecord.self) {
            decoded.id = doc.documentID
            return decoded
        }

        let data = doc.data()
        return MindLoomCommentRecord(
            id: doc.documentID,
            authorId: data["authorId"] as? String,
            authorName: data["authorName"] as? String,
            authorProfileUrl: data["authorProfileUrl"] as? String,
            text: data["text"] as? String,
            isOwnerResponse: data["isOwnerResponse"] as? Bool,
            timestamp: data["timestamp"] as? Timestamp
        )
    }

    func fetchMindLoomPosts(limit: Int = 120) async throws -> [MindLoomPostRecord] {
        do {
            let snapshot = try await db.collectionGroup(FirestoreCollectionGroup.jokes.rawValue)
                .order(by: "timestamp", descending: true)
                .limit(to: limit)
                .getDocuments()

            return snapshot.documents.compactMap { doc in decodeMindLoomPost(doc: doc) }
        } catch {
            // Some backends allow direct per-user jokes reads but block collectionGroup("jokes").
            // Fallback keeps MindLoom feed usable while rules are being aligned.
            guard isPermissionDenied(error),
                  let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
                  !currentUid.isEmpty else {
                throw error
            }

            let followingIds = (try? await fetchFollowingIds(currentUid: currentUid)) ?? []
            var authorIds = Set(followingIds)
            authorIds.insert(currentUid)

            if authorIds.isEmpty {
                return []
            }

            let perAuthorLimit = max(12, min(40, limit / max(authorIds.count, 1) + 4))
            var merged: [MindLoomPostRecord] = []

            for authorId in authorIds {
                if let posts = try? await fetchMindLoomPosts(authorId: authorId, limit: perAuthorLimit) {
                    merged.append(contentsOf: posts)
                }
            }

            let deduped = dedupeMindLoomPosts(merged)
            return Array(
                deduped.sorted {
                    let left = $0.timestamp?.dateValue() ?? .distantPast
                    let right = $1.timestamp?.dateValue() ?? .distantPast
                    return left > right
                }
                .prefix(limit)
            )
        }
    }

    func fetchMindLoomPosts(authorId: String, limit: Int = 120) async throws -> [MindLoomPostRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in decodeMindLoomPost(doc: doc) }
    }

    func fetchMindLoomPost(authorId: String, postId: String) async throws -> MindLoomPostRecord? {
        let cleanAuthorId = authorId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorId.isEmpty, !cleanPostId.isEmpty else { return nil }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanAuthorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(cleanPostId)
            .getDocument()

        guard snapshot.exists, let data = snapshot.data() else { return nil }
        guard isActiveCommunityDoc(data) else { return nil }
        guard var post = try? snapshot.data(as: MindLoomPostRecord.self) else { return nil }
        post.id = cleanPostId
        return post
    }

    func observeMindLoomPosts(
        limit: Int = 120,
        onChange: @escaping (Result<[MindLoomPostRecord], Error>) -> Void
    ) -> ListenerRegistration {
        db.collectionGroup(FirestoreCollectionGroup.jokes.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let posts = snapshot.documents.compactMap { self.decodeMindLoomPost(doc: $0) }
                onChange(.success(posts))
            }
    }

    func fetchSentMindLoomInvitations(senderUid: String) async throws -> Set<String> {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSenderUid.isEmpty else { return [] }

        let snapshot: QuerySnapshot
        do {
            snapshot = try await db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
                .whereField("senderId", isEqualTo: cleanSenderUid)
                .limit(to: 200)
                .getDocuments()
        } catch {
            if isPermissionDenied(error) {
                return []
            }
            throw error
        }

        return parseSentMindLoomInvitationRecipientIds(from: snapshot.documents, senderUid: cleanSenderUid)
    }

    func observeSentMindLoomInvitations(
        senderUid: String,
        limit: Int = 200,
        onChange: @escaping (Result<Set<String>, Error>) -> Void
    ) -> ListenerRegistration {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        return db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
            .whereField("senderId", isEqualTo: cleanSenderUid)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let recipientIds = self.parseSentMindLoomInvitationRecipientIds(
                    from: snapshot.documents,
                    senderUid: cleanSenderUid
                )
                onChange(.success(recipientIds))
            }
    }

    func searchMindLoomCreators(
        currentUid: String,
        query: String,
        limitPerVariant: Int = 20
    ) async -> [MindLoomCreatorSearchResult] {
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentUid.isEmpty, normalized.count >= 2 else { return [] }

        let blockedUserIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanCurrentUid)) ?? Set<String>()
        let usersRef = db.collection(FirestoreCollection.users.rawValue)

        var variants: Set<String> = [normalized, normalized.lowercased()]
        if !normalized.isEmpty {
            let titled = normalized.prefix(1).uppercased() + normalized.dropFirst().lowercased()
            variants.insert(String(titled))
        }

        var merged: [String: MindLoomCreatorSearchResult] = [:]

        func absorb(_ snapshot: QuerySnapshot?) {
            guard let snapshot else { return }
            for doc in snapshot.documents {
                let uid = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !uid.isEmpty, uid != cleanCurrentUid, !blockedUserIds.contains(uid) else { continue }
                let data = doc.data()
                let name = firstNonEmptyString(from: data, keys: ["name", "username"]) ?? "User"
                let username = firstNonEmptyString(from: data, keys: ["username"]) ?? ""
                let profileImageUrl = firstNonEmptyString(from: data, keys: ["profileImageUrl", "profilePictureUrl", "avatarUrl"])
                merged[uid] = MindLoomCreatorSearchResult(
                    uid: uid,
                    name: name,
                    username: username,
                    profileImageUrl: profileImageUrl
                )
            }
        }

        for variant in variants {
            let nameQuery = usersRef
                .whereField("name", isGreaterThanOrEqualTo: variant)
                .whereField("name", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            absorb(try? await nameQuery.getDocuments())

            let usernameQuery = usersRef
                .whereField("username", isGreaterThanOrEqualTo: variant)
                .whereField("username", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            absorb(try? await usernameQuery.getDocuments())
        }

        return merged.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func updateMindLoomPost(authorUid: String, postId: String, newText: String) async throws {
        let cleanAuthorUid = authorUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorUid.isEmpty, !cleanPostId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9020,
                userInfo: [NSLocalizedDescriptionKey: "Post reference is missing."]
            )
        }
        guard !cleanText.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9021,
                userInfo: [NSLocalizedDescriptionKey: "Post text cannot be empty."]
            )
        }

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanAuthorUid)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(cleanPostId)
            .updateData(["text": cleanText])
    }

    func deleteMindLoomPost(authorUid: String, postId: String) async throws {
        let cleanAuthorUid = authorUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorUid.isEmpty, !cleanPostId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9022,
                userInfo: [NSLocalizedDescriptionKey: "Post reference is missing."]
            )
        }

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanAuthorUid)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(cleanPostId)
            .delete()
    }

    func fetchMindLoomComments(post: MindLoomPostRecord, limit: Int = 250) async throws -> [MindLoomCommentRecord] {
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty, !postId.isEmpty else { return [] }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)
            .collection(FirestoreSubcollection.comments.rawValue)
            .order(by: "timestamp", descending: false)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.map(decodeMindLoomComment)
    }

    /// Rules allow the comment author, the post owner, or a platform admin to delete.
    func deleteMindLoomComment(post: MindLoomPostRecord, commentId: String) async throws {
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCommentId = commentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty, !postId.isEmpty, !cleanCommentId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9025,
                userInfo: [NSLocalizedDescriptionKey: "Comment reference is missing."]
            )
        }
        try await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)
            .collection(FirestoreSubcollection.comments.rawValue)
            .document(cleanCommentId)
            .delete()
    }

    func postMindLoomComment(user: AppSessionUser, post: MindLoomPostRecord, text: String) async throws {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9023,
                userInfo: [NSLocalizedDescriptionKey: "Comment text cannot be empty."]
            )
        }

        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty, !postId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9024,
                userInfo: [NSLocalizedDescriptionKey: "Post reference is missing."]
            )
        }

        let (displayName, profileUrl) = try await fetchUserIdentity(user: user)
        let jokeRef = db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)
        let commentRef = jokeRef.collection(FirestoreSubcollection.comments.rawValue).document()

        // commentsCount is incremented by Cloud Function onCreate (clients cannot mutate it on the parent joke).
        try await commentRef.setData(
            [
                "authorId": user.uid,
                "authorName": displayName,
                "authorProfileUrl": profileUrl as Any,
                "text": cleanText,
                "timestamp": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    func createMindLoomPost(
        user: AppSessionUser,
        text: String,
        attachment: CommunityAttachmentDraft?
    ) async throws {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty || attachment != nil else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9001,
                userInfo: [NSLocalizedDescriptionKey: "Enter text or attach media before posting."]
            )
        }

        let (displayName, profileUrl) = try await fetchUserIdentity(user: user)

        var mediaType = "TEXT"
        var mediaUrl: String?

        if let attachment {
            mediaType = attachment.type.rawValue.uppercased()
            mediaUrl = try await uploadMindLoomAttachment(ownerUid: user.uid, attachment: attachment)
        }

        let postRef = db.collection(FirestoreCollection.users.rawValue)
            .document(user.uid)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document()

        try await postRef.setData(
            [
                "authorId": user.uid,
                "authorName": displayName,
                "authorProfileUrl": profileUrl as Any,
                "text": cleanText,
                "mediaUrl": mediaUrl as Any,
                "mediaType": mediaType,
                "status": "ACTIVE",
                "likes": [],
                "commentsCount": 0,
                "timestamp": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    @discardableResult
    func createMindLoomReplayPost(
        user: AppSessionUser,
        session: LiveSessionRecord,
        sessionId overrideSessionId: String? = nil
    ) async throws -> String {
        guard session.isReplayArchiveReady else {
            throw MindLoomLiveShareError.replayNotReady
        }
        let visibility = session.resolvedReplayVisibility
        guard visibility.isWatchableFromMindLoom else {
            throw MindLoomLiveShareError.replayNotWatchable(visibility)
        }
        let cleanTitle = (session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return try await upsertMindLoomLivePost(
            user: user,
            session: session,
            overrideSessionId: overrideSessionId,
            mediaType: "LIVE_REPLAY",
            text: cleanTitle.isEmpty ? "Replay from my live stream." : "Replay: \(cleanTitle)",
            extraFields: ["sourceReplayVisibility": visibility.rawValue]
        )
    }

    @discardableResult
    func createMindLoomLiveSessionPost(
        user: AppSessionUser,
        session: LiveSessionRecord,
        sessionId overrideSessionId: String? = nil
    ) async throws -> String {
        let viewAccess = session.resolvedViewAccessMode
        guard viewAccess.isOpenToFeedAudience else {
            throw MindLoomLiveShareError.liveNotWatchable(viewAccess)
        }
        let cleanTitle = (session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return try await upsertMindLoomLivePost(
            user: user,
            session: session,
            overrideSessionId: overrideSessionId,
            mediaType: "LIVE_SESSION",
            text: cleanTitle.isEmpty ? "I'm live on MindLoom right now." : "Live now: \(cleanTitle)",
            extraFields: [:]
        )
    }

    /// One MindLoom post per broadcast: re-sharing updates the existing card in place instead of
    /// creating duplicates or bumping it back to the top of followers' feeds.
    private func upsertMindLoomLivePost(
        user: AppSessionUser,
        session: LiveSessionRecord,
        overrideSessionId: String?,
        mediaType: String,
        text: String,
        extraFields: [String: Any]
    ) async throws -> String {
        guard let cleanHostUid = resolvedMindLoomHostUid(session: session, user: user) else {
            throw MindLoomLiveShareError.notHost
        }
        guard let cleanSessionId = resolvedMindLoomSessionId(session: session, override: overrideSessionId),
              !cleanSessionId.isEmpty else {
            throw MindLoomLiveShareError.missingSession
        }

        let postCollection = db.collection(FirestoreCollection.users.rawValue)
            .document(user.uid)
            .collection(FirestoreSubcollection.jokes.rawValue)

        let (displayName, profileUrl) = try await fetchUserIdentity(user: user)
        var payload: [String: Any] = [
            "authorId": user.uid,
            "authorName": displayName,
            "authorProfileUrl": profileUrl as Any,
            "text": text,
            "mediaUrl": NSNull(),
            "mediaType": mediaType,
            "status": "ACTIVE",
            "sourceType": mediaType,
            "sourceLiveSessionId": cleanSessionId,
            "sourceLiveHostId": cleanHostUid,
            "sourceLiveShareUrl": stableMindLoomLiveRoute(sessionId: cleanSessionId, hostId: cleanHostUid)
        ]
        extraFields.forEach { payload[$0.key] = $0.value }

        let legacySnapshot = try await postCollection
            .whereField("sourceLiveSessionId", isEqualTo: cleanSessionId)
            .limit(to: 1)
            .getDocuments()
        if let existing = legacySnapshot.documents.first {
            try await existing.reference.setData(mindLoomPostUpdatePayload(from: payload), merge: true)
            return existing.documentID
        }

        let postRef = postCollection.document("live_\(cleanSessionId)")
        let existingDoc = try await postRef.getDocument()
        if existingDoc.exists {
            try await postRef.setData(mindLoomPostUpdatePayload(from: payload), merge: true)
        } else {
            payload["likes"] = []
            payload["commentsCount"] = 0
            payload["timestamp"] = FieldValue.serverTimestamp()
            try await postRef.setData(payload)
        }
        return postRef.documentID
    }

    func toggleMindLoomLike(post: MindLoomPostRecord, uid: String) async throws {
        guard let postId = post.id, !postId.isEmpty else { return }
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9002,
                userInfo: [NSLocalizedDescriptionKey: "Cannot like this post because author information is missing."]
            )
        }

        let likes = post.likes ?? []
        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.jokes.rawValue)
            .document(postId)

        if likes.contains(uid) {
            try await ref.updateData(["likes": FieldValue.arrayRemove([uid])])
        } else {
            try await ref.updateData(["likes": FieldValue.arrayUnion([uid])])
        }
    }

    func fetchMindLoomProfile(authorId: String) async throws -> MindLoomProfileSummary {
        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(authorId).getDocument()
        let userData = userDoc.data() ?? [:]

        // Keep profile loading resilient when one optional subquery is blocked by rules.
        let followersSnapshot = try? await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.followers.rawValue)
            .getDocuments()

        let followingSnapshot = try? await db.collection(FirestoreCollection.users.rawValue)
            .document(authorId)
            .collection(FirestoreSubcollection.following.rawValue)
            .getDocuments()

        let authorPosts = (try? await fetchMindLoomPosts(authorId: authorId, limit: 300)) ?? []

        let followers = followersSnapshot?.documents.count ?? 0
        let following = followingSnapshot?.documents.count ?? 0
        let likesCount = authorPosts.reduce(0) { $0 + (($1.likes ?? []).count) }

        return MindLoomProfileSummary(
            authorId: authorId,
            authorName: (userData["name"] as? String) ?? (userData["username"] as? String) ?? "User",
            authorEmail: (userData["email"] as? String) ?? "",
            authorProfileUrl: (userData["profileImageUrl"] as? String) ?? (userData["profilePictureUrl"] as? String),
            followersCount: followers,
            followingCount: following,
            likesCount: likesCount
        )
    }

    func setFollow(currentUid: String, targetUid: String, follow: Bool) async throws {
        guard currentUid != targetUid else { return }

        let targetFollowersRef = db.collection(FirestoreCollection.users.rawValue)
            .document(targetUid)
            .collection(FirestoreSubcollection.followers.rawValue)
            .document(currentUid)

        let currentFollowingRef = db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.following.rawValue)
            .document(targetUid)

        let batch = db.batch()
        if follow {
            batch.setData(["uid": currentUid, "timestamp": FieldValue.serverTimestamp()], forDocument: targetFollowersRef, merge: true)
            batch.setData(["uid": targetUid, "timestamp": FieldValue.serverTimestamp()], forDocument: currentFollowingRef, merge: true)
        } else {
            batch.deleteDocument(targetFollowersRef)
            batch.deleteDocument(currentFollowingRef)
        }
        try await batch.commit()
    }

    func isFollowing(currentUid: String, targetUid: String) async throws -> Bool {
        let snap = try await db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.following.rawValue)
            .document(targetUid)
            .getDocument()
        return snap.exists
    }

    func fetchFollowingIds(currentUid: String, limit: Int = 500) async throws -> Set<String> {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.following.rawValue)
            .limit(to: limit)
            .getDocuments()
        return Set(snapshot.documents.map { $0.documentID })
    }

    func fetchMarketplaceItems(limit: Int = 120) async throws -> [MarketplaceItemRecord] {
        let snapshot = try await db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .whereField("status", in: MarketplaceItemRecord.openStatuses)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { MarketplaceItemRecord.makeFromFirestoreDocument($0) }
    }

    /// Realtime listener aligned with Android `marketplace_items` feed (client filter for deleted/hidden).
    func observeMarketplaceItems(
        limit: Int = 120,
        onChange: @escaping (Result<[MarketplaceItemRecord], Error>) -> Void
    ) -> ListenerRegistration {
        db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .whereField("status", in: MarketplaceItemRecord.openStatuses)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let rows = snapshot.documents.compactMap { MarketplaceItemRecord.makeFromFirestoreDocument($0) }
                onChange(.success(rows))
            }
    }

    /// Normalizes `media` / `imageUrls` from a live marketplace document into rows for merge and retention checks.
    private func marketplaceMediaRowsFromFirestoreData(_ data: [String: Any]) -> [[String: String]] {
        var rows: [[String: String]] = []
        if let arr = data["media"] as? [[String: Any]] {
            for item in arr {
                let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !url.isEmpty else { continue }
                let type = ((item["type"] as? String) ?? "image").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = ((item["name"] as? String) ?? "Attachment").trimmingCharacters(in: .whitespacesAndNewlines)
                rows.append([
                    "url": url,
                    "type": type.isEmpty ? "image" : type,
                    "name": name.isEmpty ? "Attachment" : name
                ])
            }
        }
        if rows.isEmpty, let legacyUrls = data["imageUrls"] as? [String] {
            for (idx, raw) in legacyUrls.enumerated() {
                let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { continue }
                rows.append([
                    "url": url,
                    "type": "image",
                    "name": "Image \(idx + 1)"
                ])
            }
        }
        return rows
    }

    private func isMarketplaceStorageUrlForSeller(_ url: String, sellerId: String) -> Bool {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSellerId = sellerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUrl.isEmpty, cleanUrl.count <= 2000, !cleanSellerId.isEmpty else { return false }
        guard let parsed = URL(string: cleanUrl), parsed.scheme?.lowercased() == "https" else { return false }
        let host = (parsed.host ?? "").lowercased()
        let hostOk = host == "firebasestorage.googleapis.com" || host.hasSuffix(".firebasestorage.app")
        guard hostOk else { return false }
        let encoded = "marketplace_images%2F\(cleanSellerId)%2F"
        let plain = "marketplace_images/\(cleanSellerId)/"
        return cleanUrl.contains(encoded) || cleanUrl.contains(plain)
    }

    private func assertMarketplaceMediaUrlsValid(_ urls: [String], sellerId: String) throws {
        guard !urls.isEmpty, urls.count <= 20 else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9074,
                userInfo: [NSLocalizedDescriptionKey: "Listing media is invalid."]
            )
        }
        for url in urls where !isMarketplaceStorageUrlForSeller(url, sellerId: sellerId) {
            throw NSError(
                domain: "CommunityRepository",
                code: 9075,
                userInfo: [NSLocalizedDescriptionKey: "Listing media must be uploaded to your marketplace gallery."]
            )
        }
    }

    @discardableResult
    func createMarketplaceItem(
        user: AppSessionUser,
        title: String,
        description: String,
        category: String,
        price: Double,
        sellerPhone: String,
        shareSellerPhone: Bool,
        locationName: String,
        latitude: Double,
        longitude: Double,
        media: [CommunityAttachmentDraft],
        condition: MarketplaceCondition? = nil
    ) async throws -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanDescription.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9030,
                userInfo: [NSLocalizedDescriptionKey: "Title and description are required."]
            )
        }
        guard price > 0 else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9046,
                userInfo: [NSLocalizedDescriptionKey: "Price must be greater than zero."]
            )
        }
        guard price <= 50_000 else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9070,
                userInfo: [NSLocalizedDescriptionKey: "Price exceeds the maximum allowed ($50,000)."]
            )
        }
        guard !media.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9047,
                userInfo: [NSLocalizedDescriptionKey: "Add at least one photo or video before posting."]
            )
        }

        var imageUrls: [String] = []
        var mediaPayload: [[String: String]] = []
        for item in media {
            let uploaded = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: item,
                rootFolder: StorageFolder.marketplaceImages.rawValue
            )
            mediaPayload.append([
                "url": uploaded,
                "type": item.type.storageType,
                "name": item.fileName
            ])
            if item.type == .image {
                imageUrls.append(uploaded)
            }
        }

        let allMediaUrls = mediaPayload.compactMap { row -> String? in
            let url = (row["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return url.isEmpty ? nil : url
        }
        try assertMarketplaceMediaUrlsValid(allMediaUrls, sellerId: user.uid)

        let resolvedPhone = sellerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLocation = locationName.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "title": cleanTitle,
            "description": cleanDescription,
            "price": price,
            "category": category,
            "media": mediaPayload,
            "imageUrls": imageUrls,
            "locationName": cleanLocation.isEmpty ? "Global" : cleanLocation,
            "countryCode": "INT",
            "latitude": latitude,
            "longitude": longitude,
            "shareSellerPhone": shareSellerPhone && !resolvedPhone.isEmpty,
            "sellerPhone": resolvedPhone
        ]
        if let condition {
            payload["condition"] = condition.rawValue
        }
        // Caps, location rounding, and phone consent are enforced server-side.
        let response = try await FunctionsService.shared.callMap(
            function: .createMarketplaceListing,
            data: payload,
            requiresAppCheck: true
        )
        let itemId = ((response["itemId"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !itemId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9081,
                userInfo: [NSLocalizedDescriptionKey: "Listing was created but the server did not return an id. Pull to refresh."]
            )
        }
        return itemId
    }

    /// One-shot read used after create so the feed can show the listing before the listener catches up.
    func fetchMarketplaceItem(itemId: String, includeSold: Bool = false) async throws -> MarketplaceItemRecord? {
        let cleanId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return nil }
        let snap = try await db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .document(cleanId)
            .getDocument(source: .server)
        guard let data = snap.data() else { return nil }
        return MarketplaceItemRecord.make(id: snap.documentID, data: data, includeSold: includeSold)
    }

    enum MarketplaceCreateVerifyOutcome {
        case available(MarketplaceItemRecord)
        case removed(reason: String?)
        case missing
    }

    /// Distinguishes soft-deleted create fallout from a transient read miss.
    func fetchMarketplaceItemCreateOutcome(itemId: String) async throws -> MarketplaceCreateVerifyOutcome {
        let cleanId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return .missing }
        let snap = try await db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .document(cleanId)
            .getDocument(source: .server)
        guard let data = snap.data() else { return .missing }

        let isDeleted = (data["isDeleted"] as? Bool) ?? false
        let status = ((data["status"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if isDeleted || status == "DELETED" {
            let reason = (data["deletedReason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .removed(reason: (reason?.isEmpty == false) ? reason : nil)
        }
        if let record = MarketplaceItemRecord.make(id: snap.documentID, data: data, includeSold: true) {
            return .available(record)
        }
        // Document exists but is not an open/sold listing yet — keep optimistic UI.
        return .missing
    }

    func updateMarketplaceItem(
        user: AppSessionUser,
        itemId: String,
        title: String,
        description: String,
        category: String,
        price: Double,
        sellerPhone: String,
        shareSellerPhone: Bool,
        locationName: String,
        latitude: Double,
        longitude: Double,
        media: [MarketplaceMediaEditEntry],
        condition: MarketplaceCondition? = nil
    ) async throws {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9031,
                userInfo: [NSLocalizedDescriptionKey: "Item ID is missing."]
            )
        }

        let itemRef = db.collection(FirestoreCollection.marketplaceItems.rawValue).document(cleanItemId)
        let snap = try await itemRef.getDocument()
        guard snap.exists else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9037,
                userInfo: [NSLocalizedDescriptionKey: "Listing not found or already removed."]
            )
        }
        let data = snap.data() ?? [:]
        let sellerId = (data["sellerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sellerId.isEmpty, sellerId == user.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9038,
                userInfo: [NSLocalizedDescriptionKey: "Only the seller can edit this listing."]
            )
        }
        let isDeleted = (data["isDeleted"] as? Bool) ?? false
        if isDeleted {
            throw NSError(
                domain: "CommunityRepository",
                code: 9039,
                userInfo: [NSLocalizedDescriptionKey: "This listing was removed."]
            )
        }
        let status = (data["status"] as? String)?.uppercased() ?? "AVAILABLE"
        guard status == "AVAILABLE" || status == "ACTIVE" || status == "OPEN" else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9077,
                userInfo: [NSLocalizedDescriptionKey: "This listing cannot be edited while checkout is in progress."]
            )
        }

        guard price > 0 else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9050,
                userInfo: [NSLocalizedDescriptionKey: "Price must be greater than zero."]
            )
        }
        guard price <= 50_000 else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9070,
                userInfo: [NSLocalizedDescriptionKey: "Price exceeds the maximum allowed ($50,000)."]
            )
        }

        let canonicalRows = marketplaceMediaRowsFromFirestoreData(data)
        let allowedUrls = Set(
            canonicalRows.compactMap { row -> String? in
                let url = (row["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return url.isEmpty ? nil : url
            }
        )

        var mergedMedia: [[String: String]] = []
        for entry in media {
            switch entry {
            case .existing(let record):
                let url = (record.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty, allowedUrls.contains(url) else { continue }
                let type = (record.type ?? "image").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = (record.name ?? "Attachment").trimmingCharacters(in: .whitespacesAndNewlines)
                mergedMedia.append([
                    "url": url,
                    "type": type.isEmpty ? "image" : type,
                    "name": name.isEmpty ? "Attachment" : name
                ])
            case .new(let draft):
                let uploaded = try await uploadGenericAttachment(
                    ownerUid: user.uid,
                    attachment: draft,
                    rootFolder: StorageFolder.marketplaceImages.rawValue
                )
                mergedMedia.append([
                    "url": uploaded,
                    "type": draft.type.storageType,
                    "name": draft.fileName
                ])
            }
        }

        guard !mergedMedia.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9051,
                userInfo: [NSLocalizedDescriptionKey: "Keep at least one photo or video on the listing."]
            )
        }

        let mergedImageUrls = mergedMedia.compactMap { row -> String? in
            let type = (row["type"] ?? "image").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard type == "image" else { return nil }
            let url = (row["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return url.isEmpty ? nil : url
        }

        let allMediaUrls = mergedMedia.compactMap { row -> String? in
            let url = (row["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return url.isEmpty ? nil : url
        }
        try assertMarketplaceMediaUrlsValid(allMediaUrls, sellerId: user.uid)

        let resolvedPhone = sellerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let publishPhone = shareSellerPhone && !resolvedPhone.isEmpty
        var patch: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "category": category.trimmingCharacters(in: .whitespacesAndNewlines),
            "price": price,
            // Empty string clears a previously published phone when consent is off.
            "sellerPhone": publishPhone ? resolvedPhone : "",
            "locationName": locationName.trimmingCharacters(in: .whitespacesAndNewlines),
            "latitude": (latitude * 100).rounded() / 100,
            "longitude": (longitude * 100).rounded() / 100,
            "imageUrls": mergedImageUrls,
            "media": mergedMedia,
            "updatedAt": FieldValue.serverTimestamp()
        ]
        // Only send condition when it changes, so edits keep working on rules that predate the field.
        if let condition, (data["condition"] as? String) != condition.rawValue {
            patch["condition"] = condition.rawValue
        }
        try await itemRef.updateData(patch)
    }

    func observeMarketplaceSaves(
        uid: String,
        onChange: @escaping (Result<Set<String>, Error>) -> Void
    ) -> ListenerRegistration {
        db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.marketplaceSaves.rawValue)
            .limit(to: 500)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                onChange(.success(Set(snapshot?.documents.map(\.documentID) ?? [])))
            }
    }

    func setMarketplaceSave(uid: String, itemId: String, saved: Bool) async throws {
        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.marketplaceSaves.rawValue)
            .document(itemId)
        if saved {
            try await ref.setData(["itemId": itemId, "savedAt": FieldValue.serverTimestamp()])
        } else {
            try await ref.delete()
        }
    }

    func fetchMarketplaceSellerSummary(uid: String) async throws -> MarketplaceSellerSummary {
        let data = try await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument().data() ?? [:]
        let name = ((data["name"] as? String) ?? (data["username"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let photo = ((data["profilePictureUrl"] as? String) ?? (data["profileImageUrl"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return MarketplaceSellerSummary(
            uid: uid,
            name: name,
            photoUrl: photo.isEmpty ? nil : photo,
            memberSince: (data["createdAt"] as? Timestamp)?.dateValue()
        )
    }

    func deleteMarketplaceItem(itemId: String) async throws {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9032,
                userInfo: [NSLocalizedDescriptionKey: "Item ID is missing."]
            )
        }

        guard let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !currentUid.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9040,
                userInfo: [NSLocalizedDescriptionKey: "Please log in."]
            )
        }

        let itemRef = db.collection(FirestoreCollection.marketplaceItems.rawValue).document(cleanItemId)
        let snap = try await itemRef.getDocument()
        guard snap.exists else { return }
        let data = snap.data() ?? [:]
        let sellerId = (data["sellerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sellerId.isEmpty, sellerId == currentUid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9041,
                userInfo: [NSLocalizedDescriptionKey: "Only the seller can delete this listing."]
            )
        }

        let status = (data["status"] as? String)?.uppercased() ?? "AVAILABLE"
        guard status == "AVAILABLE" || status == "ACTIVE" || status == "OPEN" else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9071,
                userInfo: [NSLocalizedDescriptionKey: "This listing cannot be removed while checkout is in progress."]
            )
        }

        // Soft delete aligned with Firestore rules and Android marketplace behavior.
        try await itemRef.updateData([
            "isDeleted": true,
            "status": "DELETED",
            "deletedAt": FieldValue.serverTimestamp()
        ])
    }

    func fetchSentMarketplaceInvitations(senderUid: String) async throws -> Set<String> {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSenderUid.isEmpty else { return [] }

        let snapshot: QuerySnapshot
        do {
            snapshot = try await db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
                .whereField("senderId", isEqualTo: cleanSenderUid)
                .limit(to: 200)
                .getDocuments()
        } catch {
            if isPermissionDenied(error) {
                return []
            }
            throw error
        }

        return parseSentMarketplaceInvitationRecipientIds(from: snapshot.documents, senderUid: cleanSenderUid)
    }

    func observeSentMarketplaceInvitations(
        senderUid: String,
        limit: Int = 200,
        onChange: @escaping (Result<Set<String>, Error>) -> Void
    ) -> ListenerRegistration {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        return db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
            .whereField("senderId", isEqualTo: cleanSenderUid)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let recipientIds = self.parseSentMarketplaceInvitationRecipientIds(
                    from: snapshot.documents,
                    senderUid: cleanSenderUid
                )
                onChange(.success(recipientIds))
            }
    }

    private func parseSentMarketplaceInvitationRecipientIds(
        from documents: [QueryDocumentSnapshot],
        senderUid: String
    ) -> Set<String> {
        var recipientIds = Set<String>()
        for doc in documents {
            let context = ((doc.get("context") as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard context.hasPrefix("marketplace:") else { continue }

            let recipientId = doc.reference.parent.parent?.documentID ?? ""
            guard !recipientId.isEmpty, recipientId != senderUid else { continue }

            let status = (doc.get("status") as? String ?? "pending")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch status {
            case "pending", "accepted", "matched":
                recipientIds.insert(recipientId)
            default:
                continue
            }
        }
        return recipientIds
    }

    /// Starts Stripe Checkout on the server; price and seller are re-read there, never taken from the client.
    func startMarketplaceCheckout(itemId: String) async throws -> MarketplaceCheckoutStart {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9034,
                userInfo: [NSLocalizedDescriptionKey: "This listing is missing an ID."]
            )
        }
        let response = try await FunctionsService.shared.callMap(
            function: .requestMarketplacePurchase,
            data: ["itemId": cleanItemId],
            requiresAppCheck: true
        )
        let checkoutURL = (response["checkoutUrl"] as? String)
            .flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let alreadyPaid = (response["accessUnlocked"] as? NSNumber)?.boolValue ?? false
        guard checkoutURL != nil || alreadyPaid else {
            let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(
                domain: "CommunityRepository",
                code: 9078,
                userInfo: [NSLocalizedDescriptionKey: (message?.isEmpty == false ? message : nil)
                    ?? "Couldn't start checkout. Try again in a moment."]
            )
        }
        return MarketplaceCheckoutStart(checkoutURL: checkoutURL, alreadyPaid: alreadyPaid)
    }

    /// Uses the private marketplace_orders projection; public listings never carry buyerId.
    func fetchMarketplacePurchaseOutcome(itemId: String, buyerUid: String) async throws -> MarketplacePurchaseOutcome {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBuyer = buyerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty, !cleanBuyer.isEmpty else { return .waiting }

        guard Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines) == cleanBuyer else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9040,
                userInfo: [NSLocalizedDescriptionKey: "Your session has changed. Please sign in again."]
            )
        }
        let response = try await FunctionsService.shared.callMap(
            function: .getMarketplacePurchaseOutcome,
            data: ["itemId": cleanItemId],
            requiresAppCheck: true
        )
        switch (response["outcome"] as? String)?.uppercased() {
        case "PURCHASED": return .purchased
        case "SOLD_TO_SOMEONE_ELSE": return .soldToSomeoneElse
        case "REMOVED": return .removed
        default: return .waiting
        }
    }

    func fetchMarketplaceSales(sellerUid: String) async throws -> [MarketplaceItemRecord] {
        try await fetchSoldMarketplaceItems(field: "sellerId", uid: sellerUid)
    }

    func fetchMarketplacePurchases(buyerUid: String) async throws -> [MarketplaceItemRecord] {
        try await fetchMarketplaceOrdersAsItems(field: "buyerId", uid: buyerUid)
    }

    func fetchMarketplaceOrders(field: String, uid: String) async throws -> [MarketplaceOrderRecord] {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return [] }
        let snapshot = try await db.collection(FirestoreCollection.marketplaceOrders.rawValue)
            .whereField(field, isEqualTo: cleanUid)
            .limit(to: 100)
            .getDocuments()
        return snapshot.documents
            .compactMap { MarketplaceOrderRecord.make(id: $0.documentID, data: $0.data()) }
            .sorted { ($0.soldAt?.dateValue() ?? .distantPast) > ($1.soldAt?.dateValue() ?? .distantPast) }
    }

    func markMarketplaceOrderDelivered(orderId: String) async throws {
        _ = try await FunctionsService.shared.callMap(
            function: .markMarketplaceOrderDelivered,
            data: ["orderId": orderId],
            requiresAppCheck: true
        )
    }

    func requestMarketplaceOrderHelp(orderId: String, reason: String, message: String?) async throws {
        var data: [String: Any] = ["orderId": orderId, "reason": reason]
        if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            data["message"] = message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try await FunctionsService.shared.callMap(
            function: .requestMarketplaceOrderHelp,
            data: data,
            requiresAppCheck: true
        )
    }

    func respondMarketplaceOrderHelp(orderId: String, action: String, note: String?) async throws {
        var data: [String: Any] = ["orderId": orderId, "action": action]
        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            data["note"] = note.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try await FunctionsService.shared.callMap(
            function: .respondMarketplaceOrderHelp,
            data: data,
            requiresAppCheck: true
        )
    }

    private func fetchMarketplaceOrdersAsItems(field: String, uid: String) async throws -> [MarketplaceItemRecord] {
        try await fetchMarketplaceOrders(field: field, uid: uid).map(\.asMarketplaceItemRecord)
    }

    private func fetchSoldMarketplaceItems(field: String, uid: String) async throws -> [MarketplaceItemRecord] {
        let snapshot = try await db.collection(FirestoreCollection.marketplaceItems.rawValue)
            .whereField(field, isEqualTo: uid)
            .whereField("status", isEqualTo: "SOLD")
            .limit(to: 100)
            .getDocuments()
        return snapshot.documents
            .compactMap { MarketplaceItemRecord.make(id: $0.documentID, data: $0.data(), includeSold: true) }
            .sorted { ($0.soldAt?.dateValue() ?? .distantPast) > ($1.soldAt?.dateValue() ?? .distantPast) }
    }

    func sendMarketplaceChatInvitation(
        sender: AppSessionUser,
        item: MarketplaceItemRecord
    ) async throws -> String {
        let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sellerId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9036,
                userInfo: [NSLocalizedDescriptionKey: "Seller info missing."]
            )
        }

        return try await sendSponsoredChatInvitation(
            sender: sender,
            recipientId: sellerId,
            contextLabel: "Marketplace: \(item.title ?? "Listing")",
            duplicateMessage: "Invitation already sent."
        )
    }

    /// Returns customer-safe commerce pricing without exposing internal fees.
    func fetchSponsoredHubPublicFees() async throws -> SponsoredHubPublicFees {
        let data = try await FunctionsService.shared.callMap(
            function: .getPublicCommerceFeeSettings,
            requiresAppCheck: true
        )

        let adFee: Double = {
            if data.keys.contains("adPostFeeUsd"),
               let n = MarketplaceItemRecord.parseFirestoreNumeric(data["adPostFeeUsd"]) {
                return max(0, n)
            }
            if let n = MarketplaceItemRecord.parseFirestoreNumeric(data["sponsoredAdFeeUsd"]) {
                return max(0, n)
            }
            if let n = MarketplaceItemRecord.parseFirestoreNumeric(data["sponsored_ad_fee_usd"]) {
                return max(0, n)
            }
            return 0
        }()

        let rawRate = MarketplaceItemRecord.parseFirestoreNumeric(data["garageSaleFeeRate"]) ?? 0.02
        let garageRate = min(1, max(0, rawRate))
        let rawMarketplaceRate = MarketplaceItemRecord.parseFirestoreNumeric(data["marketplacePlatinumFeeRate"]) ?? 0.02
        let marketplaceRate = min(1, max(0, rawMarketplaceRate))

        return SponsoredHubPublicFees(
            sponsoredAdListingFeeUsd: adFee,
            garageSalePlatformFeeRate: garageRate,
            marketplacePlatinumFeeRate: marketplaceRate
        )
    }

    func fetchAdvertisements(limit: Int = 120) async throws -> [AdvertisementRecord] {
        let snapshot = try await db.collection(FirestoreCollection.advertisements.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap(decodeAdvertisement)
    }

    func observeAdvertisements(
        limit: Int = 120,
        onChange: @escaping (Result<[AdvertisementRecord], Error>) -> Void
    ) -> ListenerRegistration {
        db.collection(FirestoreCollection.advertisements.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let ads = snapshot.documents.compactMap { self.decodeAdvertisement($0) }
                onChange(.success(ads))
            }
    }

    func fetchGarageSales(limit: Int = 120) async throws -> [GarageSaleRecord] {
        let snapshot = try await db.collection(FirestoreCollection.garageSales.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap(decodeGarageSale)
    }

    func observeGarageSales(
        limit: Int = 120,
        onChange: @escaping (Result<[GarageSaleRecord], Error>) -> Void
    ) -> ListenerRegistration {
        db.collection(FirestoreCollection.garageSales.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let sales = snapshot.documents.compactMap { self.decodeGarageSale($0) }
                onChange(.success(sales))
            }
    }

    func fetchSentSponsoredHubInvitations(senderUid: String) async throws -> Set<String> {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSenderUid.isEmpty else { return [] }

        let snapshot: QuerySnapshot
        do {
            snapshot = try await db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
                .whereField("senderId", isEqualTo: cleanSenderUid)
                .limit(to: 200)
                .getDocuments()
        } catch {
            if isPermissionDenied(error) {
                return []
            }
            throw error
        }

        return parseSentSponsoredHubInvitationRecipientIds(from: snapshot.documents, senderUid: cleanSenderUid)
    }

    func observeSentSponsoredHubInvitations(
        senderUid: String,
        limit: Int = 200,
        onChange: @escaping (Result<Set<String>, Error>) -> Void
    ) -> ListenerRegistration {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        return db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
            .whereField("senderId", isEqualTo: cleanSenderUid)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let recipientIds = self.parseSentSponsoredHubInvitationRecipientIds(
                    from: snapshot.documents,
                    senderUid: cleanSenderUid
                )
                onChange(.success(recipientIds))
            }
    }

    private func decodeAdvertisement(_ doc: QueryDocumentSnapshot) -> AdvertisementRecord? {
        let data = doc.data()
        if (data["isDeleted"] as? Bool) == true { return nil }
        guard var ad = try? doc.data(as: AdvertisementRecord.self) else { return nil }
        if ad.id?.isEmpty != false {
            ad.id = doc.documentID
        }
        ad.status = data["status"] as? String ?? ad.status
        ad.paymentStatus = data["paymentStatus"] as? String ?? ad.paymentStatus
        ad.providerRoutingMessage = data["providerRoutingMessage"] as? String ?? ad.providerRoutingMessage
        ad.isDeleted = data["isDeleted"] as? Bool ?? ad.isDeleted
        return ad
    }

    private func decodeGarageSale(_ doc: QueryDocumentSnapshot) -> GarageSaleRecord? {
        let data = doc.data()
        guard isActiveCommunityDoc(data) else { return nil }
        return try? doc.data(as: GarageSaleRecord.self)
    }

    private func parseSentSponsoredHubInvitationRecipientIds(
        from documents: [QueryDocumentSnapshot],
        senderUid: String
    ) -> Set<String> {
        var recipientIds = Set<String>()
        for doc in documents {
            let context = ((doc.get("context") as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let isSponsoredHubInvite = context.hasPrefix("ad:")
                || context.hasPrefix("garage shop:")
            guard isSponsoredHubInvite else { continue }

            let recipientId = doc.reference.parent.parent?.documentID ?? ""
            guard !recipientId.isEmpty, recipientId != senderUid else { continue }

            let status = (doc.get("status") as? String ?? "pending")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch status {
            case "pending", "accepted", "matched":
                recipientIds.insert(recipientId)
            default:
                continue
            }
        }
        return recipientIds
    }

    func createAdvertisement(
        user: AppSessionUser,
        title: String,
        description: String,
        targetUrl: String,
        ownerPhone: String,
        media: [CommunityAttachmentDraft],
        fundingPreference: String,
        mobileMoneyPaymentMethodId: String?,
        uploadProgress: ((Double) -> Void)? = nil
    ) async throws -> BulletinPostResult {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTargetUrl = targetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOwnerPhone = ownerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFundingPreference = fundingPreference
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()

        guard !cleanTitle.isEmpty, !cleanDescription.isEmpty, !cleanTargetUrl.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9003,
                userInfo: [NSLocalizedDescriptionKey: "Title, description, and target URL are required."]
            )
        }
        guard cleanTargetUrl.lowercased().hasPrefix("https://") else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9062,
                userInfo: [NSLocalizedDescriptionKey: "Target URL must start with https://."]
            )
        }
        guard !media.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9004,
                userInfo: [NSLocalizedDescriptionKey: "Add media before publishing an ad."]
            )
        }
        guard ["STRIPE_CARD", "AFRIEX_MOBILE_MONEY"].contains(cleanFundingPreference) else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9078,
                userInfo: [NSLocalizedDescriptionKey: "Select a supported ad payment method."]
            )
        }

        let (displayName, _) = try await fetchUserIdentity(user: user)
        let sponsorName = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Volunteer App Partner"
            : displayName
        var imageUrls: [String] = []
        var mediaPayload: [[String: String]] = []
        let mediaCount = max(media.count, 1)
        for (idx, item) in media.enumerated() {
            let uploadedUrl = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: item,
                rootFolder: StorageFolder.ads.rawValue,
                progress: uploadProgress.map { handler in
                    { frac in
                        handler((Double(idx) + frac) / Double(mediaCount))
                    }
                } ?? nil
            )
            mediaPayload.append([
                "url": uploadedUrl,
                "type": item.type.storageType,
                "name": item.fileName
            ])
            if item.type == .image {
                imageUrls.append(uploadedUrl)
            }
        }

        var payload: [String: Any] = [
            "title": cleanTitle,
            "description": cleanDescription,
            "targetUrl": cleanTargetUrl,
            "ownerPhone": cleanOwnerPhone,
            "mediaUrls": imageUrls,
            "media": mediaPayload,
            "sponsor": sponsorName,
            "ownerId": user.uid,
            "paymentRail": cleanFundingPreference
        ]
        if cleanFundingPreference == "AFRIEX_MOBILE_MONEY" {
            guard let methodId = mobileMoneyPaymentMethodId, !methodId.isEmpty else {
                throw NSError(domain: "CommunityRepository", code: 9078,
                              userInfo: [NSLocalizedDescriptionKey: "Choose an eligible mobile money method before paying."])
            }
            payload["paymentMethodId"] = methodId
        }
        return try await postSponsoredAd(payload: payload)
    }

    /// Normalizes `media` / `mediaUrls` from a live advertisement document into rows for merge and retention checks.
    private func advertisementMediaRowsFromFirestoreData(_ data: [String: Any]) -> [[String: String]] {
        var rows: [[String: String]] = []
        if let arr = data["media"] as? [[String: Any]] {
            for item in arr {
                let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !url.isEmpty else { continue }
                let type = ((item["type"] as? String) ?? "image").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = ((item["name"] as? String) ?? "Attachment").trimmingCharacters(in: .whitespacesAndNewlines)
                rows.append([
                    "url": url,
                    "type": type.isEmpty ? "image" : type,
                    "name": name.isEmpty ? "Attachment" : name
                ])
            }
        }
        if rows.isEmpty, let legacyUrls = data["mediaUrls"] as? [String] {
            for (idx, raw) in legacyUrls.enumerated() {
                let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { continue }
                rows.append([
                    "url": url,
                    "type": "image",
                    "name": "Image \(idx + 1)"
                ])
            }
        }
        return rows
    }

    func updateAdvertisement(
        user: AppSessionUser,
        adId: String,
        title: String,
        description: String,
        targetUrl: String,
        ownerPhone: String,
        newMedia: [CommunityAttachmentDraft],
        retainedExistingMedia: [GarageSaleMediaRecord]? = nil,
        uploadProgress: ((Double) -> Void)? = nil
    ) async throws {
        let cleanAdId = adId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAdId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9010,
                userInfo: [NSLocalizedDescriptionKey: "Advertisement ID is missing."]
            )
        }
        let adRef = db.collection(FirestoreCollection.advertisements.rawValue).document(cleanAdId)
        let snap = try await adRef.getDocument()
        guard snap.exists else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9046,
                userInfo: [NSLocalizedDescriptionKey: "Advertisement not found or already removed."]
            )
        }
        let data = snap.data() ?? [:]
        let ownerId = (data["ownerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ownerId.isEmpty, ownerId == user.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9047,
                userInfo: [NSLocalizedDescriptionKey: "Only the advertiser can edit this ad."]
            )
        }
        if (data["isDeleted"] as? Bool) == true {
            throw NSError(
                domain: "CommunityRepository",
                code: 9048,
                userInfo: [NSLocalizedDescriptionKey: "This ad was removed."]
            )
        }

        let cleanTargetUrl = targetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanTargetUrl.lowercased().hasPrefix("https://") else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9062,
                userInfo: [NSLocalizedDescriptionKey: "Target URL must start with https://."]
            )
        }

        var updates: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "targetUrl": cleanTargetUrl,
            "ownerPhone": ownerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        ]

        let canonicalRows = advertisementMediaRowsFromFirestoreData(data)
        let allowedUrls = Set(
            canonicalRows.compactMap { row -> String? in
                let u = (row["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return u.isEmpty ? nil : u
            }
        )

        let mediaUpdateNeeded = !newMedia.isEmpty || retainedExistingMedia != nil
        if mediaUpdateNeeded {
            let baseRows: [[String: String]]
            if let retained = retainedExistingMedia {
                baseRows = retained.compactMap { record -> [String: String]? in
                    let u = (record.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !u.isEmpty, allowedUrls.contains(u) else { return nil }
                    let type = (record.type ?? "image").trimmingCharacters(in: .whitespacesAndNewlines)
                    let name = (record.name ?? "Attachment").trimmingCharacters(in: .whitespacesAndNewlines)
                    return [
                        "url": u,
                        "type": type.isEmpty ? "image" : type,
                        "name": name.isEmpty ? "Attachment" : name
                    ]
                }
            } else {
                baseRows = canonicalRows
            }

            var newUploadedPayload: [[String: String]] = []
            if !newMedia.isEmpty {
                let mediaCount = max(newMedia.count, 1)
                for (idx, item) in newMedia.enumerated() {
                    let uploadedUrl = try await uploadGenericAttachment(
                        ownerUid: user.uid,
                        attachment: item,
                        rootFolder: StorageFolder.ads.rawValue,
                        progress: uploadProgress.map { handler in
                            { frac in
                                handler((Double(idx) + frac) / Double(mediaCount))
                            }
                        } ?? nil
                    )
                    newUploadedPayload.append([
                        "url": uploadedUrl,
                        "type": item.type.storageType,
                        "name": item.fileName
                    ])
                }
            }

            let mergedMedia = baseRows + newUploadedPayload
            updates["media"] = mergedMedia
            updates["mediaUrls"] = mergedMedia.compactMap { row -> String? in
                guard (row["type"] ?? "").lowercased() == "image" else { return nil }
                let u = (row["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return u.isEmpty ? nil : u
            }
        }

        updates["updatedAt"] = FieldValue.serverTimestamp()
        try await adRef.updateData(updates)
    }

    func deleteAdvertisement(adId: String) async throws {
        let cleanAdId = adId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAdId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9011,
                userInfo: [NSLocalizedDescriptionKey: "Advertisement ID is missing."]
            )
        }

        guard let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !currentUid.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9049,
                userInfo: [NSLocalizedDescriptionKey: "You must be logged in."]
            )
        }

        let adRef = db.collection(FirestoreCollection.advertisements.rawValue).document(cleanAdId)
        let snap = try await adRef.getDocument()
        guard snap.exists else { return }
        let data = snap.data() ?? [:]
        let ownerId = (data["ownerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ownerId.isEmpty, ownerId == currentUid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9050,
                userInfo: [NSLocalizedDescriptionKey: "Only the advertiser can delete this ad."]
            )
        }

        // Soft delete for safety and consistent feed filtering.
        try await adRef.setData(
            [
                "isDeleted": true,
                "status": "DELETED",
                "deletedAt": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    /// Lost, Found, Notice and Document posts go live right away; Ads return a Stripe link for the listing fee.
    func createBulletinAd(
        user: AppSessionUser,
        draft: BulletinAdDraft,
        photos: [CommunityAttachmentDraft],
        payment: BulletinAdPayment = .card,
        uploadProgress: ((Double) -> Void)? = nil
    ) async throws -> BulletinPostResult {
        let uploads = draft.isFoundDocument ? [] : photos
        var mediaPayload: [[String: String]] = []
        for (idx, item) in uploads.enumerated() {
            let url = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: item,
                rootFolder: StorageFolder.ads.rawValue,
                progress: uploadProgress.map { handler in
                    { frac in handler((Double(idx) + frac) / Double(max(uploads.count, 1))) }
                }
            )
            mediaPayload.append(["url": url, "type": item.type.storageType, "name": item.fileName])
        }

        var payload = bulletinPayload(from: draft)
        payload["media"] = mediaPayload
        payload["mediaUrls"] = mediaPayload.filter { $0["type"] == "image" }.compactMap { $0["url"] }
        switch payment {
        case .card:
            payload["paymentRail"] = "STRIPE"
        case .mobileMoney(let methodId):
            payload["paymentRail"] = "MOBILE_MONEY"
            payload["paymentMethodId"] = methodId
        }

        let response = try await FunctionsService.shared.callMap(
            function: .postSponsoredAd,
            data: payload,
            requiresAppCheck: true
        )
        if (response["success"] as? Bool) == false {
            let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "CommunityRepository", code: 9028,
                          userInfo: [NSLocalizedDescriptionKey: (message?.isEmpty == false ? message : nil) ?? "Could not post this ad."])
        }
        if let raw = response["checkoutUrl"] as? String, let url = URL(string: raw) {
            return .checkout(url)
        }
        let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (response["pending"] as? Bool) == true {
            guard case .mobileMoney = payment else {
                throw NSError(domain: "CommunityRepository", code: 9028,
                              userInfo: [NSLocalizedDescriptionKey: "Checkout could not be opened. Check your listings before paying again."])
            }
            return .awaitingMobileMoney(
                message?.isEmpty == false ? message! : "Approve the mobile money prompt on your phone. Your ad goes live after confirmation."
            )
        }
        return .posted(message?.isEmpty == false ? message! : "Your ad is live.")
    }

    func updateBulletinAd(
        user: AppSessionUser,
        ad: AdvertisementRecord,
        draft: BulletinAdDraft,
        retainedPhotos: [GarageSaleMediaRecord],
        newPhotos: [CommunityAttachmentDraft]
    ) async throws {
        guard let adId = ad.id, !adId.isEmpty, ad.ownerId == user.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9047,
                userInfo: [NSLocalizedDescriptionKey: "Only the person who posted this ad can edit it."]
            )
        }
        var updates = bulletinPayload(from: draft)
        updates.removeValue(forKey: "adType")
        updates.removeValue(forKey: "documentState")
        updates.removeValue(forKey: "durationDays")
        updates.removeValue(forKey: "happenedAtMillis")
        updates["happenedAt"] = draft.happenedAt.map { Timestamp(date: $0) } ?? NSNull()

        if !ad.isFoundDocument {
            let allowed = Set(ad.normalizedSponsoredMedia.compactMap(\.url))
            var rows: [[String: String]] = retainedPhotos.compactMap { record in
                guard let url = record.url, allowed.contains(url) else { return nil }
                return ["url": url, "type": record.type ?? "image", "name": record.name ?? "Photo"]
            }
            for item in newPhotos {
                let url = try await uploadGenericAttachment(
                    ownerUid: user.uid,
                    attachment: item,
                    rootFolder: StorageFolder.ads.rawValue,
                    progress: nil
                )
                rows.append(["url": url, "type": item.type.storageType, "name": item.fileName])
            }
            updates["media"] = rows
            updates["mediaUrls"] = rows.filter { $0["type"] == "image" }.compactMap { $0["url"] }
        }
        updates["updatedAt"] = FieldValue.serverTimestamp()
        try await db.collection(FirestoreCollection.advertisements.rawValue).document(adId).updateData(updates)
    }

    func resolveBulletinAd(adId: String) async throws {
        try await db.collection(FirestoreCollection.advertisements.rawValue).document(adId).updateData([
            "status": "RESOLVED",
            "resolvedAt": FieldValue.serverTimestamp()
        ])
    }

    private func bulletinPayload(from draft: BulletinAdDraft) -> [String: Any] {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let methods = draft.isFoundDocument ? [BulletinContactMethod.chat] : draft.contactMethods
        let needsPhone = methods.contains { $0 != .chat }
        var payload: [String: Any] = [
            "adType": draft.type.rawValue,
            "title": trim(draft.title),
            "description": trim(draft.description),
            "locationName": trim(draft.locationName),
            "timeNote": trim(draft.timeNote),
            "contactMethods": methods.map(\.rawValue),
            "ownerPhone": needsPhone ? trim(draft.phone) : "",
            "targetUrl": draft.type == .ad ? trim(draft.targetUrl) : "",
            "durationDays": draft.duration.rawValue
        ]
        if let state = draft.documentState, draft.type == .document {
            payload["documentState"] = state.rawValue
        }
        if let date = draft.happenedAt, draft.type.usesDate {
            payload["happenedAtMillis"] = Int(date.timeIntervalSince1970 * 1000)
        }
        return payload
    }

    func fetchGarageShopProfiles(forOwnerIds ownerIds: [String]) async throws -> [GarageShopProfileRecord] {
        let uniqueOwnerIds = Array(
            Set(
                ownerIds
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        )
        guard !uniqueOwnerIds.isEmpty else { return [] }

        let collection = db.collection(FirestoreCollection.garageShopProfiles.rawValue)
        return try await withThrowingTaskGroup(of: GarageShopProfileRecord?.self) { group in
            for ownerId in uniqueOwnerIds {
                group.addTask {
                    let snapshot = try await collection.document(ownerId).getDocument()
                    guard snapshot.exists else { return nil }
                    guard var profile = try? snapshot.data(as: GarageShopProfileRecord.self) else { return nil }
                    if profile.ownerId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                        profile.ownerId = ownerId
                    }
                    return profile
                }
            }

            var profiles: [GarageShopProfileRecord] = []
            for try await profile in group {
                if let profile {
                    profiles.append(profile)
                }
            }
            return profiles
        }
    }

    func updateGarageShopAvailability(ownerId: String, isOpen: Bool) async throws {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwnerId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9060,
                userInfo: [NSLocalizedDescriptionKey: "Shop owner id is missing."]
            )
        }

        let ref = db.collection(FirestoreCollection.garageShopProfiles.rawValue).document(cleanOwnerId)
        try await ref.setData([
            "ownerId": cleanOwnerId,
            "isOpen": isOpen,
            "updatedAt": FieldValue.serverTimestamp(),
        ], merge: true)
    }

    private func upsertGarageShopProfileOnPublish(
        ownerId: String,
        shopName: String,
        contactName: String
    ) async throws {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwnerId.isEmpty else { return }

        let cleanShopName = shopName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = contactName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedShopName = cleanShopName.isEmpty ? fallbackName : cleanShopName

        let ref = db.collection(FirestoreCollection.garageShopProfiles.rawValue).document(cleanOwnerId)
        let existing = try await ref.getDocument()
        var payload: [String: Any] = [
            "ownerId": cleanOwnerId,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        if !resolvedShopName.isEmpty {
            payload["shopName"] = resolvedShopName
        }
        if !existing.exists || existing.data()?["isOpen"] == nil {
            payload["isOpen"] = true
        }

        try await ref.setData(payload, merge: true)
    }

    func createGarageSale(
        user: AppSessionUser,
        draft: GarageSaleDraft,
        media: [CommunityAttachmentDraft],
        uploadProgress: ((Double) -> Void)? = nil
    ) async throws {
        var doc = garageSalePayload(from: draft)
        doc["media"] = try await uploadGarageMedia(user: user, media: media, uploadProgress: uploadProgress)
        doc["ownerId"] = user.uid
        doc["status"] = "ACTIVE"
        doc["timestamp"] = FieldValue.serverTimestamp()
        if draft.latitude == nil || draft.longitude == nil {
            doc.removeValue(forKey: "latitude")
            doc.removeValue(forKey: "longitude")
        }

        try await db.collection(FirestoreCollection.garageSales.rawValue)
            .document()
            .setData(doc)

        try await upsertGarageShopProfileOnPublish(
            ownerId: user.uid,
            shopName: draft.shopName,
            contactName: draft.contactName
        )
    }

    func updateGarageSale(
        user: AppSessionUser,
        sale: GarageSaleRecord,
        draft: GarageSaleDraft,
        retainedMedia: [GarageSaleMediaRecord],
        newMedia: [CommunityAttachmentDraft],
        uploadProgress: ((Double) -> Void)? = nil
    ) async throws {
        guard let saleId = sale.id, !saleId.isEmpty, sale.ownerId == user.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9091,
                userInfo: [NSLocalizedDescriptionKey: "Only the seller can edit this sale."]
            )
        }
        let allowed = Set(sale.normalizedSponsoredMedia.compactMap(\.url))
        var rows: [[String: String]] = retainedMedia.compactMap { record in
            guard let url = record.url, allowed.contains(url) else { return nil }
            return ["url": url, "type": record.type ?? "image", "name": record.name ?? "Attachment"]
        }
        rows += try await uploadGarageMedia(user: user, media: newMedia, uploadProgress: uploadProgress)

        var updates = garageSalePayload(from: draft)
        updates["media"] = rows
        updates["latitude"] = draft.latitude ?? NSNull()
        updates["longitude"] = draft.longitude ?? NSNull()
        updates["updatedAt"] = FieldValue.serverTimestamp()
        try await db.collection(FirestoreCollection.garageSales.rawValue).document(saleId).updateData(updates)

        try await upsertGarageShopProfileOnPublish(
            ownerId: user.uid,
            shopName: draft.shopName,
            contactName: draft.contactName
        )
    }

    /// Hides the sale now; the server removes it and its photos a day later.
    func endGarageSale(saleId: String) async throws {
        try await db.collection(FirestoreCollection.garageSales.rawValue).document(saleId).updateData([
            "status": "ENDED",
            "endsAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func deleteGarageSale(saleId: String) async throws {
        try await db.collection(FirestoreCollection.garageSales.rawValue).document(saleId).updateData([
            "isDeleted": true,
            "status": "DELETED",
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    /// Starts Stripe Checkout on the server, which re-checks the sale, the seller's payout account and the fee.
    func startGarageSaleCheckout(saleId: String, amount: Double) async throws -> URL {
        let response = try await FunctionsService.shared.callMap(
            function: .requestGarageSalePurchase,
            data: ["garageSaleId": saleId, "amount": amount],
            requiresAppCheck: true
        )
        guard let raw = response["checkoutUrl"] as? String,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(
                domain: "CommunityRepository",
                code: 9092,
                userInfo: [NSLocalizedDescriptionKey: (message?.isEmpty == false ? message : nil)
                    ?? "Couldn't start checkout. Try again in a moment."]
            )
        }
        return url
    }

    private func uploadGarageMedia(
        user: AppSessionUser,
        media: [CommunityAttachmentDraft],
        uploadProgress: ((Double) -> Void)?
    ) async throws -> [[String: String]] {
        var rows: [[String: String]] = []
        let count = max(media.count, 1)
        for (idx, item) in media.enumerated() {
            let url = try await uploadGenericAttachment(
                ownerUid: user.uid,
                attachment: item,
                rootFolder: StorageFolder.garageSales.rawValue,
                progress: uploadProgress.map { handler in
                    { fraction in handler((Double(idx) + fraction) / Double(count)) }
                }
            )
            rows.append(["url": url, "type": item.type.storageType, "name": item.fileName])
        }
        return rows
    }

    private func garageSalePayload(from draft: GarageSaleDraft) -> [String: Any] {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var payload: [String: Any] = [
            "saleType": draft.saleType.rawValue,
            "title": trim(draft.title),
            "description": trim(draft.description),
            "shopName": trim(draft.shopName),
            "contactName": trim(draft.contactName),
            "contactPhone": trim(draft.contactPhone),
            "contactEmail": trim(draft.contactEmail),
            "address": trim(draft.address),
            "city": trim(draft.city),
            "state": trim(draft.state),
            "postalCode": trim(draft.postalCode),
            "startsAt": Timestamp(date: draft.startsAt),
            "endsAt": Timestamp(date: draft.endsAt),
            "categories": draft.categories.map(\.rawValue),
            "paymentOptions": draft.paymentOptions.map(\.rawValue),
            "notes": trim(draft.notes)
        ]
        if let latitude = draft.latitude, let longitude = draft.longitude {
            payload["latitude"] = latitude
            payload["longitude"] = longitude
        }
        return payload
    }

    func sendSponsoredChatInvitation(
        sender: AppSessionUser,
        recipientId: String,
        contextLabel: String,
        duplicateMessage: String
    ) async throws -> String {
        let cleanRecipientId = recipientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRecipientId.isEmpty else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9016,
                userInfo: [NSLocalizedDescriptionKey: "Recipient information is missing."]
            )
        }
        guard cleanRecipientId != sender.uid else {
            throw NSError(
                domain: "CommunityRepository",
                code: 9064,
                userInfo: [NSLocalizedDescriptionKey: "You cannot invite yourself."]
            )
        }

        let blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: sender.uid)
        if blockedUserIds.contains(cleanRecipientId) {
            throw NSError(
                domain: "CommunityRepository",
                code: 9065,
                userInfo: [NSLocalizedDescriptionKey: "Unblock this user before sending a chat invitation."]
            )
        }
        let recipientBlockedIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanRecipientId)) ?? Set<String>()
        if recipientBlockedIds.contains(sender.uid) {
            throw NSError(
                domain: "CommunityRepository",
                code: 9066,
                userInfo: [NSLocalizedDescriptionKey: "This user is not available for invitations."]
            )
        }

        let invitationRef = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanRecipientId)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .document(sender.uid)

        let existing = try await invitationRef.getDocument()
        if existing.exists {
            return duplicateMessage
        }

        let (senderName, senderProfileImageUrl) = try await fetchUserIdentity(user: sender)

        try await invitationRef.setData(
            [
                "senderId": sender.uid,
                "senderName": senderName,
                "senderProfilePicUrl": senderProfileImageUrl ?? "",
                "senderProfileImageUrl": senderProfileImageUrl ?? "",
                "status": "pending",
                "timestamp": FieldValue.serverTimestamp(),
                "context": contextLabel
            ],
            merge: true
        )

        return "Chat invitation sent!"
    }

    private func postSponsoredAd(payload: [String: Any]) async throws -> BulletinPostResult {
        let response = try await FunctionsService.shared.callMap(function: .postSponsoredAd, data: payload, requiresAppCheck: true)
        if let success = response["success"] as? Bool, !success {
            let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeMessage: String
            if let message, !message.isEmpty {
                safeMessage = message
            } else {
                safeMessage = "Failed to post sponsored ad."
            }
            throw NSError(
                domain: "CommunityRepository",
                code: 9028,
                userInfo: [NSLocalizedDescriptionKey: safeMessage]
            )
        }
        let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw = response["checkoutUrl"] as? String, let url = URL(string: raw) {
            return .checkout(url)
        }
        if (response["pending"] as? Bool) == true {
            guard (payload["paymentRail"] as? String) == "AFRIEX_MOBILE_MONEY" else {
                throw NSError(domain: "CommunityRepository", code: 9028,
                              userInfo: [NSLocalizedDescriptionKey: "Checkout could not be opened. Check your listings before paying again."])
            }
            return .awaitingMobileMoney((message?.isEmpty == false ? message : nil) ?? "Approve the mobile money payment to publish your ad.")
        }
        return .posted((message?.isEmpty == false ? message : nil) ?? "Advertisement submitted.")
    }

    private func fetchUserIdentity(user: AppSessionUser) async throws -> (String, String?) {
        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(user.uid).getDocument()
        let data = userDoc.data() ?? [:]
        let displayName = (data["name"] as? String)
            ?? (data["username"] as? String)
            ?? (user.email ?? "User")
        let profileUrl = (data["profileImageUrl"] as? String) ?? (data["profilePictureUrl"] as? String)
        return (displayName, profileUrl)
    }

    private func resolvedMindLoomHostUid(session: LiveSessionRecord, user: AppSessionUser) -> String? {
        let hostUid = [session.hostId, session.hostUid]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        guard !hostUid.isEmpty, hostUid == user.uid else { return nil }
        return hostUid
    }

    private func resolvedMindLoomSessionId(
        session: LiveSessionRecord,
        override: String?
    ) -> String? {
        let candidates = [
            override,
            session.id,
            session.agoraChannelName
        ]
        for candidate in candidates {
            let trimmed = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    private func stableMindLoomLiveRoute(sessionId: String, hostId: String) -> String {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "softsolutionstech.com"
        components.path = "/live"
        components.queryItems = [
            URLQueryItem(name: "sessionId", value: sessionId),
            URLQueryItem(name: "hostId", value: hostId)
        ]
        return components.url?.absoluteString ?? ""
    }

    private func mindLoomPostUpdatePayload(from payload: [String: Any]) -> [String: Any] {
        var updatePayload = payload
        updatePayload.removeValue(forKey: "commentsCount")
        updatePayload.removeValue(forKey: "likes")
        return updatePayload
    }

    private func uploadMindLoomAttachment(ownerUid: String, attachment: CommunityAttachmentDraft) async throws -> String {
        let folder: String
        switch attachment.type {
        case .image:
            folder = StorageFolder.jokeImages.rawValue
        case .video:
            folder = StorageFolder.jokeVideos.rawValue
        case .document:
            folder = StorageFolder.jokeDocs.rawValue
        }
        return try await uploadGenericAttachment(ownerUid: ownerUid, attachment: attachment, rootFolder: folder, progress: nil)
    }

    private func uploadGenericAttachment(
        ownerUid: String,
        attachment: CommunityAttachmentDraft,
        rootFolder: String,
        progress: ((Double) -> Void)? = nil
    ) async throws -> String {
        try await AppCheckPreflight.ensureTokenReady(forcingRefresh: true)

        let suffix = normalizedExtension(from: attachment.fileName, fallbackType: attachment.type)
        let filePath = "\(rootFolder)/\(ownerUid)/\(UUID().uuidString)\(suffix)"
        let ref = storage.reference().child(filePath)

        let metadata = StorageMetadata()
        metadata.contentType = attachment.contentType

        let uploadFileURL = attachment.uploadSourceFileURL.flatMap { url in
            FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        let tempRootPath = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        let cleanupURL: URL? = uploadFileURL.flatMap { url in
            let p = url.resolvingSymlinksInPath().standardizedFileURL.path
            return p.hasPrefix(tempRootPath) ? url : nil
        }
        defer {
            if let cleanupURL {
                try? FileManager.default.removeItem(at: cleanupURL)
            }
        }

        if uploadFileURL == nil && attachment.data.isEmpty {
            throw NSError(
                domain: "CommunityRepository",
                code: 9057,
                userInfo: [NSLocalizedDescriptionKey: "Attachment is empty."]
            )
        }

        try validateCommunityAttachmentForUpload(
            attachment,
            uploadFileURL: uploadFileURL
        )

        let uploadTimeout: TimeInterval = uploadFileURL != nil ? 900 : 180
        var uploadTask: StorageUploadTask?
        var progressHandle: String?
        defer {
            if let h = progressHandle, let t = uploadTask {
                t.removeObserver(withHandle: h)
            }
            self.uploadStateLock.lock()
            if let t = uploadTask, self.activeUploadTask === t {
                self.activeUploadTask = nil
            }
            self.uploadStateLock.unlock()
        }

        try await raceWithTimeout(seconds: uploadTimeout) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let finishUpload: (Error?) -> Void = { error in
                    if let h = progressHandle, let t = uploadTask {
                        t.removeObserver(withHandle: h)
                        progressHandle = nil
                    }
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }

                if let localFile = uploadFileURL {
                    let task = ref.putFile(from: localFile, metadata: metadata) { _, error in
                        finishUpload(error)
                    }
                    uploadTask = task
                    self.uploadStateLock.lock()
                    self.activeUploadTask = task
                    self.uploadStateLock.unlock()
                    if let progress {
                        progressHandle = task.observe(.progress) { snapshot in
                            let p = snapshot.progress
                            let frac: Double
                            if let p, p.totalUnitCount > 0 {
                                frac = Double(p.completedUnitCount) / Double(p.totalUnitCount)
                            } else {
                                frac = 0
                            }
                            DispatchQueue.main.async { progress(frac) }
                        }
                    }
                } else {
                    let task = ref.putData(attachment.data, metadata: metadata) { _, error in
                        finishUpload(error)
                    }
                    uploadTask = task
                    self.uploadStateLock.lock()
                    self.activeUploadTask = task
                    self.uploadStateLock.unlock()
                    if let progress {
                        progressHandle = task.observe(.progress) { snapshot in
                            let p = snapshot.progress
                            let frac: Double
                            if let p, p.totalUnitCount > 0 {
                                frac = Double(p.completedUnitCount) / Double(p.totalUnitCount)
                            } else {
                                frac = 0
                            }
                            DispatchQueue.main.async { progress(frac) }
                        }
                    }
                }
            }
        } onTimeout: {
            NSError(
                domain: "CommunityRepository",
                code: 9055,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        uploadFileURL != nil
                            ? "Upload timed out. For long videos, try a shorter clip or a stronger connection."
                            : "Upload timed out. Try smaller photos or fewer attachments, or check your connection."
                ]
            )
        }

        let url: URL = try await raceWithTimeout(seconds: 60) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                ref.downloadURL { url, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let url {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(
                            throwing: NSError(
                                domain: "CommunityRepository",
                                code: 9009,
                                userInfo: [NSLocalizedDescriptionKey: "Upload completed, but download URL was unavailable."]
                            )
                        )
                    }
                }
            }
        } onTimeout: {
            NSError(
                domain: "CommunityRepository",
                code: 9056,
                userInfo: [NSLocalizedDescriptionKey: "Could not get download link for the upload. Try again."]
            )
        }

        return url.absoluteString
    }

    private func validateCommunityAttachmentForUpload(
        _ attachment: CommunityAttachmentDraft,
        uploadFileURL: URL?
    ) throws {
        let bytes: Int64
        if let uploadFileURL,
           let fileSize = try? uploadFileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            bytes = Int64(fileSize)
        } else {
            bytes = Int64(attachment.data.count)
        }

        let contentType = attachment.contentType
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch attachment.type {
        case .image:
            let allowed = Set([
                "image/jpeg",
                "image/png",
                "image/heic",
                "image/heif",
                "image/webp",
                "image/gif",
            ])
            guard allowed.contains(contentType) else {
                throw NSError(
                    domain: "CommunityRepository",
                    code: 9058,
                    userInfo: [NSLocalizedDescriptionKey: "Unsupported image format. Use JPG, PNG, HEIC, WEBP, or GIF."]
                )
            }
            guard bytes > 0, bytes < 12 * 1024 * 1024 else {
                throw NSError(
                    domain: "CommunityRepository",
                    code: 9059,
                    userInfo: [NSLocalizedDescriptionKey: "Image is too large. Community images must be under 12 MB."]
                )
            }
        case .video:
            let allowed = Set([
                "video/mp4",
                "video/quicktime",
                "video/x-m4v",
                "video/3gpp",
            ])
            guard allowed.contains(contentType) else {
                throw NSError(
                    domain: "CommunityRepository",
                    code: 9060,
                    userInfo: [NSLocalizedDescriptionKey: "Unsupported video format. Use MP4, MOV, M4V, or 3GPP."]
                )
            }
            guard bytes > 0, bytes < 40 * 1024 * 1024 else {
                throw NSError(
                    domain: "CommunityRepository",
                    code: 9061,
                    userInfo: [NSLocalizedDescriptionKey: "Video is too large. Community videos must be under 40 MB."]
                )
            }
        case .document:
            guard contentType == "application/pdf" else {
                throw NSError(
                    domain: "CommunityRepository",
                    code: 9062,
                    userInfo: [NSLocalizedDescriptionKey: "Only PDF documents are supported here."]
                )
            }
            guard bytes > 0, bytes < 16 * 1024 * 1024 else {
                throw NSError(
                    domain: "CommunityRepository",
                    code: 9063,
                    userInfo: [NSLocalizedDescriptionKey: "Document is too large. PDFs must be under 16 MB."]
                )
            }
        }
    }

    /// Returns the first completed result from `operation` or throws `onTimeout()` if `seconds` elapse first.
    private func raceWithTimeout(
        seconds: TimeInterval,
        operation: @escaping () async throws -> Void,
        onTimeout: @escaping () -> Error
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw onTimeout()
            }
            _ = try await group.next()!
            group.cancelAll()
        }
    }

    private func raceWithTimeout<T>(
        seconds: TimeInterval,
        operation: @escaping () async throws -> T,
        onTimeout: @escaping () -> Error
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw onTimeout()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private func normalizedExtension(from fileName: String, fallbackType: CommunityAttachmentType) -> String {
        let ext = (fileName as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ext.isEmpty {
            return ".\(ext.lowercased())"
        }

        switch fallbackType {
        case .image:
            return ".jpg"
        case .video:
            return ".mp4"
        case .document:
            return ".pdf"
        }
    }

    private func firstNonEmptyString(from data: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = data[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    private func parseSentMindLoomInvitationRecipientIds(
        from documents: [QueryDocumentSnapshot],
        senderUid: String
    ) -> Set<String> {
        var recipientIds = Set<String>()
        for doc in documents {
            let context = ((doc.get("context") as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard context.contains("mindloom") else { continue }

            let recipientId = doc.reference.parent.parent?.documentID ?? ""
            guard !recipientId.isEmpty, recipientId != senderUid else { continue }

            let status = (doc.get("status") as? String ?? "pending")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch status {
            case "pending", "accepted", "matched":
                recipientIds.insert(recipientId)
            default:
                continue
            }
        }
        return recipientIds
    }

    private func isActiveCommunityDoc(_ data: [String: Any]) -> Bool {
        if (data["isDeleted"] as? Bool) == true { return false }
        let status = (data["status"] as? String)?.uppercased() ?? "ACTIVE"
        if ["DELETED", "REMOVED", "INACTIVE", "REJECTED", "HIDDEN", "ARCHIVED", "CLOSED", "DISABLED"].contains(status) {
            return false
        }
        return true
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        let text = nsError.localizedDescription.lowercased()
        return text.contains("permission_denied")
            || text.contains("insufficient permissions")
            || text.contains("missing or insufficient permissions")
    }

    private func dedupeMindLoomPosts(_ posts: [MindLoomPostRecord]) -> [MindLoomPostRecord] {
        var seen = Set<String>()
        var output: [MindLoomPostRecord] = []
        output.reserveCapacity(posts.count)

        for post in posts {
            let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(authorId)#\(postId)"
            if seen.contains(key) { continue }
            seen.insert(key)
            output.append(post)
        }
        return output
    }
}
