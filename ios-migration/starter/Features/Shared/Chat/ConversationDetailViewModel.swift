import Foundation
import Combine

@MainActor
final class ConversationDetailViewModel: ObservableObject {
    @Published private(set) var conversation: ChatConversationRecord?
    @Published private(set) var messages: [ChatMessageRecord] = []
    @Published var composerText = ""
    @Published var isLoading = false
    @Published var isSending = false
    @Published var isLeavingGroup = false
    @Published private(set) var initiatingCallKeys: Set<String> = []
    @Published var errorMessage: String?

    private let repository = ChatRepository()

    func refresh(user: AppSessionUser, conversationId: String) async {
        guard !conversationId.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let chat = repository.fetchConversation(conversationId: conversationId, currentUid: user.uid)
            async let loadedMessages = repository.fetchMessages(conversationId: conversationId)
            conversation = try await chat
            messages = try await loadedMessages
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func send(user: AppSessionUser, conversationId: String) async {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !conversationId.isEmpty else { return }

        isSending = true
        defer { isSending = false }

        do {
            try await repository.sendMessage(conversationId: conversationId, senderId: user.uid, text: text)
            composerText = ""
            await refresh(user: user, conversationId: conversationId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func leaveGroup(user: AppSessionUser, conversationId: String) async {
        guard !conversationId.isEmpty else { return }
        guard let conversation, conversation.isGroupChat else { return }

        isLeavingGroup = true
        defer { isLeavingGroup = false }

        do {
            try await repository.leaveGroupConversation(conversationId: conversationId, userId: user.uid)
            await refresh(user: user, conversationId: conversationId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func startCall(user: AppSessionUser, conversationId: String, isVideo: Bool) async {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else { return }
        let key = "\(cleanConversationId):\(isVideo ? "video" : "audio")"
        guard !initiatingCallKeys.contains(key) else { return }

        initiatingCallKeys.insert(key)
        defer { initiatingCallKeys.remove(key) }

        do {
            let resolvedConversation: ChatConversationRecord
            if let conversation {
                resolvedConversation = conversation
            } else if let fetched = try await repository.fetchConversation(conversationId: cleanConversationId, currentUid: user.uid) {
                resolvedConversation = fetched
            } else {
                throw NSError(domain: "ConversationDetailViewModel", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unable to load conversation metadata."])
            }

            try await repository.initiateCall(
                conversation: resolvedConversation,
                callerUid: user.uid,
                callType: isVideo ? "video" : "audio"
            )
            await refresh(user: user, conversationId: cleanConversationId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isInitiatingCall(conversationId: String, isVideo: Bool) -> Bool {
        let key = "\(conversationId):\(isVideo ? "video" : "audio")"
        return initiatingCallKeys.contains(key)
    }
}
