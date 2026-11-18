import SwiftUI
import FirebaseCore
import AVKit
import AVFoundation
import PhotosUI
import UIKit

struct ConversationDetailView: View {
    let user: AppSessionUser
    let conversationId: String
    @StateObject private var viewModel = ConversationDetailViewModel()
    @ObservedObject private var activeCallCoordinator = ActiveCallCoordinator.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var composerFocused: Bool

    @State private var showPhotoPicker = false
    @State private var showVideoPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var selectedVideoItems: [PhotosPickerItem] = []
    @State private var previewMedia: ChatMediaPreview?
    @State private var activeInlineVideoMessageId: String?
    @State private var activeInlineVoiceMessageId: String?

    var body: some View {
        mainContent
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(content: toolbarItems)
        .task { await viewModel.refresh(user: user, conversationId: conversationId) }
        .onChange(of: activeCallCoordinator.activeCall?.id) { previous, current in
            viewModel.handleActiveCallPresentationChange(
                previousSessionId: previous,
                currentSessionId: current
            )
            if current != nil {
                viewModel.cancelVoiceRecording()
                activeInlineVoiceMessageId = nil
            }
        }
        .onDisappear {
            viewModel.cancelVoiceRecording()
        }
        .onChange(of: activeInlineVoiceMessageId) { _, voiceId in
            if voiceId != nil {
                activeInlineVideoMessageId = nil
            }
        }
        .onChange(of: activeInlineVideoMessageId) { _, videoId in
            if videoId != nil {
                activeInlineVoiceMessageId = nil
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotoItems,
            maxSelectionCount: 1,
            matching: .images
        )
        .photosPicker(
            isPresented: $showVideoPicker,
            selection: $selectedVideoItems,
            maxSelectionCount: 1,
            matching: .videos
        )
        .onChange(of: selectedPhotoItems) { _, items in
            guard let item = items.first else { return }
            selectedPhotoItems = []
            Task { await viewModel.importChatMediaPhoto(from: item) }
        }
        .onChange(of: selectedVideoItems) { _, items in
            guard let item = items.first else { return }
            selectedVideoItems = []
            Task { await viewModel.importChatMediaVideo(from: item) }
        }
        .fullScreenCover(item: $previewMedia) { preview in
            ChatMediaPreviewSheet(preview: preview) {
                Task {
                    guard let message = viewModel.messages.first(where: { $0.id == preview.messageId }) else { return }
                    await viewModel.deleteMessage(message, user: user, conversationId: conversationId)
                    previewMedia = nil
                }
            }
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            messagesSection
            composerSection
        }
        .scrollDismissesKeyboard(.interactively)
        .background(chatBackground)
    }

    private var chatBackground: some View {
        ZStack {
            ChatPalette.wallpaper
            ChatConversationWallpaper()
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var messagesSection: some View {
        if viewModel.isLoading && viewModel.messages.isEmpty {
            Spacer()
            SocialInboxConversationSkeleton()
            Spacer()
        } else if viewModel.messages.isEmpty {
            Spacer()
            VStack(spacing: 10) {
                ChatAvatarView(
                    name: navigationTitle,
                    urlString: conversationAvatarURL,
                    isGroup: isGroupChat,
                    size: 68
                )
                Text(navigationTitle)
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                Text("No messages yet. Say hello, or share a photo, video, or voice note.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .background(ChatPalette.systemChip, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 6, x: 0, y: 2)
            .padding(.horizontal, 36)
            Spacer()
        } else {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(viewModel.messages.enumerated()), id: \.element.stableChatRowId) { index, message in
                                let previous = index > 0 ? viewModel.messages[index - 1] : nil
                                let showsDate = shouldShowDateDivider(current: message, previous: previous)
                                if showsDate {
                                    timelineDateDivider(for: message)
                                }
                                messageRow(
                                    message,
                                    containerWidth: geometry.size.width,
                                    startsRun: showsDate || previous?.senderId != message.senderId
                                )
                            }
                            // Stable sentinel so send/receive always lands on the latest bubble.
                            Color.clear
                                .frame(height: 1)
                                .id(Self.messagesBottomAnchorId)
                        }
                        .padding(.horizontal, horizontalMessagePadding(for: geometry.size.width))
                        .padding(.vertical, 10)
                    }
                    .defaultScrollAnchor(.bottom)
                    .onAppear {
                        scrollToLatestMessage(proxy: proxy, animated: false)
                    }
                    .onChange(of: viewModel.messages.last?.stableChatRowId) { _, _ in
                        scrollToLatestMessage(proxy: proxy, animated: true)
                    }
                    .onChange(of: viewModel.scrollToBottomToken) { _, _ in
                        scrollToLatestMessage(proxy: proxy, animated: true)
                    }
                    .onChange(of: composerFocused) { _, focused in
                        if focused {
                            scrollToLatestMessage(proxy: proxy, animated: true)
                        }
                    }
                }
            }
        }
    }

    private static let messagesBottomAnchorId = "conversation-messages-bottom"

