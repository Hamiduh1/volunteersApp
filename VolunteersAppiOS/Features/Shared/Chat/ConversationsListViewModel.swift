import Foundation
import Combine
import FirebaseCore
import FirebaseFirestore

struct ConversationRoute: Identifiable, Hashable {
    let id: String
}

enum InvitationStatusFilter: String, CaseIterable, Identifiable {
    case all
    case pending
    case accepted
    case declined

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

@MainActor
final class ConversationsListViewModel: ObservableObject {
    @Published private(set) var conversations: [ChatConversationRecord] = []
    @Published private(set) var invitations: [UserInvitationRecord] = []
    @Published private(set) var groupContacts: [DirectoryUserRecord] = []
    @Published private(set) var updatingInvitationIds: Set<String> = []
    @Published private(set) var initiatingCallKeys: Set<String> = []
    @Published private(set) var initiatingCallRedialSourceIds: Set<String> = []
    @Published var selectedGroupMemberIds: Set<String> = []
    @Published var groupNameDraft: String = ""
    @Published var groupMessageDraft: String = ""
    @Published var query = ""
    @Published var invitationFilter: InvitationStatusFilter = .pending
    @Published var statusMessage: String?
    @Published var routeToConversation: ConversationRoute?
    @Published var isCreatingGroup = false
    @Published var isLoadingGroupContacts = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var lastMessageByConversationId: [String: ChatMessageRecord] = [:]
    @Published private(set) var presenceByUid: [String: (isOnline: Bool, lastActiveAt: Date?)] = [:]

    private let repository = ChatRepository()
    private var previewRefreshTask: Task<Void, Never>?
    private var liveUpdatesListener: ListenerRegistration?
    private var liveUpdatesUid: String?
    private var liveRefreshTask: Task<Void, Never>?

    deinit {
        liveUpdatesListener?.remove()
        liveRefreshTask?.cancel()
    }

