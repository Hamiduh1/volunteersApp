import Foundation
import UIKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage

final class ChatRepository {
    private static let unansweredCallTimeout: TimeInterval = 90

    private let db = Firestore.firestore()
    private let storage = Storage.storage()
    private let safetyRepository = UserSafetyRepository()
    private var userSummaryCache: [String: (name: String, photoUrl: String?)] = [:]
    /// One `users/{uid}` read serves both name/photo (enrich) and presence (inbox list).
    private var userInboxSnapshotCache: [String: (name: String, photoUrl: String?, presenceState: String, lastActiveAt: Timestamp?)] = [:]

    private func authBackedCurrentUserSummary(uid: String) -> (name: String, photoUrl: String?)? {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return nil }
        guard let authUser = Auth.auth().currentUser else { return nil }
        let authUid = authUser.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard authUid == cleanUid else { return nil }

        let cachedName = userSummaryCache[cleanUid]?.name
            ?? userInboxSnapshotCache[cleanUid]?.name
        let emailName = (authUser.email ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cachedPhoto = userSummaryCache[cleanUid]?.photoUrl ?? userInboxSnapshotCache[cleanUid]?.photoUrl
        let resolvedName = (cachedName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? (cachedName ?? "Member")
            : (!emailName.isEmpty ? emailName : "Member")
        return (resolvedName, cachedPhoto)
    }

    private func inferredChatType(chatType: String?, participants: [String]?) -> String {
        let normalized = (chatType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if normalized == "group" {
            return "group"
        }
        let participantCount = participants?.count ?? 0
        if normalized == "direct" || participantCount == 2 {
            return "direct"
        }
        return normalized
    }

    private func isDirectConversation(_ conversation: ChatConversationRecord) -> Bool {
        inferredChatType(chatType: conversation.chatType, participants: conversation.participants) == "direct"
    }

    private func isConversationHiddenForCurrentUser(
        _ conversation: ChatConversationRecord,
        currentUid: String
    ) -> Bool {
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return false }
        guard !isDirectConversation(conversation) else { return false }
        let exited = Set((conversation.exitedParticipantIds ?? []).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        })
        return exited.contains(cleanUid)
    }

    private func directPeerId(
        in conversation: ChatConversationRecord,
        currentUid: String
    ) -> String? {
        guard isDirectConversation(conversation) else { return nil }
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentUid.isEmpty else { return nil }

        let explicitOther = (conversation.otherParticipantId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicitOther.isEmpty, explicitOther != cleanCurrentUid {
            return explicitOther
        }

        return (conversation.participants ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty && $0 != cleanCurrentUid })
    }

    private func conversationRecency(_ conversation: ChatConversationRecord) -> Date {
        conversation.updatedAt?.dateValue()
            ?? conversation.lastMessageTimestamp?.dateValue()
            ?? conversation.lastCallTimestamp?.dateValue()
            ?? .distantPast
    }

    private func shouldPreferConversation(
        _ candidate: ChatConversationRecord,
        over existing: ChatConversationRecord
    ) -> Bool {
        let candidateHasExited = !(candidate.exitedParticipantIds ?? []).isEmpty
        let existingHasExited = !(existing.exitedParticipantIds ?? []).isEmpty
        if candidateHasExited != existingHasExited {
            return !candidateHasExited
        }

        let candidateDate = conversationRecency(candidate)
        let existingDate = conversationRecency(existing)
        if candidateDate != existingDate {
            return candidateDate > existingDate
        }

        let candidateId = candidate.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingId = existing.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return candidateId > existingId
    }

    private func preferredDirectConversation(
        from conversations: [ChatConversationRecord],
        currentUid: String,
        otherUid: String
    ) -> ChatConversationRecord? {
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOtherUid = otherUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentUid.isEmpty, !cleanOtherUid.isEmpty else { return nil }

        var best: ChatConversationRecord?
        for conversation in conversations {
            guard let peerId = directPeerId(in: conversation, currentUid: cleanCurrentUid),
                  peerId == cleanOtherUid else { continue }
            if let existing = best {
                if shouldPreferConversation(conversation, over: existing) {
                    best = conversation
                }
            } else {
                best = conversation
            }
        }
        return best
    }

    private func loadConversationDocument(conversationId: String) async throws -> ChatConversationRecord? {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else { return nil }

        let snap = try await db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .getDocument()

        guard snap.exists, let data = snap.data() else { return nil }
        return parseConversation(documentId: snap.documentID, data: data)
    }

    struct CreatedCallSession {
        let id: String
        let chatId: String
        let channelName: String
        let callType: String // "audio" | "video"
        let receiverId: String
        let receiverAppearsOnline: Bool
        let pushReachabilityWarning: String?
    }

    struct ConversationMessagingAvailability {
        let available: Bool
        let reason: String
    }

    struct ConversationCallAvailability {
        let available: Bool
        let reason: String
        let receiverAppearsOnline: Bool
        let canReachWhenAppClosed: Bool
        let pushReachabilityWarning: String?
    }
    
