import AVFoundation
import AVKit
import Combine
import FirebaseFirestore
import SwiftUI

struct LiveArchivePlaybackRoute: Identifiable {
    let id: String
    let session: LiveSessionRecord
    let url: URL
    /// Signed share link token that authorized this replay, so an expired media URL can be re-minted.
    let shareAccessToken: String?

    init(id: String, session: LiveSessionRecord, url: URL, shareAccessToken: String? = nil) {
        self.id = id
        self.session = session
        self.url = url
        self.shareAccessToken = shareAccessToken
    }

    var title: String {
        let clean = (session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Replay" : clean
    }
}

@MainActor
final class LiveReplayPlayerModel: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var state: LoadState = .loading
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0

    let player = AVPlayer()

    private var cancellables = Set<AnyCancellable>()
    private var timeObserver: Any?
    private var refreshURL: (() async throws -> URL)?
    private var didAutoRefresh = false

    func start(initialURL: URL, refreshURL: @escaping () async throws -> URL) {
        guard self.refreshURL == nil else { return }
        self.refreshURL = refreshURL
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        installTimeObserver()
        load(url: initialURL, resumeAt: 0)
    }

    func retry() {
        Task { await refreshAndReload() }
    }

    func stop() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        cancellables.removeAll()
        player.replaceCurrentItem(with: nil)
        // start() is guarded on refreshURL, so it must be cleared or a reappearing screen stays blank.
        refreshURL = nil
        didAutoRefresh = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func seek(to seconds: TimeInterval) {
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600))
    }

    private func installTimeObserver() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.currentTime = seconds }
                if let itemDuration = self.player.currentItem?.duration.seconds, itemDuration.isFinite {
                    self.duration = itemDuration
                }
            }
        }
    }

    private func load(url: URL, resumeAt seconds: TimeInterval) {
        cancellables.removeAll()
        state = .loading
        let item = AVPlayerItem(url: url)

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self else { return }
                switch status {
                case .readyToPlay:
                    self.state = .ready
                    // Each successful load earns another silent re-mint for the next expiry.
                    self.didAutoRefresh = false
                    if seconds > 0 { self.seek(to: seconds) }
                    self.player.play()
                case .failed:
                    self.handleFailure(item?.error)
                default:
                    break
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self?.handleFailure(error)
            }
            .store(in: &cancellables)

        player.replaceCurrentItem(with: item)
    }

    /// Signed replay URLs are short-lived; the first failure re-mints silently before showing an error.
    private func handleFailure(_ error: Error?) {
        if !didAutoRefresh {
            didAutoRefresh = true
            Task { await refreshAndReload() }
            return
        }
        let message = (error?.localizedDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        state = .failed(message.isEmpty ? "This replay couldn't be played." : message)
    }

    private func refreshAndReload() async {
        guard let refreshURL else { return }
        let resumeAt = currentTime
        state = .loading
        do {
            let freshURL = try await refreshURL()
            load(url: freshURL, resumeAt: resumeAt)
        } catch {
            state = .failed(AppErrorMapper.message(from: error))
        }
    }
}

private struct LiveReplayPlayerContainer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = true
        controller.videoGravity = .resizeAspect
        controller.view.backgroundColor = .black
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
    }
}

struct LiveReplayWatchView: View {
    let route: LiveArchivePlaybackRoute
    let currentUser: AppSessionUser

    @Environment(\.dismiss) private var dismiss
    @StateObject private var playerModel = LiveReplayPlayerModel()
    @State private var comments: [LiveRoomCommentRecord] = []
    @State private var chatUnavailable = false
    @State private var syncChatToPlayback = true
    @State private var isFollowingHost: Bool?
    @State private var isUpdatingFollow = false
    @State private var isPreparingShare = false
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var errorMessage: String?
    @State private var refreshedSession: LiveSessionRecord?

    private let liveRepository = LiveRepository()
    private let communityRepository = CommunityRepository()

    private var session: LiveSessionRecord { refreshedSession ?? route.session }

