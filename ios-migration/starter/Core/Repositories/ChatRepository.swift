import Foundation
import FirebaseAuth
import FirebaseFirestore

final class ChatRepository {
    private let db = Firestore.firestore()
    private let safetyRepository = UserSafetyRepository()
    private var userSummaryCache: [String: (name: String, photoUrl: String?)] = [:]
    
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
        if exited.contains(cleanUid) {
            throw NSError(domain: "ChatRepository", code: 18, userInfo: [NSLocalizedDescriptionKey: "You left this conversation."])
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

    /// Prefix search on `name` and `phoneNumber`, matching Android `TransactViewModel.searchRecipients` (no full-table `orderBy("name")` scan).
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
        }

        return merged.values.sorted {
            let ln = $0.name.lowercased()
            let rn = $1.name.lowercased()
            if ln != rn { return ln < rn }
            return $0.email.lowercased() < $1.email.lowercased()
        }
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
            throw NSError(
                domain: "ChatRepository",
                code: 7,
                userInfo: [NSLocalizedDescriptionKey: "Invitation already sent to \(recipient.name)."]
            )
        }

        let senderSummary = try await fetchUserSummary(uid: senderUid)
        try await invitationRef.setData(
            [
                "senderId": senderUid,
                "senderName": senderSummary.name,
                "senderProfilePicUrl": senderSummary.photoUrl as Any,
                "status": "pending",
                "timestamp": FieldValue.serverTimestamp(),
                "context": "User Directory"
            ],
            merge: true
        )
    }

    func fetchConversations(uid: String, limit: Int = 100) async throws -> [ChatConversationRecord] {
        let snapshot = try await db.collection(FirestoreCollection.chats.rawValue)
            .whereField("participants", arrayContains: uid)
            .limit(to: limit)
            .getDocuments()

        var records: [ChatConversationRecord] = []
        for doc in snapshot.documents {
            guard let parsed = parseConversation(doc) else { continue }
            if (parsed.exitedParticipantIds ?? []).contains(uid) {
                continue
            }
            records.append(try await enrichConversation(parsed, currentUid: uid))
        }

        return records.sorted {
            let l = $0.updatedAt?.dateValue() ?? $0.lastMessageTimestamp?.dateValue() ?? .distantPast
            let r = $1.updatedAt?.dateValue() ?? $1.lastMessageTimestamp?.dateValue() ?? .distantPast
            return l > r
        }
    }

    func fetchConversation(conversationId: String, currentUid: String) async throws -> ChatConversationRecord? {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else { return nil }

        let snap = try await db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .getDocument()

        guard snap.exists, let data = snap.data() else { return nil }
        guard let parsed = parseConversation(documentId: snap.documentID, data: data) else { return nil }
        if (parsed.exitedParticipantIds ?? []).contains(currentUid) {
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

        guard participants.count >= 2 else {
            throw NSError(domain: "ChatRepository", code: 10, userInfo: [NSLocalizedDescriptionKey: "Select at least one member."])
        }

        let creatorSummary = try await fetchUserSummary(uid: cleanCreatorUid)
        let cleanInitialMessage = initialMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let seedMessage = cleanInitialMessage.isEmpty ? "Group created by \(creatorSummary.name)." : cleanInitialMessage

        let conversationRef = db.collection(FirestoreCollection.chats.rawValue).document()
        let messageRef = conversationRef
            .collection(FirestoreSubcollection.messages.rawValue)
            .document()

        let batch = db.batch()
        batch.setData(
            [
                "chatType": "group",
                "groupName": cleanGroupName,
                "groupCreatorId": cleanCreatorUid,
                "participants": participants,
                "exitedParticipantIds": [],
                "lastMessageText": seedMessage,
                "lastMessageTimestamp": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ],
            forDocument: conversationRef,
            merge: true
        )
        batch.setData(
            [
                "senderId": cleanCreatorUid,
                "senderDisplayName": creatorSummary.name,
                "messageText": seedMessage,
                "timestamp": FieldValue.serverTimestamp(),
                "isRead": false
            ],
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
        batch.setData(
            [
                "exitedParticipantIds": exitedParticipantIds,
                "lastMessageText": leaveMessage,
                "lastMessageTimestamp": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ],
            forDocument: chatRef,
            merge: true
        )
        batch.setData(
            [
                "senderId": cleanUserId,
                "senderDisplayName": userSummary.name,
                "messageText": leaveMessage,
                "timestamp": FieldValue.serverTimestamp(),
                "isRead": false
            ],
            forDocument: messageRef,
            merge: true
        )
        try await batch.commit()
    }

    func fetchMessages(conversationId: String, limit: Int = 150) async throws -> [ChatMessageRecord] {
        if let currentUid = Auth.auth().currentUser?.uid {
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

    func sendMessage(conversationId: String, senderId: String, text: String) async throws {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSenderId = senderId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard !cleanSenderId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 14, userInfo: [NSLocalizedDescriptionKey: "Missing sender id."])
        }
        
        try await assertUserCanAccessConversation(conversationId: conversationId, uid: cleanSenderId)

        let senderSummary = try await fetchUserSummary(uid: cleanSenderId)

        let messageRef = db.collection(FirestoreCollection.chats.rawValue)
            .document(conversationId)
            .collection(FirestoreSubcollection.messages.rawValue)
            .document()

        try await messageRef.setData([
            "senderId": cleanSenderId,
            "senderDisplayName": senderSummary.name,
            "messageText": cleanText,
            "timestamp": FieldValue.serverTimestamp(),
            "isRead": false
        ])

        try await db.collection(FirestoreCollection.chats.rawValue)
            .document(conversationId)
            .setData([
                "lastMessageText": cleanText,
                "lastMessageTimestamp": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ], merge: true)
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
            guard let invite = parseUserInvitation(doc) else { continue }
            let key = "chat:\(invite.id ?? doc.documentID):\(invite.senderId ?? "")"
            merged[key] = invite
        }

        for doc in chatInvites?.documents ?? [] {
            guard let invite = parseLegacyInvitation(doc) else { continue }
            let key = "legacy:\(invite.id ?? doc.documentID):\(invite.senderId ?? "")"
            merged[key] = invite
        }

        for doc in blindDateInvites?.documents ?? [] {
            guard let invite = parseBlindDateInvitation(doc) else { continue }
            let key = "blind_date:\(invite.id ?? doc.documentID):\(invite.senderId ?? "")"
            merged[key] = invite
        }

        return merged.values.sorted {
            let l = $0.timestamp?.dateValue() ?? .distantPast
            let r = $1.timestamp?.dateValue() ?? .distantPast
            return l > r
        }
    }

    func acceptInvitation(uid: String, invitation: UserInvitationRecord) async throws -> String {
        let senderId = invitation.senderId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source = (invitation.source ?? "chat").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let invitationId = invitation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? senderId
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
                data: ["senderId": senderId]
            )
            try await markInvitationAccepted(uid: uid, invitation: invitation, invitationId: invitationId)
            if let chatId = parseChatId(from: result), !chatId.isEmpty {
                return chatId
            }
            if let existingConversationId = try await findExistingConversation(currentUid: uid, otherUid: senderId) {
                return existingConversationId
            }
            return ""
        }

        if let existingConversationId = try await findExistingConversation(currentUid: uid, otherUid: senderId) {
            try await markInvitationAccepted(uid: uid, invitation: invitation, invitationId: invitationId)
            return existingConversationId
        }

        let conversationRef = db.collection(FirestoreCollection.chats.rawValue).document()
        let chatData: [String: Any] = [
            "chatType": "direct",
            "participants": [uid, senderId],
            "exitedParticipantIds": [],
            "lastMessageText": "Chat started! Say hi.",
            "lastMessageTimestamp": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ]

        let batch = db.batch()
        batch.setData(chatData, forDocument: conversationRef, merge: true)
        addInvitationAcceptMutation(
            batch: batch,
            uid: uid,
            invitation: invitation,
            invitationId: invitationId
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
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
                .document(invitationId)
                .setData(
                    [
                        "status": "declined",
                        "updatedAt": FieldValue.serverTimestamp(),
                        "respondedAt": FieldValue.serverTimestamp()
                    ],
                    merge: true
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
    ) async throws {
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
        try await initiateCall(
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
    ) async throws {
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

        var participantIds = (conversation.participants ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let exited = Set((conversation.exitedParticipantIds ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        participantIds = participantIds.filter { !exited.contains($0) }
        if !participantIds.contains(cleanCallerUid) {
            participantIds.append(cleanCallerUid)
        }
        participantIds = normalizedUnique(participantIds)

        let isGroup = conversation.isGroupChat || participantIds.count > 2
        let receiverId = participantIds.first { $0 != cleanCallerUid }
        guard let receiverId, !receiverId.isEmpty else {
            throw NSError(domain: "ChatRepository", code: 4, userInfo: [NSLocalizedDescriptionKey: "Call participants are missing."])
        }

        if !isGroup {
            let callerBlockedIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanCallerUid)) ?? Set<String>()
            if callerBlockedIds.contains(receiverId) {
                throw NSError(domain: "ChatRepository", code: 23, userInfo: [NSLocalizedDescriptionKey: "Unblock this user before calling."])
            }
            let receiverBlockedIds = (try? await safetyRepository.fetchBlockedUserIds(uid: receiverId)) ?? Set<String>()
            if receiverBlockedIds.contains(cleanCallerUid) {
                throw NSError(domain: "ChatRepository", code: 24, userInfo: [NSLocalizedDescriptionKey: "This user is not available for calls."])
            }
        }

        let caller = try await fetchUserSummary(uid: cleanCallerUid)
        let sessionRef = db.collection(FirestoreCollection.callSessions.rawValue).document()
        let callLogRef = db.collection(FirestoreCollection.chats.rawValue)
            .document(cleanConversationId)
            .collection(FirestoreSubcollection.callLogs.rawValue)
            .document(sessionRef.documentID)
        let chatRef = db.collection(FirestoreCollection.chats.rawValue).document(cleanConversationId)
        let chatGroupName = conversation.groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeGroupName = chatGroupName?.isEmpty == false ? chatGroupName : nil

        let batch = db.batch()
        batch.setData(
            [
                "chatId": cleanConversationId,
                "callerId": cleanCallerUid,
                "receiverId": receiverId,
                "participantIds": participantIds,
                "acceptedParticipantIds": [cleanCallerUid],
                "declinedParticipantIds": [],
                "endedParticipantIds": [],
                "callerName": caller.name,
                "callerPhotoUrl": caller.photoUrl as Any,
                "isGroup": isGroup,
                "groupName": safeGroupName as Any,
                "callType": finalCallType,
                "status": "ringing",
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ],
            forDocument: sessionRef,
            merge: true
        )
        batch.setData(
            [
                "chatId": cleanConversationId,
                "callerId": cleanCallerUid,
                "receiverId": receiverId,
                "participantIds": participantIds,
                "isGroupCall": isGroup,
                "groupName": safeGroupName as Any,
                "callType": finalCallType,
                "status": "ringing",
                "durationSeconds": 0,
                "startedAt": FieldValue.serverTimestamp(),
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ],
            forDocument: callLogRef,
            merge: true
        )
        batch.setData(
            [
                "updatedAt": FieldValue.serverTimestamp()
            ],
            forDocument: chatRef,
            merge: true
        )
        try await batch.commit()
    }

    private func findExistingConversation(currentUid: String, otherUid: String) async throws -> String? {
        let snapshot = try await db.collection(FirestoreCollection.chats.rawValue)
            .whereField("participants", arrayContains: currentUid)
            .limit(to: 100)
            .getDocuments()

        for doc in snapshot.documents {
            let data = doc.data()
            let chatType = data.firstNonEmptyString(keys: ["chatType"])?.lowercased() ?? "direct"
            let participants = data.firstStringArray(keys: ["participants"])
            let exited = Set(data.firstStringArray(keys: ["exitedParticipantIds"]))
            if chatType != "group",
               participants.contains(otherUid),
               !exited.contains(currentUid) {
                return doc.documentID
            }
        }
        return nil
    }

    private func markInvitationAccepted(uid: String, invitation: UserInvitationRecord, invitationId: String) async throws {
        let source = (invitation.source ?? "").lowercased()
        if source == "legacy_chat" {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.chatInvitations.rawValue)
                .document(invitationId)
                .delete()
        } else if source == "blind_date" {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
                .document(invitationId)
                .setData(
                    [
                        "status": "accepted",
                        "updatedAt": FieldValue.serverTimestamp(),
                        "respondedAt": FieldValue.serverTimestamp()
                    ],
                    merge: true
                )
        } else {
            try await db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.invitations.rawValue)
                .document(invitationId)
                .setData(
                    [
                        "status": "accepted",
                        "lastUpdatedAt": FieldValue.serverTimestamp()
                    ],
                    merge: true
                )
        }
    }

    private func addInvitationAcceptMutation(
        batch: WriteBatch,
        uid: String,
        invitation: UserInvitationRecord,
        invitationId: String
    ) {
        let source = (invitation.source ?? "").lowercased()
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
            batch.setData(
                [
                    "status": "accepted",
                    "lastUpdatedAt": FieldValue.serverTimestamp()
                ],
                forDocument: inviteRef,
                merge: true
            )
        }
    }

    private func parseConversation(_ doc: QueryDocumentSnapshot) -> ChatConversationRecord? {
        if let decoded = try? doc.data(as: ChatConversationRecord.self) {
            return decoded
        }
        return parseConversation(documentId: doc.documentID, data: doc.data())
    }

    private func parseConversation(documentId: String, data: [String: Any]) -> ChatConversationRecord? {
        let lastMessage = data.firstNonEmptyString(keys: ["lastMessage", "lastMessageText", "message"])
        let lastMessageTimestamp = data.firstTimestamp(keys: ["lastMessageTimestamp", "timestamp", "updatedAt", "createdAt"])
        let lastCallTimestamp = data.firstTimestamp(keys: ["lastCallTimestamp"])
        let participants = data.firstStringArray(keys: ["participants"])
        let exitedParticipantIds = data.firstStringArray(keys: ["exitedParticipantIds"])
        return ChatConversationRecord(
            id: documentId,
            chatType: data.firstNonEmptyString(keys: ["chatType"]),
            groupName: data.firstNonEmptyString(keys: ["groupName"]),
            groupPhotoUrl: data.firstNonEmptyString(keys: ["groupPhotoUrl"]),
            groupCreatorId: data.firstNonEmptyString(keys: ["groupCreatorId"]),
            participants: participants,
            exitedParticipantIds: exitedParticipantIds,
            otherParticipantId: data.firstNonEmptyString(keys: ["otherParticipantId", "otherUserId"]),
            otherParticipantName: data.firstNonEmptyString(keys: ["otherParticipantName", "otherUserName"]),
            otherParticipantProfilePicUrl: data.firstNonEmptyString(keys: ["otherParticipantProfilePicUrl", "otherParticipantProfileImageUrl"]),
            lastMessage: lastMessage,
            lastMessageText: lastMessage,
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
        if let decoded = try? doc.data(as: ChatMessageRecord.self) {
            return decoded
        }
        let data = doc.data()
        let senderId = data.firstNonEmptyString(keys: ["senderId", "fromId", "userId"])
        let senderDisplayName = data.firstNonEmptyString(keys: ["senderDisplayName", "senderName"])
        let text = data.firstNonEmptyString(keys: ["messageText", "text", "message", "body"])
        let timestamp = data.firstTimestamp(keys: ["timestamp", "createdAt", "sentAt"])
        return ChatMessageRecord(
            id: doc.documentID,
            senderId: senderId,
            senderDisplayName: senderDisplayName,
            messageText: text,
            text: text,
            timestamp: timestamp,
            isRead: data["isRead"] as? Bool
        )
    }

    private func parseUserInvitation(_ doc: QueryDocumentSnapshot) -> UserInvitationRecord? {
        let data = doc.data()
        let senderId = data.firstNonEmptyString(keys: ["senderId", "inviterId", "fromUid"]) ?? doc.documentID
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
            timestamp: timestamp
        )
    }

    private func parseLegacyInvitation(_ doc: QueryDocumentSnapshot) -> UserInvitationRecord? {
        let data = doc.data()
        let senderId = data.firstNonEmptyString(keys: ["senderId", "inviterId", "fromUid"]) ?? doc.documentID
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
        let senderId = data.firstNonEmptyString(keys: ["senderId", "fromUid", "inviterId"]) ?? doc.documentID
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
            timestamp: timestamp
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
                otherParticipantId: conversation.otherParticipantId,
                otherParticipantName: (conversation.groupName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? conversation.groupName
                    : (conversation.otherParticipantName ?? "Group chat"),
                otherParticipantProfilePicUrl: conversation.groupPhotoUrl ?? conversation.otherParticipantProfilePicUrl,
                lastMessage: conversation.lastMessage,
                lastMessageText: conversation.lastMessageText,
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
        let summary = try await fetchUserSummary(uid: otherId)
        return ChatConversationRecord(
            id: conversation.id,
            chatType: conversation.chatType,
            groupName: conversation.groupName,
            groupPhotoUrl: conversation.groupPhotoUrl,
            groupCreatorId: conversation.groupCreatorId,
            participants: conversation.participants,
            exitedParticipantIds: conversation.exitedParticipantIds,
            otherParticipantId: otherId,
            otherParticipantName: conversation.otherParticipantName ?? summary.name,
            otherParticipantProfilePicUrl: conversation.otherParticipantProfilePicUrl ?? summary.photoUrl,
            lastMessage: conversation.lastMessage,
            lastMessageText: conversation.lastMessageText,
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

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .getDocument()
        let data = snapshot.data() ?? [:]
        let name = data.firstNonEmptyString(keys: ["name", "username", "email"]) ?? "Unknown user"
        let photoUrl = data.firstNonEmptyString(keys: ["profilePictureUrl", "profileImageUrl", "avatarUrl"])
        let summary = (name: name, photoUrl: photoUrl)
        userSummaryCache[cleanUid] = summary
        return summary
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
}
