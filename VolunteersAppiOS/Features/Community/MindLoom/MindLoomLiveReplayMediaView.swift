import SwiftUI
import AVKit
import FirebaseFirestore

struct MindLoomLiveReplayMediaView: View {
    let sessionId: String
    let shouldPlay: Bool
    let likeBurst: MindLoomLikeBurst?
    let onDoubleTapLike: () -> Void
    let onOpenFullScreen: () -> Void

    @State private var resolvedURL: URL?
    @State private var isResolving = false
    @State private var errorMessage: String?

    private let liveRepository = LiveRepository()

    var body: some View {
        Group {
            if let resolvedURL {
                MindLoomInlineVideoPreview(
                    url: resolvedURL,
                    shouldPlay: shouldPlay,
                    likeBurst: likeBurst,
                    onDoubleTapLike: onDoubleTapLike,
                    onOpenFullScreen: onOpenFullScreen
                )
            } else {
                replayPlaceholder
            }
        }
        .task(id: shouldPlay) {
            guard shouldPlay, resolvedURL == nil, !isResolving else { return }
            await resolvePlaybackURL()
        }
    }

    private var replayPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.10, green: 0.11, blue: 0.14),
                    Color(red: 0.18, green: 0.20, blue: 0.25),
                    Color(red: 0.30, green: 0.18, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))

                if isResolving {
                    ProgressView()
                        .tint(.white)
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    Button("Retry") {
                        Task { await resolvePlaybackURL(force: true) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
                } else {
                    Text("Live replay")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    Button("Play Replay") {
                        Task { await resolvePlaybackURL(force: true) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.red.opacity(0.82)))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 430)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(count: 2, perform: onDoubleTapLike)
    }

    @MainActor
    private func resolvePlaybackURL(force: Bool = false) async {
        if isResolving { return }
        if resolvedURL != nil, !force { return }
        isResolving = true
        errorMessage = nil
        defer { isResolving = false }

        do {
            resolvedURL = try await liveRepository.createReplayAccessLink(
                sessionId: sessionId,
                purpose: .playback
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

struct MindLoomLiveSessionMediaView: View {
    private enum Presentation {
        case live
        case replay
        case processing
        case unavailable
    }

    let sessionId: String
    let title: String
    let shouldPlay: Bool
    let likeBurst: MindLoomLikeBurst?
    let onDoubleTapLike: () -> Void
    let onWatchLive: () -> Void
    let onOpenFullScreen: () -> Void

    @State private var presentation: Presentation = .live
    @State private var sessionListener: ListenerRegistration?
    private let liveRepository = LiveRepository()

    var body: some View {
        mediaContent
        .task(id: sessionId) {
            startObservingSession()
        }
        .onDisappear {
            sessionListener?.remove()
            sessionListener = nil
        }
    }

    @ViewBuilder
    private var mediaContent: some View {
        switch presentation {
        case .replay:
            MindLoomLiveReplayMediaView(
                sessionId: sessionId,
                shouldPlay: shouldPlay,
                likeBurst: likeBurst,
                onDoubleTapLike: onDoubleTapLike,
                onOpenFullScreen: onOpenFullScreen
            )
        case .live:
            MindLoomLiveSessionPromoView(
                title: title,
                onWatchLive: onWatchLive
            )
        case .processing:
            MindLoomLiveSessionPromoView(
                title: title.isEmpty ? "The replay is being prepared." : "Replay preparing: \(title)",
                badgeTitle: "REPLAY PROCESSING",
                badgeTint: .orange,
                actionTitle: "Preparing replay",
                actionSystemImage: "clock.arrow.circlepath",
                isActionEnabled: false,
                onWatchLive: onWatchLive
            )
        case .unavailable:
            MindLoomLiveSessionPromoView(
                title: title.isEmpty
                    ? "A replay is not available for this broadcast."
                    : "Replay unavailable: \(title)",
                badgeTitle: "REPLAY UNAVAILABLE",
                badgeTint: .secondary,
                actionTitle: "Replay unavailable",
                actionSystemImage: "video.slash",
                isActionEnabled: false,
                onWatchLive: onWatchLive
            )
        }
    }

    private func startObservingSession() {
        sessionListener?.remove()
        sessionListener = liveRepository.observeLiveSession(
            sessionId: sessionId,
            onUpdate: { session in
                DispatchQueue.main.async {
                    self.updatePresentation(for: session)
                }
            },
            onError: { _ in
                DispatchQueue.main.async {
                    self.presentation = .unavailable
                }
            }
        )
    }

    private func updatePresentation(for session: LiveSessionRecord?) {
        guard let session else {
            presentation = .unavailable
            return
        }

        let archiveStatus = (session.archiveStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let replayFile = (session.archivePrimaryFile ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if archiveStatus == "READY" && !replayFile.isEmpty {
            presentation = .replay
            return
        }

        let status = (session.status ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if ["live", "active", "started"].contains(status) {
            presentation = .live
        } else if ["starting", "recording", "processing"].contains(archiveStatus.lowercased()) {
            presentation = .processing
        } else {
            presentation = .unavailable
        }
    }
}

struct MindLoomLiveSessionPromoView: View {
    let title: String
    let badgeTitle: String
    let badgeTint: Color
    let actionTitle: String
    let actionSystemImage: String
    let isActionEnabled: Bool
    let onWatchLive: () -> Void

    init(
        title: String,
        badgeTitle: String = "LIVE NOW",
        badgeTint: Color = .red,
        actionTitle: String = "Watch Live",
        actionSystemImage: String = "dot.radiowaves.left.and.right",
        isActionEnabled: Bool = true,
        onWatchLive: @escaping () -> Void
    ) {
        self.title = title
        self.badgeTitle = badgeTitle
        self.badgeTint = badgeTint
        self.actionTitle = actionTitle
        self.actionSystemImage = actionSystemImage
        self.isActionEnabled = isActionEnabled
        self.onWatchLive = onWatchLive
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [
                    Color(red: 0.42, green: 0.08, blue: 0.10),
                    Color(red: 0.18, green: 0.05, blue: 0.12),
                    Color(red: 0.08, green: 0.08, blue: 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(badgeTint)
                        .frame(width: 10, height: 10)
                    Text(badgeTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.14)))

                Text(title.isEmpty ? "Join this live stream on MindLoom." : title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)

                Button(action: onWatchLive) {
                    Label(actionTitle, systemImage: actionSystemImage)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(badgeTint.opacity(0.92)))
                }
                .buttonStyle(.plain)
                .disabled(!isActionEnabled)
                .opacity(isActionEnabled ? 1 : 0.58)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 8)
    }
}