    private func scrollToLatestMessage(proxy: ScrollViewProxy, animated: Bool) {
        let scroll = {
            proxy.scrollTo(Self.messagesBottomAnchorId, anchor: .bottom)
        }
        // Wait one run loop so LazyVStack has laid out the newly appended row.
        DispatchQueue.main.async {
            if !animated || reduceMotion {
                scroll()
            } else {
                withAnimation(.easeOut(duration: 0.18), scroll)
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ message: ChatMessageRecord, containerWidth: CGFloat, startsRun: Bool) -> some View {
        let isMine = message.senderId == user.uid
        let bubbleWidth = max(200, min(containerWidth * 0.8, 460))
        let deleted = message.isDeleted == true

        ChatSwipeToReplyContainer(isEnabled: !deleted) {
            viewModel.beginReply(to: message)
            composerFocused = true
        } content: {
            HStack(spacing: 0) {
                if isMine { Spacer(minLength: 44) }

                messageBubble(
                    message,
                    isMine: isMine,
                    deleted: deleted,
                    bubbleWidth: bubbleWidth,
                    startsRun: startsRun
                )
                .contextMenu {
                    messageContextMenu(for: message, deleted: deleted, isMine: isMine)
                }

                if !isMine { Spacer(minLength: 44) }
            }
        }
        .padding(.top, startsRun ? 7 : 2)
        .id(message.stableChatRowId)
    }

    @ViewBuilder
    private func messageBubble(
        _ message: ChatMessageRecord,
        isMine: Bool,
        deleted: Bool,
        bubbleWidth: CGFloat,
        startsRun: Bool
    ) -> some View {
        let textContent = deleted ? "" : messageText(message)
        let mediaType = deleted ? nil : resolvedMediaType(for: message)
        let isVisualMedia = mediaType == "image" || mediaType == "video"
        let isVoice = mediaType == "audio"
        let mediaWidth = min(280, bubbleWidth - 6)
        let showsSender = isGroupChat && !isMine && startsRun
        let hasReply = !deleted
            && !(message.replyToText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        VStack(alignment: .leading, spacing: 0) {
            if showsSender {
                Text(message.senderDisplayName ?? "Member")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ChatPalette.senderNameColor(for: message.senderId))
                    .lineLimit(1)
                    .padding(.horizontal, isVisualMedia ? 6 : 0)
                    .padding(.top, isVisualMedia ? 2 : 0)
                    .padding(.bottom, 3)
            }

            if hasReply {
                replyQuote(for: message, isMine: isMine)
                    .padding(.bottom, isVisualMedia ? 3 : 5)
            }

            if deleted {
                textWithInlineMetadata(
                    Text("\(Image(systemName: "nosign")) \(isMine ? "You deleted this message" : "This message was deleted")")
                        .italic()
                        .foregroundStyle(isMine ? ChatPalette.outgoingMeta : ChatPalette.incomingMeta),
                    message: message,
                    isMine: isMine
                )
            } else if isVisualMedia {
                ZStack(alignment: .bottomTrailing) {
                    messageMedia(message: message, width: mediaWidth)

                    if textContent.isEmpty {
                        messageMetadata(for: message, isMine: isMine, onMedia: true)
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                if !textContent.isEmpty {
                    textWithInlineMetadata(Text(verbatim: textContent), message: message, isMine: isMine)
                        .padding(.horizontal, 6)
                        .padding(.top, 5)
                        .padding(.bottom, 3)
                }
            } else if isVoice {
                messageMedia(message: message, width: bubbleWidth)

                if textContent.isEmpty {
                    HStack {
                        Spacer(minLength: 0)
                        messageMetadata(for: message, isMine: isMine, onMedia: false)
                    }
                } else {
                    textWithInlineMetadata(Text(verbatim: textContent), message: message, isMine: isMine)
                        .padding(.top, 4)
                }
            } else {
                textWithInlineMetadata(Text(verbatim: textContent), message: message, isMine: isMine)
            }
        }
        .padding(.horizontal, isVisualMedia ? 3 : 9)
        .padding(.vertical, isVisualMedia ? 3 : 6)
        .frame(maxWidth: isVisualMedia ? mediaWidth + 6 : bubbleWidth, alignment: .leading)
        .background(
            ChatBubbleShape(isMine: isMine, showsTail: startsRun)
                .fill(isMine ? ChatPalette.outgoingBubble : ChatPalette.incomingBubble)
                .shadow(color: .black.opacity(0.10), radius: 0.5, x: 0, y: 1)
        )
    }

    /// Reserves invisible room at the end of the last line so the time and ticks sit inside the bubble.
    private func textWithInlineMetadata(_ content: Text, message: ChatMessageRecord, isMine: Bool) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Text("\(content)\(Text(verbatim: metadataPlaceholder(for: message, isMine: isMine)).font(.caption2).foregroundStyle(.clear))")
                .font(.body)
                .foregroundStyle(ChatPalette.bubbleText)
                .tint(ChatPalette.brandDeep)

            messageMetadata(for: message, isMine: isMine, onMedia: false)
                .offset(y: 2)
        }
    }

    private func metadataPlaceholder(for message: ChatMessageRecord, isMine: Bool) -> String {
        let time = message.timestamp?.dateValue().formatted(date: .omitted, time: .shortened) ?? ""
        let showsTicks = isMine && message.isDeleted != true
        return " \u{2007}" + time + (showsTicks ? "\u{2007}\u{2007}\u{2007}" : "")
    }

    @ViewBuilder
    private func messageMetadata(for message: ChatMessageRecord, isMine: Bool, onMedia: Bool) -> some View {
        let metaColor: Color = onMedia
            ? Color.white.opacity(0.95)
            : (isMine ? ChatPalette.outgoingMeta : ChatPalette.incomingMeta)

        HStack(spacing: 3) {
            if let time = message.timestamp?.dateValue() {
                Text(time.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(metaColor)
            }
            if isMine && message.isDeleted != true {
                ChatTicksView(
                    state: tickState(for: message),
                    tint: metaColor,
                    readTint: onMedia ? Color(red: 0.55, green: 0.85, blue: 1.0) : ChatPalette.readTick
                )
            }
        }
        .padding(.horizontal, onMedia ? 6 : 0)
        .padding(.vertical, onMedia ? 2 : 0)
        .background {
            if onMedia {
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.38))
            }
        }
    }

    @ViewBuilder
    private func messageContextMenu(
        for message: ChatMessageRecord,
        deleted: Bool,
        isMine: Bool
    ) -> some View {
        if !deleted {
            Button {
                viewModel.beginReply(to: message)
                composerFocused = true
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }

            let copyText = messageText(message)
            if !copyText.isEmpty {
                Button {
                    UIPasteboard.general.string = copyText
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }

            if let shareText = shareText(for: message) {
                ShareLink(item: shareText) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }

        if isMine && !deleted {
            Button(role: .destructive) {
                Task { await viewModel.deleteMessage(message, user: user, conversationId: conversationId) }
            } label: {
                Label(deleteLabel(for: message), systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func replyQuote(for message: ChatMessageRecord, isMine: Bool) -> some View {
        if let replyText = message.replyToText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !replyText.isEmpty {
            let isReplyToSelf = message.replyToSenderId == user.uid
            let nameColor = isReplyToSelf ? ChatPalette.brand : ChatPalette.senderNameColor(for: message.replyToSenderId)

            VStack(alignment: .leading, spacing: 2) {
                Text(isReplyToSelf ? "You" : (message.replyToSenderName ?? "Reply"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                Text(replyText)
                    .font(.caption)
                    .foregroundStyle(isMine ? ChatPalette.outgoingMeta : ChatPalette.incomingMeta)
                    .lineLimit(2)
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isMine ? ChatPalette.quoteOutgoing : ChatPalette.quoteIncoming)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(nameColor)
                    .frame(width: 4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    @ViewBuilder
    private func messageMedia(message: ChatMessageRecord, width: CGFloat) -> some View {
        if let mediaUrl = message.mediaUrl,
           let url = URL(string: mediaUrl),
           let type = resolvedMediaType(for: message) {
            let playbackId = (message.id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? (message.id ?? mediaUrl)
                : mediaUrl

            if type == "image" {
                ChatRemoteImageBubble(url: url, width: width, maxHeight: 340) {
                    activeInlineVideoMessageId = nil
                    previewMedia = mediaPreview(for: message, url: url, type: type)
                }
            } else if type == "video" {
                ChatInlineVideoBubble(
                    messageId: playbackId,
                    url: url,
                    width: width,
                    height: min(340, width * 0.75),
                    activeMessageId: $activeInlineVideoMessageId
                ) {
                    activeInlineVideoMessageId = nil
                    previewMedia = mediaPreview(for: message, url: url, type: type)
                }
            } else if type == "audio" {
                ChatInlineVoiceBubble(
                    messageId: playbackId,
                    url: url,
                    isMine: message.senderId == user.uid,
                    durationHint: nil,
                    activeMessageId: $activeInlineVoiceMessageId
                )
            }
        }
    }

    private func mediaPreview(for message: ChatMessageRecord, url: URL, type: String) -> ChatMediaPreview {
        let isMine = message.senderId == user.uid
        return ChatMediaPreview(
            messageId: message.id ?? "",
            url: url,
            mediaType: type,
            canDelete: isMine,
            senderName: isMine ? "You" : (message.senderDisplayName ?? navigationTitle),
            sentAt: message.timestamp?.dateValue(),
            caption: messageText(message)
        )
    }

    private func messageText(_ message: ChatMessageRecord) -> String {
        (message.messageText ?? message.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func shouldShowDateDivider(current: ChatMessageRecord, previous: ChatMessageRecord?) -> Bool {
        guard let currentDate = current.timestamp?.dateValue() else {
            return previous == nil
        }
        guard let previous else { return true }
        guard let previousDate = previous.timestamp?.dateValue() else { return true }
        return !Calendar.current.isDate(currentDate, inSameDayAs: previousDate)
    }

    @ViewBuilder
    private func timelineDateDivider(for message: ChatMessageRecord) -> some View {
        if let timestamp = message.timestamp?.dateValue() {
            Text(ChatDateLabel.dayLabel(for: timestamp))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(ChatPalette.systemChip, in: Capsule(style: .continuous))
                .shadow(color: .black.opacity(0.06), radius: 1.5, x: 0, y: 1)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 4)
        }
    }

    private func horizontalMessagePadding(for width: CGFloat) -> CGFloat {
        width > 700 ? 32 : 12
    }

    private func resolvedMediaType(for message: ChatMessageRecord) -> String? {
        let explicit = (message.mediaType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if explicit == "image" || explicit == "video" || explicit == "audio" {
            return explicit
        }

        let messageType = (message.messageType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if messageType == "IMAGE" { return "image" }
        if messageType == "VIDEO" { return "video" }
        if messageType == "AUDIO" { return "audio" }

        let mediaUrl = (message.mediaUrl ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pathExtension = URL(string: mediaUrl)?
            .pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if ["jpg", "jpeg", "png", "heic", "webp"].contains(pathExtension) {
            return "image"
        }
        if ["mp4", "mov", "m4v", "webm", "3gp", "3gpp"].contains(pathExtension) {
            return "video"
        }
        if ["m4a", "aac", "mp3"].contains(pathExtension) {
            return "audio"
        }
        return nil
    }

    private func shareText(for message: ChatMessageRecord) -> String? {
        var parts: [String] = []
        let text = (message.messageText ?? message.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { parts.append(text) }
        if let mediaUrl = message.mediaUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !mediaUrl.isEmpty {
            parts.append(mediaUrl)
        }
        let joined = parts.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    private func deleteLabel(for message: ChatMessageRecord) -> String {
        let type = resolvedMediaType(for: message) ?? ""
        if type == "image" { return "Delete Photo" }
        if type == "video" { return "Delete Video" }
        if type == "audio" { return "Delete Voice Message" }
        return "Delete Message"
    }

    private var composerSection: some View {
        VStack(spacing: 8) {
            if viewModel.isUploadingMedia || viewModel.isSending || viewModel.isImportingMedia {
                composerActivityBanner
            }

            if ChatMediaImportHelpers.isPhotoLibraryAccessDenied {
                composerPhotoAccessHint
            }

            if let restriction = viewModel.conversationMessagingRestrictionMessage {
                composerRestrictionBanner(restriction)
            }

            if let replyingTo = viewModel.replyingTo {
                replyComposerPreview(replyingTo)
            }

            if let pendingMedia = viewModel.pendingMedia {
                pendingMediaComposerPreview(pendingMedia)
            }

            HStack(alignment: .bottom, spacing: 6) {
                if viewModel.isRecordingVoice {
                    voiceRecordingComposer
                } else {
                    composerAttachMenu

                    TextField(
                        viewModel.hasPendingMedia ? "Add a caption" : "Message",
                        text: $viewModel.composerText,
                        axis: .vertical
                    )
                    .lineLimit(1...6)
                    .disabled(!viewModel.isConversationMessagingAvailable || viewModel.isImportingMedia)
                    .focused($composerFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 36)
                    .background(ChatPalette.composerField, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color(.separator).opacity(0.6), lineWidth: 0.5)
                    )

                    if isComposerTextEmpty && !viewModel.hasPendingMedia {
                        Button {
                            composerFocused = false
                            showPhotoPicker = true
                        } label: {
                            Image(systemName: "camera")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(ChatPalette.brand)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!viewModel.isConversationMessagingAvailable || viewModel.isImportingMedia)
                        .accessibilityLabel("Send a photo")
                    }
                }

                composerTrailingButton
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.bar)
        .animation(.snappy(duration: 0.2), value: isComposerTextEmpty)
        .animation(.snappy(duration: 0.2), value: viewModel.replyingTo?.id)
    }

    private var isComposerTextEmpty: Bool {
        viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isComposerBusy: Bool {
        viewModel.isSending || viewModel.isUploadingMedia || viewModel.isImportingMedia
    }

    private var composerAttachMenu: some View {
        Menu {
            Button {
                composerFocused = false
                showPhotoPicker = true
            } label: {
                Label("Photo", systemImage: "photo")
            }

            Button {
                composerFocused = false
                showVideoPicker = true
            } label: {
                Label("Video", systemImage: "video")
            }

            Button {
                composerFocused = false
                Task { await viewModel.startVoiceRecording(user: user, conversationId: conversationId) }
            } label: {
                Label("Voice message", systemImage: "mic.fill")
            }

            if viewModel.hasPendingMedia {
                Button(role: .destructive) {
                    composerFocused = false
                    viewModel.clearPendingMedia()
                } label: {
                    Label("Remove attachment", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: viewModel.hasPendingMedia ? "paperclip" : "plus")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(ChatPalette.brand)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isConversationMessagingAvailable || viewModel.isImportingMedia || viewModel.isRecordingVoice)
        .accessibilityLabel("Attach")
        .accessibilityHint("Choose a photo, video, or voice message to send.")
    }

    @ViewBuilder
    private var composerTrailingButton: some View {
        if viewModel.isRecordingVoice {
            Button {
                Task { await viewModel.finishVoiceRecording(sendImmediately: true) }
            } label: {
                composerSendCircle(showsProgress: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Send voice message")
        } else if canSend || isComposerBusy {
            Button {
                Task { await viewModel.send(user: user, conversationId: conversationId) }
            } label: {
                composerSendCircle(showsProgress: isComposerBusy)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(isComposerBusy ? "Sending" : "Send")
            .accessibilityHint("Sends your message and any attachment.")
        } else {
            Button {
                composerFocused = false
                Task { await viewModel.startVoiceRecording(user: user, conversationId: conversationId) }
            } label: {
                Image(systemName: "mic")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(canRecordVoice ? ChatPalette.brand : Color.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canRecordVoice)
            .accessibilityLabel("Record voice message")
            .accessibilityHint("Records a voice note in this conversation.")
        }
    }

    private func composerSendCircle(showsProgress: Bool) -> some View {
        ZStack {
            Circle()
                .fill(ChatPalette.brand)
            if showsProgress {
                ProgressView()
                    .tint(.white)
                    .controlSize(.small)
            } else {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: -1, y: 1)
            }
        }
        .frame(width: 36, height: 36)
        .contentShape(Circle())
        .transition(.scale.combined(with: .opacity))
    }

    private var composerActivityBanner: some View {
        VStack(alignment: .leading, spacing: viewModel.isUploadingMedia ? 8 : 0) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)

                VStack(alignment: .leading, spacing: 2) {
                    Text(composerActivityText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(composerActivitySubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                if viewModel.isUploadingMedia {
                    Text("\(Int((min(max(viewModel.uploadProgress, 0), 1) * 100).rounded()))%")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.blue.opacity(0.12))
                        )
                }
            }

            if viewModel.isUploadingMedia {
                ProgressView(value: min(max(viewModel.uploadProgress, 0), 1))
                    .tint(.blue)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.blue.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.blue.opacity(0.14), lineWidth: 1)
        )
    }

    private var composerActivityText: String {
        if viewModel.isImportingMedia {
            return "Preparing your attachment"
        }
        if viewModel.isUploadingMedia {
            return "Uploading your attachment"
        }
        return "Sending your message"
    }

    private var composerActivitySubtitle: String {
        if viewModel.isImportingMedia {
            return "Loading the selected photo, video, or voice note."
        }
        if viewModel.isUploadingMedia {
            return "Keep this chat open while the upload finishes."
        }
        return "We will deliver it as soon as the conversation is ready."
    }

    private func replyComposerPreview(_ message: ChatMessageRecord) -> some View {
        let isOwn = message.senderId == user.uid
        let nameColor = isOwn ? ChatPalette.brand : ChatPalette.senderNameColor(for: message.senderId)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isOwn ? "You" : (message.senderDisplayName ?? "Member"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if let icon = replyPreviewIcon(for: message) {
                        Image(systemName: icon)
                    }
                    Text(replyPreviewText(for: message))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.leading, 12)
            .padding(.vertical, 7)

            Spacer(minLength: 0)

            Button {
                viewModel.cancelReply()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
            .accessibilityLabel("Cancel reply")
        }
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(nameColor)
                .frame(width: 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func replyPreviewIcon(for message: ChatMessageRecord) -> String? {
        switch resolvedMediaType(for: message) {
        case "image": return "camera.fill"
        case "video": return "video.fill"
        case "audio": return "mic.fill"
        default: return nil
        }
    }

    private func replyPreviewText(for message: ChatMessageRecord) -> String {
        let text = messageText(message)
        if !text.isEmpty { return text }
        switch resolvedMediaType(for: message) {
        case "image": return "Photo"
        case "video": return "Video"
        case "audio": return "Voice message"
        default: return "Message"
        }
    }

    private func pendingMediaComposerPreview(_ draft: PendingChatMediaDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                pendingMediaLargePreview(draft)

                Button {
                    viewModel.clearPendingMedia()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.black.opacity(0.45))
                        .shadow(color: .black.opacity(0.25), radius: 4, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel("Remove attachment")
            }

            HStack(spacing: 8) {
                Image(systemName: pendingMediaComposerIcon(for: draft.type))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pendingMediaComposerTitle(for: draft))
                        .font(.caption.weight(.semibold))
                    Text(
                        draft.type == .audio
                            ? "Tap send to deliver this voice message."
                            : "Add an optional caption below, then tap send."
                    )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if draft.byteCount > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: draft.byteCount, countStyle: .file))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.blue.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func pendingMediaLargePreview(_ draft: PendingChatMediaDraft) -> some View {
        Group {
            if let previewData = draft.previewImageData,
               let image = UIImage(data: previewData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color.blue.opacity(0.18), Color.indigo.opacity(0.24)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: pendingMediaComposerIcon(for: draft.type))
                        .font(.largeTitle.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: draft.type == .audio ? 92 : 220)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if draft.type == .video {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.22))
                    .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 3)
            } else if draft.type == .audio, let duration = draft.durationSeconds {
                VStack {
                    Spacer()
                    Text(formatVoiceDuration(duration))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.bottom, 10)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ToolbarContentBuilder
    private func toolbarItems() -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 9) {
                ChatAvatarView(
                    name: navigationTitle,
                    urlString: conversationAvatarURL,
                    isGroup: isGroupChat,
                    size: 34,
                    isOnline: isHeaderOnline
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(navigationTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(headerSubtitle)
                        .font(.caption2)
                        .foregroundStyle(isHeaderOnline ? ChatPalette.brand : Color.secondary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.isOtherParticipantOnline)
            .accessibilityElement(children: .combine)
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                composerFocused = false
                Task { await startCallAndCloseConversation(isVideo: true) }
            } label: {
                toolbarCallIcon("video", isLoading: viewModel.isInitiatingCall(conversationId: conversationId, isVideo: true))
            }
            .accessibilityLabel(isGroupChat ? "Start video call in group" : "Start video call")
            .accessibilityHint(
                canStartGroupCall
                    ? "Starts a video call in this conversation."
                    : "Add another member to the group before starting a call."
            )
            .disabled(!canPlaceCalls)

            Button {
                composerFocused = false
                Task { await startCallAndCloseConversation(isVideo: false) }
            } label: {
                toolbarCallIcon("phone", isLoading: viewModel.isInitiatingCall(conversationId: conversationId, isVideo: false))
            }
            .accessibilityLabel(isGroupChat ? "Start voice call in group" : "Start voice call")
            .accessibilityHint(
                canStartGroupCall
                    ? "Starts a voice call in this conversation."
                    : "Add another member to the group before starting a call."
            )
            .disabled(!canPlaceCalls)

            if isGroupChat {
                Menu {
                    Button(role: .destructive) {
                        Task { await viewModel.leaveGroup(user: user, conversationId: conversationId) }
                    } label: {
                        if viewModel.isLeavingGroup {
                            Label("Leaving...", systemImage: "hourglass")
                        } else {
                            Label("Leave Group", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    }
                    .disabled(viewModel.isLeavingGroup)
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(ChatPalette.brand)
                }
                .accessibilityLabel("Group options")
                .accessibilityHint("Leave this group or manage group actions.")
            }
        }
    }

    @MainActor
    private func startCallAndCloseConversation(isVideo: Bool) async {
        guard await viewModel.startCall(user: user, conversationId: conversationId, isVideo: isVideo) else {
            return
        }

        // The app-wide call overlay stays presented after this chat detail closes.
        dismiss()
    }

    @ViewBuilder
    private func toolbarCallIcon(_ systemName: String, isLoading: Bool) -> some View {
        if isLoading {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: systemName)
                .font(.body.weight(.medium))
                .foregroundStyle(ChatPalette.brand)
        }
    }

    private var isGroupChat: Bool {
        viewModel.conversation?.isGroupChat ?? false
    }

    private var memberCount: Int {
        viewModel.conversation?.activeParticipantIds.count ?? 0
    }

    /// Group calls require at least one callee; backend picks a receiver from participants.
    private var canStartGroupCall: Bool {
        guard isGroupChat else { return true }
        return memberCount >= 2
    }

    private var navigationTitle: String {
        if let conversation = viewModel.conversation {
            if conversation.isGroupChat {
                let groupName = conversation.groupName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return groupName.isEmpty ? "Group Chat" : groupName
            }
            let otherName = conversation.otherParticipantName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !otherName.isEmpty { return otherName }
        }
        return "Conversation"
    }

    private var conversationAvatarURL: String? {
        isGroupChat ? viewModel.conversation?.groupPhotoUrl : viewModel.conversation?.otherParticipantProfilePicUrl
    }

    private var isHeaderOnline: Bool {
        !isGroupChat && viewModel.isOtherParticipantOnline
    }

    private var headerSubtitle: String {
        if isGroupChat {
            let names: [String] = viewModel.conversation.map { conversation in
                conversation.activeParticipantIds
                    .filter { $0 != user.uid }
                    .compactMap { conversation.participantDisplayNames?[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            } ?? []
            if names.isEmpty { return "\(memberCount) members" }
            return (names + ["You"]).joined(separator: ", ")
        }
        return viewModel.isOtherParticipantOnline ? "online" : "offline"
    }

    private var composerPhotoAccessHint: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "photo.badge.exclamationmark")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(ChatMediaImportHelpers.limitedLibraryAccessHint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
    }

    private var canSend: Bool {
        (
            !viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.hasPendingMedia
        ) && viewModel.isConversationMessagingAvailable
            && !viewModel.isSending
            && !viewModel.isUploadingMedia
            && !viewModel.isImportingMedia
            && !viewModel.isRecordingVoice
    }

    private var canRecordVoice: Bool {
        viewModel.isConversationMessagingAvailable
            && !viewModel.isSending
            && !viewModel.isUploadingMedia
            && !viewModel.isImportingMedia
            && !viewModel.isRecordingVoice
            && !activeCallCoordinator.hasActiveCall
    }

    private var voiceRecordingComposer: some View {
        HStack(spacing: 10) {
            Button {
                viewModel.cancelVoiceRecording()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.red)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel recording")

            Circle()
                .fill(Color.red)
                .frame(width: 9, height: 9)
                .opacity(viewModel.voiceRecordingElapsed.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0.3)

            Text(formatVoiceDuration(viewModel.voiceRecordingElapsed))
                .font(.body.monospacedDigit())

            Capsule()
                .fill(ChatPalette.brand.opacity(0.35 + voiceMeterOpacity * 0.65))
                .frame(width: 10 + CGFloat(voiceMeterOpacity) * 70, height: 6)
                .animation(.easeOut(duration: 0.08), value: voiceMeterOpacity)

            Spacer(minLength: 0)

            Text("Recording")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 2)
        .padding(.trailing, 12)
        .frame(minHeight: 36)
        .background(ChatPalette.composerField, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var voiceMeterOpacity: Double {
        let normalized = min(max((Double(viewModel.voiceRecordingPower) + 50) / 50, 0.18), 1)
        return normalized
    }

    private func pendingMediaComposerIcon(for type: ChatRepository.ChatMediaType) -> String {
        switch type {
        case .image: return "photo.fill"
        case .video: return "video.fill"
        case .audio: return "waveform"
        }
    }

    private func pendingMediaComposerTitle(for draft: PendingChatMediaDraft) -> String {
        switch draft.type {
        case .image: return "Photo ready to send"
        case .video: return "Video ready to send"
        case .audio: return "Voice message ready to send"
        }
    }

    private func formatVoiceDuration(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func composerRestrictionBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                .foregroundStyle(.orange)

            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.orange.opacity(0.18), lineWidth: 1)
        )
    }

    private var canPlaceCalls: Bool {
        canStartGroupCall
            && !viewModel.isLoading
            && !viewModel.isSending
            && !viewModel.isUploadingMedia
            && !viewModel.isLeavingGroup
            && !ActiveCallCoordinator.shared.hasActiveCall
            && !viewModel.isInitiatingAnyCall(conversationId: conversationId)
    }

    private func tickState(for message: ChatMessageRecord) -> ChatTickState {
        let otherUid = viewModel.conversation?.otherParticipantId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasOther = !otherUid.isEmpty
        if hasOther && message.readBy?[otherUid] != nil { return .read }
        let delivered = hasOther && message.deliveredTo?[otherUid] != nil
        if delivered || viewModel.isOtherParticipantOnline { return .delivered }
        return .sent
    }
}

private struct ChatConversationWallpaper: View {
    private let icons = [
        "bubble.left", "camera", "heart", "music.note", "paperplane", "star",
        "cloud", "phone", "face.smiling", "gift", "moon", "hands.clap",
        "book", "globe", "sun.max", "leaf"
    ]

    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 58
            let columns = Int(size.width / spacing) + 2
            let rows = Int(size.height / spacing) + 2
            for row in 0..<rows {
                for column in 0..<columns {
                    let index = (row * 7 + column * 3) % icons.count
                    guard let symbol = context.resolveSymbol(id: index) else { continue }
                    var cell = context
                    cell.translateBy(
                        x: CGFloat(column) * spacing + (row.isMultiple(of: 2) ? spacing / 2 : 0),
                        y: CGFloat(row) * spacing
                    )
                    cell.rotate(by: .degrees(Double((row * 13 + column * 29) % 50) - 25))
                    cell.draw(symbol, at: .zero)
                }
            }
        } symbols: {
            ForEach(icons.indices, id: \.self) { index in
                Image(systemName: icons[index])
                    .font(.system(size: 17, weight: .light))
                    .foregroundStyle(ChatPalette.doodle)
                    .tag(index)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ChatRemoteImageBubble: View {
    let url: URL
    let width: CGFloat
    let maxHeight: CGFloat
    let onTap: () -> Void

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: width, maxHeight: maxHeight)
                    .frame(minWidth: min(width, 160))
            case .failure:
                placeholder
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "photo")
                                .font(.title3)
                            Text("Couldn't load photo")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                    }
            default:
                placeholder
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Photo")
        .accessibilityHint("Opens the photo full screen.")
    }

    private var placeholder: some View {
        Rectangle()
            .fill(Color.gray.opacity(0.18))
            .frame(width: width, height: min(maxHeight, width * 0.75))
    }
}

private struct ChatInlineVideoBubble: View {
    let messageId: String
    let url: URL
    let width: CGFloat
    let height: CGFloat
    @Binding var activeMessageId: String?
    let onExpand: () -> Void

    @State private var player: AVPlayer?
    @State private var thumbnail: UIImage?
    @State private var durationText: String?

    private var isPlayingInline: Bool {
        activeMessageId == messageId
    }

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [ChatPalette.brandDeep.opacity(0.75), Color.black.opacity(0.9)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if let player, isPlayingInline {
                VideoPlayer(player: player)
                    .frame(width: width, height: height)
                    .disabled(true)
            }

            if !isPlayingInline {
                Image(systemName: "play.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: 2)
                    .frame(width: 52, height: 52)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
            }

            VStack {
                HStack {
                    Spacer(minLength: 0)
                    Button(action: onExpand) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.42), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open video in full screen")
                }

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    Image(systemName: "video.fill")
                        .font(.caption2.weight(.bold))
                    if let durationText {
                        Text(durationText)
                            .font(.caption2.weight(.semibold))
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2)
            }
            .padding(8)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture {
            togglePlayback()
        }
        .task(id: url) {
            await loadThumbnail()
        }
        .onChange(of: isPlayingInline) { _, isPlaying in
            syncPlayback(isPlaying: isPlaying)
        }
        .onDisappear {
            syncPlayback(isPlaying: false, resetToStart: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let player,
                  let item = notification.object as? AVPlayerItem,
                  item === player.currentItem else { return }
            player.seek(to: .zero)
            player.pause()
            if activeMessageId == messageId {
                activeMessageId = nil
            }
        }
    }

    private func loadThumbnail() async {
        guard thumbnail == nil else { return }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        if let result = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) {
            thumbnail = UIImage(cgImage: result.image)
        }
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 {
            let total = Int(duration.seconds.rounded())
            durationText = String(format: "%d:%02d", total / 60, total % 60)
        }
    }

    private func togglePlayback() {
        if isPlayingInline {
            activeMessageId = nil
        } else {
            activeMessageId = messageId
        }
    }

    private func syncPlayback(isPlaying: Bool, resetToStart: Bool = false) {
        if player == nil {
            let newPlayer = AVPlayer(url: url)
            newPlayer.actionAtItemEnd = .pause
            player = newPlayer
        }

        guard let player else { return }
        if isPlaying {
            player.play()
        } else {
            player.pause()
            if resetToStart {
                player.seek(to: .zero)
            }
        }
    }
}

private struct ChatInlineVoiceBubble: View {
    let messageId: String
    let url: URL
    let isMine: Bool
    let durationHint: TimeInterval?
    @Binding var activeMessageId: String?

    @State private var player: AVPlayer?
    @State private var duration: TimeInterval = 0
    @State private var current: TimeInterval = 0
    @State private var timeObserver: Any?

    private var isPlaying: Bool {
        activeMessageId == messageId
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: togglePlayback) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 34, height: 40)
                    .contentTransition(.symbolEffect(.replace))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause voice message" : "Play voice message")

            VStack(alignment: .leading, spacing: 3) {
                ChatVoiceWaveform(
                    seed: messageId,
                    progress: progress,
                    activeColor: accent,
                    inactiveColor: accent.opacity(0.28)
                )
                .frame(height: 26)
                .overlay {
                    GeometryReader { proxy in
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { location in
                                seek(toFraction: location.x / max(1, proxy.size.width))
                            }
                    }
                }

                Text(formatVoiceDuration(isPlaying || current > 0 ? current : displayedDuration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isMine ? ChatPalette.outgoingMeta : ChatPalette.incomingMeta)
            }

            Image(systemName: "mic.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [ChatPalette.brand, ChatPalette.brandDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .accessibilityHidden(true)
        }
        .frame(width: 236)
        .padding(.top, 2)
        .onAppear {
            ensurePlayer()
        }
        .onChange(of: isPlaying) { _, playing in
            syncPlayback(isPlaying: playing)
        }
        .onDisappear {
            removeTimeObserver()
            player?.pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let player,
                  let item = notification.object as? AVPlayerItem,
                  item === player.currentItem else { return }
            player.seek(to: .zero)
            player.pause()
            current = 0
            if activeMessageId == messageId {
                activeMessageId = nil
            }
        }
    }

    private var accent: Color {
        isMine ? ChatPalette.voiceAccentOutgoing : ChatPalette.brand
    }

    private var displayedDuration: TimeInterval {
        duration > 0 ? duration : (durationHint ?? 0)
    }

    private var progress: Double {
        let total = displayedDuration
        guard total > 0 else { return 0 }
        return min(max(current / total, 0), 1)
    }

    private func seek(toFraction fraction: CGFloat) {
        ensurePlayer()
        let total = displayedDuration
        guard total > 0, let player else { return }
        let target = Double(min(max(fraction, 0), 1)) * total
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        current = target
    }

    private func togglePlayback() {
        if isPlaying {
            activeMessageId = nil
        } else {
            activeMessageId = messageId
        }
    }

    private func ensurePlayer() {
        if player == nil {
            let newPlayer = AVPlayer(url: url)
            newPlayer.actionAtItemEnd = .pause
            player = newPlayer
            addTimeObserver(to: newPlayer)
        }
    }

    private func syncPlayback(isPlaying: Bool) {
        ensurePlayer()
        guard let player else { return }
        if isPlaying {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
        } else {
            player.pause()
        }
    }

    private func addTimeObserver(to player: AVPlayer) {
        removeTimeObserver()
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            current = time.seconds
            if duration <= 0, let itemDuration = player.currentItem?.duration, itemDuration.isNumeric {
                duration = itemDuration.seconds
            }
        }
    }

    private func removeTimeObserver() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
    }

    private func formatVoiceDuration(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct ChatMediaPreview: Identifiable {
    let messageId: String
    let url: URL
    let mediaType: String
    let canDelete: Bool
    var senderName: String = ""
    var sentAt: Date?
    var caption: String = ""

    var id: String { "\(messageId):\(url.absoluteString)" }
    var isVideo: Bool { mediaType.lowercased() == "video" }
}

private struct ChatMediaPreviewSheet: View {
    let preview: ChatMediaPreview
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isChromeVisible = true
    @State private var isConfirmingDelete = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if preview.isVideo {
                VStack(spacing: 0) {
                    topBar
                    ChatFullscreenVideoPlayer(url: preview.url)
                    if !preview.caption.isEmpty {
                        captionBar
                    }
                }
            } else {
                ChatZoomableImageView(
                    url: preview.url,
                    onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { isChromeVisible.toggle() }
                    },
                    onDismiss: { dismiss() }
                )
                .ignoresSafeArea()

                if isChromeVisible {
                    VStack(spacing: 0) {
                        topBar
                            .background(
                                LinearGradient(
                                    colors: [Color.black.opacity(0.75), Color.black.opacity(0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .ignoresSafeArea(edges: .top)
                            )
                        Spacer(minLength: 0)
                        if !preview.caption.isEmpty {
                            captionBar
                                .background(
                                    LinearGradient(
                                        colors: [Color.black.opacity(0), Color.black.opacity(0.75)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .ignoresSafeArea(edges: .bottom)
                                )
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!isChromeVisible)
        .confirmationDialog(
            preview.isVideo ? "Delete this video?" : "Delete this photo?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                onDelete()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Close")

            VStack(alignment: .leading, spacing: 1) {
                Text(preview.senderName.isEmpty ? (preview.isVideo ? "Video" : "Photo") : preview.senderName)
                    .font(.headline)
                    .lineLimit(1)
                if let sentAt = preview.sentAt {
                    Text("\(ChatDateLabel.dayLabel(for: sentAt)), \(sentAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }

            Spacer(minLength: 0)

            ShareLink(item: preview.url) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel(preview.isVideo ? "Share video" : "Share photo")

            if preview.canDelete {
                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .accessibilityLabel(preview.isVideo ? "Delete video" : "Delete photo")
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var captionBar: some View {
        Text(preview.caption)
            .font(.body)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
    }
}

private struct ChatZoomableImageView: View {
    let url: URL
    var onSingleTap: () -> Void = {}
    var onDismiss: () -> Void = {}

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(magnifyGesture)
                        .simultaneousGesture(panGesture)
                        .onTapGesture(count: 2) { toggleZoom() }
                        .onTapGesture { onSingleTap() }
                case .failure:
                    Label("Couldn't load photo", systemImage: "photo")
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                default:
                    ProgressView()
                        .tint(.white)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
        }
        .background(Color.black)
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(lastScale * value.magnification, 1), 4)
            }
            .onEnded { _ in
                if scale <= 1.02 {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        scale = 1
                        offset = .zero
                    }
                    lastOffset = .zero
                }
                lastScale = scale
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                if scale > 1 {
                    offset = CGSize(
                        width: lastOffset.width + value.translation.width,
                        height: lastOffset.height + value.translation.height
                    )
                } else {
                    offset = CGSize(width: 0, height: max(0, value.translation.height))
                }
            }
            .onEnded { value in
                if scale > 1 {
                    lastOffset = offset
                } else if value.translation.height > 140 {
                    onDismiss()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        offset = .zero
                    }
                }
            }
    }

    private func toggleZoom() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            if scale > 1 {
                scale = 1
                offset = .zero
                lastOffset = .zero
            } else {
                scale = 2.5
            }
        }
        lastScale = scale
    }
}

private struct ChatFullscreenVideoPlayer: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .onAppear {
            if player == nil {
                let newPlayer = AVPlayer(url: url)
                newPlayer.actionAtItemEnd = .pause
                player = newPlayer
            }
            player?.play()
        }
        .onDisappear {
            player?.pause()
            player?.seek(to: .zero)
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let player,
                  let item = notification.object as? AVPlayerItem,
                  item === player.currentItem else { return }
            player.seek(to: .zero)
            player.pause()
        }
    }
}

private struct SocialInboxConversationSkeleton: View {
    @State private var isAnimating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<6, id: \.self) { idx in
                HStack {
                    if idx % 2 == 0 { Spacer(minLength: 40) }
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: idx % 2 == 0 ? 220 : 260, height: 44)
                        .overlay {
                            if !reduceMotion {
                                shimmerOverlay.mask(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    if idx % 2 != 0 { Spacer(minLength: 40) }
                }
            }
        }
        .padding(.horizontal, 16)
        .onAppear {
            if !reduceMotion {
                isAnimating = true
            }
        }
        .accessibilityHidden(true)
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(18))
            .offset(x: isAnimating ? width * 1.2 : -width * 1.2)
            .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: isAnimating)
        }
        .allowsHitTesting(false)
        .blendMode(.plusLighter)
    }
}
