import SwiftUI
import FirebaseCore

struct ConversationDetailView: View {
    let user: AppSessionUser
    let conversationId: String
    @StateObject private var viewModel = ConversationDetailViewModel()

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isLoading && viewModel.messages.isEmpty {
                Spacer()
                SocialInboxConversationSkeleton()
                Spacer()
            } else if viewModel.messages.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("No messages yet")
                        .font(.headline.weight(.semibold))
                    Text("Send the first message to start the conversation.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(viewModel.messages) { message in
                                let isMine = message.senderId == user.uid
                                let isGroup = viewModel.conversation?.isGroupChat ?? false
                                HStack {
                                    if isMine { Spacer(minLength: 32) }
                                    VStack(alignment: .leading, spacing: 4) {
                                        if isGroup && !isMine {
                                            Text(message.senderDisplayName ?? "Member")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(message.messageText ?? message.text ?? "")
                                            .font(.body)
                                        if let time = message.timestamp?.dateValue() {
                                            Text(time.formatted(date: .omitted, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(10)
                                    .background(
                                        Group {
                                            if isMine {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(Color.blue.opacity(0.16))
                                            } else {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(.ultraThinMaterial)
                                            }
                                        }
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Color.white.opacity(isMine ? 0.0 : 0.14), lineWidth: 1)
                                    )
                                    if !isMine { Spacer(minLength: 32) }
                                }
                                .id(message.id ?? "\(message.timestamp?.dateValue().timeIntervalSince1970 ?? 0)")
                            }
                        }
                        .padding()
                    }
                    .onChange(of: viewModel.messages.count) { _, _ in
                        if let lastId = viewModel.messages.last?.id {
                            withAnimation {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                TextField("Message…", text: $viewModel.composerText, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )

                Button {
                    Task { await viewModel.send(user: user, conversationId: conversationId) }
                } label: {
                    Group {
                        if viewModel.isSending {
                            ProgressView()
                                .tint(.black)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.headline.weight(.bold))
                                .symbolRenderingMode(.hierarchical)
                        }
                    }
                    .foregroundStyle(canSend ? .black : .secondary)
                    .frame(width: 46, height: 46)
                    .background(
                        Circle().fill(canSend ? Color.yellow : Color.white.opacity(0.10))
                    )
                    .overlay(
                        Circle().stroke(Color.white.opacity(canSend ? 0.0 : 0.14), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(navigationTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if isGroupChat {
                        Text("\(memberCount) members")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.startCall(user: user, conversationId: conversationId, isVideo: false) }
                } label: {
                    Image(systemName: viewModel.isInitiatingCall(conversationId: conversationId, isVideo: false) ? "phone.badge.clock.fill" : "phone")
                }
                .disabled(viewModel.isInitiatingCall(conversationId: conversationId, isVideo: false))

                Button {
                    Task { await viewModel.startCall(user: user, conversationId: conversationId, isVideo: true) }
                } label: {
                    Image(systemName: viewModel.isInitiatingCall(conversationId: conversationId, isVideo: true) ? "video.badge.clock.fill" : "video")
                }
                .disabled(viewModel.isInitiatingCall(conversationId: conversationId, isVideo: true))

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
                }
            }
        }
        .task { await viewModel.refresh(user: user, conversationId: conversationId) }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    private var isGroupChat: Bool {
        viewModel.conversation?.isGroupChat ?? false
    }

    private var memberCount: Int {
        viewModel.conversation?.activeParticipantIds.count ?? 0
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

    private var canSend: Bool {
        !viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.isSending
    }
}

private struct SocialInboxConversationSkeleton: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<6, id: \.self) { idx in
                HStack {
                    if idx % 2 == 0 { Spacer(minLength: 40) }
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: idx % 2 == 0 ? 220 : 260, height: 44)
                        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 14, style: .continuous)))
                    if idx % 2 != 0 { Spacer(minLength: 40) }
                }
            }
        }
        .padding(.horizontal, 16)
        .onAppear { isAnimating = true }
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
