import Foundation
import Combine
import FirebaseFirestore
import FirebaseStorage
import PhotosUI
import SwiftUI
import UIKit

struct PendingChatMediaDraft {
    let type: ChatRepository.ChatMediaType
    let data: Data
    let contentType: String
    let fileExtension: String
    let fileName: String
    let byteCount: Int64
    let uploadSourceFileURL: URL?
    let previewImageData: Data?
    let durationSeconds: TimeInterval?

    var summary: String {
        switch type {
        case .image:
            return "Photo will be normalized to JPEG"
        case .video:
            return "Video ready to send"
        case .audio:
            return "Voice message ready to send"
        }
    }

    func cleanupTemporaryFileIfNeeded() {
        Self.cleanupTemporaryUploadFileIfNeeded(at: uploadSourceFileURL)
    }

    /// Safe to call from `deinit` (nonisolated); only deletes files under the app temp directory.
    static func cleanupTemporaryUploadFileIfNeeded(at uploadSourceFileURL: URL?) {
        guard let uploadSourceFileURL else { return }
        let tempRootPath = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        let resolvedPath = uploadSourceFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        guard resolvedPath.hasPrefix(tempRootPath) else { return }
        try? FileManager.default.removeItem(at: uploadSourceFileURL)
    }
}

@MainActor
final class ConversationDetailViewModel: ObservableObject {
    private let locallyDismissedCallCooldown: TimeInterval = 15
    @Published private(set) var conversation: ChatConversationRecord?
    @Published private(set) var messages: [ChatMessageRecord] = []
    /// Bumped on send so the transcript scrolls to the latest bubble immediately.
    @Published private(set) var scrollToBottomToken: UInt = 0
    @Published var composerText = ""
    @Published private(set) var isUploadingMedia = false
    @Published private(set) var isImportingMedia = false
    @Published private(set) var uploadProgress: Double = 0
    @Published var isLoading = false
    @Published var isSending = false
    @Published var isLeavingGroup = false
    @Published private(set) var initiatingCallKeys: Set<String> = []
    @Published private(set) var isOtherParticipantOnline: Bool = false
    @Published private(set) var isConversationMessagingAvailable: Bool = true
    @Published var errorMessage: String?
    @Published var replyingTo: ChatMessageRecord?
    @Published private(set) var pendingMedia: PendingChatMediaDraft?
    @Published private(set) var conversationMessagingRestrictionMessage: String?
    @Published private(set) var isRecordingVoice = false
    @Published private(set) var voiceRecordingElapsed: TimeInterval = 0
    @Published private(set) var voiceRecordingPower: Float = 0

    private let repository = ChatRepository()
    private let activeCalls = ActiveCallCoordinator.shared
    private var messageListener: ListenerRegistration?
    private var presenceListener: ListenerRegistration?
    private var callListener: ListenerRegistration?
    /// Coalesces receipt writes so rapid `snapshotListener` churn does not flood Firestore.
    private var receiptMarkTask: Task<Void, Never>?
    /// First snapshot after the listener starts is treated as baseline (no beep). Afterwards, new doc ids from others trigger a beep.
    private var messageSoundBaselineIds: Set<String>?
    /// Locally appended rows that have not been confirmed by the Firestore listener yet.
    private var optimisticMessageIds: Set<String> = []
    /// Mirrors `pendingMedia?.uploadSourceFileURL` so `deinit` can drop temp files without touching MainActor state.
    nonisolated(unsafe) private var pendingUploadSourceFileURLForDealloc: URL?
    private var locallyDismissedCallSessionIds: [String: Date] = [:]
    private let voiceRecorder = ChatVoiceRecorder()
    private var voiceMeterTask: Task<Void, Never>?
    private var voiceRecordingUser: AppSessionUser?
    private var voiceRecordingConversationId: String?

    deinit {
        receiptMarkTask?.cancel()
        voiceMeterTask?.cancel()
        messageListener?.remove()
        presenceListener?.remove()
        callListener?.remove()
        PendingChatMediaDraft.cleanupTemporaryUploadFileIfNeeded(at: pendingUploadSourceFileURLForDealloc)
    }