    private var sessionId: String {
        (route.session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hostUid: String {
        [session.hostId, session.hostUid]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }

    private var isHost: Bool {
        !hostUid.isEmpty && hostUid == currentUser.uid
    }

    private var hostName: String {
        let name = (session.hostName ?? session.hostUsername ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Host" : name
    }

    /// Chat timestamps are wall-clock; the recording starts when the cloud recorder joins.
    private var recordingStartedAt: Date? {
        (session.archiveStartedAt ?? session.startTime ?? session.createdAt)?.dateValue()
    }

    private var streamedLabel: String {
        guard let date = (session.endedAt ?? session.startTime ?? session.createdAt)?.dateValue() else {
            return "Streamed live"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Streamed \(formatter.localizedString(for: date, relativeTo: Date()))"
    }

    private var visibleComments: [LiveRoomCommentRecord] {
        guard syncChatToPlayback, let start = recordingStartedAt else { return comments }
        let cutoff = start.addingTimeInterval(playerModel.currentTime)
        return comments.filter { ($0.createdAt ?? .distantPast) <= cutoff }
    }

    private var canHostShareLink: Bool {
        isHost && session.resolvedReplayVisibility.allowsLinkSharing
    }

    private var canViewerShareLink: Bool {
        !isHost && session.resolvedReplayVisibility == .public
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                playerSection
                    .frame(width: proxy.size.width, height: proxy.size.width * 9 / 16)
                    .background(Color.black)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        detailsSection
                        actionChips
                        Divider()
                        chatReplaySection
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Close replay")
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            playerModel.start(initialURL: route.url) { [sessionId, shareToken = route.shareAccessToken] in
                try await LiveRepository().createReplayAccessLink(
                    sessionId: sessionId,
                    purpose: .playback,
                    shareAccessToken: shareToken
                )
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            playerModel.stop()
        }
        .task {
            guard !sessionId.isEmpty,
                  let fresh = try? await liveRepository.fetchLiveSession(sessionId: sessionId) else { return }
            refreshedSession = fresh
        }
        .task { await loadChatReplay() }
        .task { await loadFollowState() }
        .sheet(isPresented: $showShareSheet) {
            LiveReplayActivitySheet(items: shareItems)
        }
        .alert("Replay", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var playerSection: some View {
        ZStack {
            LiveReplayPlayerContainer(player: playerModel.player)

            switch playerModel.state {
            case .loading:
                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
            case .ready:
                EmptyView()
            case .failed(let message):
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.yellow)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("Try again") { playerModel.retry() }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.75))
            }
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(route.title)
                .font(.title3.weight(.bold))
                .lineLimit(3)

            Text("\(streamedLabel) · \(comments.count) chat messages")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                LiveChannelAvatar(name: hostName, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hostName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(session.resolvedReplayVisibility.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if !isHost, !hostUid.isEmpty, let isFollowingHost {
                    Button {
                        Task { await toggleFollow() }
                    } label: {
                        Text(isFollowingHost ? "Following" : "Follow")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .foregroundStyle(isFollowingHost ? Color.primary : Color(.systemBackground))
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isFollowingHost ? Color(.tertiarySystemFill) : Color.primary)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isUpdatingFollow)
                }
            }
        }
    }

    private var actionChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if canHostShareLink || canViewerShareLink {
                    chip(
                        title: isPreparingShare ? "Preparing…" : "Share",
                        systemImage: "arrowshape.turn.up.right.fill",
                        isDisabled: isPreparingShare
                    ) {
                        Task { await shareReplay() }
                    }
                } else if isHost {
                    chip(title: "Link sharing off", systemImage: "link.badge.plus", isDisabled: true) {}
                }

                chip(
                    title: syncChatToPlayback ? "Chat: synced" : "Chat: all",
                    systemImage: syncChatToPlayback ? "clock.arrow.circlepath" : "text.bubble"
                ) {
                    syncChatToPlayback.toggle()
                }

                if playerModel.duration > 0 {
                    chip(title: "Restart", systemImage: "backward.end.fill") {
                        playerModel.seek(to: 0)
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(
        title: String,
        systemImage: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule(style: .continuous).fill(Color(.tertiarySystemFill)))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1)
    }

    private var chatReplaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Chat replay")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("\(visibleComments.count) of \(comments.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if chatUnavailable {
                Text("Chat replay isn't available for this broadcast.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if visibleComments.isEmpty {
                Text(comments.isEmpty ? "No chat messages were sent during this stream." : "Messages appear as the replay reaches them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(visibleComments.suffix(150)) { comment in
                        chatRow(comment)
                    }
                }
            }
        }
    }

    private func chatRow(_ comment: LiveRoomCommentRecord) -> some View {
        let isHostComment = !hostUid.isEmpty && comment.authorId == hostUid
        return HStack(alignment: .top, spacing: 10) {
            LiveChannelAvatar(name: comment.authorName, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(comment.authorName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isHostComment ? Color.black : Color.secondary)
                        .padding(.horizontal, isHostComment ? 6 : 0)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isHostComment ? Color.yellow : Color.clear)
                        )
                    if let offset = playbackOffset(for: comment) {
                        Button(offset.label) { playerModel.seek(to: offset.seconds) }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .buttonStyle(.plain)
                    }
                }
                Text(comment.text)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func playbackOffset(for comment: LiveRoomCommentRecord) -> (seconds: TimeInterval, label: String)? {
        guard let start = recordingStartedAt, let created = comment.createdAt else { return nil }
        let seconds = created.timeIntervalSince(start)
        guard seconds >= 0 else { return nil }
        let total = Int(seconds)
        let label = total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
        return (seconds, label)
    }

    @MainActor
    private func loadChatReplay() async {
        guard !sessionId.isEmpty else { return }
        do {
            comments = try await liveRepository.fetchLiveComments(sessionId: sessionId)
        } catch {
            chatUnavailable = true
        }
    }

    @MainActor
    private func loadFollowState() async {
        guard !isHost, !hostUid.isEmpty else { return }
        isFollowingHost = (try? await communityRepository.isFollowing(currentUid: currentUser.uid, targetUid: hostUid)) ?? false
    }

    @MainActor
    private func toggleFollow() async {
        guard let current = isFollowingHost, !hostUid.isEmpty else { return }
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }
        do {
            try await communityRepository.setFollow(currentUid: currentUser.uid, targetUid: hostUid, follow: !current)
            isFollowingHost = !current
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareReplay() async {
        guard !sessionId.isEmpty else { return }
        isPreparingShare = true
        defer { isPreparingShare = false }
        do {
            let url: URL
            if isHost {
                url = try await liveRepository.createShareAccessLink(sessionId: sessionId, kind: .replay)
            } else {
                var components = URLComponents()
                components.scheme = "https"
                components.host = "softsolutionstech.com"
                components.path = "/live"
                components.queryItems = [
                    URLQueryItem(name: "sessionId", value: sessionId),
                    URLQueryItem(name: "hostId", value: hostUid)
                ]
                guard let canonical = components.url else { return }
                url = canonical
            }
            shareItems = ["\(hostName) streamed live: \(route.title)", url]
            showShareSheet = true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

private struct LiveReplayActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
