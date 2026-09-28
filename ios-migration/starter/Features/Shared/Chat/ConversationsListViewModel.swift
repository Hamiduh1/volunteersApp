import Foundation
import Combine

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

    private let repository = ChatRepository()

    var filteredConversations: [ChatConversationRecord] {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return conversations }
        return conversations.filter { conversation in
            (conversation.lastMessage ?? "").lowercased().contains(cleanQuery)
                || (conversation.lastMessageText ?? "").lowercased().contains(cleanQuery)
                || (conversation.id ?? "").lowercased().contains(cleanQuery)
                || (conversation.groupName ?? "").lowercased().contains(cleanQuery)
                || (conversation.otherParticipantName ?? "").lowercased().contains(cleanQuery)
                || (conversation.otherParticipantId ?? "").lowercased().contains(cleanQuery)
        }
    }

    var filteredInvitations: [UserInvitationRecord] {
        let byStatus: [UserInvitationRecord]
        switch invitationFilter {
        case .all:
            byStatus = invitations
        default:
            byStatus = invitations.filter { normalizedStatus($0.status) == invitationFilter.rawValue }
        }

        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return byStatus }
        return byStatus.filter { invite in
            (invite.senderName ?? invite.inviterName ?? "").lowercased().contains(cleanQuery)
                || (invite.senderEmail ?? "").lowercased().contains(cleanQuery)
                || (invite.senderId ?? "").lowercased().contains(cleanQuery)
                || (invite.context ?? "").lowercased().contains(cleanQuery)
        }
    }

    var pendingInvitationCount: Int {
        invitations.filter { normalizedStatus($0.status) == InvitationStatusFilter.pending.rawValue }.count
    }

    var selectedGroupMembers: [DirectoryUserRecord] {
        groupContacts.filter { selectedGroupMemberIds.contains($0.uid) }
    }

    var canCreateGroup: Bool {
        let cleanName = groupNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleanName.isEmpty && selectedGroupMemberIds.count >= 1 && !isCreatingGroup
    }

    func refresh(user: AppSessionUser) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let conv = repository.fetchConversations(uid: user.uid)
            async let invites = repository.fetchInvitations(uid: user.uid)
            conversations = try await conv
            invitations = try await invites
            statusMessage = "Loaded \(conversations.count) conversations and \(pendingInvitationCount) pending invitations."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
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
            statusMessage = "Group chat created."
            resetCreateGroupDraft()
            routeToConversation = ConversationRoute(id: conversationId)
            await refresh(user: user)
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
            statusMessage = "Invitation accepted."
            if !conversationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                routeToConversation = ConversationRoute(id: conversationId)
            }
            await refresh(user: user)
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
            statusMessage = "Invitation declined."
            await refresh(user: user)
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

        let key = "\(conversationId):\(isVideo ? "video" : "audio")"
        guard !initiatingCallKeys.contains(key) else { return }
        initiatingCallKeys.insert(key)
        defer { initiatingCallKeys.remove(key) }

        do {
            try await repository.initiateCall(conversation: conversation, callerUid: user.uid, callType: isVideo ? "video" : "audio")
            statusMessage = isVideo
                ? "Video call started. Waiting for the recipient."
                : "Voice call started. Waiting for the recipient."
            await refresh(user: user)
        } catch {
            errorMessage = friendlyCallError(AppErrorMapper.message(from: error))
        }
    }

    func startCallFromLog(
        conversationId: String?,
        peerUid: String?,
        user: AppSessionUser,
        isVideo: Bool
    ) async {
        let cleanConversationId = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanPeerUid = peerUid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanConversationId.isEmpty else {
            errorMessage = "This call record cannot be redialed because chat metadata is missing."
            return
        }

        let key = "\(cleanConversationId):\(isVideo ? "video" : "audio")"
        guard !initiatingCallKeys.contains(key) else { return }
        initiatingCallKeys.insert(key)
        defer { initiatingCallKeys.remove(key) }

        do {
            if let conversation = try await repository.fetchConversation(conversationId: cleanConversationId, currentUid: user.uid) {
                try await repository.initiateCall(
                    conversation: conversation,
                    callerUid: user.uid,
                    callType: isVideo ? "video" : "audio"
                )
            } else {
                guard !cleanPeerUid.isEmpty else {
                    errorMessage = "This call record cannot be redialed because participant data is missing."
                    return
                }
                try await repository.initiateCall(
                    conversationId: cleanConversationId,
                    callerUid: user.uid,
                    receiverUid: cleanPeerUid,
                    callType: isVideo ? "video" : "audio"
                )
            }
            statusMessage = isVideo
                ? "Video redial started."
                : "Voice redial started."
        } catch {
            errorMessage = friendlyCallError(AppErrorMapper.message(from: error))
        }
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
            statusMessage = "You left the group."
            await refresh(user: user)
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

    private func normalizedStatus(_ rawStatus: String?) -> String {
        (rawStatus ?? "pending")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
