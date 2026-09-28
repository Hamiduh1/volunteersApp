import SwiftUI
import FirebaseCore
import AVKit
import AVFoundation
import PhotosUI
import UIKit

private enum ChatMediaBubbleStyle {
    case standalone
    case captionCompanion
}

struct ConversationDetailView: View {
    let user: AppSessionUser
    let conversationId: String
    @StateObject private var viewModel = ConversationDetailViewModel()
    @ObservedObject private var activeCallCoordinator = ActiveCallCoordinator.shared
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
        .sheet(item: $previewMedia) { preview in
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
            conversationOverviewStrip
            messagesSection
            composerSection
        }
        .scrollDismissesKeyboard(.interactively)
        .background(chatBackground)
    }

    private var chatBackground: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.93, green: 0.96, blue: 0.94),
                    Color(red: 0.90, green: 0.94, blue: 0.98),
                    Color(.systemBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            ChatConversationWallpaper()
                .opacity(0.42)
        }
        .ignoresSafeArea()
    }

    private var conversationOverviewStrip: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                conversationHeroAvatar

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(navigationTitle)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                        if !isGroupChat {
                            Circle()
                                .fill(viewModel.isOtherParticipantOnline ? Color.green : Color.gray.opacity(0.45))
                                .frame(width: 8, height: 8)
                        }
                    }
                    Text(conversationOverviewSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                Text(conversationOverviewBadge)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(conversationAccentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(conversationAccentColor.opacity(0.14))
                    )
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    conversationMetaChip(
                        title: isGroupChat ? "\(memberCount) members" : (viewModel.isOtherParticipantOnline ? "Online now" : "Replies later"),
                        tint: isGroupChat ? .indigo : (viewModel.isOtherParticipantOnline ? .green : .blue),
                        background: isGroupChat ? Color.indigo.opacity(0.12) : (viewModel.isOtherParticipantOnline ? Color.green.opacity(0.12) : Color.blue.opacity(0.10)),
                        iconName: isGroupChat ? "person.3.fill" : (viewModel.isOtherParticipantOnline ? "dot.radiowaves.left.and.right" : "clock.fill")
                    )

                    conversationMetaChip(
                        title: "Media ready",
                        tint: .teal,
                        background: Color.teal.opacity(0.12),
                        iconName: "photo.on.rectangle.angled"
                    )

                    if let lastTimestamp = viewModel.messages.last?.timestamp?.dateValue() {
                        conversationMetaChip(
                            title: lastTimestamp.formatted(date: .abbreviated, time: .shortened),
                            tint: .secondary,
                            background: Color(.tertiarySystemFill),
                            iconName: "clock.arrow.circlepath"
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [conversationAccentColor.opacity(0.22), conversationAccentColor.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .padding(.horizontal, 12)
        .padding(.top, 6)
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
                ZStack {
                    Circle()
                        .fill(conversationAccentColor.opacity(0.12))
                        .frame(width: 62, height: 62)
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(conversationAccentColor)
                }
                Text("No messages yet")
                    .font(.headline.weight(.semibold))
                Text("Send the first message to start the conversation.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(22)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 24)
            Spacer()
        } else {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(viewModel.messages.enumerated()), id: \.offset) { index, message in
                                if shouldShowDateDivider(current: message, previous: index > 0 ? viewModel.messages[index - 1] : nil) {
                                    timelineDateDivider(for: message)
                                }
                                messageRow(message, containerWidth: geometry.size.width)
                            }
                        }
                        .padding(.horizontal, horizontalMessagePadding(for: geometry.size.width))
                        .padding(.vertical)
                    }
                    .onAppear {
                        guard let lastId = viewModel.messages.last?.id else { return }
                        DispatchQueue.main.async {
                            scrollToBottomIfNeeded(proxy: proxy, messageId: lastId)
                        }
                    }
                    .onChange(of: viewModel.messages.count) { _, _ in
                        if let lastId = viewModel.messages.last?.id {
                            scrollToBottomIfNeeded(proxy: proxy, messageId: lastId)
                        }
                    }
                }
            }
        }
    }

    private func scrollToBottomIfNeeded(proxy: ScrollViewProxy, messageId: String) {
        if reduceMotion {
            proxy.scrollTo(messageId, anchor: .bottom)
        } else {
            withAnimation {
                proxy.scrollTo(messageId, anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ message: ChatMessageRecord, containerWidth: CGFloat) -> some View {
        let isMine = message.senderId == user.uid
        let isGroup = viewModel.conversation?.isGroupChat ?? false
        let bubbleWidth = max(180, min(containerWidth * 0.78, 460))
        let deleted = message.isDeleted == true
        let textContent = (message.messageText ?? message.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyColor = deleted ? (isMine ? Color.white.opacity(0.78) : .secondary) : messagePrimaryTextColor(isMine: isMine)
        let metadataColor = messageMetaTextColor(isMine: isMine)
        let mediaType = deleted ? nil : resolvedMediaType(for: message)
        let isMediaOnly = mediaType != nil && textContent.isEmpty

        HStack {
            if isMine { Spacer(minLength: 32) }

            VStack(alignment: .leading, spacing: 4) {
                if isGroup && !isMine {
                    Text(message.senderDisplayName ?? "Member")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, isMediaOnly ? 4 : 0)
                }

                if isMediaOnly, !deleted, let mediaType {
                    mediaOnlyBubble(
                        message: message,
                        mediaType: mediaType,
                        isMine: isMine,
                        bubbleWidth: bubbleWidth
                    )
                } else {
                    standardMessageBubble(
                        message: message,
                        isMine: isMine,
                        deleted: deleted,
                        textContent: textContent,
                        bodyColor: bodyColor,
                        metadataColor: metadataColor,
                        bubbleWidth: bubbleWidth
                    )
                }
            }
            .contextMenu {
                messageContextMenu(for: message, deleted: deleted, isMine: isMine)
            }

            if !isMine { Spacer(minLength: 32) }
        }
        .id(message.id ?? "\(message.timestamp?.dateValue().timeIntervalSince1970 ?? 0)")
    }

    @ViewBuilder
    private func standardMessageBubble(
        message: ChatMessageRecord,
        isMine: Bool,
        deleted: Bool,
        textContent: String,
        bodyColor: Color,
        metadataColor: Color,
        bubbleWidth: CGFloat
    ) -> some View {
        let hasMedia = !deleted && resolvedMediaType(for: message) != nil

        VStack(alignment: .leading, spacing: 0) {
            if let replyText = message.replyToText?.trimmingCharacters(in: .whitespacesAndNewlines),
               !replyText.isEmpty {
                replyQuote(for: message, isMine: isMine)
                    .padding(.horizontal, 12)
                    .padding(.top, 9)
                    .padding(.bottom, hasMedia ? 6 : 0)
            }

            if hasMedia {
                messageMedia(message: message, maxWidth: bubbleWidth, style: .captionCompanion)
                    .padding(.horizontal, 4)
                    .padding(.top, message.replyToText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? 0 : 4)
            }

            if deleted {
                Text("Message deleted")
                    .font(.callout.italic())
                    .foregroundStyle(bodyColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
            } else if !textContent.isEmpty {
                Text(textContent)
                    .font(.body)
                    .foregroundStyle(bodyColor)
                    .padding(.horizontal, 12)
                    .padding(.top, hasMedia ? 8 : 9)
                    .padding(.bottom, 4)
            }

            messageMetadataRow(
                message: message,
                isMine: isMine,
                tint: metadataColor,
                onMedia: false
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .padding(.top, (deleted || !textContent.isEmpty || hasMedia) ? 0 : 9)
        }
        .frame(maxWidth: bubbleWidth, alignment: .leading)
        .background(messageBubbleBackground(isMine: isMine))
        .clipShape(messageBubbleShape(isMine: isMine))
        .overlay(
            messageBubbleShape(isMine: isMine)
                .stroke(messageBubbleStrokeColor(isMine: isMine), lineWidth: 1)
        )
        .shadow(
            color: isMine ? Color.blue.opacity(0.14) : Color.black.opacity(0.04),
            radius: isMine ? 12 : 8,
            x: 0,
            y: 4
        )
    }

    @ViewBuilder
    private func mediaOnlyBubble(
        message: ChatMessageRecord,
        mediaType: String,
        isMine: Bool,
        bubbleWidth: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replyText = message.replyToText?.trimmingCharacters(in: .whitespacesAndNewlines),
               !replyText.isEmpty {
                replyQuote(for: message, isMine: isMine)
                    .padding(.horizontal, 4)
            }

            ZStack(alignment: .bottomTrailing) {
                messageMedia(
                    message: message,
                    maxWidth: bubbleWidth,
                    style: .standalone
                )

                LinearGradient(
                    colors: [Color.black.opacity(0.0), Color.black.opacity(0.52)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                messageMetadataRow(
                    message: message,
                    isMine: isMine,
                    tint: Color.white.opacity(0.92),
                    onMedia: true
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(isMine ? 0.08 : 0.14), lineWidth: 1)
            )
            .shadow(
                color: isMine ? Color.blue.opacity(0.16) : Color.black.opacity(0.08),
                radius: 10,
                x: 0,
                y: 4
            )
        }
        .frame(maxWidth: bubbleWidth, alignment: .leading)
    }

    @ViewBuilder
    private func messageMetadataRow(
        message: ChatMessageRecord,
        isMine: Bool,
        tint: Color,
        onMedia: Bool
    ) -> some View {
        HStack(spacing: 6) {
            if let time = message.timestamp?.dateValue() {
                Text(time.formatted(date: .omitted, time: .shortened))
                    .font(.caption2.weight(onMedia ? .semibold : .regular))
                    .foregroundStyle(tint)
                    .padding(.horizontal, onMedia ? 7 : 0)
                    .padding(.vertical, onMedia ? 3 : 0)
                    .background {
                        if onMedia {
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(0.34))
                        }
                    }
            }
            if isMine {
                messageTicks(for: message, onDarkBackground: onMedia)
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
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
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
            VStack(alignment: .leading, spacing: 2) {
                Text(message.replyToSenderName ?? "Reply")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isMine ? Color.white.opacity(0.88) : .secondary)
                Text(replyText)
                    .font(.caption)
                    .foregroundStyle(isMine ? Color.white.opacity(0.78) : .secondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                (isMine ? Color.white.opacity(0.14) : Color.white.opacity(0.10)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(isMine ? Color.white.opacity(0.92) : Color.yellow.opacity(0.85))
                    .frame(width: 3)
                    .clipShape(Capsule())
            }
        }
    }

    @ViewBuilder
    private func messageMedia(
        message: ChatMessageRecord,
        maxWidth: CGFloat,
        style: ChatMediaBubbleStyle = .standalone
    ) -> some View {
        if let mediaUrl = message.mediaUrl,
           let url = URL(string: mediaUrl),
           let type = resolvedMediaType(for: message) {
            let width = attachmentPreviewWidth(maxWidth: maxWidth, style: style)
            let maxHeight = attachmentPreviewMaxHeight(style: style)

            if type == "image" {
                ChatRemoteImageBubble(
                    url: url,
                    width: width,
                    maxHeight: maxHeight,
                    style: style
                ) {
                    activeInlineVideoMessageId = nil
                    previewMedia = ChatMediaPreview(
                        messageId: message.id ?? "",
                        url: url,
                        mediaType: type,
                        canDelete: message.senderId == user.uid
                    )
                }
            } else if type == "video" {
                ChatInlineVideoBubble(
                    messageId: (message.id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? (message.id ?? mediaUrl)
                        : mediaUrl,
                    url: url,
                    width: width,
                    height: min(maxHeight, width * 0.72),
                    style: style,
                    activeMessageId: $activeInlineVideoMessageId
                ) {
                    activeInlineVideoMessageId = nil
                    previewMedia = ChatMediaPreview(
                        messageId: message.id ?? "",
                        url: url,
                        mediaType: type,
                        canDelete: message.senderId == user.uid
                    )
                }
            } else if type == "audio" {
                ChatInlineVoiceBubble(
                    messageId: (message.id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? (message.id ?? mediaUrl)
                        : mediaUrl,
                    url: url,
                    isMine: message.senderId == user.uid,
                    durationHint: nil,
                    activeMessageId: $activeInlineVoiceMessageId
                )
            }
        }
    }

    private func attachmentPreviewWidth(maxWidth: CGFloat, style: ChatMediaBubbleStyle) -> CGFloat {
        let base = max(180, min(300, maxWidth - (style == .standalone ? 0 : 20)))
        return style == .standalone ? base : max(150, base)
    }

    private func attachmentPreviewMaxHeight(style: ChatMediaBubbleStyle) -> CGFloat {
        style == .standalone ? 360 : 280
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
            HStack(spacing: 10) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.16))
                    .frame(height: 1)

                Text(timestamp.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                    )

                Rectangle()
                    .fill(Color.secondary.opacity(0.16))
                    .frame(height: 1)
            }
            .padding(.vertical, 8)
        }
    }

    private func horizontalMessagePadding(for width: CGFloat) -> CGFloat {
        width > 700 ? 32 : 14
    }

    private func messagePrimaryTextColor(isMine: Bool) -> Color {
        isMine ? Color.white.opacity(0.98) : .primary
    }

    private func messageMetaTextColor(isMine: Bool) -> Color {
        isMine ? Color.white.opacity(0.76) : .secondary
    }

    private func messageBubbleStrokeColor(isMine: Bool) -> Color {
        isMine ? Color.white.opacity(0.06) : Color.white.opacity(0.14)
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

    private func messageBubbleShape(isMine: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: 18,
                bottomLeading: isMine ? 18 : 6,
                bottomTrailing: isMine ? 6 : 18,
                topTrailing: 18
            ),
            style: .continuous
        )
    }

    @ViewBuilder
    private func messageBubbleBackground(isMine: Bool) -> some View {
        Group {
            if isMine {
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: 18, bottomLeading: 18, bottomTrailing: 6, topTrailing: 18),
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [
                            Color.blue.opacity(0.88),
                            Color.indigo.opacity(0.72)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 48, height: 48)
                        .offset(x: 14, y: -14)
                }
            } else {
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: 18, bottomLeading: 6, bottomTrailing: 18, topTrailing: 18),
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [
                            Color(.secondarySystemBackground).opacity(0.98),
                            Color.white.opacity(0.82)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
        }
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

            HStack(spacing: 10) {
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
                    Image(systemName: viewModel.hasPendingMedia ? "paperclip.circle.fill" : "plus.circle")
                        .font(.title3)
                        .foregroundStyle(viewModel.hasPendingMedia ? .blue : .secondary)
                        .frame(width: 44, height: 44)
                        .background(
                            Circle()
                                .fill(viewModel.hasPendingMedia ? Color.blue.opacity(0.14) : Color(.tertiarySystemFill))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.isConversationMessagingAvailable || viewModel.isImportingMedia || viewModel.isRecordingVoice)
                .accessibilityLabel("Attach")
                .accessibilityHint("Choose a photo, video, or voice message to send.")

                if viewModel.isRecordingVoice {
                    voiceRecordingComposer
                } else {
                    TextField(
                        viewModel.hasPendingMedia ? "Add a caption…" : "Message…",
                        text: $viewModel.composerText,
                        axis: .vertical
                    )
                    .lineLimit(1...5)
                    .disabled(!viewModel.isConversationMessagingAvailable || viewModel.isImportingMedia)
                    .focused($composerFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color(.systemBackground).opacity(0.88))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(
                                composerFocused ? conversationAccentColor.opacity(0.35) : Color.white.opacity(0.18),
                                lineWidth: composerFocused ? 1.5 : 1
                            )
                    )
                }

                if viewModel.isRecordingVoice {
                    Button {
                        Task { await viewModel.finishVoiceRecording(sendImmediately: true) }
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color.green))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Send voice message")
                } else if canSend {
                    Button {
                        composerFocused = false
                        Task { await viewModel.send(user: user, conversationId: conversationId) }
                    } label: {
                        Group {
                            if viewModel.isSending || viewModel.isUploadingMedia || viewModel.isImportingMedia {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "paperplane.fill")
                                    .font(.headline.weight(.bold))
                                    .symbolRenderingMode(.hierarchical)
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                        .background(
                            Circle().fill(
                                LinearGradient(
                                    colors: [Color.blue, Color.indigo],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel(
                        viewModel.isSending || viewModel.isUploadingMedia || viewModel.isImportingMedia ? "Sending" : "Send"
                    )
                    .accessibilityHint("Sends your message and any attachment.")
                } else {
                    Button {
                        composerFocused = false
                        Task { await viewModel.startVoiceRecording(user: user, conversationId: conversationId) }
                    } label: {
                        Image(systemName: "mic.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(canRecordVoice ? .white : .secondary)
                            .frame(width: 48, height: 48)
                            .background(
                                Circle().fill(
                                    canRecordVoice
                                        ? LinearGradient(
                                            colors: [Color.red.opacity(0.92), Color.pink],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        : LinearGradient(
                                            colors: [Color.white.opacity(0.10), Color.white.opacity(0.10)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                )
                            )
                            .overlay(
                                Circle().stroke(Color.white.opacity(canRecordVoice ? 0.0 : 0.14), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canRecordVoice)
                    .accessibilityLabel("Record voice message")
                    .accessibilityHint("Records a voice note in this conversation.")
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(.secondarySystemBackground).opacity(0.98),
                                Color.blue.opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )

            if !viewModel.hasPendingMedia && !viewModel.isRecordingVoice {
                composerAttachmentShortcuts
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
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

    private var composerAttachmentShortcuts: some View {
        HStack(spacing: 10) {
            attachmentShortcutButton(
                title: "Photo",
                subtitle: "Camera roll",
                icon: "photo.fill",
                tint: .blue
            ) {
                composerFocused = false
                showPhotoPicker = true
            }

            attachmentShortcutButton(
                title: "Video",
                subtitle: "Short clip",
                icon: "video.fill",
                tint: .indigo
            ) {
                composerFocused = false
                showVideoPicker = true
            }

            attachmentShortcutButton(
                title: "Voice",
                subtitle: "Record note",
                icon: "mic.fill",
                tint: .red
            ) {
                composerFocused = false
                Task { await viewModel.startVoiceRecording(user: user, conversationId: conversationId) }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private func attachmentShortcutButton(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(tint.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.58))
            )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isConversationMessagingAvailable)
    }

    private func replyComposerPreview(_ message: ChatMessageRecord) -> some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(Color.yellow)
                .frame(width: 3)
                .clipShape(Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text("Replying to \(message.senderId == user.uid ? "yourself" : (message.senderDisplayName ?? "Member"))")
                    .font(.caption.weight(.semibold))
                Text((message.messageText ?? message.text ?? message.mediaType ?? "Message").trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                viewModel.cancelReply()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel reply")
        }
        .padding(10)
        .background(Color.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.yellow.opacity(0.14), lineWidth: 1)
        )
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
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(navigationTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if !isGroupChat {
                        Circle()
                            .fill(viewModel.isOtherParticipantOnline ? Color.green : Color.gray.opacity(0.55))
                            .frame(width: 7, height: 7)
                    }
                }
                if isGroupChat {
                    Text("\(memberCount) members")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text(viewModel.isOtherParticipantOnline ? "Online" : "Offline")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                composerFocused = false
                Task { await viewModel.startCall(user: user, conversationId: conversationId, isVideo: false) }
            } label: {
                toolbarCallActionButton(
                    icon: viewModel.isInitiatingCall(conversationId: conversationId, isVideo: false)
                        ? "phone.badge.clock.fill"
                        : "phone.fill",
                    tint: .green
                )
            }
            .accessibilityLabel(isGroupChat ? "Start voice call in group" : "Start voice call")
            .accessibilityHint(
                canStartGroupCall
                    ? "Starts a voice call in this conversation."
                    : "Add another member to the group before starting a call."
            )
            .disabled(!canPlaceCalls)

            Button {
                composerFocused = false
                Task { await viewModel.startCall(user: user, conversationId: conversationId, isVideo: true) }
            } label: {
                toolbarCallActionButton(
                    icon: viewModel.isInitiatingCall(conversationId: conversationId, isVideo: true)
                        ? "video.badge.clock.fill"
                        : "video.fill",
                    tint: .blue
                )
            }
            .accessibilityLabel(isGroupChat ? "Start video call in group" : "Start video call")
            .accessibilityHint(
                canStartGroupCall
                    ? "Starts a video call in this conversation."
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
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Group options")
                .accessibilityHint("Leave this group or manage group actions.")
            }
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

    private var conversationAccentColor: Color {
        isGroupChat ? .indigo : .blue
    }

    @ViewBuilder
    private func toolbarCallActionButton(icon: String, tint: Color) -> some View {
        Image(systemName: icon)
            .font(.body.weight(.bold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.14))
            )
            .overlay {
                Capsule(style: .continuous)
                    .stroke(tint.opacity(0.18), lineWidth: 1)
            }
            .contentShape(Capsule())
    }

    @ViewBuilder
    private var conversationHeroAvatar: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [conversationAccentColor.opacity(0.92), conversationAccentColor.opacity(0.54)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 50, height: 50)

            Image(systemName: isGroupChat ? "person.3.fill" : "bubble.left.and.bubble.right.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private func conversationMetaChip(title: String, tint: Color, background: Color, iconName: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: iconName)
                .font(.caption2.weight(.bold))
            Text(title)
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(background)
        )
    }

    private var conversationOverviewSubtitle: String {
        if isGroupChat {
            return canStartGroupCall
                ? "\(memberCount) members ready for chat, audio, or video."
                : "Add another active member to enable group calling."
        }
        return viewModel.isOtherParticipantOnline
            ? "Your contact is online now and ready to reply."
            : "Messages stay here so the conversation can resume anytime."
    }

    private var conversationOverviewBadge: String {
        if isGroupChat {
            return canStartGroupCall ? "Calls ready" : "Need more members"
        }
        return viewModel.isOtherParticipantOnline ? "Online" : "Offline"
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
                Image(systemName: "xmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.red)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.red.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel recording")

            Circle()
                .fill(Color.red)
                .frame(width: 10, height: 10)
                .opacity(viewModel.voiceRecordingElapsed.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0.35)

            Text(formatVoiceDuration(viewModel.voiceRecordingElapsed))
                .font(.subheadline.monospacedDigit().weight(.semibold))

            Capsule()
                .fill(Color.red.opacity(voiceMeterOpacity))
                .frame(width: 8 + CGFloat(voiceMeterOpacity) * 56, height: 8)
                .animation(.easeOut(duration: 0.08), value: voiceMeterOpacity)

            Spacer(minLength: 0)

            Text("Recording")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.red.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.red.opacity(0.18), lineWidth: 1)
        )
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

    @ViewBuilder
    private func messageTicks(for message: ChatMessageRecord, onDarkBackground: Bool = false) -> some View {
        let otherUid = viewModel.conversation?.otherParticipantId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasOther = !otherUid.isEmpty

        let read = hasOther && (message.readBy?[otherUid] != nil)
        let delivered = hasOther && (message.deliveredTo?[otherUid] != nil)

        let showTwo = read || delivered || viewModel.isOtherParticipantOnline
        let tint: Color = read
            ? (onDarkBackground ? Color.cyan.opacity(0.95) : .cyan)
            : (onDarkBackground ? Color.white.opacity(0.92) : Color.white.opacity(0.82))

        HStack(spacing: -3) {
            Image(systemName: "checkmark")
            if showTwo {
                Image(systemName: "checkmark")
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tint)
        .accessibilityLabel(read ? "Read" : (showTwo ? "Delivered" : "Sent"))
    }
}

private struct ChatConversationWallpaper: View {
    private let icons = [
        "bubble.left.and.bubble.right.fill",
        "camera.fill",
        "video.fill",
        "mic.fill",
        "heart.fill",
        "paperplane.fill"
    ]

    var body: some View {
        GeometryReader { proxy in
            let columns = max(3, Int(proxy.size.width / 88))
            let rows = max(8, Int(proxy.size.height / 88))

            VStack(spacing: 30) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 30) {
                        ForEach(0..<columns, id: \.self) { column in
                            Image(systemName: icons[(row + column) % icons.count])
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Color.teal.opacity(0.14))
                                .rotationEffect(.degrees(Double((row + column) % 5) * 8 - 16))
                        }
                    }
                    .offset(x: row.isMultiple(of: 2) ? 16 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }
}

private struct ChatRemoteImageBubble: View {
    let url: URL
    let width: CGFloat
    let maxHeight: CGFloat
    let style: ChatMediaBubbleStyle
    let onTap: () -> Void

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: width, maxHeight: maxHeight)
                    .background(Color.black.opacity(0.08))
            case .failure:
                mediaPlaceholder
                    .overlay {
                        Label("Couldn't load", systemImage: "photo")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
            default:
                mediaPlaceholder
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .frame(maxWidth: width)
        .clipShape(RoundedRectangle(cornerRadius: style == .standalone ? 14 : 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: style == .standalone ? 14 : 12, style: .continuous))
        .onTapGesture(perform: onTap)
    }

    private var mediaPlaceholder: some View {
        RoundedRectangle(cornerRadius: style == .standalone ? 14 : 12, style: .continuous)
            .fill(Color.white.opacity(0.12))
            .frame(width: width, height: min(maxHeight, width * 0.72))
    }
}

private struct ChatInlineVideoBubble: View {
    let messageId: String
    let url: URL
    let width: CGFloat
    let height: CGFloat
    let style: ChatMediaBubbleStyle
    @Binding var activeMessageId: String?
    let onExpand: () -> Void

    @State private var player: AVPlayer?

    private var isPlayingInline: Bool {
        activeMessageId == messageId
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.indigo.opacity(0.45), Color.black.opacity(0.88)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let player, isPlayingInline {
                VideoPlayer(player: player)
                    .frame(width: width, height: height)
                    .disabled(true)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }

            if !isPlayingInline {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: style == .standalone ? 58 : 48, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.22))
                    .shadow(color: .black.opacity(0.30), radius: 8, x: 0, y: 3)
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
                .padding(10)

                Spacer(minLength: 0)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onTapGesture {
            togglePlayback()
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

    private var cornerRadius: CGFloat {
        style == .standalone ? 14 : 12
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
        HStack(spacing: 12) {
            Button(action: togglePlayback) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(isMine ? .white : Color.blue)
                    .frame(width: 42, height: 42)
                    .background(
                        Circle().fill(isMine ? Color.white.opacity(0.18) : Color.blue.opacity(0.14))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause voice message" : "Play voice message")

            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: progress)
                    .tint(isMine ? Color.white : Color.blue)

                HStack {
                    Text(formatVoiceDuration(isPlaying || current > 0 ? current : displayedDuration))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "waveform")
                        .font(.caption.weight(.bold))
                        .opacity(0.72)
                }
                .foregroundStyle(isMine ? Color.white.opacity(0.86) : .secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 196)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isMine ? Color.white.opacity(0.10) : Color.blue.opacity(0.08))
        )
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

    private var displayedDuration: TimeInterval {
        duration > 0 ? duration : (durationHint ?? 0)
    }

    private var progress: Double {
        let total = displayedDuration
        guard total > 0 else { return 0 }
        return min(max(current / total, 0), 1)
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

    var id: String { "\(messageId):\(url.absoluteString)" }
    var isVideo: Bool { mediaType.lowercased() == "video" }
}

private struct ChatMediaPreviewSheet: View {
    let preview: ChatMediaPreview
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if preview.isVideo {
                    ChatFullscreenVideoPlayer(url: preview.url)
                        .ignoresSafeArea()
                } else {
                    ChatZoomableImageView(url: preview.url)
                        .ignoresSafeArea()
                }

                VStack {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        if preview.canDelete {
                            Button(role: .destructive) {
                                onDelete()
                                dismiss()
                            } label: {
                                Image(systemName: "trash")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(.red.opacity(0.82), in: Circle())
                            }
                            .accessibilityLabel(preview.isVideo ? "Delete video" : "Delete photo")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer(minLength: 0)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.35), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct ChatZoomableImageView: View {
    let url: URL
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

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
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    let updated = lastScale * value
                                    scale = min(max(updated, 1), 4)
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    if scale <= 1.02 {
                                        scale = 1
                                        lastScale = 1
                                    }
                                }
                        )
                        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: scale)
                default:
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Color.black)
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