    private func assertUserCanAccessConversation(conversationId: String, uid: String) async throws {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty, !cleanUid.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 15, userInfo: [NSLocalizedDescriptionKey: "Conversation reference is missing."])
        }
        
        let snap = try await db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .getDocument()
        guard let data = snap.data() else {
            throw NSError(domain: "ChatRepository", code: 16, userInfo: [NSLocalizedDescriptionKey: "Conversation not found."])
        }
        
        let participants = data.firstStringArray(keys: ["participants"])
        guard participants.contains(cleanUid) else {
            throw NSError(domain: "ChatRepository", code: 17, userInfo: [NSLocalizedDescriptionKey: "You no longer have access to this conversation."])
        }
        
        let exited = data.firstStringArray(keys: ["exitedParticipantIds"])
        let rawChatType = (data.firstNonEmptyString(keys: ["chatType"]) ?? "").lowercased()
        let isExplicitGroup = rawChatType == "group"
        let isExplicitDirect = rawChatType == "direct"
        // Match Firestore rules: two-participant chats without explicit `group` are treated as direct.
        let inferredDirect = isExplicitDirect || (!isExplicitGroup && participants.count == 2)
        if exited.contains(cleanUid), !inferredDirect {
            throw NSError(domain: "ChatRepository", code: 18, userInfo: [NSLocalizedDescriptionKey: "You left this conversation."])
        }

        let chatType = isExplicitGroup ? "group" : (inferredDirect ? "direct" : rawChatType)
        if chatType == "direct",
           let otherUid = participants.first(where: { $0 != cleanUid })?.trimmingCharacters(in: .whitespacesAndNewlines),
           !otherUid.isEmpty {
            let blockedUserIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanUid)) ?? Set<String>()
            if blockedUserIds.contains(otherUid) {
                throw NSError(
                    domain: "ChatRepository",
                    code: 25,
                    userInfo: [NSLocalizedDescriptionKey: "Unblock this user before continuing this chat."]
                )
            }
        }
    }

    private func directoryRecord(
        from doc: QueryDocumentSnapshot,
        currentUid: String,
        blockedUserIds: Set<String>
    ) -> DirectoryUserRecord? {
        let data = doc.data()
        let uid = data.firstNonEmptyString(keys: ["uid"]) ?? doc.documentID
        guard uid != currentUid else { return nil }
        guard !blockedUserIds.contains(uid) else { return nil }

        let name = data.firstNonEmptyString(keys: ["name"]) ?? "Anonymous"
        let email = data.firstNonEmptyString(keys: ["email"]) ?? ""
        let username = data.firstNonEmptyString(keys: ["username"]) ?? ""
        let phone = data.firstNonEmptyString(keys: ["phoneNumber", "phone"]) ?? ""
        let profileImageUrl = data.firstNonEmptyString(keys: ["profileImageUrl", "profilePictureUrl", "avatarUrl"])
        return DirectoryUserRecord(
            id: doc.documentID,
            uid: uid,
            name: name,
            email: email,
            username: username,
            phoneNumber: phone,
            profileImageUrl: profileImageUrl
        )
    }

    func fetchDirectoryUsers(currentUid: String, limit: Int = 500) async throws -> [DirectoryUserRecord] {
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentUid.isEmpty else { return [] }
        let blockedUserIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanCurrentUid)) ?? Set<String>()

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .order(by: "name", descending: false)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            directoryRecord(from: doc, currentUid: cleanCurrentUid, blockedUserIds: blockedUserIds)
        }
    }

    /// Prefix search across the identifiers shown in the wallet recipient field.
    /// Each bounded query avoids a full-directory scan.
    func searchUsersForWalletRecipient(currentUid: String, query: String, limitPerVariant: Int = 10) async -> [DirectoryUserRecord] {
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

        var merged: [String: DirectoryUserRecord] = [:]

        for variant in variants {
            let nameQuery = usersRef
                .whereField("name", isGreaterThanOrEqualTo: variant)
                .whereField("name", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            if let snapshot = try? await nameQuery.getDocuments() {
                for doc in snapshot.documents {
                    if let record = directoryRecord(from: doc, currentUid: cleanCurrentUid, blockedUserIds: blockedUserIds) {
                        merged[record.uid] = record
                    }
                }
            }

            let phoneQuery = usersRef
                .whereField("phoneNumber", isGreaterThanOrEqualTo: variant)
                .whereField("phoneNumber", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            if let snapshot = try? await phoneQuery.getDocuments() {
                for doc in snapshot.documents {
                    if let record = directoryRecord(from: doc, currentUid: cleanCurrentUid, blockedUserIds: blockedUserIds) {
                        merged[record.uid] = record
                    }
                }
            }

            let usernameQuery = usersRef
                .whereField("username", isGreaterThanOrEqualTo: variant)
                .whereField("username", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            if let snapshot = try? await usernameQuery.getDocuments() {
                for doc in snapshot.documents {
                    if let record = directoryRecord(from: doc, currentUid: cleanCurrentUid, blockedUserIds: blockedUserIds) {
                        merged[record.uid] = record
                    }
                }
            }

            let emailQuery = usersRef
                .whereField("email", isGreaterThanOrEqualTo: variant)
                .whereField("email", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            if let snapshot = try? await emailQuery.getDocuments() {
                for doc in snapshot.documents {
                    if let record = directoryRecord(from: doc, currentUid: cleanCurrentUid, blockedUserIds: blockedUserIds) {
                        merged[record.uid] = record
                    }
                }
            }
        }

        return merged.values.sorted {
            let ln = $0.name.lowercased()
            let rn = $1.name.lowercased()
            if ln != rn { return ln < rn }
            return $0.email.lowercased() < $1.email.lowercased()
        }
    }

    /// Prefix search for User Directory (name, username, email, phone) — finds members outside the default A–Z page.
    func searchDirectoryUsers(currentUid: String, query: String, limitPerVariant: Int = 25) async -> [DirectoryUserRecord] {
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

        var merged: [String: DirectoryUserRecord] = [:]

        func absorb(_ snapshot: QuerySnapshot?) {
            guard let snapshot else { return }
            for doc in snapshot.documents {
                if let record = directoryRecord(from: doc, currentUid: cleanCurrentUid, blockedUserIds: blockedUserIds) {
                    merged[record.uid] = record
                }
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

            let emailQuery = usersRef
                .whereField("email", isGreaterThanOrEqualTo: variant)
                .whereField("email", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            absorb(try? await emailQuery.getDocuments())

            let phoneQuery = usersRef
                .whereField("phoneNumber", isGreaterThanOrEqualTo: variant)
                .whereField("phoneNumber", isLessThanOrEqualTo: variant + "\u{f8ff}")
                .limit(to: limitPerVariant)
            absorb(try? await phoneQuery.getDocuments())
        }

        return merged.values.sorted {
            let ln = $0.name.lowercased()
            let rn = $1.name.lowercased()
            if ln != rn { return ln < rn }
            return $0.email.lowercased() < $1.email.lowercased()
        }
    }

    func fetchSentDirectoryInvitations(senderUid: String) async throws -> Set<String> {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSenderUid.isEmpty else { return [] }

        let snapshot: QuerySnapshot
        do {
            snapshot = try await db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
                .whereField("senderId", isEqualTo: cleanSenderUid)
                .limit(to: 200)
                .getDocuments()
        } catch {
            if directoryIsPermissionDenied(error) {
                return []
            }
            throw error
        }

        return parseSentDirectoryInvitationRecipientIds(from: snapshot.documents, senderUid: cleanSenderUid)
    }

    func observeSentDirectoryInvitations(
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
                let recipientIds = self.parseSentDirectoryInvitationRecipientIds(
                    from: snapshot.documents,
                    senderUid: cleanSenderUid
                )
                onChange(.success(recipientIds))
            }
    }

    private func parseSentDirectoryInvitationRecipientIds(
        from documents: [QueryDocumentSnapshot],
        senderUid: String
    ) -> Set<String> {
        var recipientIds = Set<String>()
        for doc in documents {
            let context = ((doc.get("context") as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard context.contains("user directory") else { continue }

            let recipientId = doc.reference.parent.parent?.documentID ?? ""
            guard !recipientId.isEmpty, recipientId != senderUid else { continue }

            let status = directoryNormalizeInvitationStatus(doc.get("status") as? String)
            switch status {
            case "pending", "accepted", "matched":
                recipientIds.insert(recipientId)
            default:
                continue
            }
        }
        return recipientIds
    }

    private func directoryNormalizeInvitationStatus(_ raw: String?) -> String {
        (raw ?? "pending")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func directoryIsPermissionDenied(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied")
            || message.contains("insufficient permissions")
            || message.contains("missing or insufficient permissions")
    }

    func sendDirectoryChatInvitation(sender: AppSessionUser, recipient: DirectoryUserRecord) async throws {
        let senderUid = sender.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipientUid = recipient.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !senderUid.isEmpty else {
            throw NSError(
                domain: "ChatRepository",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "Authentication required."]
            )
        }
        if let authedUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
           !authedUid.isEmpty,
           authedUid != senderUid {
            throw NSError(
                domain: "ChatRepository",
                code: 19,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch. Please sign in again."]
            )
        }
        guard !recipientUid.isEmpty else {
            throw NSError(
                domain: "ChatRepository",
                code: 6,
                userInfo: [NSLocalizedDescriptionKey: "Invalid user selection."]
            )
        }
        guard recipientUid != senderUid else {
            throw NSError(
                domain: "ChatRepository",
                code: 20,
                userInfo: [NSLocalizedDescriptionKey: "You cannot invite yourself."]
            )
        }
        let blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: senderUid)
        if blockedUserIds.contains(recipientUid) {
            throw NSError(
                domain: "ChatRepository",
                code: 14,
                userInfo: [NSLocalizedDescriptionKey: "Unblock \(recipient.name) before sending a chat invitation."]
            )
        }
        let recipientBlockedIds = (try? await safetyRepository.fetchBlockedUserIds(uid: recipientUid)) ?? Set<String>()
        if recipientBlockedIds.contains(senderUid) {
            throw NSError(
                domain: "ChatRepository",
                code: 21,
                userInfo: [NSLocalizedDescriptionKey: "This user is not available for invitations."]
            )
        }

        let invitationRef = db.collection(FirestoreCollection.users.rawValue)
            .document(recipientUid)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .document(senderUid)

        let existing = try await invitationRef.getDocument()
        if existing.exists {
            let status = ((existing.data()?["status"] as? String) ?? "pending")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if status == "pending" {
                throw NSError(
                    domain: "ChatRepository",
                    code: 7,
                    userInfo: [NSLocalizedDescriptionKey: "Invitation already sent to \(recipient.name)."]
                )
            }
        }

        let senderSummary = try await fetchUserSummary(uid: senderUid)
        do {
            try await invitationRef.setData(
                [
                    "senderId": senderUid,
                    "senderName": senderSummary.name,
                    "senderProfilePicUrl": senderSummary.photoUrl as Any,
                    "status": "pending",
                    "source": "chat",
                    "timestamp": FieldValue.serverTimestamp(),
                    "context": "User Directory"
                ],
                merge: true
            )
        } catch {
            let nsError = error as NSError
            let lower = nsError.localizedDescription.lowercased()
            if lower.contains("permission_denied")
                || lower.contains("insufficient permissions")
                || lower.contains("missing or insufficient permissions") {
                throw NSError(
                    domain: "ChatRepository",
                    code: 21,
                    userInfo: [NSLocalizedDescriptionKey: "This user is not available for invitations."]
                )
            }
            throw error
        }
    }

    private func directParticipantPairKey(_ uidA: String, _ uidB: String) -> String {
        [uidA, uidB]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: "_")
    }

    private func fetchConversationDocuments(uid: String, limit: Int) async throws -> [QueryDocumentSnapshot] {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let collection = db.collection(FirestoreCollection.chats.rawValue)
            .whereField("participants", arrayContains: cleanUid)
        do {
            let byUpdatedAt = try await collection
                .order(by: "updatedAt", descending: true)
                .limit(to: limit)
                .getDocuments()
                .documents
            // Ordering by `updatedAt` drops chats that never had it set (e.g. server-created Blind Date chats).
            let byLastMessage = (try? await collection
                .order(by: "lastMessageTimestamp", descending: true)
                .limit(to: limit)
                .getDocuments()
                .documents) ?? []
            var seenIds = Set(byUpdatedAt.map(\.documentID))
            return byUpdatedAt + byLastMessage.filter { seenIds.insert($0.documentID).inserted }
        } catch {
            // Fallback when the composite index is still building.
            return try await collection
                .limit(to: limit)
                .getDocuments()
                .documents
        }
    }

    /// Fires (after the initial snapshot) whenever one of the user's most recent chats changes:
    /// a new message bumps `updatedAt`, and call summary fields change documents already in range.
    func observeConversationChanges(
        uid: String,
        limit: Int = 50,
        onChange: @escaping () -> Void
    ) -> ListenerRegistration {
        var isInitialSnapshot = true
        return db.collection(FirestoreCollection.chats.rawValue)
            .whereField("participants", arrayContains: uid.trimmingCharacters(in: .whitespacesAndNewlines))
            .order(by: "updatedAt", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snapshot, _ in
                guard let snapshot, !snapshot.metadata.hasPendingWrites else { return }
                if isInitialSnapshot {
                    isInitialSnapshot = false
                    return
                }
                onChange()
            }
    }

    private func touchConversationActivity(conversationId: String) async {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else { return }
        try? await db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .updateData(["updatedAt": FieldValue.serverTimestamp()])
    }

    func fetchConversations(uid: String, limit: Int = 200) async throws -> [ChatConversationRecord] {
        let snapshotDocuments = try await fetchConversationDocuments(uid: uid, limit: limit)

        let visibleConversations: [ChatConversationRecord] = snapshotDocuments.compactMap { doc -> ChatConversationRecord? in
            guard let parsed = parseConversation(doc) else { return nil }
            if isConversationHiddenForCurrentUser(parsed, currentUid: uid) { return nil }
            return parsed
        }

        var dedupedByKey: [String: ChatConversationRecord] = [:]
        for conversation in visibleConversations {
            let key: String
            if let otherUid = directPeerId(in: conversation, currentUid: uid) {
                key = "direct:\(otherUid)"
            } else {
                key = "chat:\((conversation.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines))"
            }

            if let existing = dedupedByKey[key] {
                if shouldPreferConversation(conversation, over: existing) {
                    dedupedByKey[key] = conversation
                }
            } else {
                dedupedByKey[key] = conversation
            }
        }

        let candidates = Array(dedupedByKey.values)

        var records: [ChatConversationRecord] = []
        records.reserveCapacity(candidates.count)
        try await withThrowingTaskGroup(of: ChatConversationRecord.self) { group in
            for parsed in candidates {
                group.addTask {
                    if let enriched = try? await self.enrichConversation(parsed, currentUid: uid) {
                        return enriched
                    }
                    return parsed
                }
            }
            for try await enriched in group {
                records.append(enriched)
            }
        }

        return records.sorted {
            let l = $0.updatedAt?.dateValue() ?? $0.lastMessageTimestamp?.dateValue() ?? .distantPast
            let r = $1.updatedAt?.dateValue() ?? $1.lastMessageTimestamp?.dateValue() ?? .distantPast
            return l > r
        }
    }

    func fetchConversation(conversationId: String, currentUid: String) async throws -> ChatConversationRecord? {
        guard var parsed = try await loadConversationDocument(conversationId: conversationId) else {
            return nil
        }

        if let otherUid = directPeerId(in: parsed, currentUid: currentUid),
           let preferredId = try await findExistingConversation(currentUid: currentUid, otherUid: otherUid) {
            let currentId = parsed.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cleanPreferredId = preferredId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanPreferredId.isEmpty,
               cleanPreferredId != currentId,
               let preferredConversation = try await loadConversationDocument(conversationId: cleanPreferredId) {
                parsed = preferredConversation
            }
        }

        if isConversationHiddenForCurrentUser(parsed, currentUid: currentUid) {
            return nil
        }

        return try await enrichConversation(parsed, currentUid: currentUid)
    }

    func createGroupConversation(
        creator: AppSessionUser,
        groupName: String,
        memberIds: [String],
        initialMessage: String
    ) async throws -> String {
        let cleanCreatorUid = creator.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanGroupName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCreatorUid.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 8, userInfo: [NSLocalizedDescriptionKey: "Authentication required."])
        }
        guard !cleanGroupName.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 9, userInfo: [NSLocalizedDescriptionKey: "Group name is required."])
        }

        var participants = memberIds
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != cleanCreatorUid }
        participants.append(cleanCreatorUid)
        participants = normalizedUnique(participants)

        // Two-person chats must go through an accepted chat invitation.
        guard participants.count >= 3 else {
            throw NSError(domain: "ChatRepository", code: 10, userInfo: [NSLocalizedDescriptionKey: "Select at least two members. To chat with one person, send them a chat invite."])
        }

        let creatorSummary = try await fetchUserSummary(uid: cleanCreatorUid)
        let cleanInitialMessage = initialMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let seedMessage = cleanInitialMessage.isEmpty ? "Group created by \(creatorSummary.name)." : cleanInitialMessage

        let conversationRef = db.collection(FirestoreCollection.chats.rawValue).document()
        let messageRef = conversationRef
            .collection(FirestoreSubcollection.messages.rawValue)
            .document()

        let batch = db.batch()
        var groupDoc: [String: Any] = [
            "chatType": "group",
            "groupName": cleanGroupName,
            "groupCreatorId": cleanCreatorUid,
            "participants": participants,
            "exitedParticipantIds": [] as [String],
        ]
        groupDoc.merge(
            androidChatSummaryPatch(
                previewText: seedMessage,
                messageRef: messageRef,
                senderId: cleanCreatorUid,
                lastMessageType: "TEXT"
            )
        ) { _, new in new }

        batch.setData(
            groupDoc,
            forDocument: conversationRef,
            merge: true
        )
        batch.setData(
            androidOutboundTextMessagePayload(
                senderId: cleanCreatorUid,
                senderDisplayName: creatorSummary.name,
                messageText: seedMessage,
                replyTo: nil
            ),
            forDocument: messageRef,
            merge: true
        )
        try await batch.commit()
        return conversationRef.documentID
    }

    func leaveGroupConversation(conversationId: String, userId: String) async throws {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty, !cleanUserId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 11, userInfo: [NSLocalizedDescriptionKey: "Missing group or user id."])
        }

        let chatRef = db.collection(FirestoreCollection.chats.rawValue).document(cleanConversationId)
        let snapshot = try await chatRef.getDocument()
        guard let data = snapshot.data() else {
            throw NSError(domain: "ChatRepository", code: 12, userInfo: [NSLocalizedDescriptionKey: "Conversation not found."])
        }

        let chatType = data.firstNonEmptyString(keys: ["chatType"])?.lowercased() ?? ""
        guard chatType == "group" else {
            throw NSError(domain: "ChatRepository", code: 13, userInfo: [NSLocalizedDescriptionKey: "This action is only available for groups."])
        }

        let participants = data.firstStringArray(keys: ["participants"])
        guard participants.contains(cleanUserId) else { return }

        var exitedParticipantIds = data.firstStringArray(keys: ["exitedParticipantIds"])
        if exitedParticipantIds.contains(cleanUserId) { return }
        exitedParticipantIds.append(cleanUserId)

        let userSummary = try await fetchUserSummary(uid: cleanUserId)
        let leaveMessage = "\(userSummary.name) left the group."
        let messageRef = chatRef.collection(FirestoreSubcollection.messages.rawValue).document()

        let batch = db.batch()
        var chatExitDoc: [String: Any] = ["exitedParticipantIds": exitedParticipantIds]
        chatExitDoc.merge(
            androidChatSummaryPatch(
                previewText: leaveMessage,
                messageRef: messageRef,
                senderId: cleanUserId,
                lastMessageType: "TEXT"
            )
        ) { _, new in new }
        batch.setData(
            chatExitDoc,
            forDocument: chatRef,
            merge: true
        )
        batch.setData(
            androidOutboundTextMessagePayload(
                senderId: cleanUserId,
                senderDisplayName: userSummary.name,
                messageText: leaveMessage,
                replyTo: nil
            ),
            forDocument: messageRef,
            merge: true
        )
        try await batch.commit()
    }

    func fetchMessages(conversationId: String, limit: Int = 150, assumeAccessValidated: Bool = false) async throws -> [ChatMessageRecord] {
        if !assumeAccessValidated, let currentUid = Auth.auth().currentUser?.uid {
            try await assertUserCanAccessConversation(conversationId: conversationId, uid: currentUid)
        }
        let snapshot = try await db.collection(FirestoreCollection.chats.rawValue)
            .document(conversationId)
            .collection(FirestoreSubcollection.messages.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap(parseMessage)
        .sorted {
            let l = $0.timestamp?.dateValue() ?? .distantPast
            let r = $1.timestamp?.dateValue() ?? .distantPast
            return l < r
        }
    }

    /// A just-sent message has no server timestamp until the write is acknowledged (indefinitely
    /// offline); sorting it as `.distantPast` would pin it to the top of the thread.
    private static func threadSortDate(_ message: ChatMessageRecord) -> Date {
        if let timestamp = message.timestamp { return timestamp.dateValue() }
        if let sentAtMs = message.clientSentAtMs { return Date(timeIntervalSince1970: Double(sentAtMs) / 1000) }
        return .distantFuture
    }

    func observeMessages(
        conversationId: String,
        limit: Int = 150,
        onChange: @escaping ([ChatMessageRecord]) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration {
        db.collection(FirestoreCollection.chats.rawValue)
            .document(conversationId)
            .collection(FirestoreSubcollection.messages.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let self, let snapshot else {
                    onChange([])
                    return
                }
                let messages = snapshot.documents
                    .compactMap(self.parseMessage)
                    .sorted { Self.threadSortDate($0) < Self.threadSortDate($1) }
                onChange(messages)
            }
    }

    func fetchLatestMessage(conversationId: String) async throws -> ChatMessageRecord? {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else { return nil }
        let snapshot = try await db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .collection(FirestoreSubcollection.messages.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: 1)
            .getDocuments()
        return snapshot.documents.compactMap(parseMessage).first
    }

    /// Single `users/{uid}` read shared by `fetchUserSummary`, `fetchPresenceState`, and inbox enrichment.
    private func loadUserInboxSnapshot(uid: String) async throws -> (name: String, photoUrl: String?, presenceState: String, lastActiveAt: Timestamp?) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = userInboxSnapshotCache[cleanUid] {
            return cached
        }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .getDocument()
        let data = snapshot.data() ?? [:]
        let name = data.firstNonEmptyString(keys: ["name", "username", "email"]) ?? "Unknown user"
        let photoUrl = data.firstNonEmptyString(keys: ["profilePictureUrl", "profileImageUrl", "avatarUrl"])
        let presenceState = (data["presenceState"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "offline"
        let lastActiveAt = data["lastActiveAt"] as? Timestamp
        let tuple = (name: name, photoUrl: photoUrl, presenceState: presenceState, lastActiveAt: lastActiveAt)
        userInboxSnapshotCache[cleanUid] = tuple
        userSummaryCache[cleanUid] = (name, photoUrl)
        return tuple
    }

    func fetchPresenceState(uid: String) async -> (state: String, lastActiveAt: Timestamp?)? {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return nil }
        guard let snapshot = try? await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .getDocument() else {
            return userInboxSnapshotCache[cleanUid].map { cached in
                (state: cached.presenceState, lastActiveAt: cached.lastActiveAt)
            }
        }

        let data = snapshot.data() ?? [:]
        let fallback = userInboxSnapshotCache[cleanUid]
        let name = data.firstNonEmptyString(keys: ["name", "username", "email"])
            ?? fallback?.name
            ?? "Unknown user"
        let photoUrl = data.firstNonEmptyString(keys: ["profilePictureUrl", "profileImageUrl", "avatarUrl"])
            ?? fallback?.photoUrl
        let presenceState = (data["presenceState"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "offline"
        let lastActiveAt = data["lastActiveAt"] as? Timestamp

        userInboxSnapshotCache[cleanUid] = (
            name: name,
            photoUrl: photoUrl,
            presenceState: presenceState,
            lastActiveAt: lastActiveAt
        )
        userSummaryCache[cleanUid] = (name, photoUrl)
        return (state: presenceState, lastActiveAt: lastActiveAt)
    }

    func fetchConversationMessagingAvailability(
        conversationId: String,
        currentUid: String,
        receiverId: String? = nil
    ) async throws -> ConversationMessagingAvailability {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReceiverId = (receiverId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else {
            return ConversationMessagingAvailability(available: false, reason: "NOT_FOUND")
        }
        guard !cleanCurrentUid.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 37, userInfo: [NSLocalizedDescriptionKey: "Authentication required."])
        }

        do {
            let availability = try await FunctionsService.shared.callMap(
                function: .getConversationMessagingAvailability,
                data: [
                    "chatId": cleanConversationId,
                ],
                requiresAppCheck: true
            )
            let available = availability["available"] as? Bool ?? false
            let reason = (availability["reason"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased() ?? (available ? "READY" : "UNKNOWN")
            return ConversationMessagingAvailability(available: available, reason: reason)
        } catch {
            guard !cleanReceiverId.isEmpty else {
                throw error
            }
            let fallback = try await fetchConversationCallAvailability(
                conversationId: cleanConversationId,
                receiverId: cleanReceiverId
            )
            let messagingAvailable = fallback.reason != "BLOCKED" && fallback.reason != "RECIPIENT_EXITED"
            return ConversationMessagingAvailability(
                available: messagingAvailable,
                reason: messagingAvailable ? "READY" : fallback.reason
            )
        }
    }

    func fetchConversationCallAvailability(
        conversationId: String,
        receiverId: String
    ) async throws -> ConversationCallAvailability {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReceiverId = receiverId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty, !cleanReceiverId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 38, userInfo: [NSLocalizedDescriptionKey: "Call participants are missing."])
        }

        let availability = try await FunctionsService.shared.callMap(
            function: .getConversationCallAvailability,
            data: [
                "chatId": cleanConversationId,
                "receiverId": cleanReceiverId,
            ],
            requiresAppCheck: true
        )
        let available = availability["available"] as? Bool ?? false
        let reason = (availability["reason"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? (available ? "READY" : "UNKNOWN")
        let receiverAppearsOnline = availability["recipientIsOnline"] as? Bool ?? false
        let canReachWhenAppClosed = availability["canReachWhenAppClosed"] as? Bool
            ?? ((availability["hasFcmToken"] as? Bool ?? false) || (availability["hasApnsVoipToken"] as? Bool ?? false))
        let pushReachabilityWarning: String? = {
            let raw = (availability["pushReachabilityWarning"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return raw.isEmpty ? nil : raw
        }()
        return ConversationCallAvailability(
            available: available,
            reason: reason,
            receiverAppearsOnline: receiverAppearsOnline,
            canReachWhenAppClosed: canReachWhenAppClosed,
            pushReachabilityWarning: pushReachabilityWarning
        )
    }

    /// Build a lightweight preview row without querying `messages` (see `lastMessageSenderId` on chat docs).
    static func inboxPreviewPlaceholder(from conversation: ChatConversationRecord) -> ChatMessageRecord? {
        var text = (conversation.lastMessageText ?? conversation.lastMessage ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            switch (conversation.lastMessageType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            case "IMAGE": text = "Photo"
            case "VIDEO": text = "Video"
            case "AUDIO": text = "Voice message"
            default: break
            }
        }
        guard !text.isEmpty else { return nil }
        let sid = conversation.lastMessageSenderId?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatMessageRecord(
            id: nil,
            senderId: sid,
            senderDisplayName: nil,
            messageText: text,
            text: text,
            timestamp: conversation.lastMessageTimestamp,
            isRead: nil,
            deliveredTo: nil,
            readBy: nil,
            messageType: nil,
            clientSentAtMs: nil,
            storagePath: nil,
            mediaUrl: nil,
            mediaType: nil,
            mediaStoragePath: nil,
            replyToMessageId: nil,
            replyToText: nil,
            replyToSenderId: nil,
            replyToSenderName: nil,
            isDeleted: nil,
            deletedAt: nil,
            deletedBy: nil
        )
    }

    private func androidClientSentAtMsNow() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func androidOutboundTextMessagePayload(
        senderId: String,
        senderDisplayName: String,
        messageText: String,
        replyTo: ChatMessageRecord?
    ) -> [String: Any] {
        let clean = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "senderId": senderId,
            "senderDisplayName": senderDisplayName,
            "messageText": clean,
            "text": clean,
            "timestamp": FieldValue.serverTimestamp(),
            "isRead": false,
            "deliveredTo": [:] as [String: Any],
            "readBy": [:] as [String: Any],
            "mediaUrl": NSNull(),
            "mediaType": NSNull(),
            "mediaStoragePath": NSNull(),
            "storagePath": NSNull(),
            "messageType": "TEXT",
            "clientSentAtMs": androidClientSentAtMsNow(),
            "isDeleted": false,
        ]
        payload.merge(replyPayload(from: replyTo)) { _, new in new }
        return payload
    }

    private func androidChatSummaryPatch(
        previewText: String,
        messageRef: DocumentReference,
        senderId: String,
        lastMessageType: String
    ) -> [String: Any] {
        let preview = previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            "lastMessage": preview,
            "lastMessageText": preview,
            "lastMessageTimestamp": FieldValue.serverTimestamp(),
            "lastMessageId": messageRef.documentID,
            "lastMessageSenderId": senderId,
            "lastMessageType": lastMessageType,
            "lastMessageDelivered": false,
            "lastMessageRead": false,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
    }

    private func coerceUidReceiptMap(_ value: Any?) -> [String: Timestamp]? {
        if let map = value as? [String: Timestamp] { return map }
        if let list = value as? [Any] {
            var out: [String: Timestamp] = [:]
            let sentinel = Timestamp(seconds: 1, nanoseconds: 0)
            for entry in list {
                if let uid = entry as? String {
                    let clean = uid.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { out[clean] = sentinel }
                }
            }
            return out.isEmpty ? nil : out
        }
        return nil
    }

    func sendMessage(
        conversationId: String,
        senderId: String,
        text: String,
        replyTo: ChatMessageRecord? = nil,
        skipAccessValidation: Bool = false
    ) async throws {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSenderId = senderId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard !cleanSenderId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 14, userInfo: [NSLocalizedDescriptionKey: "Missing sender id."])
        }
        guard !cleanConversationId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 15, userInfo: [NSLocalizedDescriptionKey: "Conversation reference is missing."])
        }

        if !skipAccessValidation {
            try await assertUserCanAccessConversation(conversationId: cleanConversationId, uid: cleanSenderId)
        }

        let senderSummary = try await fetchUserSummary(uid: cleanSenderId)

        let chatRef = db.collection(FirestoreCollection.chats.rawValue).document(cleanConversationId)
        let messageRef = chatRef.collection(FirestoreSubcollection.messages.rawValue).document()

        let payload = androidOutboundTextMessagePayload(
            senderId: cleanSenderId,
            senderDisplayName: senderSummary.name,
            messageText: cleanText,
            replyTo: replyTo
        )

        let batch = db.batch()
        batch.setData(payload, forDocument: messageRef)
        batch.setData(
            androidChatSummaryPatch(
                previewText: cleanText,
                messageRef: messageRef,
                senderId: cleanSenderId,
                lastMessageType: "TEXT"
            ),
            forDocument: chatRef,
            merge: true
        )
        try await batch.commit()
    }

    enum ChatMediaType: String {
        case image
        case video
        case audio

        var contentType: String {
            switch self {
            case .image: return "image/jpeg"
            case .video: return "video/quicktime"
            case .audio: return "audio/mp4"
            }
        }

        var fileExtension: String {
            switch self {
            case .image: return "jpg"
            case .video: return "mov"
            case .audio: return "m4a"
            }
        }

        var messageTypeUpper: String {
            switch self {
            case .image: return "IMAGE"
            case .video: return "VIDEO"
            case .audio: return "AUDIO"
            }
        }

        var previewLabel: String {
            switch self {
            case .image: return "Photo"
            case .video: return "Video"
            case .audio: return "Voice message"
            }
        }
    }

    private func safeAttachmentDescriptor(
        mediaType: ChatMediaType,
        contentTypeOverride: String?,
        fileExtensionOverride: String?
    ) -> (contentType: String, fileExtension: String) {
        switch mediaType {
        case .image:
            // The picker converts images to JPEG before upload, so ignore spoofable overrides.
            return ("image/jpeg", "jpg")
        case .video:
            let requestedContentType = (contentTypeOverride ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let requestedExtension = (fileExtensionOverride ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
                .lowercased()

            let allowedByExtension = [
                "mp4": "video/mp4",
                "mov": "video/quicktime",
                "m4v": "video/x-m4v",
                "webm": "video/webm",
                "3gp": "video/3gpp",
                "3gpp": "video/3gpp"
            ]
            let preferredExtensionByContentType = [
                "video/mp4": "mp4",
                "video/quicktime": "mov",
                "video/x-m4v": "m4v",
                "video/webm": "webm",
                "video/3gpp": "3gp"
            ]

            if let expectedContentType = allowedByExtension[requestedExtension],
               requestedContentType.isEmpty || requestedContentType == expectedContentType {
                return (expectedContentType, requestedExtension == "3gpp" ? "3gp" : requestedExtension)
            }

            if let preferredExtension = preferredExtensionByContentType[requestedContentType] {
                return (requestedContentType, preferredExtension)
            }

            // Android: unknown video MIME → default mp4 / video/mp4.
            return ("video/mp4", "mp4")
        case .audio:
            return ("audio/mp4", "m4a")
        }
    }

    /// Matches Android chat image pipeline: resize long edge, then JPEG quality loop until ≤ 8 MB (quality floor 0.52).
    private func chatOutgoingImageJPEGDataUnder8MB(from data: Data) throws -> Data {
        guard let image = UIImage(data: data) else {
            throw NSError(
                domain: "ChatRepository",
                code: 34,
                userInfo: [NSLocalizedDescriptionKey: "Could not read the selected photo."]
            )
        }
        let maxDimension: CGFloat = 2048
        let size = image.size
        let longestEdge = max(size.width, size.height)
        let normalized: UIImage
        if longestEdge > maxDimension, longestEdge > 0 {
            let scale = maxDimension / longestEdge
            let targetSize = CGSize(
                width: max(1, floor(size.width * scale)),
                height: max(1, floor(size.height * scale))
            )
            let renderer = UIGraphicsImageRenderer(size: targetSize)
            normalized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            normalized = image
        }

        let maxBytes = 8 * 1024 * 1024
        var quality: CGFloat = 0.92
        let qualityFloor: CGFloat = 0.52
        var best: Data?
        while quality >= qualityFloor - 0.001 {
            guard let jpeg = normalized.jpegData(compressionQuality: quality) else { break }
            best = jpeg
            if jpeg.count <= maxBytes {
                return jpeg
            }
            quality -= 0.06
        }
        throw NSError(
            domain: "ChatRepository",
            code: 35,
            userInfo: [NSLocalizedDescriptionKey: "Photos must be 8 MB or smaller after compression."]
        )
    }

    private func uploadChatAttachment(
        fileRef: StorageReference,
        uploadSourceFileURL: URL?,
        data: Data,
        metadata: StorageMetadata,
        onProgress: ((Double) -> Void)? = nil
    ) async throws {
        let timeoutSeconds: TimeInterval = uploadSourceFileURL == nil ? 180 : 900
        var uploadTask: StorageUploadTask?
        var progressHandle: String?
        defer {
            if let progressHandle, let uploadTask {
                uploadTask.removeObserver(withHandle: progressHandle)
            }
            uploadTask?.cancel()
        }

        try await withTimeout(seconds: timeoutSeconds) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                var didResume = false
                let completion: (StorageMetadata?, Error?) -> Void = { _, error in
                    guard !didResume else { return }
                    didResume = true
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
                if let uploadSourceFileURL {
                    uploadTask = fileRef.putFile(from: uploadSourceFileURL, metadata: metadata, completion: completion)
                } else {
                    uploadTask = fileRef.putData(data, metadata: metadata, completion: completion)
                }
                if let uploadTask {
                    progressHandle = uploadTask.observe(.progress) { snapshot in
                        guard let progress = snapshot.progress else { return }
                        onProgress?(progress.fractionCompleted)
                    }
                }
            }
        } onTimeout: {
            NSError(
                domain: "ChatRepository",
                code: 37,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        uploadSourceFileURL == nil
                            ? "Photo upload timed out. Try a smaller attachment or a stronger connection."
                            : "Video upload timed out. Try a shorter clip or a stronger connection."
                ]
            )
        }
    }

    private func resolveUploadedChatAttachmentURL(fileRef: StorageReference) async throws -> URL {
        try await withTimeout(seconds: 60) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                fileRef.downloadURL { url, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let url {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(
                            throwing: NSError(
                                domain: "ChatRepository",
                                code: 32,
                                userInfo: [NSLocalizedDescriptionKey: "Unable to resolve uploaded media URL."]
                            )
                        )
                    }
                }
            }
        } onTimeout: {
            NSError(
                domain: "ChatRepository",
                code: 38,
                userInfo: [NSLocalizedDescriptionKey: "Upload finished, but the media link took too long to become available. Please try again."]
            )
        }
    }

    private func withTimeout<T>(
        seconds: TimeInterval,
        operation: @escaping () async throws -> T,
        onTimeout: @escaping () -> Error
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                let nanos = UInt64(max(seconds, 0) * 1_000_000_000)
                try await Task.sleep(nanoseconds: nanos)
                throw onTimeout()
            }

            guard let firstFinished = try await group.next() else {
                throw onTimeout()
            }
            group.cancelAll()
            return firstFinished
        }
    }

    private func refreshFirebaseStorageAuthContextIfPossible() async {
        guard let user = Auth.auth().currentUser else { return }
        _ = try? await user.getIDTokenResult(forcingRefresh: true)
    }

    private func isRetriableStorageAuthError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == StorageErrorDomain,
              let code = StorageErrorCode(rawValue: nsError.code) else {
            return false
        }
        return code == .unauthorized || code == .unauthenticated
    }

    func sendMediaMessage(
        conversationId: String,
        sender: AppSessionUser,
        mediaType: ChatMediaType,
        data: Data,
        uploadSourceFileURL: URL? = nil,
        caption: String? = nil,
        contentTypeOverride: String? = nil,
        fileExtensionOverride: String? = nil,
        replyTo: ChatMessageRecord? = nil,
        skipAccessValidation: Bool = false,
        onProgress: ((Double) -> Void)? = nil
    ) async throws {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSenderId = sender.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 30, userInfo: [NSLocalizedDescriptionKey: "Conversation id is missing."])
        }
        guard !cleanSenderId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 31, userInfo: [NSLocalizedDescriptionKey: "Authentication required."])
        }

        let chatRef = db.collection(FirestoreCollection.chats.rawValue).document(cleanConversationId)
        if !skipAccessValidation {
            try await assertUserCanAccessConversation(conversationId: cleanConversationId, uid: cleanSenderId)
        }

        if let uploadSourceFileURL {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: uploadSourceFileURL.path, isDirectory: &isDirectory)
            guard exists, !isDirectory.boolValue else {
                throw NSError(
                    domain: NSCocoaErrorDomain,
                    code: 260,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Selected attachment file is no longer available. Please choose the photo, video, or voice message again."
                    ]
                )
            }
        }

        let bytesToUpload: Data
        if mediaType == .image {
            bytesToUpload = try chatOutgoingImageJPEGDataUnder8MB(from: data)
        } else {
            bytesToUpload = data
        }

        let videoMaxBytes = 20 * 1024 * 1024
        let audioMaxBytes = 8 * 1024 * 1024
        if mediaType == .video || mediaType == .audio {
            let fileBytes: Int = {
                if let uploadSourceFileURL,
                   let values = try? uploadSourceFileURL.resourceValues(forKeys: [.fileSizeKey]),
                   let fileSize = values.fileSize {
                    return fileSize
                }
                return bytesToUpload.count
            }()
            if mediaType == .video {
                guard fileBytes > 0, fileBytes <= videoMaxBytes else {
                    throw NSError(
                        domain: "ChatRepository",
                        code: 33,
                        userInfo: [NSLocalizedDescriptionKey: "Video must be under 20 MB."]
                    )
                }
            } else {
                guard fileBytes > 0, fileBytes <= audioMaxBytes else {
                    throw NSError(
                        domain: "ChatRepository",
                        code: 38,
                        userInfo: [NSLocalizedDescriptionKey: "Voice message must be under 8 MB."]
                    )
                }
            }
        }

        // Android: best-effort App Check refresh before Storage (getAppCheckToken(true)).
        do {
            try await AppCheckPreflight.ensureTokenReady(forcingRefresh: true)
        } catch {
            throw NSError(
                domain: "ChatRepository",
                code: 36,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Media upload could not start because the app security check failed. Reopen the app and try again.",
                    NSUnderlyingErrorKey: error
                ]
            )
        }
        await refreshFirebaseStorageAuthContextIfPossible()

        let senderSummary = try await fetchUserSummary(uid: cleanSenderId)

        // Reserve message id first; Storage path must be chat_attachments/{chatId}/{messageId}.ext
        let messageRef = chatRef.collection(FirestoreSubcollection.messages.rawValue).document()

        let attachment = safeAttachmentDescriptor(
            mediaType: mediaType,
            contentTypeOverride: contentTypeOverride,
            fileExtensionOverride: fileExtensionOverride
        )
        let storagePath =
            "\(StorageFolder.chatAttachments.rawValue)/\(cleanConversationId)/\(messageRef.documentID).\(attachment.fileExtension)"
        let fileRef = storage.reference().child(storagePath)

        // Android Storage metadata: Content-Type + custom chatId, messageId, uploaderUid only.
        let metadata = StorageMetadata()
        metadata.contentType = attachment.contentType
        metadata.customMetadata = [
            "chatId": cleanConversationId,
            "messageId": messageRef.documentID,
            "uploaderUid": cleanSenderId,
        ]

        do {
            try await uploadChatAttachment(
                fileRef: fileRef,
                uploadSourceFileURL: uploadSourceFileURL,
                data: bytesToUpload,
                metadata: metadata,
                onProgress: onProgress
            )
        } catch {
            guard isRetriableStorageAuthError(error) else {
                throw error
            }
            try await AppCheckPreflight.ensureTokenReady(forcingRefresh: true)
            await refreshFirebaseStorageAuthContextIfPossible()
            try await uploadChatAttachment(
                fileRef: fileRef,
                uploadSourceFileURL: uploadSourceFileURL,
                data: bytesToUpload,
                metadata: metadata,
                onProgress: onProgress
            )
        }

        let downloadUrl = try await resolveUploadedChatAttachmentURL(fileRef: fileRef)

        let cleanCaption = (caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let previewSubtitle = cleanCaption.isEmpty ? mediaType.previewLabel : cleanCaption
        let messageTypeUpper = mediaType.messageTypeUpper
        var payload: [String: Any] = [
            "senderId": cleanSenderId,
            "senderDisplayName": senderSummary.name,
            "messageText": cleanCaption.isEmpty ? "" : cleanCaption,
            "text": cleanCaption.isEmpty ? "" : cleanCaption,
            "timestamp": FieldValue.serverTimestamp(),
            "isRead": false,
            "deliveredTo": [:] as [String: Any],
            "readBy": [:] as [String: Any],
            "mediaUrl": downloadUrl.absoluteString,
            "mediaType": mediaType.rawValue,
            "mediaStoragePath": storagePath,
            "storagePath": storagePath,
            "messageType": messageTypeUpper,
            "clientSentAtMs": androidClientSentAtMsNow(),
            "isDeleted": false,
        ]
        payload.merge(replyPayload(from: replyTo)) { _, new in new }

        do {
            let batch = db.batch()
            batch.setData(payload, forDocument: messageRef)
            batch.setData(
                androidChatSummaryPatch(
                    previewText: previewSubtitle,
                    messageRef: messageRef,
                    senderId: cleanSenderId,
                    lastMessageType: messageTypeUpper
                ),
                forDocument: chatRef,
                merge: true
            )
            try await batch.commit()
        } catch {
            try? await fileRef.delete()
            throw error
        }
    }

    func softDeleteMessage(conversationId: String, messageId: String, currentUid: String) async throws {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMessageId = messageId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty, !cleanMessageId.isEmpty, !cleanUid.isEmpty else { return }

        try await assertUserCanAccessConversation(conversationId: cleanConversationId, uid: cleanUid)

        let messageRef = db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .collection(FirestoreSubcollection.messages.rawValue)
            .document(cleanMessageId)
        let existingMessage = try? await messageRef.getDocument()
        let storagePath = existingMessage?.data()?.firstNonEmptyString(keys: ["mediaStoragePath", "storagePath"])

        try await messageRef.updateData([
            "isDeleted": true,
            "deletedAt": FieldValue.serverTimestamp(),
            "deletedBy": cleanUid,
            "messageText": "Message deleted",
            "text": "Message deleted",
            "mediaUrl": NSNull(),
            "mediaType": NSNull(),
            "mediaStoragePath": NSNull(),
            "storagePath": NSNull(),
            "messageType": NSNull(),
            "updatedAt": FieldValue.serverTimestamp(),
        ])

        // Otherwise every inbox and push preview keeps showing the deleted text.
        let chatRef = db.collection(FirestoreCollection.chats.rawValue).document(cleanConversationId)
        if let chatData = (try? await chatRef.getDocument())?.data(),
           (chatData["lastMessageId"] as? String) == cleanMessageId,
           (chatData["lastMessageSenderId"] as? String) == cleanUid {
            try? await chatRef.updateData([
                "lastMessage": "Message deleted",
                "lastMessageText": "Message deleted",
                "lastMessageType": "TEXT",
            ])
        }

        if let storagePath = storagePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !storagePath.isEmpty {
            try? await storage.reference().child(storagePath).delete()
        }
    }

    private func replyPayload(from message: ChatMessageRecord?) -> [String: Any] {
        guard let message,
              let messageId = message.id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !messageId.isEmpty,
              message.isDeleted != true else {
            return [:]
        }

        let text = message.messageText?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? message.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? {
                let mt = (message.messageType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if mt == "VIDEO" { return "Video" }
                if mt == "IMAGE" { return "Photo" }
                if mt == "AUDIO" { return "Voice message" }
                let legacy = message.mediaType?.lowercased() ?? ""
                if legacy == "video" { return "Video" }
                if legacy == "image" { return "Photo" }
                if legacy == "audio" { return "Voice message" }
                return "Message"
            }()

        return [
            "replyToMessageId": messageId,
            "replyToText": String(text.prefix(140)),
            "replyToSenderId": message.senderId ?? "",
            "replyToSenderName": message.senderDisplayName ?? "Member"
        ]
    }

    func markMessagesDelivered(conversationId: String, currentUid: String, messageIds: [String]) async {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let unique = Array(Set(messageIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleanConversationId.isEmpty, !cleanUid.isEmpty, !unique.isEmpty else { return }

        let base = db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .collection(FirestoreSubcollection.messages.rawValue)

        var batch = db.batch()
        var ops = 0
        for messageId in unique {
            // Use `updateData` (not `setData(merge:)`) so only receipt fields change; matches
            // `isMessageReceiptPatch()` in `firestore.rules` and avoids merge side effects on
            // unrelated message fields.
            batch.updateData(
                [
                    "deliveredTo.\(cleanUid)": FieldValue.serverTimestamp(),
                ],
                forDocument: base.document(messageId)
            )
            ops += 1
            if ops >= 450 {
                do { try await batch.commit() } catch { return }
                batch = db.batch()
                ops = 0
            }
        }
        if ops > 0 {
            do { try await batch.commit() } catch { return }
        }
    }

    func markMessagesRead(conversationId: String, currentUid: String, messageIds: [String]) async {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let unique = Array(Set(messageIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleanConversationId.isEmpty, !cleanUid.isEmpty, !unique.isEmpty else { return }

        let base = db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .collection(FirestoreSubcollection.messages.rawValue)

        var batch = db.batch()
        var ops = 0
        for messageId in unique {
            // Receipt UI uses `readBy` / `deliveredTo` maps only. Omit `isRead` so updates match
            // the rules branch that allows readBy-only patches without coupling to `isRead`.
            batch.updateData(
                [
                    "readBy.\(cleanUid)": FieldValue.serverTimestamp(),
                ],
                forDocument: base.document(messageId)
            )
            ops += 1
            if ops >= 450 {
                do { try await batch.commit() } catch { return }
                batch = db.batch()
                ops = 0
            }
        }
        if ops > 0 {
            do { try await batch.commit() } catch { return }
        }
    }

    func fetchInvitations(uid: String, limit: Int = 100) async throws -> [UserInvitationRecord] {
        var userInvites: QuerySnapshot?
        var chatInvites: QuerySnapshot?
        var blindDateInvites: QuerySnapshot?
        var lastError: Error?

        do {
            userInvites = try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.invitations.rawValue)
                .limit(to: limit)
                .getDocuments()
        } catch {
            lastError = error
        }

        do {
            chatInvites = try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.chatInvitations.rawValue)
                .limit(to: limit)
                .getDocuments()
        } catch {
            lastError = error
        }

        do {
            blindDateInvites = try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
                .limit(to: limit)
                .getDocuments()
        } catch {
            lastError = error
        }

        if userInvites == nil, chatInvites == nil, blindDateInvites == nil, let lastError {
            throw lastError
        }

        var merged: [String: UserInvitationRecord] = [:]
        for doc in userInvites?.documents ?? [] {
            guard let parsed = parseUserInvitation(doc) else { continue }
            // Dating Loop uses this legacy collection as its private like ledger.
            // Keep those reactions in Dating Hub instead of presenting them as chat invitations.
            guard !Self.isDatingLoopInvitation(parsed) else { continue }
            let invite = await enrichInvitation(parsed)
            let key = "chat:\(invite.id ?? doc.documentID):\(invite.senderId ?? "")"
            merged[key] = invite
        }

        for doc in chatInvites?.documents ?? [] {
            guard let parsed = parseLegacyInvitation(doc) else { continue }
            let invite = await enrichInvitation(parsed)
            let key = "legacy:\(invite.id ?? doc.documentID):\(invite.senderId ?? "")"
            merged[key] = invite
        }

        for doc in blindDateInvites?.documents ?? [] {
            guard let parsed = parseBlindDateInvitation(doc) else { continue }
            let invite = await enrichInvitation(parsed)
            let key = "blind_date:\(invite.id ?? doc.documentID):\(invite.senderId ?? "")"
            merged[key] = invite
        }

        return merged.values.sorted {
            let l = $0.timestamp?.dateValue() ?? .distantPast
            let r = $1.timestamp?.dateValue() ?? .distantPast
            return l > r
        }
    }

    static func isDatingLoopInvitation(_ invitation: UserInvitationRecord) -> Bool {
        (invitation.context ?? "").lowercased().contains("dating loop")
    }

    func acceptInvitation(uid: String, invitation: UserInvitationRecord) async throws -> String {
        let cleanAcceptor = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let senderId = invitation.senderId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source = (invitation.source ?? "chat").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let invitationId = invitation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? senderId
        guard !cleanAcceptor.isEmpty else {
            throw NSError(
                domain: "ChatRepository",
                code: 37,
                userInfo: [NSLocalizedDescriptionKey: "Authentication required."]
            )
        }
        guard !senderId.isEmpty else {
            throw NSError(
                domain: "ChatRepository",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invitation sender is missing."]
            )
        }

        if source == "blind_date" {
            let result = try await FunctionsService.shared.call(
                function: .acceptBlindDateInvitation,
                data: ["senderId": senderId],
                requiresAppCheck: true
            )
            var resolvedChatId = ""
            if let chatId = parseChatId(from: result), !chatId.isEmpty {
                resolvedChatId = chatId
            } else if let existingConversationId = try await findExistingConversation(currentUid: cleanAcceptor, otherUid: senderId) {
                resolvedChatId = existingConversationId
            }
            // acceptBlindDateInvitation already updates invitation + profile state server-side.
            if !resolvedChatId.isEmpty {
                await touchConversationActivity(conversationId: resolvedChatId)
            }
            return resolvedChatId
        }

        if Self.isDatingLoopInvitation(invitation) {
            // A Dating Loop like-back is a match only; the paid chat opens on Blind Date.
            try await markInvitationAccepted(
                uid: cleanAcceptor,
                invitation: invitation,
                invitationId: invitationId,
                matchedChatId: ""
            )
            return ""
        }

        if let existingConversationId = try await findExistingConversation(currentUid: cleanAcceptor, otherUid: senderId) {
            try await markInvitationAccepted(
                uid: cleanAcceptor,
                invitation: invitation,
                invitationId: invitationId,
                matchedChatId: existingConversationId
            )
            await touchConversationActivity(conversationId: existingConversationId)
            return existingConversationId
        }

        let acceptorSummary = try await fetchUserSummary(uid: cleanAcceptor)
        let senderSummary = try await fetchUserSummary(uid: senderId)
        let pairKey = directParticipantPairKey(cleanAcceptor, senderId)
        let conversationRef = db.collection(FirestoreCollection.chats.rawValue).document()
        let seedPreview = "Chat started! Say hi."
        let chatData: [String: Any] = [
            "chatType": "direct",
            "participants": [cleanAcceptor, senderId],
            "participantPairKey": pairKey,
            "participantDisplayNames": [
                cleanAcceptor: acceptorSummary.name,
                senderId: senderSummary.name,
            ],
            "exitedParticipantIds": [] as [String],
            "lastMessage": seedPreview,
            "lastMessageText": seedPreview,
            "lastMessageTimestamp": FieldValue.serverTimestamp(),
            "lastMessageSenderId": cleanAcceptor,
            "lastMessageType": "TEXT",
            "lastMessageDelivered": false,
            "lastMessageRead": false,
            "updatedAt": FieldValue.serverTimestamp(),
        ]

        let batch = db.batch()
        batch.setData(chatData, forDocument: conversationRef, merge: true)
        addInvitationAcceptMutation(
            batch: batch,
            uid: cleanAcceptor,
            invitation: invitation,
            invitationId: invitationId,
            matchedChatId: conversationRef.documentID
        )
        try await batch.commit()
        return conversationRef.documentID
    }

    func declineInvitation(uid: String, invitation: UserInvitationRecord) async throws {
        let senderId = invitation.senderId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source = (invitation.source ?? "chat").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let invitationId = invitation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? senderId
        guard !invitationId.isEmpty else {
            throw NSError(
                domain: "ChatRepository",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Invitation reference is missing."]
            )
        }

        if source == "legacy_chat" {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.chatInvitations.rawValue)
                .document(invitationId)
                .delete()
        } else if source == "blind_date" {
            _ = try await FunctionsService.shared.call(
                function: .declineBlindDateInvitation,
                data: ["senderId": invitationId],
                requiresAppCheck: true
            )
        } else {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.invitations.rawValue)
                .document(invitationId)
                .delete()
        }
    }

    func initiateCall(
        conversationId: String,
        callerUid: String,
        receiverUid: String,
        callType: String
    ) async throws -> CreatedCallSession {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCallerUid = callerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReceiverUid = receiverUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 3, userInfo: [NSLocalizedDescriptionKey: "Conversation id is missing."])
        }
        guard !cleanCallerUid.isEmpty, !cleanReceiverUid.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 4, userInfo: [NSLocalizedDescriptionKey: "Call participants are missing."])
        }
        guard cleanCallerUid != cleanReceiverUid else {
            throw NSError(domain: "ChatRepository", code: 22, userInfo: [NSLocalizedDescriptionKey: "You cannot call yourself."])
        }
        
        try await assertUserCanAccessConversation(conversationId: cleanConversationId, uid: cleanCallerUid)
        return try await initiateCall(
            conversation: ChatConversationRecord(
                id: cleanConversationId,
                chatType: "direct",
                groupName: nil,
                groupPhotoUrl: nil,
                groupCreatorId: nil,
                participants: [cleanCallerUid, cleanReceiverUid],
                exitedParticipantIds: [],
                otherParticipantId: cleanReceiverUid,
                otherParticipantName: nil,
                otherParticipantProfilePicUrl: nil,
                lastMessage: nil,
                lastMessageText: nil,
                lastMessageSenderId: nil,
                lastMessageId: nil,
                lastMessageType: nil,
                lastMessageDelivered: nil,
                lastMessageRead: nil,
                lastMessageTimestamp: nil,
                updatedAt: nil,
                lastCallType: nil,
                lastCallStatus: nil,
                lastCallTimestamp: nil,
                lastCallInitiatorId: nil,
                lastCallReceiverId: nil
            ),
            callerUid: cleanCallerUid,
            callType: callType
        )
    }

    func initiateCall(
        conversation: ChatConversationRecord,
        callerUid: String,
        callType: String
    ) async throws -> CreatedCallSession {
        let cleanConversationId = conversation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanCallerUid = callerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCallType = callType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let finalCallType = normalizedCallType == "video" ? "video" : "audio"

        guard !cleanConversationId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 3, userInfo: [NSLocalizedDescriptionKey: "Conversation id is missing."])
        }
        guard !cleanCallerUid.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 4, userInfo: [NSLocalizedDescriptionKey: "Call initiator is missing."])
        }
        
        try await assertUserCanAccessConversation(conversationId: cleanConversationId, uid: cleanCallerUid)

        // A group member can leave while this conversation is open. Seed the
        // call from the latest document so the batch never includes a now-exited
        // member, which Firestore rules intentionally reject.
        guard let currentConversation = try await loadConversationDocument(conversationId: cleanConversationId) else {
            throw NSError(domain: "ChatRepository", code: 16, userInfo: [NSLocalizedDescriptionKey: "Conversation not found."])
        }

        var participantIds = (currentConversation.participants ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let exited = Set((currentConversation.exitedParticipantIds ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        participantIds = participantIds.filter { !exited.contains($0) }
        guard participantIds.contains(cleanCallerUid) else {
            throw NSError(domain: "ChatRepository", code: 18, userInfo: [NSLocalizedDescriptionKey: "You left this conversation."])
        }
        participantIds = normalizedUnique(participantIds)

        let isGroup = currentConversation.isGroupChat || participantIds.count > 2
        let receiverId = participantIds.first { $0 != cleanCallerUid }
        guard let receiverId, !receiverId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 4, userInfo: [NSLocalizedDescriptionKey: "Call participants are missing."])
        }
        let sessionParticipantIds = participantIds.filter { $0 != cleanCallerUid }

        var receiverAppearsOnline = true
        var pushReachabilityWarning: String?
        if !isGroup {
            let callerBlockedIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanCallerUid)) ?? Set<String>()
            if callerBlockedIds.contains(receiverId) {
                throw NSError(domain: "ChatRepository", code: 23, userInfo: [NSLocalizedDescriptionKey: "Unblock this user before calling."])
            }
            let receiverBlockedIds = (try? await safetyRepository.fetchBlockedUserIds(uid: receiverId)) ?? Set<String>()
            if receiverBlockedIds.contains(cleanCallerUid) {
                throw NSError(domain: "ChatRepository", code: 24, userInfo: [NSLocalizedDescriptionKey: "This user is not available for calls."])
            }
            let availability = try await FunctionsService.shared.callMap(
                function: .getConversationCallAvailability,
                data: [
                    "chatId": cleanConversationId,
                    "receiverId": receiverId,
                ],
                requiresAppCheck: true
            )
            let available = availability["available"] as? Bool ?? false
            if !available {
                let reason = (availability["reason"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() ?? ""
                if reason == "CALL_IN_PROGRESS" {
                    throw NSError(domain: "ChatRepository", code: 25, userInfo: [NSLocalizedDescriptionKey: "A call is already in progress for this chat."])
                }
                throw NSError(domain: "ChatRepository", code: 24, userInfo: [NSLocalizedDescriptionKey: "This user is not available for calls."])
            }
            // A registered push route only tells us that delivery was attempted. The call screen
            // must stay on "Calling" until the recipient device reports that it has surfaced the
            // incoming call; see `ringingParticipantIds` in `ChatCallViewModel`.
            receiverAppearsOnline = false
            let warningRaw = (availability["pushReachabilityWarning"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            pushReachabilityWarning = warningRaw.isEmpty ? nil : warningRaw
        } else if try await hasActiveCallSession(chatId: cleanConversationId) {
            throw NSError(domain: "ChatRepository", code: 25, userInfo: [NSLocalizedDescriptionKey: "A call is already in progress for this chat."])
        }

        let sessionRef = db.collection(FirestoreCollection.callSessions.rawValue).document()
        let response = try await FunctionsService.shared.callMap(
            function: .createCallSession,
            data: [
                "sessionId": sessionRef.documentID,
                "chatId": cleanConversationId,
                "receiverId": receiverId,
                "participantIds": sessionParticipantIds,
                "callType": finalCallType,
            ],
            requiresAppCheck: true
        )
        let createdSessionId = (response["sessionId"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let createdChannelName = (response["agoraChannelName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let createdSessionId, !createdSessionId.isEmpty,
              let createdChannelName, !createdChannelName.isEmpty else {
            throw NSError(
                domain: "ChatRepository",
                code: 26,
                userInfo: [NSLocalizedDescriptionKey: "The call could not be created. Please try again."]
            )
        }
        return CreatedCallSession(
            id: createdSessionId,
            chatId: cleanConversationId,
            channelName: createdChannelName,
            callType: finalCallType,
            receiverId: receiverId,
            receiverAppearsOnline: receiverAppearsOnline,
            pushReachabilityWarning: pushReachabilityWarning
        )
    }

    private static func buildAgoraCallChannelName(chatId _: String, sessionId: String) -> String {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        var raw = "call_\(cleanSessionId)"
        raw = raw.replacingOccurrences(of: " ", with: "_")
        // Agora channel limit is 64 characters for the token function validation.
        if raw.count > 64 {
            raw = String(raw.prefix(64))
        }
        return raw
    }

    private func hasActiveCallSession(chatId: String) async throws -> Bool {
        let cleanChatId = chatId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanChatId.isEmpty else { return false }

        let snapshot = try await db.collection(FirestoreCollection.callSessions.rawValue)
            .whereField("chatId", isEqualTo: cleanChatId)
            .order(by: "createdAt", descending: true)
            .limit(to: 8)
            .getDocuments()

        let now = Date()
        for doc in snapshot.documents {
            let data = doc.data()
            let status = ((data["status"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard ["ringing", "accepted"].contains(status) else { continue }
            if status == "ringing",
               let createdAt = (data["createdAt"] as? Timestamp)?.dateValue(),
               now.timeIntervalSince(createdAt) > Self.unansweredCallTimeout {
                continue
            }
            return true
        }
        return false
    }

    private func findExistingConversation(currentUid: String, otherUid: String) async throws -> String? {
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOtherUid = otherUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentUid.isEmpty, !cleanOtherUid.isEmpty else { return nil }

        // Only query chats the signed-in user participates in. A bare `participantPairKey`
        // query is rejected by Firestore rules and surfaced as permission-denied in the UI.
        let snapshotDocuments = try await fetchConversationDocuments(uid: cleanCurrentUid, limit: 250)
        let candidates = snapshotDocuments.compactMap { doc in
            parseConversation(doc)
        }

        let pairKey = directParticipantPairKey(cleanCurrentUid, cleanOtherUid)
        if !pairKey.isEmpty {
            let pairMatches = candidates.filter {
                ($0.participantPairKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == pairKey
            }
            if let matched = preferredDirectConversation(
                from: pairMatches,
                currentUid: cleanCurrentUid,
                otherUid: cleanOtherUid
            )?.id?.trimmingCharacters(in: .whitespacesAndNewlines),
               !matched.isEmpty {
                return matched
            }
        }

        return preferredDirectConversation(
            from: candidates,
            currentUid: cleanCurrentUid,
            otherUid: cleanOtherUid
        )?.id
    }

    func findExistingDirectConversationId(currentUid: String, otherUid: String) async throws -> String? {
        let cleanCurrent = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOther = otherUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrent.isEmpty, !cleanOther.isEmpty else { return nil }
        guard cleanCurrent != cleanOther else { return nil }
        return try await findExistingConversation(currentUid: cleanCurrent, otherUid: cleanOther)
    }

    private func markInvitationAccepted(
        uid: String,
        invitation: UserInvitationRecord,
        invitationId: String,
        matchedChatId: String
    ) async throws {
        let source = (invitation.source ?? "").lowercased()
        let cleanMatchedChatId = matchedChatId.trimmingCharacters(in: .whitespacesAndNewlines)
        var acceptedPayload: [String: Any] = [
            "status": "accepted",
            "lastUpdatedAt": FieldValue.serverTimestamp(),
        ]
        if !cleanMatchedChatId.isEmpty {
            acceptedPayload["matchedChatId"] = cleanMatchedChatId
        }
        if source == "legacy_chat" {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.chatInvitations.rawValue)
                .document(invitationId)
                .delete()
        } else if source == "blind_date" {
            var blindDatePayload: [String: Any] = [
                "status": "accepted",
                "updatedAt": FieldValue.serverTimestamp(),
                "respondedAt": FieldValue.serverTimestamp(),
            ]
            if !cleanMatchedChatId.isEmpty {
                blindDatePayload["matchedChatId"] = cleanMatchedChatId
            }
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
                .document(invitationId)
                .setData(blindDatePayload, merge: true)
        } else {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.invitations.rawValue)
                .document(invitationId)
                .setData(acceptedPayload, merge: true)
        }
    }

    private func addInvitationAcceptMutation(
        batch: WriteBatch,
        uid: String,
        invitation: UserInvitationRecord,
        invitationId: String,
        matchedChatId: String
    ) {
        let source = (invitation.source ?? "").lowercased()
        let cleanMatchedChatId = matchedChatId.trimmingCharacters(in: .whitespacesAndNewlines)
        var acceptedPayload: [String: Any] = [
            "status": "accepted",
            "lastUpdatedAt": FieldValue.serverTimestamp(),
        ]
        if !cleanMatchedChatId.isEmpty {
            acceptedPayload["matchedChatId"] = cleanMatchedChatId
        }
        if source == "legacy_chat" {
            let legacyRef = db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.chatInvitations.rawValue)
                .document(invitationId)
            batch.deleteDocument(legacyRef)
        } else if source == "blind_date" {
            let inviteRef = db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
                .document(invitationId)
            batch.setData(
                [
                    "status": "accepted",
                    "updatedAt": FieldValue.serverTimestamp(),
                    "respondedAt": FieldValue.serverTimestamp()
                ],
                forDocument: inviteRef,
                merge: true
            )
        } else {
            let inviteRef = db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.invitations.rawValue)
                .document(invitationId)
            batch.setData(acceptedPayload, forDocument: inviteRef, merge: true)
        }
    }

    private func parseConversation(_ doc: QueryDocumentSnapshot) -> ChatConversationRecord? {
        if var decoded = try? doc.data(as: ChatConversationRecord.self) {
            decoded.id = doc.documentID
            return decoded
        }
        return parseConversation(documentId: doc.documentID, data: doc.data())
    }

    private func parseConversation(documentId: String, data: [String: Any]) -> ChatConversationRecord? {
        let lastMessage = data.firstNonEmptyString(keys: ["lastMessage", "lastMessageText", "message"])
        let lastMessageTimestamp = data.firstTimestamp(keys: ["lastMessageTimestamp", "timestamp", "updatedAt", "createdAt"])
        let lastMessageSenderId = data.firstNonEmptyString(keys: ["lastMessageSenderId", "lastSenderId", "lastMessageSender"])
        let lastMessageId = data.firstNonEmptyString(keys: ["lastMessageId"])
        let lastMessageType = data.firstNonEmptyString(keys: ["lastMessageType"])
        let lastCallTimestamp = data.firstTimestamp(keys: ["lastCallTimestamp"])
        let participants = data.firstStringArray(keys: ["participants"])
        let exitedParticipantIds = data.firstStringArray(keys: ["exitedParticipantIds"])
        let participantDisplayNames = data.firstStringDictionary(keys: ["participantDisplayNames"])
        return ChatConversationRecord(
            id: documentId,
            chatType: data.firstNonEmptyString(keys: ["chatType"]),
            groupName: data.firstNonEmptyString(keys: ["groupName"]),
            groupPhotoUrl: data.firstNonEmptyString(keys: ["groupPhotoUrl"]),
            groupCreatorId: data.firstNonEmptyString(keys: ["groupCreatorId"]),
            participants: participants,
            exitedParticipantIds: exitedParticipantIds,
            participantPairKey: data.firstNonEmptyString(keys: ["participantPairKey"]),
            participantDisplayNames: participantDisplayNames,
            otherParticipantId: data.firstNonEmptyString(keys: ["otherParticipantId", "otherUserId"]),
            otherParticipantName: data.firstNonEmptyString(keys: ["otherParticipantName", "otherUserName"]),
            otherParticipantProfilePicUrl: data.firstNonEmptyString(keys: ["otherParticipantProfilePicUrl", "otherParticipantProfileImageUrl"]),
            lastMessage: lastMessage,
            lastMessageText: lastMessage,
            lastMessageSenderId: lastMessageSenderId,
            lastMessageId: lastMessageId,
            lastMessageType: lastMessageType,
            lastMessageDelivered: data["lastMessageDelivered"] as? Bool,
            lastMessageRead: data["lastMessageRead"] as? Bool,
            lastMessageTimestamp: lastMessageTimestamp,
            updatedAt: data.firstTimestamp(keys: ["updatedAt", "lastMessageTimestamp", "createdAt"]),
            lastCallType: data.firstNonEmptyString(keys: ["lastCallType"]),
            lastCallStatus: data.firstNonEmptyString(keys: ["lastCallStatus"]),
            lastCallTimestamp: lastCallTimestamp,
            lastCallInitiatorId: data.firstNonEmptyString(keys: ["lastCallInitiatorId"]),
            lastCallReceiverId: data.firstNonEmptyString(keys: ["lastCallReceiverId"])
        )
    }

    private func parseMessage(_ doc: QueryDocumentSnapshot) -> ChatMessageRecord? {
        let data = doc.data()
        var message: ChatMessageRecord
        if var decoded = try? doc.data(as: ChatMessageRecord.self) {
            message = decoded
            message.id = doc.documentID
        } else {
            let senderId = data.firstNonEmptyString(keys: ["senderId", "fromId", "userId"])
            let senderDisplayName = data.firstNonEmptyString(keys: ["senderDisplayName", "senderName"])
            let text = data.firstNonEmptyString(keys: ["messageText", "text", "message", "body"])
            let timestamp = data.firstTimestamp(keys: ["timestamp", "createdAt", "sentAt"])
            let clientSentAtMs: Int64? = {
                if let n = data["clientSentAtMs"] as? NSNumber { return n.int64Value }
                return nil
            }()
            message = ChatMessageRecord(
                id: doc.documentID,
                senderId: senderId,
                senderDisplayName: senderDisplayName,
                messageText: text,
                text: text,
                timestamp: timestamp,
                isRead: data["isRead"] as? Bool,
                deliveredTo: coerceUidReceiptMap(data["deliveredTo"]),
                readBy: coerceUidReceiptMap(data["readBy"]),
                messageType: data.firstNonEmptyString(keys: ["messageType"]),
                clientSentAtMs: clientSentAtMs,
                storagePath: data.firstNonEmptyString(keys: ["storagePath"]),
                mediaUrl: data.firstNonEmptyString(keys: ["mediaUrl"]),
                mediaType: data.firstNonEmptyString(keys: ["mediaType"]),
                mediaStoragePath: data.firstNonEmptyString(keys: ["mediaStoragePath"]),
                replyToMessageId: data.firstNonEmptyString(keys: ["replyToMessageId"]),
                replyToText: data.firstNonEmptyString(keys: ["replyToText"]),
                replyToSenderId: data.firstNonEmptyString(keys: ["replyToSenderId"]),
                replyToSenderName: data.firstNonEmptyString(keys: ["replyToSenderName"]),
                isDeleted: data["isDeleted"] as? Bool,
                deletedAt: data["deletedAt"] as? Timestamp,
                deletedBy: data.firstNonEmptyString(keys: ["deletedBy"])
            )
        }

        mergeChatMessageAliasesFromRawData(into: &message, data: data)
        sanitizeMessageMedia(&message, document: doc)
        return message
    }

    /// `Firestore.Decodable` can succeed while ignoring legacy / cross-client field names (`body`, `fromId`, …),
    /// which made bubbles look “empty” on one device even though the document had text.
    private func mergeChatMessageAliasesFromRawData(into message: inout ChatMessageRecord, data: [String: Any]) {
        let currentText = (message.messageText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let currentAlt = (message.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if currentText.isEmpty && currentAlt.isEmpty {
            let merged = data.firstNonEmptyString(keys: ["messageText", "text", "message", "body", "content"])
            message.messageText = merged
            message.text = merged
        }

        let sender = (message.senderId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if sender.isEmpty {
            message.senderId = data.firstNonEmptyString(keys: ["senderId", "fromId", "userId", "uid", "authorId"])
        }

        let name = (message.senderDisplayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            message.senderDisplayName = data.firstNonEmptyString(keys: [
                "senderDisplayName", "senderName", "displayName", "fromName", "authorName"
            ])
        }

        if message.timestamp == nil {
            message.timestamp = data.firstTimestamp(keys: ["timestamp", "createdAt", "sentAt", "serverTimestamp"])
        }

        if (message.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message.mediaUrl = data.firstNonEmptyString(keys: ["mediaUrl", "mediaURL", "imageUrl", "videoUrl", "attachmentUrl"])
        }
        if (message.mediaStoragePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message.mediaStoragePath = data.firstNonEmptyString(keys: ["mediaStoragePath", "storagePath", "imagePathInStorage"])
        }
        if (message.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message.mediaType = data.firstNonEmptyString(keys: ["mediaType", "attachmentType"])
        }

        let lowerMedia = (message.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowerMedia != ChatMediaType.image.rawValue
            && lowerMedia != ChatMediaType.video.rawValue
            && lowerMedia != ChatMediaType.audio.rawValue {
            let upperType = data.firstNonEmptyString(keys: ["messageType"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased() ?? ""
            if upperType == "IMAGE" {
                message.mediaType = ChatMediaType.image.rawValue
            } else if upperType == "VIDEO" {
                message.mediaType = ChatMediaType.video.rawValue
            } else if upperType == "AUDIO" {
                message.mediaType = ChatMediaType.audio.rawValue
            }
            if message.messageType == nil, !upperType.isEmpty {
                message.messageType = data.firstNonEmptyString(keys: ["messageType"])
            }
        } else if (message.messageType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message.messageType = lowerMedia == ChatMediaType.image.rawValue
                ? "IMAGE"
                : (lowerMedia == ChatMediaType.audio.rawValue ? "AUDIO" : "VIDEO")
        }

        if message.clientSentAtMs == nil, let n = data["clientSentAtMs"] as? NSNumber {
            message.clientSentAtMs = n.int64Value
        }
        if (message.storagePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let sp = data.firstNonEmptyString(keys: ["storagePath"]) {
            message.storagePath = sp
            let existingPath = (message.mediaStoragePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if existingPath.isEmpty {
                message.mediaStoragePath = sp
            }
        } else if (message.storagePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let mp = (message.mediaStoragePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !mp.isEmpty {
                message.storagePath = mp
            }
        }

        if message.deliveredTo == nil {
            message.deliveredTo = coerceUidReceiptMap(data["deliveredTo"])
        }
        if message.readBy == nil {
            message.readBy = coerceUidReceiptMap(data["readBy"])
        }
    }

    private func sanitizeMessageMedia(_ message: inout ChatMessageRecord, document: QueryDocumentSnapshot) {
        let chatId = document.reference.parent.parent?.documentID.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let storagePath = message.mediaStoragePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !chatId.isEmpty,
              !storagePath.isEmpty,
              storagePath.hasPrefix("\(StorageFolder.chatAttachments.rawValue)/\(chatId)/") else {
            message.mediaUrl = nil
            message.mediaType = nil
            message.mediaStoragePath = nil
            message.storagePath = nil
            return
        }

        let mediaUrl = message.mediaUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: mediaUrl), url.scheme == "https" else {
            message.mediaUrl = nil
            message.mediaType = nil
            message.mediaStoragePath = nil
            message.storagePath = nil
            return
        }
        let host = (url.host ?? "").lowercased()
        let hostOk = host == "firebasestorage.googleapis.com"
            || host.contains("firebasestorage.googleapis.com")
            || host.contains("firebasestorage.app")
        guard hostOk else {
            message.mediaUrl = nil
            message.mediaType = nil
            message.mediaStoragePath = nil
            message.storagePath = nil
            return
        }

        var storagePathEncodingAllowed = CharacterSet.urlPathAllowed
        storagePathEncodingAllowed.remove(charactersIn: "/")
        let encodedSlashPath = storagePath.replacingOccurrences(of: "/", with: "%2F")
        let encodedStoragePath = storagePath.addingPercentEncoding(withAllowedCharacters: storagePathEncodingAllowed) ?? storagePath
        let absolute = url.absoluteString
        let decodedUrlString = absolute.removingPercentEncoding ?? absolute
        let pathRecognized =
            absolute.contains(encodedSlashPath)
            || absolute.contains(encodedStoragePath)
            || absolute.contains(storagePath)
            || decodedUrlString.contains(storagePath)
        guard pathRecognized else {
            message.mediaUrl = nil
            message.mediaType = nil
            message.mediaStoragePath = nil
            message.storagePath = nil
            return
        }

        let type = message.mediaType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if type != ChatMediaType.image.rawValue
            && type != ChatMediaType.video.rawValue
            && type != ChatMediaType.audio.rawValue {
            message.mediaUrl = nil
            message.mediaType = nil
            message.mediaStoragePath = nil
            message.storagePath = nil
        }
    }

    private func parseUserInvitation(_ doc: QueryDocumentSnapshot) -> UserInvitationRecord? {
        let data = doc.data()
        let senderId = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let timestamp = data.firstTimestamp(keys: ["timestamp", "createdAt", "updatedAt"])
        return UserInvitationRecord(
            id: doc.documentID,
            senderId: senderId,
            senderName: data.firstNonEmptyString(keys: ["senderName", "senderDisplayName", "inviterName"]),
            inviterName: data.firstNonEmptyString(keys: ["inviterName", "senderName"]),
            senderEmail: data.firstNonEmptyString(keys: ["senderEmail", "email"]),
            senderProfileImageUrl: data.firstNonEmptyString(keys: ["senderProfileImageUrl", "senderProfilePicUrl", "senderAvatarUrl"]),
            status: data.firstNonEmptyString(keys: ["status"]) ?? "pending",
            source: data.firstNonEmptyString(keys: ["source"]) ?? "chat",
            context: data.firstNonEmptyString(keys: ["context", "origin"]),
            matchedChatId: data.firstNonEmptyString(keys: ["matchedChatId", "chatId"]),
            timestamp: timestamp
        )
    }

    private func parseLegacyInvitation(_ doc: QueryDocumentSnapshot) -> UserInvitationRecord? {
        let data = doc.data()
        let senderId = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let timestamp = data.firstTimestamp(keys: ["timestamp", "createdAt", "updatedAt"])
        return UserInvitationRecord(
            id: doc.documentID,
            senderId: senderId,
            senderName: data.firstNonEmptyString(keys: ["senderName"]),
            inviterName: data.firstNonEmptyString(keys: ["inviterName", "senderName"]),
            senderEmail: data.firstNonEmptyString(keys: ["senderEmail", "email"]),
            senderProfileImageUrl: data.firstNonEmptyString(keys: ["senderProfileImageUrl", "senderProfilePicUrl", "senderAvatarUrl"]),
            status: data.firstNonEmptyString(keys: ["status"]) ?? "pending",
            source: data.firstNonEmptyString(keys: ["source"]) ?? "legacy_chat",
            context: data.firstNonEmptyString(keys: ["context", "origin"]) ?? "Volunteer Directory",
            timestamp: timestamp
        )
    }

    private func parseBlindDateInvitation(_ doc: QueryDocumentSnapshot) -> UserInvitationRecord? {
        let data = doc.data()
        let senderId = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let senderName = data.firstNonEmptyString(keys: ["senderName", "inviterName", "senderDisplayName"]) ?? "Someone"
        let profileImage = data.firstNonEmptyString(keys: ["senderProfilePictureUrl", "senderProfileImageUrl", "senderAvatarUrl"])
        let timestamp = data.firstTimestamp(keys: ["sentAt", "timestamp", "createdAt", "updatedAt"])
        return UserInvitationRecord(
            id: doc.documentID,
            senderId: senderId,
            senderName: senderName,
            inviterName: senderName,
            senderEmail: data.firstNonEmptyString(keys: ["senderEmail", "email"]),
            senderProfileImageUrl: profileImage,
            status: data.firstNonEmptyString(keys: ["status"]) ?? "pending",
            source: "blind_date",
            context: "Blind Date",
            matchedChatId: data.firstNonEmptyString(keys: ["matchedChatId", "chatId"]),
            timestamp: timestamp
        )
    }

    private func enrichInvitation(_ invitation: UserInvitationRecord) async -> UserInvitationRecord {
        let cleanSenderId = (invitation.senderId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSenderId.isEmpty else { return invitation }

        guard let summary = try? await fetchUserSummary(uid: cleanSenderId) else {
            return invitation
        }

        return UserInvitationRecord(
            id: invitation.id,
            senderId: cleanSenderId,
            senderName: summary.name,
            inviterName: summary.name,
            senderEmail: invitation.senderEmail,
            senderProfileImageUrl: summary.photoUrl ?? invitation.senderProfileImageUrl,
            status: invitation.status,
            source: invitation.source,
            context: invitation.context,
            matchedChatId: invitation.matchedChatId,
            timestamp: invitation.timestamp
        )
    }

    private func enrichConversation(
        _ conversation: ChatConversationRecord,
        currentUid: String
    ) async throws -> ChatConversationRecord {
        if conversation.isGroupChat {
            return ChatConversationRecord(
                id: conversation.id,
                chatType: conversation.chatType,
                groupName: conversation.groupName,
                groupPhotoUrl: conversation.groupPhotoUrl,
                groupCreatorId: conversation.groupCreatorId,
                participants: conversation.participants,
                exitedParticipantIds: conversation.exitedParticipantIds,
                participantPairKey: conversation.participantPairKey,
                participantDisplayNames: conversation.participantDisplayNames,
                otherParticipantId: conversation.otherParticipantId,
                otherParticipantName: (conversation.groupName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? conversation.groupName
                    : (conversation.otherParticipantName ?? "Group chat"),
                otherParticipantProfilePicUrl: conversation.groupPhotoUrl ?? conversation.otherParticipantProfilePicUrl,
                lastMessage: conversation.lastMessage,
                lastMessageText: conversation.lastMessageText,
                lastMessageSenderId: conversation.lastMessageSenderId,
                lastMessageId: conversation.lastMessageId,
                lastMessageType: conversation.lastMessageType,
                lastMessageDelivered: conversation.lastMessageDelivered,
                lastMessageRead: conversation.lastMessageRead,
                lastMessageTimestamp: conversation.lastMessageTimestamp,
                updatedAt: conversation.updatedAt,
                lastCallType: conversation.lastCallType,
                lastCallStatus: conversation.lastCallStatus,
                lastCallTimestamp: conversation.lastCallTimestamp,
                lastCallInitiatorId: conversation.lastCallInitiatorId,
                lastCallReceiverId: conversation.lastCallReceiverId
            )
        }

        let participants = conversation.participants ?? []
        let otherId = conversation.otherParticipantId
            ?? participants.first(where: { $0 != currentUid })

        guard let otherId, !otherId.isEmpty else { return conversation }
        let displayNames = conversation.participantDisplayNames ?? [:]
        let denormalizedName = displayNames[otherId]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingName = conversation.otherParticipantName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingPhoto = conversation.otherParticipantProfilePicUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !denormalizedName.isEmpty && !existingPhoto.isEmpty && existingName == denormalizedName {
            return conversation
        }
        if !existingName.isEmpty && !existingPhoto.isEmpty && denormalizedName.isEmpty {
            return conversation
        }
        let summary = try await fetchUserSummary(uid: otherId)
        let resolvedName = !denormalizedName.isEmpty
            ? denormalizedName
            : (!existingName.isEmpty ? existingName : summary.name)
        return ChatConversationRecord(
            id: conversation.id,
            chatType: conversation.chatType,
            groupName: conversation.groupName,
            groupPhotoUrl: conversation.groupPhotoUrl,
            groupCreatorId: conversation.groupCreatorId,
            participants: conversation.participants,
            exitedParticipantIds: conversation.exitedParticipantIds,
            participantPairKey: conversation.participantPairKey,
            participantDisplayNames: conversation.participantDisplayNames,
            otherParticipantId: otherId,
            otherParticipantName: resolvedName,
            otherParticipantProfilePicUrl: existingPhoto.isEmpty ? summary.photoUrl : conversation.otherParticipantProfilePicUrl,
            lastMessage: conversation.lastMessage,
            lastMessageText: conversation.lastMessageText,
            lastMessageSenderId: conversation.lastMessageSenderId,
            lastMessageId: conversation.lastMessageId,
            lastMessageType: conversation.lastMessageType,
            lastMessageDelivered: conversation.lastMessageDelivered,
            lastMessageRead: conversation.lastMessageRead,
            lastMessageTimestamp: conversation.lastMessageTimestamp,
            updatedAt: conversation.updatedAt,
            lastCallType: conversation.lastCallType,
            lastCallStatus: conversation.lastCallStatus,
            lastCallTimestamp: conversation.lastCallTimestamp,
            lastCallInitiatorId: conversation.lastCallInitiatorId,
            lastCallReceiverId: conversation.lastCallReceiverId
        )
    }

    private func fetchUserSummary(uid: String) async throws -> (name: String, photoUrl: String?) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = userSummaryCache[cleanUid] {
            return cached
        }
        // The profile name is what recipients see (and the push title); the auth email is a last resort.
        if let snap = try? await loadUserInboxSnapshot(uid: cleanUid), snap.name != "Unknown user" {
            return (snap.name, snap.photoUrl)
        }
        if let fastSelfSummary = authBackedCurrentUserSummary(uid: cleanUid) {
            userSummaryCache[cleanUid] = fastSelfSummary
            if let existingInbox = userInboxSnapshotCache[cleanUid] {
                userInboxSnapshotCache[cleanUid] = (
                    name: fastSelfSummary.name,
                    photoUrl: fastSelfSummary.photoUrl ?? existingInbox.photoUrl,
                    presenceState: existingInbox.presenceState,
                    lastActiveAt: existingInbox.lastActiveAt
                )
            }
            return fastSelfSummary
        }
        let snap = try await loadUserInboxSnapshot(uid: cleanUid)
        return (snap.name, snap.photoUrl)
    }

    private func normalizedUnique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for value in values {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            if seen.insert(clean).inserted {
                ordered.append(clean)
            }
        }
        return ordered
    }

    private func parseChatId(from functionResult: Any?) -> String? {
        if let raw = functionResult as? String {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        if let map = functionResult as? [String: Any] {
            if let chatId = (map["chatId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !chatId.isEmpty {
                return chatId
            }
            if let data = map["data"] as? [String: Any] {
                return parseChatId(from: data)
            }
            if let result = map["result"] as? [String: Any] {
                return parseChatId(from: result)
            }
        }
        return nil
    }
}

private extension Dictionary where Key == String, Value == Any {
    func firstNonEmptyString(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    func firstTimestamp(keys: [String]) -> Timestamp? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp
            }
            if let date = self[key] as? Date {
                return Timestamp(date: date)
            }
            if let number = self[key] as? NSNumber {
                let raw = number.doubleValue
                if raw > 1_000_000_000_000 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw / 1000.0))
                }
                if raw > 0 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw))
                }
            }
            if let text = self[key] as? String, let raw = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                if raw > 1_000_000_000_000 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw / 1000.0))
                }
                if raw > 0 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw))
                }
            }
        }
        return nil
    }

    func firstStringArray(keys: [String]) -> [String] {
        for key in keys {
            if let array = self[key] as? [String] {
                return array
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            if let array = self[key] as? [Any] {
                let mapped = array.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !mapped.isEmpty {
                    return mapped
                }
            }
        }
        return []
    }

    func firstStringDictionary(keys: [String]) -> [String: String] {
        for key in keys {
            guard let raw = self[key] as? [String: Any] else { continue }
            var mapped: [String: String] = [:]
            for (entryKey, entryValue) in raw {
                let cleanKey = entryKey.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanValue = (entryValue as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !cleanKey.isEmpty, !cleanValue.isEmpty else { continue }
                mapped[cleanKey] = cleanValue
            }
            if !mapped.isEmpty {
                return mapped
            }
        }
        return [:]
    }
}
