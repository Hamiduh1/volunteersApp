import SwiftUI
import FirebaseAuth

/// Bridges `IncomingCallPushRouter.activeSheet` into separate presentations so **calls** use a
/// full-screen surface (like WhatsApp / Messenger) while **chat message** deep links stay a sheet.
private struct IncomingCallPresentation: Identifiable, Equatable {
    let call: IncomingCallPushRouter.PresentedCall
    var id: String { call.id }
}

private struct ChatMessagePresentation: Identifiable, Equatable {
    let chatId: String
    var id: String { chatId }
}

struct ContentView: View {
    @EnvironmentObject private var session: SessionManager
    @EnvironmentObject private var incomingCallRouter: IncomingCallPushRouter
    @ObservedObject private var activeCallCoordinator = ActiveCallCoordinator.shared

    var body: some View {
        ZStack {
            AppRouterView()

            if let call = activeCallCoordinator.activeCall {
                if let user = resolvedCallSessionUser {
                    ChatCallView(
                        user: user,
                        call: call,
                        isMinimized: activeCallCoordinator.isMinimized,
                        onMinimize: activeCallCoordinator.minimize,
                        onExpand: activeCallCoordinator.expand
                    )
                    .id(call.id)
                    .zIndex(100)
                } else {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        ProgressView("Preparing call…")
                            .tint(.white)
                            .foregroundStyle(.white)
                    }
                    .zIndex(100)
                }
            }
        }
        .fullScreenCover(item: incomingCallPresentationBinding) { item in
            incomingCallFullScreen(call: item.call)
        }
        .sheet(item: chatMessagePresentationBinding) { item in
            chatMessageSheet(chatId: item.chatId)
        }
    }

    /// Keeps answered CallKit calls visible while `SessionManager` finishes its brief refresh.
    private var resolvedCallSessionUser: AppSessionUser? {
        if case .signedIn(let user) = session.state {
            return user
        }
        if let authUser = AuthService.shared.currentUser {
            let uid = authUser.uid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty else { return nil }
            return AppSessionUser(uid: uid, email: authUser.email, role: .unknown)
        }
        return nil
    }

    private var incomingCallPresentationBinding: Binding<IncomingCallPresentation?> {
        Binding(
            get: {
                guard case .incomingCall(let call) = incomingCallRouter.activeSheet else { return nil }
                return IncomingCallPresentation(call: call)
            },
            set: { newValue in
                if newValue == nil, case .incomingCall = incomingCallRouter.activeSheet {
                    incomingCallRouter.dismiss()
                }
            }
        )
    }

    private var chatMessagePresentationBinding: Binding<ChatMessagePresentation?> {
        Binding(
            get: {
                guard case .chatMessage(let chatId) = incomingCallRouter.activeSheet else { return nil }
                return ChatMessagePresentation(chatId: chatId)
            },
            set: { newValue in
                if newValue == nil, case .chatMessage = incomingCallRouter.activeSheet {
                    incomingCallRouter.dismiss()
                }
            }
        )
    }

    @ViewBuilder
    private func incomingCallFullScreen(call: IncomingCallPushRouter.PresentedCall) -> some View {
        switch session.state {
        case .signedIn:
            IncomingCallFlowView(
                call: call,
                onClose: { incomingCallRouter.dismiss() }
            )
        default:
            NavigationStack {
                ContentUnavailableView(
                    "Sign in required",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Sign in to answer this call.")
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { incomingCallRouter.dismiss() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chatMessageSheet(chatId: String) -> some View {
        switch session.state {
        case .signedIn(let user):
            NavigationStack {
                ConversationDetailView(user: user, conversationId: chatId)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { incomingCallRouter.dismiss() }
                        }
                    }
            }
        default:
            NavigationStack {
                ContentUnavailableView(
                    "Sign in required",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Sign in to open this chat.")
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { incomingCallRouter.dismiss() }
                    }
                }
            }
        }
    }
}

private struct IncomingCallFlowView: View {
    let call: IncomingCallPushRouter.PresentedCall
    let onClose: () -> Void

    @State private var isDeclining = false

    var body: some View {
        Group {
            if call.autoAnswer {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView("Connecting call…")
                        .tint(.white)
                        .foregroundStyle(.white)
                }
                .task {
                    ActiveCallCoordinator.shared.present(descriptor)
                    onClose()
                }
            } else {
                IncomingCallPromptView(
                    call: call,
                    isDeclining: isDeclining,
                    onAnswer: {
                        ActiveCallCoordinator.shared.present(descriptor)
                        onClose()
                    },
                    onDecline: declineAndClose
                )
                .interactiveDismissDisabled(true)
            }
        }
    }

    private var descriptor: ChatCallDescriptor {
        ChatCallDescriptor(
            id: call.callId,
            chatId: call.chatId,
            channelName: call.resolvedChannelName,
            callType: call.callType,
            peerName: call.callerName,
            callerId: call.callerId
        )
    }

    private func declineAndClose() {
        guard !isDeclining else { return }
        isDeclining = true
        Task {
            await CallKitIncomingCallCoordinator.declineIncomingCallIfRinging(callId: call.callId)
            await MainActor.run {
                CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: call.callId)
                onClose()
            }
        }
    }
}

private struct IncomingCallPromptView: View {
    let call: IncomingCallPushRouter.PresentedCall
    let isDeclining: Bool
    let onAnswer: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.black,
                    Color.indigo.opacity(0.78),
                    Color.teal.opacity(0.55)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 26) {
                Spacer(minLength: 30)

                VStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 132, height: 132)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(0.22), lineWidth: 1.5)
                            )

                        Text(initials(for: call.callerName))
                            .font(.system(size: 42, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }

                    Text(call.callerName)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)

                    Text(call.callType.lowercased() == "video" ? "Video call incoming" : "Voice call incoming")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.86))

                    HStack(spacing: 10) {
                        statusChip(title: "Live call", icon: "phone.arrow.down.left.fill", tint: .green)
                        statusChip(title: "Chat ready", icon: "bubble.left.and.bubble.right.fill", tint: .blue)
                    }
                }

                Spacer(minLength: 18)

                VStack(spacing: 14) {
                    Button(action: onAnswer) {
                        Label("Answer Call", systemImage: call.callType.lowercased() == "video" ? "video.fill" : "phone.fill")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(Color.yellow)
                            )
                    }

                    Button(role: .destructive, action: onDecline) {
                        HStack(spacing: 10) {
                            if isDeclining {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "phone.down.fill")
                            }
                            Text(isDeclining ? "Declining…" : "Decline")
                                .font(.headline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color.white.opacity(0.12))
                        )
                    }
                    .disabled(isDeclining)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 34)
            }
            .padding(.horizontal, 18)
        }
        .onAppear {
            ChatSoundEffects.shared.startCallRing(isOutgoing: false)
        }
    }

    private func initials(for name: String) -> String {
        let parts = name.split(separator: " ").filter { !$0.isEmpty }
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        if let first = parts.first {
            return String(first.prefix(2)).uppercased()
        }
        return "?"
    }

    @ViewBuilder
    private func statusChip(title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.18))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(tint.opacity(0.35), lineWidth: 1)
            )
    }
}