    /// Keeps the inbox current while it is on screen (new messages, calls, deletions).
    func startLiveUpdates(user: AppSessionUser) {
        guard liveUpdatesUid != user.uid || liveUpdatesListener == nil else { return }
        liveUpdatesListener?.remove()
        liveUpdatesUid = user.uid
        liveUpdatesListener = repository.observeConversationChanges(uid: user.uid) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // A burst of writes (message + receipts) should cost one refresh, not several.
                self.liveRefreshTask?.cancel()
                self.liveRefreshTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard let self, !Task.isCancelled else { return }
                    await self.refresh(user: user, silently: true)
                }
            }
        }
    }

    var filteredConversations: [ChatConversationRecord] {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return conversations }
        return conversations.filter { conversation in
            conversation.searchableInboxText.contains(cleanQuery)
        }
    }

    var filteredInvitations: [UserInvitationRecord] {
        let byStatus: [UserInvitationRecord]
        switch invitationFilter {
        case .all:
            byStatus = invitations
        default:
            byStatus = invitations.filter { invitationStatusBucket($0.status) == invitationFilter }
        }

        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return byStatus }
        return byStatus.filter { invite in
            (invite.senderName ?? invite.inviterName ?? "").lowercased().contains(cleanQuery)
                || (invite.senderEmail ?? "").lowercased().contains(cleanQuery)
                || (invite.senderId ?? "").lowercased().contains(cleanQuery)
                || (invite.context ?? "").lowercased().contains(cleanQuery)
                || (invite.matchedChatId ?? "").lowercased().contains(cleanQuery)
        }
    }

    var pendingInvitationCount: Int {
        invitations.filter { invitationStatusBucket($0.status) == .pending }.count
    }

    /// True when the invitation should show Accept / Decline (aligned with the Pending filter bucket).
    func invitationShowsAcceptDecline(_ invitation: UserInvitationRecord) -> Bool {
        invitationStatusBucket(invitation.status) == .pending
    }

    func invitationShowsOpenChat(_ invitation: UserInvitationRecord) -> Bool {
        invitationStatusBucket(invitation.status) == .accepted
    }

    func openInvitationChat(_ invitation: UserInvitationRecord, user: AppSessionUser) async {
        let matchedChatId = (invitation.matchedChatId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !matchedChatId.isEmpty {
            routeToConversation = ConversationRoute(id: matchedChatId)
            return
        }

        let senderId = (invitation.senderId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !senderId.isEmpty else {
            errorMessage = "This accepted invitation does not have a linked conversation yet."
            return
        }

        if let existingConversationId = try? await repository.findExistingDirectConversationId(
            currentUid: user.uid,
            otherUid: senderId
        ),
           !existingConversationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            routeToConversation = ConversationRoute(id: existingConversationId)
            return
        }

        errorMessage = "Accepted invitation found, but the chat is not in your inbox yet. Pull to refresh on the Chats tab."
    }

    var selectedGroupMembers: [DirectoryUserRecord] {
        groupContacts.filter { selectedGroupMemberIds.contains($0.uid) }
    }

    var canCreateGroup: Bool {
        let cleanName = groupNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleanName.isEmpty && selectedGroupMemberIds.count >= 2 && !isCreatingGroup
    }

    func refresh(user: AppSessionUser, silently: Bool = false) async {
        if !silently {
            isLoading = true
            errorMessage = nil
            statusMessage = nil
        }
        previewRefreshTask?.cancel()
        defer { if !silently { isLoading = false } }

        do {
            async let conv = repository.fetchConversations(uid: user.uid)
            async let invites = repository.fetchInvitations(uid: user.uid)
            conversations = try await conv
            invitations = try await invites
            // Re-seeding would briefly replace fetched rows (with receipts) by placeholders.
            if !silently {
                seedConversationPreviewPlaceholders()
                statusMessage = "Loaded \(conversations.count) conversations and \(pendingInvitationCount) pending invitations."
            }
            let currentUid = user.uid
            previewRefreshTask = Task { [weak self] in
                guard let self else { return }
                await self.refreshConversationPreviews(currentUid: currentUid)
            }
        } catch {
            // A background refresh keeps the last good list instead of raising an alert.
            if !silently {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    private func seedConversationPreviewPlaceholders() {
        var previews: [String: ChatMessageRecord] = [:]
        previews.reserveCapacity(conversations.count)
        for conversation in conversations {
            let id = conversation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !id.isEmpty,
                  let placeholder = ChatRepository.inboxPreviewPlaceholder(from: conversation) else { continue }
            previews[id] = placeholder
        }
        lastMessageByConversationId = previews
    }

    private func refreshConversationPreviews(currentUid: String) async {
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }

        let conversationIds = conversations
            .compactMap { $0.id?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var latestById: [String: ChatMessageRecord] = [:]
        await withTaskGroup(of: (String, ChatMessageRecord?).self) { group in
            let convSnapshot = self.conversations
            for id in conversationIds {
                group.addTask { [repository] in
                    // The placeholder has no receipts: an incoming message would stay "New" forever
                    // and an outgoing one would show no ticks, so it is only a fallback.
                    if let latest = try? await repository.fetchLatestMessage(conversationId: id) {
                        return (id, latest)
                    }
                    let conv = convSnapshot.first {
                        ($0.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == id
                    }
                    return (id, conv.flatMap { ChatRepository.inboxPreviewPlaceholder(from: $0) })
                }
            }
            for await (id, message) in group {
                if let message { latestById[id] = message }
            }
        }
        guard !Task.isCancelled else { return }
        lastMessageByConversationId = latestById

        let otherUids = Set(
            conversations
                .filter { !$0.isGroupChat }
                .compactMap { $0.otherParticipantId?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != cleanUid }
        )

        var presence: [String: (isOnline: Bool, lastActiveAt: Date?)] = [:]
        await withTaskGroup(of: (String, (isOnline: Bool, lastActiveAt: Date?)?).self) { group in
            for otherUid in otherUids {
                group.addTask { [repository] in
                    let state = await repository.fetchPresenceState(uid: otherUid)
                    let isOnline = (state?.state ?? "offline") == "online"
                    let lastActive = state?.lastActiveAt?.dateValue()
                    return (otherUid, (isOnline: isOnline, lastActiveAt: lastActive))
                }
            }
            for await (uid, value) in group {
                if let value { presence[uid] = value }
            }
        }
        guard !Task.isCancelled else { return }
        presenceByUid = presence
    }

    /// When `lastMessageSenderId` is the other party, inbox preview text comes from the chat doc only (no `messages` query). When it is you, we load the latest message for receipt fields (ticks).
    func previewMessage(for conversation: ChatConversationRecord) -> ChatMessageRecord? {
        let id = conversation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !id.isEmpty else { return nil }
        return lastMessageByConversationId[id]
    }

    func isUserOnline(_ uid: String?) -> Bool {
        let clean = (uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return presenceByUid[clean]?.isOnline ?? false
    }

    func lastActiveLabel(_ uid: String?) -> String? {
        let clean = (uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let date = presenceByUid[clean]?.lastActiveAt else { return nil }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    func refreshGroupContacts(user: AppSessionUser) async {
        if isLoadingGroupContacts { return }
        isLoadingGroupContacts = true
        defer { isLoadingGroupContacts = false }

        do {
            groupContacts = try await repository.fetchDirectoryUsers(currentUid: user.uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func toggleGroupMember(_ uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        if selectedGroupMemberIds.contains(cleanUid) {
            selectedGroupMemberIds.remove(cleanUid)
        } else {
            selectedGroupMemberIds.insert(cleanUid)
        }
    }

    func resetCreateGroupDraft() {
        groupNameDraft = ""
        groupMessageDraft = ""
        selectedGroupMemberIds.removeAll()
    }

    func createGroup(user: AppSessionUser) async {
        guard canCreateGroup else { return }
        isCreatingGroup = true
        defer { isCreatingGroup = false }

        do {
            let conversationId = try await repository.createGroupConversation(
                creator: user,
                groupName: groupNameDraft,
                memberIds: Array(selectedGroupMemberIds),
                initialMessage: groupMessageDraft
            )
            resetCreateGroupDraft()
            routeToConversation = ConversationRoute(id: conversationId)
            await refresh(user: user)
            statusMessage = "Group chat created."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func acceptInvitation(_ invitation: UserInvitationRecord, user: AppSessionUser) async {
        let invitationId = invitation.id ?? (invitation.senderId ?? "")
        guard !invitationId.isEmpty else {
            errorMessage = "Invitation reference is missing."
            return
        }
        guard !updatingInvitationIds.contains(invitationId) else { return }
        updatingInvitationIds.insert(invitationId)
        defer { updatingInvitationIds.remove(invitationId) }

        do {
            let conversationId = try await repository.acceptInvitation(uid: user.uid, invitation: invitation)
            let matchedFromInvitation = (invitation.matchedChatId ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
            let routeId = !cleanConversationId.isEmpty ? cleanConversationId : matchedFromInvitation
            if !routeId.isEmpty {
                routeToConversation = ConversationRoute(id: routeId)
            }
            await refresh(user: user)
            if routeId.isEmpty, ChatRepository.isDatingLoopInvitation(invitation) {
                statusMessage = "It's a match! Open Date Hub > Blind Date to chat."
            } else if routeId.isEmpty {
                statusMessage =
                    "Invitation accepted. Check the Chats tab if the conversation does not open automatically—it may take a moment to appear."
            } else {
                statusMessage = "Invitation accepted."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func declineInvitation(_ invitation: UserInvitationRecord, user: AppSessionUser) async {
        let invitationId = invitation.id ?? (invitation.senderId ?? "")
        guard !invitationId.isEmpty else {
            errorMessage = "Invitation reference is missing."
            return
        }
        guard !updatingInvitationIds.contains(invitationId) else { return }
        updatingInvitationIds.insert(invitationId)
        defer { updatingInvitationIds.remove(invitationId) }

        do {
            try await repository.declineInvitation(uid: user.uid, invitation: invitation)
            await refresh(user: user)
            statusMessage = "Invitation declined."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func startCall(
        conversation: ChatConversationRecord,
        user: AppSessionUser,
        isVideo: Bool
    ) async {
        let conversationId = conversation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !conversationId.isEmpty else {
            errorMessage = "Conversation id is missing."
            return
        }
        guard !ActiveCallCoordinator.shared.hasActiveCall else {
            errorMessage = "Finish the current call before starting another one."
            return
        }
        guard !LiveRoomActivity.isHostBroadcasting else {
            errorMessage = "End your live stream before starting a call."
            return
        }

        let key = "\(conversationId):\(isVideo ? "video" : "audio")"
        guard !initiatingCallKeys.contains(key) else { return }
        initiatingCallKeys.insert(key)
        defer { initiatingCallKeys.remove(key) }

        do {
            let created = try await repository.initiateCall(
                conversation: conversation,
                callerUid: user.uid,
                callType: isVideo ? "video" : "audio"
            )
            ActiveCallCoordinator.shared.present(
                ChatCallDescriptor(
                    id: created.id,
                    chatId: created.chatId,
                    channelName: created.channelName,
                    callType: created.callType,
                    peerName: peerName(for: conversation),
                    callerId: user.uid,
                    receiverAppearsOnline: created.receiverAppearsOnline,
                    pushReachabilityWarning: created.pushReachabilityWarning
                )
            )
            await refresh(user: user)
            statusMessage = isVideo
                ? "Video call started."
                : "Voice call started."
        } catch {
            errorMessage = friendlyCallError(AppErrorMapper.message(from: error))
        }
    }

    func startCallFromLog(
        conversationId: String?,
        peerUid: String?,
        peerName: String?,
        user: AppSessionUser,
        isVideo: Bool,
        redialSourceId: String? = nil
    ) async {
        guard !ActiveCallCoordinator.shared.hasActiveCall else {
            errorMessage = "Finish the current call before redialing."
            return
        }
        guard !LiveRoomActivity.isHostBroadcasting else {
            errorMessage = "End your live stream before starting a call."
            return
        }

        let cleanConversationId = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanPeerUid = peerUid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let operationKey: String
        if !cleanConversationId.isEmpty {
            operationKey = "\(cleanConversationId):\(isVideo ? "video" : "audio")"
        } else if !cleanPeerUid.isEmpty {
            operationKey = "redialPeer:\(cleanPeerUid):\(isVideo ? "video" : "audio")"
        } else {
            errorMessage = "This call record cannot be redialed because chat metadata is missing."
            return
        }

        guard !initiatingCallKeys.contains(operationKey) else { return }
        initiatingCallKeys.insert(operationKey)
        defer { initiatingCallKeys.remove(operationKey) }

        let cleanRedialSourceId = redialSourceId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanRedialSourceId.isEmpty {
            initiatingCallRedialSourceIds.insert(cleanRedialSourceId)
        }
        defer {
            if !cleanRedialSourceId.isEmpty {
                initiatingCallRedialSourceIds.remove(cleanRedialSourceId)
            }
        }

        var resolvedConversationId = cleanConversationId
        if resolvedConversationId.isEmpty {
            do {
                if let found = try await repository.findExistingDirectConversationId(currentUid: user.uid, otherUid: cleanPeerUid) {
                    resolvedConversationId = found
                } else {
                    errorMessage = "This call record can’t be redialed because the conversation is no longer available."
                    return
                }
            } catch {
                errorMessage = AppErrorMapper.message(from: error)
                return
            }
        }

        do {
            if let conversation = try await repository.fetchConversation(conversationId: resolvedConversationId, currentUid: user.uid) {
                let created = try await repository.initiateCall(
                    conversation: conversation,
                    callerUid: user.uid,
                    callType: isVideo ? "video" : "audio"
                )
                ActiveCallCoordinator.shared.present(
                    ChatCallDescriptor(
                        id: created.id,
                        chatId: created.chatId,
                        channelName: created.channelName,
                        callType: created.callType,
                        peerName: self.peerName(for: conversation, fallback: peerName),
                        callerId: user.uid,
                        receiverAppearsOnline: created.receiverAppearsOnline,
                        pushReachabilityWarning: created.pushReachabilityWarning
                    )
                )
            } else {
                guard !cleanPeerUid.isEmpty else {
                    errorMessage = "This call record cannot be redialed because participant data is missing."
                    return
                }
                let created = try await repository.initiateCall(
                    conversationId: resolvedConversationId,
                    callerUid: user.uid,
                    receiverUid: cleanPeerUid,
                    callType: isVideo ? "video" : "audio"
                )
                ActiveCallCoordinator.shared.present(
                    ChatCallDescriptor(
                        id: created.id,
                        chatId: created.chatId,
                        channelName: created.channelName,
                        callType: created.callType,
                        peerName: fallbackPeerName(raw: peerName, isGroup: false),
                        callerId: user.uid,
                        receiverAppearsOnline: created.receiverAppearsOnline,
                        pushReachabilityWarning: created.pushReachabilityWarning
                    )
                )
            }
            statusMessage = isVideo
                ? "Video redial started."
                : "Voice redial started."
        } catch {
            errorMessage = friendlyCallError(AppErrorMapper.message(from: error))
        }
    }

    private func peerName(for conversation: ChatConversationRecord, fallback: String? = nil) -> String {
        if conversation.isGroupChat {
            let groupName = (conversation.groupName ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return fallbackPeerName(raw: groupName.isEmpty ? fallback : groupName, isGroup: true)
        }

        let directName = (conversation.otherParticipantName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return fallbackPeerName(raw: directName.isEmpty ? fallback : directName, isGroup: false)
    }

    private func fallbackPeerName(raw: String?, isGroup: Bool) -> String {
        let clean = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            return clean
        }
        return isGroup ? "Group Call" : "Call"
    }

    private func friendlyCallError(_ raw: String) -> String {
        if raw == "This user is not available for calls." {
            return "Call couldn’t start. The recipient may not be available right now."
        }
        if raw == "Unblock this user before calling." {
            return "Unblock this user before placing a call."
        }
        if raw == "You cannot call yourself." {
            return "You can’t call yourself."
        }
        if raw == "A call is already in progress for this chat." {
            return "A call is already active in this chat. Wait for it to finish before calling again."
        }
        if raw == "You no longer have access to this conversation."
            || raw == "You left this conversation." {
            return "Call couldn’t start because you no longer have access to this chat."
        }
        return raw
    }

    func leaveGroup(conversation: ChatConversationRecord, user: AppSessionUser) async {
        let conversationId = conversation.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !conversationId.isEmpty else {
            errorMessage = "Conversation id is missing."
            return
        }

        do {
            try await repository.leaveGroupConversation(conversationId: conversationId, userId: user.uid)
            await refresh(user: user)
            statusMessage = "You left the group."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isInitiatingCall(conversationId: String?, isVideo: Bool) -> Bool {
        let cleanConversationId = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanConversationId.isEmpty else { return false }
        let key = "\(cleanConversationId):\(isVideo ? "video" : "audio")"
        return initiatingCallKeys.contains(key)
    }

    /// Loading state for **Calls** tab redial when `chatId` may be missing until resolution (peer-only rows).
    func isInitiatingCallRedial(
        call: CallLogRecord,
        isVideo: Bool,
        redialSourceId: String? = nil
    ) -> Bool {
        let cleanRedialSourceId = redialSourceId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanRedialSourceId.isEmpty {
            return initiatingCallRedialSourceIds.contains(cleanRedialSourceId)
        }
        let cleanChatId = call.chatId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanChatId.isEmpty {
            return isInitiatingCall(conversationId: cleanChatId, isVideo: isVideo)
        }
        let isGroup = call.isGroupCall ?? call.isGroup ?? false
        if isGroup { return false }
        let peer = call.peerUid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !peer.isEmpty else { return false }
        let key = "redialPeer:\(peer):\(isVideo ? "video" : "audio")"
        return initiatingCallKeys.contains(key)
    }

    /// Maps Firestore / legacy status strings onto inbox filter tabs. Unknown values only appear under **All**.
    private func invitationStatusBucket(_ rawStatus: String?) -> InvitationStatusFilter? {
        let s = (rawStatus ?? "pending")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch s {
        case "pending":
            return .pending
        case "accepted", "received", "approved", "matched":
            return .accepted
        case "declined", "rejected":
            return .declined
        default:
            return nil
        }
    }
}