    private func activeConversationId(fallback conversationId: String) -> String {
        let canonical = (conversation?.id ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !canonical.isEmpty {
            return canonical
        }
        return conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func handleActiveCallPresentationChange(previousSessionId: String?, currentSessionId: String?) {
        let previous = (previousSessionId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let current = (currentSessionId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        cleanupExpiredLocallyDismissedCallSessionIds()
        if current.isEmpty, !previous.isEmpty {
            locallyDismissedCallSessionIds[previous] = Date().addingTimeInterval(locallyDismissedCallCooldown)
        } else if !current.isEmpty {
            locallyDismissedCallSessionIds.removeValue(forKey: current)
        }
    }

    private func cleanupExpiredLocallyDismissedCallSessionIds() {
        let now = Date()
        locallyDismissedCallSessionIds = locallyDismissedCallSessionIds.filter { _, expiry in
            expiry > now
        }
    }

    private func shouldSuppressLocallyDismissedCallSession(_ sessionId: String) -> Bool {
        cleanupExpiredLocallyDismissedCallSessionIds()
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return false }
        guard let expiry = locallyDismissedCallSessionIds[cleanSessionId] else { return false }
        return expiry > Date()
    }

    func refresh(user: AppSessionUser, conversationId: String) async {
        guard !conversationId.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            // Load chat first, then messages without a second access check (saves one chat read + block fetch).
            let chat = try await repository.fetchConversation(conversationId: conversationId, currentUid: user.uid)
            conversation = chat
            let resolvedConversationId = activeConversationId(fallback: conversationId)
            if chat != nil {
                messages = try await repository.fetchMessages(
                    conversationId: resolvedConversationId,
                    limit: 150,
                    assumeAccessValidated: true
                )
            } else {
                messages = []
                messageListener?.remove()
                messageListener = nil
                messageSoundBaselineIds = nil
            }

            if chat != nil {
                startMessagesListener(user: user, conversationId: resolvedConversationId)
                startPresenceListenerIfNeeded(currentUid: user.uid)
                startCallListenerIfNeeded(currentUid: user.uid, conversationId: resolvedConversationId)
                markReceiptsIfNeeded(user: user, conversationId: resolvedConversationId)
                await refreshMessagingAvailabilityIfNeeded(
                    user: user,
                    conversationId: resolvedConversationId,
                    surfaceErrors: false
                )
            } else {
                presenceListener?.remove()
                presenceListener = nil
                callListener?.remove()
                callListener = nil
                isOtherParticipantOnline = false
                activeCalls.dismiss()
                isConversationMessagingAvailable = false
                conversationMessagingRestrictionMessage = "You no longer have access to this conversation."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func refreshMessagingAvailabilityIfNeeded(
        user: AppSessionUser,
        conversationId: String,
        surfaceErrors: Bool
    ) async {
        guard let conversation else {
            isConversationMessagingAvailable = true
            conversationMessagingRestrictionMessage = nil
            return
        }
        guard !conversation.isGroupChat else {
            isConversationMessagingAvailable = true
            conversationMessagingRestrictionMessage = nil
            return
        }

        do {
            let receiverId = directConversationPeerId(currentUid: user.uid)
            let availability = try await repository.fetchConversationMessagingAvailability(
                conversationId: conversationId,
                currentUid: user.uid,
                receiverId: receiverId
            )
            applyMessagingAvailability(availability)
        } catch {
            if surfaceErrors {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    private func directConversationPeerId(currentUid: String) -> String? {
        guard let conversation, !conversation.isGroupChat else { return nil }
        let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicit = (conversation.otherParticipantId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty, explicit != cleanCurrentUid {
            return explicit
        }
        return (conversation.participants ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty && $0 != cleanCurrentUid })
    }

    private func applyMessagingAvailability(_ availability: ChatRepository.ConversationMessagingAvailability) {
        isConversationMessagingAvailable = availability.available
        conversationMessagingRestrictionMessage = availability.available
            ? nil
            : messagingRestrictionMessage(for: availability.reason)
    }

    private func messagingRestrictionMessage(for reason: String) -> String {
        switch reason {
        case "BLOCKED":
            return "This direct chat is no longer available for messaging. One of you may have blocked the other."
        case "SELF_EXITED":
            return "You left this conversation."
        case "NOT_FOUND", "NO_ACCESS":
            return "You no longer have access to this conversation."
        default:
            return "Messaging is unavailable in this conversation right now."
        }
    }

    private func isChatMediaTransportError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == StorageErrorDomain { return true }
        if nsError.domain == "ChatRepository" { return true }
        if nsError.domain == NSCocoaErrorDomain && nsError.code == 260 { return true }
        let lower = AppErrorMapper.message(from: error).lowercased()
        if lower.contains("firebase storage") || lower.contains("app security check") || lower.contains("app check") {
            return true
        }
        if lower.contains("upload timed out") || lower.contains("upload could not start") {
            return true
        }
        return false
    }

    private func remappedSendErrorMessage(
        _ error: Error,
        user: AppSessionUser,
        conversationId: String
    ) async -> String? {
        guard let conversation, !conversation.isGroupChat else { return nil }
        if isChatMediaTransportError(error) { return nil }

        let mapped = AppErrorMapper.message(from: error).lowercased()
        let isPermissionLike = mapped.contains("permission denied")
            || mapped.contains("does not have permission")

        guard isPermissionLike else { return nil }

        do {
            let receiverId = directConversationPeerId(currentUid: user.uid)
            let availability = try await repository.fetchConversationMessagingAvailability(
                conversationId: conversationId,
                currentUid: user.uid,
                receiverId: receiverId
            )
            applyMessagingAvailability(availability)
            if !availability.available {
                return conversationMessagingRestrictionMessage
            }
        } catch {
            return nil
        }

        return hasPendingMedia || isUploadingMedia
            ? "This photo or video could not be sent right now. Refresh the conversation and try again."
            : "This message could not be sent right now. Refresh the conversation and try again."
    }

    private func remappedConversationAccessErrorMessage(
        _ error: Error,
        user: AppSessionUser,
        conversationId: String
    ) async -> String? {
        let mapped = AppErrorMapper.message(from: error).lowercased()
        let isPermissionLike = mapped.contains("permission denied")
            || mapped.contains("does not have permission")
            || mapped.contains("missing or insufficient permissions")

        guard isPermissionLike else { return nil }

        do {
            let receiverId = directConversationPeerId(currentUid: user.uid)
            let availability = try await repository.fetchConversationMessagingAvailability(
                conversationId: conversationId,
                currentUid: user.uid,
                receiverId: receiverId
            )
            applyMessagingAvailability(availability)
            if !availability.available {
                return conversationMessagingRestrictionMessage
            }
        } catch {
            // Fall through to the generic message below.
        }

        return "This conversation could not be opened right now. Refresh the inbox and try again."
    }

    private func startMessagesListener(user: AppSessionUser, conversationId: String) {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty else { return }

        messageListener?.remove()
        messageSoundBaselineIds = nil
        messageListener = repository.observeMessages(
            conversationId: cleanConversationId,
            onChange: { [weak self] loadedMessages in
                Task { @MainActor in
                    guard let self else { return }
                    let previousLastId = self.messages.last?.stableChatRowId
                    self.messages = self.mergingOptimisticMessages(with: loadedMessages)
                    if self.messages.last?.stableChatRowId != previousLastId {
                        self.scrollToBottomToken &+= 1
                    }
                    self.handleIncomingMessageSoundIfNeeded(loadedMessages: loadedMessages, currentUid: user.uid)
                    self.markReceiptsIfNeeded(user: user, conversationId: cleanConversationId)
                }
            },
            onError: { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    if let remapped = await self.remappedConversationAccessErrorMessage(
                        error,
                        user: user,
                        conversationId: cleanConversationId
                    ) {
                        self.errorMessage = remapped
                    } else {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        )
    }

    private func handleIncomingMessageSoundIfNeeded(loadedMessages: [ChatMessageRecord], currentUid: String) {
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = Set(loadedMessages.compactMap { $0.id })
        if messageSoundBaselineIds == nil {
            messageSoundBaselineIds = ids
            return
        }
        let previous = messageSoundBaselineIds!
        let newIds = ids.subtracting(previous)
        for id in newIds {
            guard let msg = loadedMessages.first(where: { $0.id == id }) else { continue }
            let sender = (msg.senderId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sender.isEmpty, sender != cleanUid else { continue }
            ChatSoundEffects.shared.playIncomingMessageBeep()
        }
        messageSoundBaselineIds = ids
    }

    private func markReceiptsIfNeeded(user: AppSessionUser, conversationId: String) {
        receiptMarkTask?.cancel()
        receiptMarkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            // Rules reject receipts in a blocked/unavailable chat; each rejected write rolls back,
            // fires another snapshot and would retry forever.
            guard let self, !Task.isCancelled, self.isConversationMessagingAvailable else { return }
            // Use latest messages after the quiet window (not the snapshot from when the task was scheduled).
            let latest = self.messages
            let otherMessages = latest.filter { ($0.senderId ?? "") != user.uid }
            let deliveredIds = otherMessages
                .filter { $0.deliveredTo?[user.uid] == nil }
                .compactMap { $0.id }
            let unreadIds = otherMessages
                .filter { $0.readBy?[user.uid] == nil }
                .compactMap { $0.id }

            if !deliveredIds.isEmpty {
                await self.repository.markMessagesDelivered(
                    conversationId: conversationId,
                    currentUid: user.uid,
                    messageIds: deliveredIds
                )
            }
            if !unreadIds.isEmpty {
                await self.repository.markMessagesRead(
                    conversationId: conversationId,
                    currentUid: user.uid,
                    messageIds: unreadIds
                )
            }
        }
    }

    private func startPresenceListenerIfNeeded(currentUid: String) {
        guard let conversation else { return }
        guard !conversation.isGroupChat else {
            isOtherParticipantOnline = false
            presenceListener?.remove()
            presenceListener = nil
            return
        }
        let otherId = (conversation.otherParticipantId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrent = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !otherId.isEmpty, otherId != cleanCurrent else { return }

        presenceListener?.remove()
        presenceListener = Firestore.firestore()
            .collection("users")
            .document(otherId)
            .addSnapshotListener { [weak self] snapshot, _ in
                let state = (snapshot?.data()?["presenceState"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() ?? "offline"
                Task { @MainActor in
                    self?.isOtherParticipantOnline = (state == "online")
                }
            }
    }

    private func isInitiatingOutboundCall(conversationId: String) -> Bool {
        let clean = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        return initiatingCallKeys.contains { $0.hasPrefix("\(clean):") }
    }

    private func startCallListenerIfNeeded(currentUid: String, conversationId: String) {
        let cleanConversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanConversationId.isEmpty, !cleanUid.isEmpty else { return }

        callListener?.remove()
        callListener = Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .whereField("chatId", isEqualTo: cleanConversationId)
            .order(by: "createdAt", descending: true)
            .limit(to: 24)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self else { return }
                guard let snapshot else { return }
                // Take the newest active call if any. Keep accepted calls visible so the
                // caller's sheet is not dismissed as soon as the receiver answers.
                let doc = snapshot.documents.first(where: { doc in
                    if self.shouldSuppressLocallyDismissedCallSession(doc.documentID)
                        || ActiveCallCoordinator.shared.hasEnded(callId: doc.documentID) {
                        return false
                    }
                    let data = doc.data()
                    let endedParticipants = (data["endedParticipantIds"] as? [String]) ?? []
                    if endedParticipants.contains(cleanUid) {
                        return false
                    }
                    let status = (data["status"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased() ?? ""
                    let callerId = (data["callerId"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let receiverId = (data["receiverId"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let participants = (data["participantIds"] as? [String]) ?? []
                    let inSession = participants.contains(cleanUid) || callerId == cleanUid || receiverId == cleanUid
                    let createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
                    // An unanswered call is no longer live after the same 90-second window
                    // used by CallKit and the server cleanup. Accepted calls stay visible.
                    let hasFreshRingingInvite = createdAt.map { Date().timeIntervalSince($0) <= 90.0 } ?? false
                    let lastTouchedAt = (data["updatedAt"] as? Timestamp)?.dateValue() ?? createdAt
                    let hasLiveAcceptedCall = lastTouchedAt.map { Date().timeIntervalSince($0) <= 30 * 60 } ?? false
                    // Inbound calls must enter through the global incoming-call flow (CallKit / answer prompt).
                    // Auto-presenting ChatCallView from the conversation screen let receivers "join" without
                    // answering, which effectively auto-accepted the call on their behalf.
                    let shouldAutoPresentFromConversation = callerId == cleanUid
                    return ((status == "accepted" && hasLiveAcceptedCall) || (status == "ringing" && hasFreshRingingInvite))
                        && inSession
                        && shouldAutoPresentFromConversation
                })
                guard let doc else {
                    Task { @MainActor in
                        // Avoid wiping an outbound call we just opened: the listener can fire before the
                        // new `call_sessions` row matches this query, which used to clear `activeCall` and
                        // led to Agora token requests with an empty session id ("sessionId is required.").
                        let outboundForThisChat = self.activeCalls.activeCall.map { call in
                            call.chatId == cleanConversationId
                                && call.callerId.trimmingCharacters(in: .whitespacesAndNewlines) == cleanUid
                                && !call.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        } ?? false
                        let stillStarting = self.isInitiatingOutboundCall(conversationId: cleanConversationId)
                        if !outboundForThisChat && !stillStarting {
                            self.activeCalls.dismiss()
                        }
                    }
                    return
                }
                let data = doc.data()
                let storedChannel = ((data["agoraChannelName"] as? String) ?? (data["channelName"] as? String))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let channel = storedChannel.isEmpty ? "call_\(doc.documentID)" : storedChannel
                let callType = (data["callType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "audio"
                let callerId = (data["callerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let receiverId = (data["receiverId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !channel.isEmpty else { return }

                let peerName: String
                if cleanUid == callerId {
                    peerName = conversation?.otherParticipantName ?? "Call"
                } else if cleanUid == receiverId {
                    peerName = (data["callerName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        ?? (conversation?.otherParticipantName ?? "Incoming call")
                } else {
                    peerName = "Call"
                }

                Task { @MainActor in
                    self.activeCalls.present(
                        ChatCallDescriptor(
                            id: doc.documentID,
                            chatId: cleanConversationId,
                            channelName: channel,
                            callType: callType.isEmpty ? "audio" : callType,
                            peerName: peerName,
                            callerId: callerId
                        )
                    )
                }
            }
    }

    func send(user: AppSessionUser, conversationId: String) async {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedConversationId = activeConversationId(fallback: conversationId)
        guard !resolvedConversationId.isEmpty, !isSending else { return }
        // Firestore rules reject messageText over 2000 characters.
        guard text.unicodeScalars.count <= 2000 else {
            errorMessage = "Messages can be up to 2,000 characters. Shorten it or split it into two messages."
            return
        }

        // Claim the send before the availability round trip so a second tap can't send it again.
        isSending = true
        defer { isSending = false }

        await refreshMessagingAvailabilityIfNeeded(
            user: user,
            conversationId: resolvedConversationId,
            surfaceErrors: false
        )
        guard isConversationMessagingAvailable else {
            errorMessage = conversationMessagingRestrictionMessage ?? "Messaging is unavailable in this conversation right now."
            return
        }

        do {
            if let draft = pendingMedia {
                isUploadingMedia = true
                uploadProgress = 0
                defer { isUploadingMedia = false }
                defer { uploadProgress = 0 }
                let replySnapshot = replyingTo
                // Do not call `clearPendingMedia()` here — it deletes temp files still needed for `putFile`.
                pendingUploadSourceFileURLForDealloc = draft.uploadSourceFileURL
                pendingMedia = nil
                composerText = ""
                replyingTo = nil
                let optimisticId = appendOptimisticMediaMessage(
                    sender: user,
                    draft: draft,
                    caption: text,
                    replyTo: replySnapshot
                )
                do {
                    try await repository.sendMediaMessage(
                        conversationId: resolvedConversationId,
                        sender: user,
                        mediaType: draft.type,
                        data: draft.data,
                        uploadSourceFileURL: draft.uploadSourceFileURL,
                        caption: text,
                        contentTypeOverride: draft.contentType,
                        fileExtensionOverride: draft.fileExtension,
                        replyTo: replySnapshot,
                        skipAccessValidation: conversation != nil,
                        onProgress: { [weak self] progress in
                            Task { @MainActor in
                                self?.uploadProgress = max(0, min(progress, 1))
                            }
                        }
                    )
                    draft.cleanupTemporaryFileIfNeeded()
                    pendingUploadSourceFileURLForDealloc = nil
                } catch {
                    removeOptimisticMessage(id: optimisticId)
                    setPendingMedia(draft)
                    composerText = text
                    replyingTo = replySnapshot
                    throw error
                }
                return
            }

            guard !text.isEmpty else { return }
            let replySnapshot = replyingTo
            replyingTo = nil
            composerText = ""
            let optimisticId = appendOptimisticTextMessage(
                sender: user,
                text: text,
                replyTo: replySnapshot
            )
            do {
                try await repository.sendMessage(
                    conversationId: resolvedConversationId,
                    senderId: user.uid,
                    text: text,
                    replyTo: replySnapshot,
                    skipAccessValidation: conversation != nil
                )
            } catch {
                removeOptimisticMessage(id: optimisticId)
                composerText = text
                replyingTo = replySnapshot
                throw error
            }
        } catch {
            if pendingMedia != nil || isChatMediaTransportError(error) {
                errorMessage = ChatMediaImportHelpers.userFacingUploadFailure(from: error)
            } else if let remapped = await remappedSendErrorMessage(
                error,
                user: user,
                conversationId: resolvedConversationId
            ) {
                errorMessage = remapped
            } else {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    func setPendingMedia(_ draft: PendingChatMediaDraft) {
        let previous = pendingMedia
        pendingMedia = draft
        pendingUploadSourceFileURLForDealloc = draft.uploadSourceFileURL
        if previous?.uploadSourceFileURL != draft.uploadSourceFileURL {
            previous?.cleanupTemporaryFileIfNeeded()
        }
    }

    func importChatMediaPhoto(from item: PhotosPickerItem) async {
        isImportingMedia = true
        errorMessage = nil
        defer { isImportingMedia = false }

        if let data = try? await item.loadTransferable(type: Data.self),
           let draft = ChatMediaImportHelpers.makePhotoDraft(from: data) {
            setPendingMedia(draft)
            return
        }
        errorMessage = ChatMediaImportHelpers.userFacingPhotoLoadFailure()
    }

    func importChatMediaVideo(from item: PhotosPickerItem) async {
        isImportingMedia = true
        errorMessage = nil
        defer { isImportingMedia = false }

        if let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self),
           let draft = ChatMediaImportHelpers.makeVideoDraft(
            copyingFrom: movie.url,
            preferredFileName: movie.url.lastPathComponent
           ) {
            setPendingMedia(draft)
            return
        }

        if let data = try? await item.loadTransferable(type: Data.self),
           let draft = ChatMediaImportHelpers.makeVideoDraft(from: data) {
            setPendingMedia(draft)
            return
        }

        errorMessage = ChatMediaImportHelpers.userFacingVideoLoadFailure()
    }

    func clearPendingMedia() {
        pendingMedia?.cleanupTemporaryFileIfNeeded()
        pendingMedia = nil
        pendingUploadSourceFileURLForDealloc = nil
    }

    var hasPendingMedia: Bool { pendingMedia != nil }

    var pendingMediaSummary: String? {
        pendingMedia?.summary
    }

    func startVoiceRecording(user: AppSessionUser, conversationId: String) async {
        guard isConversationMessagingAvailable,
              !isSending,
              !isUploadingMedia,
              !isImportingMedia,
              !isRecordingVoice,
              !hasPendingMedia else {
            return
        }
        if ActiveCallCoordinator.shared.hasActiveCall {
            errorMessage = "Finish the current call before recording a voice message."
            return
        }

        let granted = await voiceRecorder.requestMicrophoneAccess()
        guard granted else {
            errorMessage = ChatMediaImportHelpers.userFacingVoiceRecordFailure()
            return
        }

        do {
            voiceRecordingUser = user
            voiceRecordingConversationId = conversationId
            try voiceRecorder.start { [weak self] in
                Task { @MainActor in
                    await self?.finishVoiceRecording(sendImmediately: true)
                }
            }
            isRecordingVoice = true
            voiceRecordingElapsed = 0
            voiceRecordingPower = 0
            startVoiceMeterUpdates()
        } catch {
            voiceRecordingUser = nil
            voiceRecordingConversationId = nil
            errorMessage = ChatMediaImportHelpers.userFacingVoiceRecordFailure()
        }
    }

    func cancelVoiceRecording() {
        guard isRecordingVoice else {
            voiceRecorder.cancel()
            return
        }
        voiceMeterTask?.cancel()
        voiceMeterTask = nil
        voiceRecorder.cancel()
        isRecordingVoice = false
        voiceRecordingElapsed = 0
        voiceRecordingPower = 0
        voiceRecordingUser = nil
        voiceRecordingConversationId = nil
    }

    func finishVoiceRecording(sendImmediately: Bool) async {
        guard isRecordingVoice else { return }
        let user = voiceRecordingUser
        let conversationId = voiceRecordingConversationId
        voiceMeterTask?.cancel()
        voiceMeterTask = nil
        isRecordingVoice = false
        voiceRecordingPower = 0
        voiceRecordingUser = nil
        voiceRecordingConversationId = nil

        guard let result = voiceRecorder.stop() else {
            voiceRecordingElapsed = 0
            errorMessage = ChatMediaImportHelpers.userFacingVoiceRecordFailure()
            return
        }

        defer {
            try? FileManager.default.removeItem(at: result.url)
        }

        let duration = result.duration
        voiceRecordingElapsed = duration
        guard duration >= ChatVoiceRecorder.minimumDuration else {
            errorMessage = ChatMediaImportHelpers.userFacingVoiceTooShort()
            return
        }

        guard let draft = ChatMediaImportHelpers.makeAudioDraft(
            copyingFrom: result.url,
            durationSeconds: duration
        ) else {
            errorMessage = ChatMediaImportHelpers.userFacingVoiceRecordFailure()
            return
        }

        setPendingMedia(draft)
        voiceRecordingElapsed = 0
        if sendImmediately, let user, let conversationId {
            await send(user: user, conversationId: conversationId)
        }
    }

    private func startVoiceMeterUpdates() {
        voiceMeterTask?.cancel()
        voiceMeterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard let self, self.isRecordingVoice else { return }
                self.voiceRecordingElapsed = self.voiceRecorder.elapsed
                self.voiceRecordingPower = self.voiceRecorder.averagePower
            }
        }
    }

    func beginReply(to message: ChatMessageRecord) {
        guard message.isDeleted != true else { return }
        replyingTo = message
    }

    func cancelReply() {
        replyingTo = nil
    }

    func deleteMessage(_ message: ChatMessageRecord, user: AppSessionUser, conversationId: String) async {
        guard message.senderId == user.uid, let messageId = message.id, !messageId.isEmpty else { return }
        let resolvedConversationId = activeConversationId(fallback: conversationId)
        guard !resolvedConversationId.isEmpty else { return }
        do {
            try await repository.softDeleteMessage(
                conversationId: resolvedConversationId,
                messageId: messageId,
                currentUid: user.uid
            )
            await refresh(user: user, conversationId: resolvedConversationId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func leaveGroup(user: AppSessionUser, conversationId: String) async {
        let resolvedConversationId = activeConversationId(fallback: conversationId)
        guard !resolvedConversationId.isEmpty else { return }
        guard let conversation, conversation.isGroupChat else { return }

        isLeavingGroup = true
        defer { isLeavingGroup = false }

        do {
            try await repository.leaveGroupConversation(conversationId: resolvedConversationId, userId: user.uid)
            await refresh(user: user, conversationId: resolvedConversationId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @discardableResult
    func startCall(user: AppSessionUser, conversationId: String, isVideo: Bool) async -> Bool {
        let cleanConversationId = activeConversationId(fallback: conversationId)
        guard !cleanConversationId.isEmpty else {
            errorMessage = "Conversation is still loading. Please try the call again."
            return false
        }
        let key = "\(cleanConversationId):\(isVideo ? "video" : "audio")"
        guard !initiatingCallKeys.contains(key), !isInitiatingOutboundCall(conversationId: cleanConversationId) else {
            errorMessage = "This call is already starting."
            return false
        }
        guard !activeCalls.hasActiveCall else {
            errorMessage = "Finish the current call before starting another one."
            return false
        }
        guard !isSending, !isUploadingMedia, !isLeavingGroup else {
            errorMessage = "Finish the current chat action before starting a call."
            return false
        }
        guard !LiveRoomActivity.isHostBroadcasting else {
            errorMessage = "End your live stream before starting a call."
            return false
        }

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

            let created = try await repository.initiateCall(
                conversation: resolvedConversation,
                callerUid: user.uid,
                callType: isVideo ? "video" : "audio"
            )
            // Immediately open the Agora call UI for the caller.
            activeCalls.present(
                ChatCallDescriptor(
                    id: created.id,
                    chatId: created.chatId,
                    channelName: created.channelName,
                    callType: created.callType,
                    peerName: callPeerName(for: resolvedConversation),
                    callerId: user.uid,
                    receiverAppearsOnline: created.receiverAppearsOnline,
                    pushReachabilityWarning: created.pushReachabilityWarning
                )
            )
            await refresh(user: user, conversationId: cleanConversationId)
            return true
        } catch {
            errorMessage = friendlyCallError(AppErrorMapper.message(from: error))
            return false
        }
    }

    private func callPeerName(for conversation: ChatConversationRecord) -> String {
        if conversation.isGroupChat {
            let groupName = (conversation.groupName ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return groupName.isEmpty ? "Group Call" : groupName
        }

        let directName = (conversation.otherParticipantName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return directName.isEmpty ? "Call" : directName
    }

    private func friendlyCallError(_ raw: String) -> String {
        switch raw {
        case "This user is not available for calls.":
            return "Call couldn’t start. The recipient may not be available right now."
        case "Unblock this user before calling.":
            return "Unblock this user before placing a call."
        case "You cannot call yourself.":
            return "You can’t call yourself."
        case "A call is already in progress for this chat.":
            return "A call is already active in this chat. Wait for it to finish before calling again."
        case "You no longer have access to this conversation.", "You left this conversation.":
            return "Call couldn’t start because you no longer have access to this chat."
        default:
            return raw
        }
    }

    func isInitiatingCall(conversationId: String, isVideo: Bool) -> Bool {
        let key = "\(conversationId):\(isVideo ? "video" : "audio")"
        return initiatingCallKeys.contains(key)
    }

    func isInitiatingAnyCall(conversationId: String) -> Bool {
        isInitiatingOutboundCall(conversationId: conversationId)
    }

    private func requestScrollToLatest() {
        scrollToBottomToken &+= 1
    }

    @discardableResult
    private func appendOptimisticTextMessage(
        sender: AppSessionUser,
        text: String,
        replyTo: ChatMessageRecord?
    ) -> String {
        let id = "local-\(UUID().uuidString)"
        let sentAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        optimisticMessageIds.insert(id)
        messages.append(ChatMessageRecord(
            id: id,
            senderId: sender.uid,
            senderDisplayName: senderDisplayName(for: sender),
            messageText: text,
            text: text,
            timestamp: Timestamp(date: Date()),
            isRead: false,
            deliveredTo: [:],
            readBy: [:],
            messageType: "TEXT",
            clientSentAtMs: sentAtMs,
            storagePath: nil,
            mediaUrl: nil,
            mediaType: nil,
            mediaStoragePath: nil,
            replyToMessageId: replyTo?.id,
            replyToText: replyTo?.messageText ?? replyTo?.text,
            replyToSenderId: replyTo?.senderId,
            replyToSenderName: replyTo?.senderDisplayName,
            isDeleted: false,
            deletedAt: nil,
            deletedBy: nil
        ))
        requestScrollToLatest()
        return id
    }

    @discardableResult
    private func appendOptimisticMediaMessage(
        sender: AppSessionUser,
        draft: PendingChatMediaDraft,
        caption: String,
        replyTo: ChatMessageRecord?
    ) -> String {
        let id = "local-\(UUID().uuidString)"
        let sentAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        let mediaType = draft.type.rawValue
        let previewText: String = {
            let clean = caption.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
            switch draft.type {
            case .image: return "Photo"
            case .video: return "Video"
            case .audio: return "Voice message"
            }
        }()
        optimisticMessageIds.insert(id)
        messages.append(ChatMessageRecord(
            id: id,
            senderId: sender.uid,
            senderDisplayName: senderDisplayName(for: sender),
            messageText: previewText,
            text: previewText,
            timestamp: Timestamp(date: Date()),
            isRead: false,
            deliveredTo: [:],
            readBy: [:],
            messageType: mediaType.uppercased(),
            clientSentAtMs: sentAtMs,
            storagePath: nil,
            mediaUrl: nil,
            mediaType: mediaType,
            mediaStoragePath: nil,
            replyToMessageId: replyTo?.id,
            replyToText: replyTo?.messageText ?? replyTo?.text,
            replyToSenderId: replyTo?.senderId,
            replyToSenderName: replyTo?.senderDisplayName,
            isDeleted: false,
            deletedAt: nil,
            deletedBy: nil
        ))
        requestScrollToLatest()
        return id
    }

    private func removeOptimisticMessage(id: String) {
        optimisticMessageIds.remove(id)
        messages.removeAll { $0.id == id }
    }

    private func mergingOptimisticMessages(with loadedMessages: [ChatMessageRecord]) -> [ChatMessageRecord] {
        guard !optimisticMessageIds.isEmpty else { return loadedMessages }

        var remainingOptimisticIds = optimisticMessageIds
        let pending = messages.filter { message in
            guard let id = message.id, remainingOptimisticIds.contains(id) else { return false }
            let body = ((message.messageText ?? message.text) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let sender = (message.senderId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sentAt = message.clientSentAtMs ?? 0
            let confirmed = loadedMessages.contains { server in
                let serverSender = (server.senderId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard serverSender == sender else { return false }
                let serverBody = ((server.messageText ?? server.text) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let sameBody = !body.isEmpty && serverBody == body
                let closeTime: Bool = {
                    guard let serverSentAt = server.clientSentAtMs else { return true }
                    return abs(serverSentAt - sentAt) < 15_000
                }()
                let sameMediaType = (server.mediaType ?? "").lowercased() == (message.mediaType ?? "").lowercased()
                return (sameBody || (!(message.mediaType ?? "").isEmpty && sameMediaType && closeTime)) && closeTime
            }
            if confirmed {
                remainingOptimisticIds.remove(id)
                return false
            }
            return true
        }
        optimisticMessageIds = remainingOptimisticIds
        guard !pending.isEmpty else { return loadedMessages }

        return (loadedMessages + pending).sorted {
            Self.threadSortDate($0) < Self.threadSortDate($1)
        }
    }

    private static func threadSortDate(_ message: ChatMessageRecord) -> Date {
        if let timestamp = message.timestamp { return timestamp.dateValue() }
        if let sentAtMs = message.clientSentAtMs {
            return Date(timeIntervalSince1970: Double(sentAtMs) / 1000)
        }
        return .distantFuture
    }

    private func senderDisplayName(for sender: AppSessionUser) -> String {
        let emailLocal = (sender.email ?? "")
            .split(separator: "@")
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !emailLocal.isEmpty { return emailLocal }
        return "You"
    }
}

extension ChatMessageRecord {
    /// Stable identity for transcript rows (including optimistic local sends).
    var stableChatRowId: String {
        if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return id
        }
        let sent = clientSentAtMs ?? Int64((timestamp?.dateValue().timeIntervalSince1970 ?? 0) * 1000)
        let body = ((messageText ?? text) ?? "").prefix(48)
        return "anon-\(senderId ?? "")-\(sent)-\(body)"
    }
}
