import SwiftUI
import Combine
import UIKit
import FirebaseCore
import FirebaseFirestore
#if canImport(AgoraRtcKit)
import AgoraRtcKit
#endif

struct LiveSessionsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = LiveSessionsViewModel()
    @State private var activeRoom: LiveRoomRoute?

    var body: some View {
        List {
            if let status = viewModel.statusMessage, !status.isEmpty {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let tokenStatus = viewModel.tokenStatusMessage, !tokenStatus.isEmpty {
                Section {
                    Text(tokenStatus)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            #if DEBUG
            if !viewModel.tokenPreview.isEmpty {
                Section("Last RTC Token (Debug)") {
                    Text(viewModel.tokenPreview)
                        .font(.caption)
                        .textSelection(.enabled)
                    Button("Clear Token") {
                        viewModel.clearTokenPreview()
                    }
                    .buttonStyle(.bordered)
                }
            }
            #endif

            Section("Filters") {
                TextField("Search title, host, status, channel", text: $viewModel.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Status", selection: $viewModel.statusFilter) {
                    ForEach(LiveSessionStatusFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                Text("Showing \(viewModel.filteredSessions.count) of \(viewModel.sessions.count) sessions | Live: \(viewModel.liveCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if viewModel.canHostLive(user: user) {
                Section("Go Live") {
                    TextField("Session title (optional)", text: $viewModel.hostSessionTitle)
                    if let active = viewModel.activeHostedSession(for: user.uid) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("You are live")
                                .font(.caption)
                                .foregroundStyle(.green)
                            Text(active.title ?? "Untitled Session")
                                .font(.subheadline.weight(.semibold))
                        }
                        Button("End My Live Session") {
                            Task { await viewModel.endLiveSession(session: active, user: user) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(viewModel.isHostOperationInProgress)
                    } else {
                        Button("Start Live Session") {
                            Task { await viewModel.startLiveSession(user: user) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isHostOperationInProgress)
                    }
                    if viewModel.isHostOperationInProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            if viewModel.isLoading && viewModel.filteredSessions.isEmpty {
                ProgressView("Loading live sessions...")
            } else if viewModel.filteredSessions.isEmpty {
                Text("No live sessions found.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.filteredSessions) { session in
                    liveSessionRow(session)
                }
            }
        }
        .navigationTitle("Live")
        .sheet(item: $activeRoom) { route in
            NavigationStack {
                MindLoomLiveRoomView(
                    session: route.session,
                    currentUser: user
                )
            }
        }
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private func liveSessionRow(_ session: LiveSessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title ?? "Untitled Session")
                        .font(.headline)
                    Text(session.hostName ?? "Unknown Host")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text((session.status ?? "unknown").uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle((session.status ?? "").lowercased().contains("live") ? .red : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill((session.status ?? "").lowercased().contains("live") ? Color.red.opacity(0.12) : Color.secondary.opacity(0.10))
                    )
            }

            if let channel = session.agoraChannelName, !channel.isEmpty {
                Label(channel, systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let createdAt = session.createdAt?.dateValue() {
                Label(createdAt.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Open Live Room") {
                    activeRoom = LiveRoomRoute(
                        id: liveRoomRouteId(for: session),
                        session: session
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)

                ShareLink(item: liveShareText(for: session)) {
                    Label("Share Live", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)

                #if DEBUG
                Button("RTC Token") {
                    Task { await viewModel.requestToken(session: session, uid: user.uid) }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isRequestingToken)
                #endif
            }
            .overlay(alignment: .trailing) {
                if viewModel.isRequestingToken(for: session) {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func liveShareText(for session: LiveSessionRecord) -> String {
        let title = (session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines)
        let host = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
        let channel = (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if channel.isEmpty {
            return "\(host) is live on MindLoom: \(title). Join now at https://softsolutionstech.com."
        }
        return "\(host) is live on MindLoom: \(title). Channel: \(channel). Join now at https://softsolutionstech.com."
    }

    private func liveRoomRouteId(for session: LiveSessionRecord) -> String {
        let id = session.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !id.isEmpty { return id }
        let channel = session.agoraChannelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !channel.isEmpty { return channel }
        let title = (session.title ?? "live").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let host = (session.hostId ?? session.hostName ?? "host").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(title)-\(host)"
    }
}

private struct LiveRoomRoute: Identifiable {
    let id: String
    let session: LiveSessionRecord
}

private struct MindLoomLiveRoomView: View {
    let session: LiveSessionRecord
    let currentUser: AppSessionUser

    @Environment(\.dismiss) private var dismiss
    @StateObject private var liveRoomViewModel = LiveRoomRealtimeViewModel()
    @StateObject private var agoraViewModel = LiveAgoraRoomViewModel()
    @State private var viewerCount = 0
    @State private var showComments = false
    @State private var pulseLiveBadge = false

    private var resolvedSessionId: String {
        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !sessionId.isEmpty { return sessionId }
        return (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if agoraViewModel.isJoined {
                    LiveAgoraVideoSurface(viewModel: agoraViewModel)
                        .ignoresSafeArea()
                } else {
                    LinearGradient(
                        colors: [
                            Color.black,
                            Color(red: 0.12, green: 0.03, blue: 0.05),
                            Color(red: 0.15, green: 0.06, blue: 0.12)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                }

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.12), Color.black.opacity(0.78)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)

                HStack(alignment: .bottom) {
                    bottomInfo
                    Spacer(minLength: 10)
                    actionRail
                }
                .padding(.horizontal, 14)
                .padding(.bottom, max(20, proxy.safeAreaInsets.bottom + 10))
            }
        }
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(.dark)
        .onAppear {
            if viewerCount == 0 {
                let seed = abs((session.id ?? session.agoraChannelName ?? "live").hashValue)
                viewerCount = (seed % 900) + 40
            }
            liveRoomViewModel.connect(
                sessionId: resolvedSessionId,
                currentUserId: currentUser.uid
            )
            agoraViewModel.configure(session: session, currentUser: currentUser)
        }
        .onDisappear {
            liveRoomViewModel.disconnect()
            agoraViewModel.leaveChannel()
        }
        .sheet(isPresented: $showComments) {
            NavigationStack {
                LiveRoomCommentsSheet(
                    comments: liveRoomViewModel.comments,
                    onSend: { text in
                        liveRoomViewModel.sendComment(
                            text: text,
                            authorName: displayName(for: currentUser)
                        )
                    }
                )
            }
            .presentationDetents([.fraction(0.45), .large])
            .presentationDragIndicator(.visible)
        }
        .alert("Live Error", isPresented: Binding(
            get: { liveRoomViewModel.errorMessage != nil || agoraViewModel.errorMessage != nil },
            set: {
                if !$0 {
                    liveRoomViewModel.errorMessage = nil
                    agoraViewModel.errorMessage = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(liveRoomViewModel.errorMessage ?? agoraViewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.black.opacity(0.45)))
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Label("LIVE", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.red))
                    .scaleEffect(pulseLiveBadge ? 1.08 : 1.0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                            pulseLiveBadge = true
                        }
                    }

                Label("\(viewerCount)", systemImage: "eye.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var bottomInfo: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text((session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Live Session" : (session.title ?? "Live Session"))
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)

            HStack(spacing: 8) {
                Text("@\(sanitizedHandle(from: session.hostName ?? "host"))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text("•")
                    .foregroundStyle(.white.opacity(0.7))
                Text(session.createdAt?.dateValue().formatted(date: .abbreviated, time: .shortened) ?? "Now")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }

            Text("Live reactions are on. Tap like, comment, and share this stream with others.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(2)

            HStack(spacing: 8) {
                Button(agoraViewModel.primaryButtonTitle) {
                    Task { await agoraViewModel.primaryButtonTapped() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
                .disabled(agoraViewModel.isBusy || agoraViewModel.isEndingStream)

                Button("Comment") {
                    showComments = true
                }
                .buttonStyle(.bordered)

                ShareLink(item: shareText) {
                    Label("Share", systemImage: "paperplane.fill")
                }
                .buttonStyle(.bordered)
            }

            liveHostAudienceControls

            if let statusMessage = agoraViewModel.statusMessage, !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.green.opacity(0.95))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var liveHostAudienceControls: some View {
        HStack(spacing: 8) {
            liveControlButton(
                systemImage: agoraViewModel.micIcon,
                title: agoraViewModel.micLabel,
                tint: agoraViewModel.micEnabled ? .white : .red
            ) {
                Task { await agoraViewModel.toggleMic() }
            }

            liveControlButton(
                systemImage: agoraViewModel.cameraIcon,
                title: agoraViewModel.cameraLabel,
                tint: agoraViewModel.cameraEnabled ? .white : .orange
            ) {
                Task { await agoraViewModel.toggleCamera() }
            }

            liveControlButton(
                systemImage: "camera.rotate.fill",
                title: "Flip",
                tint: .white
            ) {
                agoraViewModel.switchCamera()
            }
            .disabled(!agoraViewModel.canSwitchCamera)

            if agoraViewModel.isHost {
                liveControlButton(
                    systemImage: "xmark.circle.fill",
                    title: agoraViewModel.isEndingStream ? "Ending..." : "End",
                    tint: .red
                ) {
                    Task { await agoraViewModel.endStream() }
                }
                .disabled(agoraViewModel.isEndingStream || !agoraViewModel.isJoined)
            }
        }
    }

    @ViewBuilder
    private var actionRail: some View {
        VStack(spacing: 10) {
            liveRailButton(
                systemImage: liveRoomViewModel.isLiked ? "heart.fill" : "heart",
                title: "\(liveRoomViewModel.likeCount)",
                tint: liveRoomViewModel.isLiked ? .pink : .white
            ) {
                liveRoomViewModel.toggleLike()
            }

            liveRailButton(
                systemImage: "text.bubble.fill",
                title: "\(liveRoomViewModel.commentCount)",
                tint: .white
            ) {
                showComments = true
            }

            ShareLink(item: shareText) {
                liveRailLabel(systemImage: "square.and.arrow.up", title: "Share", tint: .white)
            }
            .buttonStyle(.plain)
        }
    }

    private var shareText: String {
        let title = (session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines)
        let host = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
        let channel = (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if channel.isEmpty {
            return "\(host) is live now on MindLoom: \(title). Join at https://softsolutionstech.com."
        }
        return "\(host) is live now on MindLoom: \(title). Channel: \(channel). Join at https://softsolutionstech.com."
    }

    @ViewBuilder
    private func liveRailButton(
        systemImage: String,
        title: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            liveRailLabel(systemImage: systemImage, title: title, tint: tint)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func liveRailLabel(systemImage: String, title: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.bold))
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .frame(width: 70, height: 50)
        .background(Capsule().fill(Color.black.opacity(0.35)))
    }

    @ViewBuilder
    private func liveControlButton(
        systemImage: String,
        title: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.black.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }

    private func sanitizedHandle(from raw: String) -> String {
        let source = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.isEmpty { return "host" }
        let handle = source
            .lowercased()
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: " ", with: "")
        return handle.isEmpty ? "host" : handle
    }

    private func displayName(for user: AppSessionUser) -> String {
        let email = (user.email ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty { return email.components(separatedBy: "@").first ?? "User" }
        return "User"
    }
}

private struct LiveAgoraVideoSurface: View {
    @ObservedObject var viewModel: LiveAgoraRoomViewModel

    var body: some View {
#if canImport(AgoraRtcKit)
        ZStack(alignment: .topTrailing) {
            LiveAgoraCanvasHost(sourceView: viewModel.remoteVideoView)
                .background(Color.black)
                .ignoresSafeArea()

            if viewModel.shouldShowLocalPreview {
                LiveAgoraCanvasHost(sourceView: viewModel.localVideoView)
                    .frame(width: 122, height: 178)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(0.36), lineWidth: 1)
                    )
                    .padding(.top, 74)
                    .padding(.trailing, 14)
            }
        }
#else
        Color.black
#endif
    }
}

private struct LiveAgoraCanvasHost: UIViewRepresentable {
    let sourceView: UIView

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if sourceView.superview !== uiView {
            sourceView.removeFromSuperview()
            sourceView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            sourceView.frame = uiView.bounds
            uiView.addSubview(sourceView)
        } else {
            sourceView.frame = uiView.bounds
        }
    }
}

@MainActor
private final class LiveAgoraRoomViewModel: NSObject, ObservableObject {
    @Published private(set) var isJoined = false
    @Published private(set) var isBusy = false
    @Published private(set) var isEndingStream = false
    @Published private(set) var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var micEnabled = false
    @Published private(set) var cameraEnabled = false

#if canImport(AgoraRtcKit)
    let remoteVideoView = UIView(frame: .zero)
    let localVideoView = UIView(frame: .zero)
#else
    let remoteVideoView = UIView(frame: .zero)
    let localVideoView = UIView(frame: .zero)
#endif

    private let repository = LiveRepository()
    private var currentSession: LiveSessionRecord?
    private var currentUser: AppSessionUser?
    private var currentChannelName = ""
    private var isCurrentUserHost = false

#if canImport(AgoraRtcKit)
    private var engine: AgoraRtcEngineKit?
    private var currentRemoteUid: UInt?
    private var isBroadcaster = false
#endif

    var primaryButtonTitle: String {
        isJoined ? "Leave Stream" : "Join Stream"
    }

    var shouldShowLocalPreview: Bool {
        isJoined && cameraEnabled && isBroadcaster
    }

    var isHost: Bool {
        isCurrentUserHost
    }

    var canSwitchCamera: Bool {
        isJoined && cameraEnabled && isBroadcaster
    }

    var micIcon: String {
        micEnabled ? "mic.fill" : "mic.slash.fill"
    }

    var micLabel: String {
        micEnabled ? "Mic On" : "Mic Off"
    }

    var cameraIcon: String {
        cameraEnabled ? "video.fill" : "video.slash.fill"
    }

    var cameraLabel: String {
        cameraEnabled ? "Cam On" : "Cam Off"
    }

    func configure(session: LiveSessionRecord, currentUser: AppSessionUser) {
        currentSession = session
        self.currentUser = currentUser
        let channel = (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        currentChannelName = channel
        let hostId = (session.hostId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isCurrentUserHost = hostId == currentUser.uid
        micEnabled = isCurrentUserHost
        cameraEnabled = isCurrentUserHost
        isEndingStream = false
#if canImport(AgoraRtcKit)
        isBroadcaster = isCurrentUserHost
#endif
        statusMessage = nil
        errorMessage = nil
    }

    func primaryButtonTapped() async {
        if isJoined {
            leaveChannel()
        } else {
            await joinChannel()
        }
    }

    func leaveChannel() {
#if canImport(AgoraRtcKit)
        if let engine {
            engine.muteLocalAudioStream(true)
            engine.muteLocalVideoStream(true)
            engine.stopPreview()
            engine.leaveChannel(nil)
        }
        AgoraRtcEngineKit.destroy()
        engine = nil
        currentRemoteUid = nil
        isBroadcaster = false
#endif
        isJoined = false
        isBusy = false
        isEndingStream = false
        micEnabled = false
        cameraEnabled = false
        if statusMessage != nil {
            statusMessage = "Disconnected from live room."
        }
    }

    private func joinChannel() async {
        guard !isBusy else { return }
        guard let user = currentUser else {
            errorMessage = "Missing current user for live room."
            return
        }
        let channel = currentChannelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channel.isEmpty else {
            errorMessage = "Live channel is missing."
            return
        }

#if !canImport(AgoraRtcKit)
        errorMessage = "Agora SDK is not linked. Add `AgoraRtcKit` Swift Package to enable in-room playback."
        return
#else
        isBusy = true
        errorMessage = nil
        statusMessage = "Requesting RTC token..."
        defer { isBusy = false }

        do {
            let sessionId = (currentSession?.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sessionId.isEmpty else {
                errorMessage = "Live session id is missing."
                return
            }
            let rtc = try await repository.getRtcCredentials(
                sessionId: sessionId,
                channelName: channel,
                uid: user.uid
            )
            let appId = resolveAgoraAppId(serverProvidedAppId: rtc.appId)
            guard !appId.isEmpty else {
                errorMessage = "Missing Agora App ID. Set `AGORA_APP_ID` in app target or include it in getAgoraRtcToken response."
                return
            }

            let engine = setupEngine(appId: appId)
            let shouldPublish = isCurrentUserHost || micEnabled || cameraEnabled
            let mediaRole: AgoraClientRole = shouldPublish ? .broadcaster : .audience
            engine.setClientRole(mediaRole)
            isBroadcaster = shouldPublish

            if cameraEnabled && shouldPublish {
                configureLocalVideo(engine: engine)
                engine.startPreview()
            } else {
                engine.stopPreview()
            }
            engine.muteLocalAudioStream(!micEnabled || !shouldPublish)
            engine.muteLocalVideoStream(!cameraEnabled || !shouldPublish)

            statusMessage = "Joining \(channel)..."
            let joinCode = engine.joinChannel(byToken: rtc.token, channelId: channel, info: nil, uid: 0) { [weak self] _, _, _ in
                Task { @MainActor in
                    self?.isJoined = true
                    self?.statusMessage = "Connected to \(channel)."
                }
            }

            guard joinCode == 0 else {
                throw NSError(
                    domain: "agora.join",
                    code: Int(joinCode),
                    userInfo: [NSLocalizedDescriptionKey: "Agora join failed with code \(joinCode)."]
                )
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            statusMessage = nil
            leaveChannel()
        }
#endif
    }

    func toggleMic() async {
#if !canImport(AgoraRtcKit)
        errorMessage = "Agora SDK is not linked."
        return
#else
        guard isCurrentUserHost else {
            errorMessage = "Only the host can enable microphone for this live stream."
            return
        }
        guard isJoined else {
            statusMessage = "Join stream first."
            return
        }
        guard let engine else { return }
        let next = !micEnabled
        micEnabled = next
        engine.muteLocalAudioStream(!next)

        statusMessage = next ? "Microphone unmuted." : "Microphone muted."
#endif
    }

    func toggleCamera() async {
#if !canImport(AgoraRtcKit)
        errorMessage = "Agora SDK is not linked."
        return
#else
        guard isCurrentUserHost else {
            errorMessage = "Only the host can enable camera for this live stream."
            return
        }
        guard isJoined else {
            statusMessage = "Join stream first."
            return
        }
        guard let engine else { return }
        let next = !cameraEnabled
        cameraEnabled = next
        if next {
            configureLocalVideo(engine: engine)
            engine.startPreview()
        } else {
            engine.stopPreview()
        }
        engine.muteLocalVideoStream(!next)

        statusMessage = next ? "Camera enabled." : "Camera disabled."
#endif
    }

    func switchCamera() {
#if canImport(AgoraRtcKit)
        guard canSwitchCamera else { return }
        guard let engine else { return }
        engine.switchCamera()
        statusMessage = "Camera switched."
#endif
    }

    func endStream() async {
        guard isCurrentUserHost else {
            leaveChannel()
            return
        }
        guard !isEndingStream else { return }
        guard let user = currentUser else {
            errorMessage = "Missing current user."
            return
        }
        let sessionId = (currentSession?.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else {
            errorMessage = "Live session id is missing."
            return
        }

        isEndingStream = true
        errorMessage = nil
        defer { isEndingStream = false }

        do {
            try await repository.endLiveSession(sessionId: sessionId, hostUid: user.uid)
            statusMessage = "Live stream ended."
            leaveChannel()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

#if canImport(AgoraRtcKit)
    private func setupEngine(appId: String) -> AgoraRtcEngineKit {
        if let engine {
            return engine
        }
        let created = AgoraRtcEngineKit.sharedEngine(withAppId: appId, delegate: self)
        created.setChannelProfile(.liveBroadcasting)
        created.enableVideo()
        created.enableAudio()
        remoteVideoView.backgroundColor = UIColor.black
        localVideoView.backgroundColor = UIColor.black
        engine = created
        return created
    }

    private func configureLocalVideo(engine: AgoraRtcEngineKit) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = 0
        canvas.view = localVideoView
        canvas.renderMode = .hidden
        engine.setupLocalVideo(canvas)
    }

    private func configureRemoteVideo(engine: AgoraRtcEngineKit, uid: UInt) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = uid
        canvas.view = remoteVideoView
        canvas.renderMode = .hidden
        engine.setupRemoteVideo(canvas)
        currentRemoteUid = uid
    }

    private func promoteToBroadcaster(using engine: AgoraRtcEngineKit) {
        let code = engine.setClientRole(.broadcaster)
        if code == 0 {
            isBroadcaster = true
        } else {
            errorMessage = "Unable to switch to broadcaster role (\(code))."
        }
    }

    private func demoteToAudience(using engine: AgoraRtcEngineKit) {
        engine.muteLocalAudioStream(true)
        engine.muteLocalVideoStream(true)
        engine.stopPreview()
        let code = engine.setClientRole(.audience)
        if code == 0 {
            isBroadcaster = false
            statusMessage = "Switched to audience mode."
        } else {
            errorMessage = "Unable to switch to audience role (\(code))."
        }
    }
#endif

    private func resolveAgoraAppId(serverProvidedAppId: String?) -> String {
        if let infoAppId = (Bundle.main.object(forInfoDictionaryKey: "AGORA_APP_ID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !infoAppId.isEmpty {
            return infoAppId
        }
        if let envAppId = ProcessInfo.processInfo.environment["AGORA_APP_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envAppId.isEmpty {
            return envAppId
        }
        if let serverProvidedAppId = serverProvidedAppId?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !serverProvidedAppId.isEmpty {
            return serverProvidedAppId
        }
        return ""
    }
}

#if canImport(AgoraRtcKit)
extension LiveAgoraRoomViewModel: AgoraRtcEngineDelegate {
    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinChannel channel: String, withUid uid: UInt, elapsed: Int) {
        Task { @MainActor in
            self.isJoined = true
            self.statusMessage = "Connected to \(channel)."
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinedOfUid uid: UInt, elapsed: Int) {
        Task { @MainActor in
            self.configureRemoteVideo(engine: engine, uid: uid)
            if !self.isCurrentUserHost {
                self.statusMessage = "Host joined. Live video is now playing."
            }
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didOfflineOfUid uid: UInt, reason: AgoraUserOfflineReason) {
        Task { @MainActor in
            if self.currentRemoteUid == uid {
                self.currentRemoteUid = nil
                self.statusMessage = "Host left. Waiting for stream..."
            }
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didOccurError errorCode: AgoraErrorCode) {
        Task { @MainActor in
            self.errorMessage = "Agora error: \(errorCode.rawValue)"
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didLeaveChannelWith stats: AgoraChannelStats) {
        Task { @MainActor in
            self.isJoined = false
        }
    }
}
#endif

@MainActor
private final class LiveRoomRealtimeViewModel: ObservableObject {
    @Published var likeCount = 0
    @Published var commentCount = 0
    @Published var comments: [LiveRoomCommentRecord] = []
    @Published var isLiked = false
    @Published var errorMessage: String?

    private let repository = LiveRepository()
    private var likesListener: ListenerRegistration?
    private var commentsListener: ListenerRegistration?
    private var sessionId = ""
    private var currentUserId = ""

    deinit {
        likesListener?.remove()
        commentsListener?.remove()
    }

    func connect(sessionId: String, currentUserId: String) {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanUserId.isEmpty else { return }

        let hasActiveObservers = likesListener != nil || commentsListener != nil
        if hasActiveObservers && self.sessionId == cleanSessionId && self.currentUserId == cleanUserId {
            return
        }

        disconnect()
        self.sessionId = cleanSessionId
        self.currentUserId = cleanUserId
        self.errorMessage = nil

        likesListener = repository.observeLiveLikes(
            sessionId: cleanSessionId,
            onUpdate: { [weak self] userIds in
                guard let self else { return }
                Task { @MainActor in
                    self.likeCount = userIds.count
                    self.isLiked = userIds.contains(cleanUserId)
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { @MainActor in
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )

        commentsListener = repository.observeLiveComments(
            sessionId: cleanSessionId,
            onUpdate: { [weak self] records in
                guard let self else { return }
                Task { @MainActor in
                    self.comments = records
                    self.commentCount = records.count
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { @MainActor in
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )
    }

    func disconnect() {
        likesListener?.remove()
        commentsListener?.remove()
        likesListener = nil
        commentsListener = nil
    }

    func toggleLike() {
        guard !sessionId.isEmpty else { return }
        guard !currentUserId.isEmpty else { return }

        let previousLiked = isLiked
        let previousCount = likeCount
        let targetLiked = !isLiked
        isLiked = targetLiked
        likeCount = max(0, likeCount + (targetLiked ? 1 : -1))
        errorMessage = nil

        Task {
            do {
                try await repository.setLiveLike(
                    sessionId: sessionId,
                    userId: currentUserId,
                    isLiked: targetLiked
                )
            } catch {
                await MainActor.run {
                    self.isLiked = previousLiked
                    self.likeCount = previousCount
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func sendComment(text: String, authorName: String) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard !sessionId.isEmpty else { return }
        guard !currentUserId.isEmpty else { return }

        errorMessage = nil
        Task {
            do {
                try await repository.postLiveComment(
                    sessionId: sessionId,
                    authorId: currentUserId,
                    authorName: authorName,
                    text: cleanText
                )
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }
}

private struct LiveRoomCommentsSheet: View {
    let comments: [LiveRoomCommentRecord]
    let onSend: (String) -> Void

    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if comments.isEmpty {
                        Text("No comments yet. Be the first to say something.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        ForEach(comments) { comment in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(comment.authorName)
                                        .font(.caption.weight(.semibold))
                                    Spacer(minLength: 0)
                                    Text((comment.createdAt ?? Date()).formatted(date: .omitted, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(comment.text)
                                    .font(.subheadline)
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                        }
                    }
                }
                .padding(14)
            }

            HStack(spacing: 8) {
                TextField("Add a comment...", text: $text, axis: .vertical)
                    .lineLimit(1...3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                Button("Send") {
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    onSend(clean)
                    text = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.thinMaterial)
        }
        .navigationTitle("Live Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }
}
