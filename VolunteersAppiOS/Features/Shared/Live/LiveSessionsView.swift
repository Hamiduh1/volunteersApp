import SwiftUI
import Combine
import UIKit
import AVKit
import FirebaseCore
import FirebaseFirestore
#if canImport(AgoraRtcKit)
import AgoraRtcKit
#endif

private enum LiveShareWebRoute {
    static let preferredHost = "softsolutionstech.com"
    static let trustedHosts: Set<String> = [
        "softsolutionstech.com",
        "www.softsolutionstech.com",
        "volunteersapp-968b2.web.app",
        "volunteersapp-968b2.firebaseapp.com",
    ]
}

private func isTrustedLiveShareURL(_ url: URL, sessionId: String, hostId: String) -> Bool {
    let host = (url.host ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let path = url.path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard LiveShareWebRoute.trustedHosts.contains(host), path == "/live" else {
        return false
    }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return false
    }
    let actualSessionId = components.queryItems?.first(where: { $0.name.lowercased() == "sessionid" })?.value?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let actualHostId = components.queryItems?.first(where: { $0.name.lowercased() == "hostid" })?.value?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let expectedSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
    let expectedHostId = hostId.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !expectedSessionId.isEmpty, !expectedHostId.isEmpty else {
        return !actualSessionId.isEmpty
    }
    return actualSessionId == expectedSessionId && actualHostId == expectedHostId
}

private func canonicalLiveShareURL(sessionId: String, hostId: String) -> URL {
    var components = URLComponents()
    components.scheme = "https"
    components.host = LiveShareWebRoute.preferredHost
    components.path = "/live"
    components.queryItems = [
        URLQueryItem(name: "sessionId", value: sessionId.isEmpty ? nil : sessionId),
        URLQueryItem(name: "hostId", value: hostId.isEmpty ? nil : hostId)
    ].compactMap { $0.value == nil ? nil : $0 }
    return components.url ?? URL(string: "https://\(LiveShareWebRoute.preferredHost)/live")!
}

private enum LiveArchiveDisplayState: String {
    case notConfigured = "NOT_CONFIGURED"
    case starting = "STARTING"
    case recording = "RECORDING"
    case processing = "PROCESSING"
    case ready = "READY"
    case failed = "FAILED"

    init?(rawStatus: String?) {
        let normalized = (rawStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard let state = LiveArchiveDisplayState(rawValue: normalized) else { return nil }
        self = state
    }

    var title: String {
        switch self {
        case .notConfigured: return "Replay Not Recorded"
        case .starting: return "Replay Starting"
        case .recording: return "Recording Replay"
        case .processing: return "Replay Processing"
        case .ready: return "Replay Ready"
        case .failed: return "Replay Failed"
        }
    }

    var compactTitle: String {
        switch self {
        case .notConfigured: return "No Rec"
        case .starting: return "Rec…"
        case .recording: return "Rec"
        case .processing: return "Saving"
        case .ready: return "Replay"
        case .failed: return "Rec Fail"
        }
    }

    var detail: String {
        switch self {
        case .notConfigured: return "This broadcast ended before replay recording was configured"
        case .starting: return "Recorder joining"
        case .recording: return "Saving replay"
        case .processing: return "Processing replay"
        case .ready: return "Replay ready"
        case .failed: return "Recording failed"
        }
    }

    var tint: Color {
        switch self {
        case .notConfigured: return .secondary
        case .starting: return .orange
        case .recording: return LivePalette.onAir
        case .processing: return .orange
        case .ready: return .green
        case .failed: return .red
        }
    }
}

private func humanizeLiveArchiveMessage(
    _ raw: String?,
    isHost: Bool,
    state: LiveArchiveDisplayState?
) -> String? {
    let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    let looksLikeServerConfigIssue = state == .notConfigured
        || lower.contains("missing or disabled")
        || lower.contains("agora_recording_enabled=false")
        || lower.contains("not ready yet")
        || lower.contains("not configured on the server")
        || lower.contains("currently disabled on the server")
    if looksLikeServerConfigIssue {
        return isHost ? "Replay isn’t enabled on the server yet. Live streaming still works." : nil
    }
    if lower.contains("agora_recording_customer")
        || lower.contains("storage_vendor")
        || lower.contains("storage_bucket") {
        return isHost ? "Replay needs Agora recording credentials on the server." : nil
    }
    guard !trimmed.isEmpty else { return nil }
    return trimmed
}

private func liveReplayIsReady(for session: LiveSessionRecord) -> Bool {
    session.isReplayArchiveReady
}

/// Never falls back to the viewer: a session without a host id must not make the viewer its owner.
private func resolvedLiveSessionHostUid(_ session: LiveSessionRecord) -> String {
    [session.hostId, session.hostUid]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty } ?? ""
}

private func hostAlignedLiveSession(_ session: LiveSessionRecord) -> LiveSessionRecord {
    var aligned = session
    let hostUid = resolvedLiveSessionHostUid(session)
    aligned.hostId = hostUid
    aligned.hostUid = hostUid
    if (aligned.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        let channel = (aligned.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !channel.isEmpty {
            aligned.id = channel
        }
    }
    return aligned
}

private func resolvedMindLoomSessionId(
    session: LiveSessionRecord,
    overrideSessionId: String? = nil
) -> String {
    let candidates = [
        overrideSessionId,
        session.id,
        session.agoraChannelName
    ]
    for candidate in candidates {
        let trimmed = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
    }
    return ""
}

/// App-wide view of live rooms on screen. The Agora engine is a process-wide singleton, so
/// presenting or tearing down one room affects any other room already open.
@MainActor
enum LiveRoomActivity {
    private(set) static var openRoomCount = 0
    private(set) static var hostedBroadcastSessionId: String?

    static var isRoomOpen: Bool { openRoomCount > 0 }
    static var isHostBroadcasting: Bool { hostedBroadcastSessionId != nil }

    static func roomDidAppear() {
        openRoomCount += 1
    }

    static func roomDidDisappear() {
        openRoomCount = max(0, openRoomCount - 1)
    }

    static func hostBroadcastDidStart(sessionId: String) {
        hostedBroadcastSessionId = sessionId
    }

    static func hostBroadcastDidStop(sessionId: String) {
        guard hostedBroadcastSessionId == sessionId else { return }
        hostedBroadcastSessionId = nil
    }
}

private struct LiveDeepLinksRoutedByShellKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set by home shells that already navigate to Live for pending live deep links, so nested
    /// screens don't push a second `LiveSessionsView` for the same request.
    var liveDeepLinksRoutedByShell: Bool {
        get { self[LiveDeepLinksRoutedByShellKey.self] }
        set { self[LiveDeepLinksRoutedByShellKey.self] = newValue }
    }
}

struct LiveSessionsView: View {
    let user: AppSessionUser
    /// Preselects an organizer event so the studio opens ready to stream to its accepted guests.
    let launchEvent: EventRecord?
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @StateObject private var viewModel = LiveSessionsViewModel()
    @State private var activeRoom: LiveRoomRoute?
    @State private var activeReplay: LiveArchivePlaybackRoute?
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var sharingLiveSessionKey: String?
    @State private var openingReplaySessionKey: String?
    @State private var sharingReplaySessionKey: String?
    @State private var postingReplaySessionKey: String?
    @State private var postingLiveToMindLoomSessionKey: String?
    @State private var showHostStudioExpanded = false
    @State private var showHostedBroadcastsExpanded = true
    @State private var showBroadcastPrecheck = false
    @State private var showHostCommunityTerms = false
    @State private var heroPulse = false
    @State private var lastKnownLiveCount = 0
    @State private var mindLoomActionToast: String?
    @State private var mindLoomActionToastToken = UUID()
    @State private var pendingBroadcastDeletion: LiveSessionRecord?
    @State private var pendingListVisibilityPrompt: LiveListVisibilityPromptContext?
    @State private var didApplyLaunchEvent = false

    private let liveRepository = LiveRepository()
    private let communityRepository = CommunityRepository()

    init(user: AppSessionUser, launchEvent: EventRecord? = nil) {
        self.user = user
        self.launchEvent = launchEvent
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    LiveModernSearchField(text: $viewModel.query)
                    LiveDiscoveryChipBar(
                        options: LiveSessionStatusFilter.allCases,
                        selection: viewModel.statusFilter,
                        title: { $0.title }
                    ) { filter in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.statusFilter = filter
                        }
                    }
                }

                if let status = viewModel.statusMessage, !status.isEmpty {
                    LiveModernCard {
                        Label(status, systemImage: "info.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if let tokenStatus = viewModel.tokenStatusMessage, !tokenStatus.isEmpty {
                    LiveModernCard {
                        Label(tokenStatus, systemImage: "checkmark.seal.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                #if DEBUG
                if !viewModel.tokenPreview.isEmpty {
                    LiveModernCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Last RTC Token (Debug)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(viewModel.tokenPreview)
                                .font(.caption)
                                .textSelection(.enabled)
                            Button("Clear Token") {
                                viewModel.clearTokenPreview()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                #endif

                if viewModel.canHostLive(user: user) {
                    goLiveBanner(scrollProxy: scrollProxy)
                    if showHostStudioExpanded {
                        hostStudioSection
                            .id(Self.hostStudioAnchor)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                discoveryShelves

                if viewModel.canHostLive(user: user) {
                    hostedBroadcastsSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        }
        .scrollIndicators(.hidden)
        .background(Color(.systemBackground).ignoresSafeArea())
        .navigationTitle("Live")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $activeRoom) { route in
            MindLoomLiveRoomView(
                session: route.session,
                currentUser: user,
                shareAccessToken: route.shareAccessToken
            )
        }
        .fullScreenCover(item: $activeReplay) { route in
            NavigationStack {
                LiveReplayWatchView(route: route, currentUser: user)
            }
        }
        .sheet(isPresented: $showShareSheet) {
            LiveSystemShareSheet(activityItems: shareItems)
        }
        .confirmationDialog(
            pendingListVisibilityPrompt?.prompt.title ?? "",
            isPresented: Binding(
                get: { pendingListVisibilityPrompt != nil },
                set: { if !$0 { pendingListVisibilityPrompt = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingListVisibilityPrompt
        ) { context in
            ForEach(context.prompt.options) { visibility in
                Button(context.prompt.buttonTitle(for: visibility)) {
                    Task { await applyListVisibilityAndContinue(visibility, context: context) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { context in
            Text(context.prompt.message(current: context.session.resolvedReplayVisibility))
        }
        .confirmationDialog(
            "Delete this broadcast?",
            isPresented: Binding(
                get: { pendingBroadcastDeletion != nil },
                set: { if !$0 { pendingBroadcastDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Broadcast", role: .destructive) {
                guard let session = pendingBroadcastDeletion else { return }
                pendingBroadcastDeletion = nil
                Task { await viewModel.deleteLiveSession(session: session, user: user) }
            }
            Button("Cancel", role: .cancel) {
                pendingBroadcastDeletion = nil
            }
        } message: {
            let title = (pendingBroadcastDeletion?.title ?? "this broadcast")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            Text("This permanently removes \(title.isEmpty ? "this broadcast" : title), its replay, live chat, audience data, and its MindLoom post.")
        }
        .sheet(isPresented: $showHostCommunityTerms, onDismiss: {
            showBroadcastPrecheck = CommunityTermsAcceptance.isAccepted(uid: user.uid)
        }) {
            CommunityTermsSheet {
                CommunityTermsAcceptance.accept(uid: user.uid)
            }
        }
        .sheet(isPresented: $showBroadcastPrecheck) {
            LiveBroadcastPrecheckSheet(
                onCancel: { showBroadcastPrecheck = false },
                onReady: {
                    showBroadcastPrecheck = false
                    guard !viewModel.isHostOperationInProgress else { return }
                    Task {
                        await viewModel.startLiveSession(user: user)
                        guard viewModel.errorMessage == nil,
                              let active = viewModel.activeHostedSession(for: user.uid) else {
                            return
                        }
                        activeRoom = LiveRoomRoute(
                            id: liveRoomRouteId(for: active),
                            session: active
                        )
                    }
                }
            )
        }
        .task {
            if !didApplyLaunchEvent, let launchEvent, viewModel.canLinkEvents(user: user) {
                didApplyLaunchEvent = true
                viewModel.linkHostEvent(launchEvent)
                showHostStudioExpanded = true
            }
            viewModel.startObserving(user: user)
            await viewModel.refresh(user: user)
            lastKnownLiveCount = viewModel.liveCount
            handlePendingDeepLinkIfNeeded()
            await viewModel.loadHostLinkableEvents(user: user)
        }
        .refreshable { await refreshLiveStudio() }
        .onReceive(deepLinkManager.$pendingRequest) { _ in
            handlePendingDeepLinkIfNeeded()
        }
        .onChange(of: viewModel.liveCount) { _, newValue in
            guard lastKnownLiveCount != 0 || newValue != 0 else { return }
            guard newValue != lastKnownLiveCount else { return }
            pulseHeroAndHaptics()
            lastKnownLiveCount = newValue
        }
        .onDisappear {
            viewModel.stopObserving()
        }
        .overlay(alignment: .top) {
            if let toast = mindLoomActionToast {
                LiveMindLoomSuccessToast(message: toast)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: mindLoomActionToast)
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    private static let hostStudioAnchor = "live-host-studio"

    private let streamGridColumns = [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)]

    @ViewBuilder
    private func goLiveBanner(scrollProxy: ScrollViewProxy) -> some View {
        let active = viewModel.activeHostedSession(for: user.uid)
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LivePalette.accent.opacity(0.14))
                    .frame(width: 44, height: 44)
                Image(systemName: active == nil ? "video.fill" : "dot.radiowaves.left.and.right")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(active == nil ? LivePalette.accent : LivePalette.onAir)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(active == nil ? "Go live" : "You're live")
                    .font(.headline.weight(.bold))
                Text(active.map { ($0.title ?? "Untitled stream") } ?? "Stream to your followers and community")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                if let active {
                    activeRoom = LiveRoomRoute(id: liveRoomRouteId(for: active), session: active)
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showHostStudioExpanded.toggle()
                    }
                    if showHostStudioExpanded {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 150_000_000)
                            withAnimation { scrollProxy.scrollTo(Self.hostStudioAnchor, anchor: .top) }
                        }
                    }
                }
            } label: {
                Text(active == nil ? (showHostStudioExpanded ? "Close" : "Create") : "Return")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule(style: .continuous).fill(LivePalette.accentGradient))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
    }

    @ViewBuilder
    private var discoveryShelves: some View {
        let live = viewModel.liveNowSessions
        let upcoming = viewModel.upcomingSessions
        let past = viewModel.pastStreamSessions

        if !viewModel.eventGuestSessions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                LiveShelfHeader(
                    title: "Your events are live",
                    systemImage: "ticket.fill",
                    tint: LivePalette.onAir,
                    trailing: nil
                )
                ForEach(viewModel.eventGuestSessions) { session in
                    eventGuestRow(session)
                }
            }
        }

        if viewModel.isLoading && viewModel.discoverSessions.isEmpty {
            LazyVGrid(columns: streamGridColumns, spacing: 20) {
                ForEach(0..<3, id: \.self) { _ in
                    LiveModernSkeletonCard()
                }
            }
        } else if viewModel.discoverSessions.isEmpty && viewModel.eventGuestSessions.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "play.tv")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(viewModel.query.isEmpty ? "No streams right now" : "No streams match \"\(viewModel.query)\"")
                    .font(.headline)
                Text(viewModel.canHostLive(user: user)
                     ? "Check back soon, or go live and be the first."
                     : "Live streams you can watch and your own replays will appear here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else {
            if !live.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    LiveShelfHeader(
                        title: "Live now",
                        systemImage: "dot.radiowaves.left.and.right",
                        tint: LivePalette.onAir,
                        trailing: live.count == 1 ? "1 stream" : "\(live.count) streams"
                    )
                    LazyVGrid(columns: streamGridColumns, spacing: 22) {
                        ForEach(live) { session in
                            streamCard(session)
                        }
                    }
                }
            }

            if !upcoming.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    LiveShelfHeader(title: "Upcoming", systemImage: "calendar", tint: LivePalette.teal)
                    LazyVGrid(columns: streamGridColumns, spacing: 22) {
                        ForEach(upcoming) { session in
                            streamCard(session)
                        }
                    }
                }
            }

            if !past.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    LiveShelfHeader(title: "Past live streams", systemImage: "clock.arrow.circlepath")
                    LazyVGrid(columns: streamGridColumns, spacing: 22) {
                        ForEach(past) { session in
                            streamCard(session)
                        }
                    }
                }
            }
        }
    }

    private func eventGuestRow(_ session: EventLiveSessionSummary) -> some View {
        Button {
            deepLinkManager.openLiveSession(sessionId: session.id, hostId: session.hostId)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(LivePalette.onAir))
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(session.hostName) · for registered guests")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Watch")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule(style: .continuous).fill(LivePalette.onAir))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Watch \(session.title), live for your event")
    }

    @ViewBuilder
    private func streamCard(_ session: LiveSessionRecord) -> some View {
        let isLive = viewModel.isLiveSession(session)
        let statusLower = (session.status ?? "").lowercased()
        let isUpcoming = !isLive && ["scheduled", "upcoming", "pending"].contains { statusLower.contains($0) }
        let replayReady = liveReplayIsReady(for: session)
        let canWatchReplay = !isLive && replayReady && viewModel.canViewReplay(session)
        let archiveState = LiveArchiveDisplayState(rawStatus: session.archiveStatus)
        let sessionKey = liveSessionActionKey(for: session)
        let isOpeningReplay = openingReplaySessionKey == sessionKey
        let title = (session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hostName = (session.hostName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = title.isEmpty ? "Untitled stream" : title
        let displayHost = hostName.isEmpty ? "Host" : hostName
        let startDate = (session.startTime ?? session.createdAt)?.dateValue()
        let endDate = (session.endedAt ?? session.archiveStoppedAt)?.dateValue()

        let metadata: String = {
            var parts = [displayHost]
            if isLive {
                if let watching = LiveStreamFormat.watchingLabel(viewModel.viewerCount(for: session)) {
                    parts.append(watching)
                }
                if let started = LiveStreamFormat.relative(startDate) {
                    parts.append("Started \(started)")
                }
            } else if isUpcoming {
                if let startDate {
                    parts.append("Scheduled for \(startDate.formatted(date: .abbreviated, time: .shortened))")
                }
            } else {
                if let streamed = LiveStreamFormat.relative(endDate ?? startDate) {
                    parts.append("Streamed \(streamed)")
                }
                if !replayReady, let archiveState {
                    parts.append(archiveState.title)
                }
            }
            return parts.joined(separator: " · ")
        }()

        LiveStreamCard(
            seed: sessionKey,
            title: displayTitle,
            hostName: displayHost,
            isLive: isLive,
            metadata: metadata,
            durationText: canWatchReplay ? LiveStreamFormat.duration(from: startDate, to: endDate) : nil,
            statusText: isUpcoming ? "UPCOMING" : (canWatchReplay ? "REPLAY" : archiveState?.title.uppercased()),
            onTap: { handleStreamCardTap(session, isLive: isLive, isUpcoming: isUpcoming, canWatchReplay: canWatchReplay) }
        ) {
            if isLive {
                Button {
                    openLiveRoom(for: session)
                } label: {
                    Label("Watch live", systemImage: "play.fill")
                }
                if session.resolvedViewAccessMode.isOpenToFeedAudience {
                    ShareLink(item: liveShareURL(for: session)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            } else if canWatchReplay {
                Button {
                    Task { await openReplay(for: session) }
                } label: {
                    Label("Watch replay", systemImage: "play.rectangle.fill")
                }
            }
            #if DEBUG
            Button {
                Task { await viewModel.requestToken(session: session, uid: user.uid) }
            } label: {
                Label("Request RTC token (debug)", systemImage: "key.fill")
            }
            #endif
        }
        .overlay {
            if isOpeningReplay {
                ProgressView()
                    .controlSize(.large)
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .disabled(isOpeningReplay)
    }

    private func handleStreamCardTap(
        _ session: LiveSessionRecord,
        isLive: Bool,
        isUpcoming: Bool,
        canWatchReplay: Bool
    ) {
        if isLive {
            openLiveRoom(for: session)
        } else if canWatchReplay {
            Task { await openReplay(for: session) }
        } else if isUpcoming {
            viewModel.statusMessage = "This stream hasn't started yet. It will appear under Live now when the host goes live."
        } else {
            let state = LiveArchiveDisplayState(rawStatus: session.archiveStatus)
            viewModel.statusMessage = humanizeLiveArchiveMessage(
                session.archiveError,
                isHost: false,
                state: state
            ) ?? state?.detail ?? "The replay for this stream isn't available."
        }
    }

    @ViewBuilder
    private var hostedBroadcastsSection: some View {
        LiveModernCard {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showHostedBroadcastsExpanded.toggle()
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your Broadcasts")
                                .font(.headline.weight(.bold))
                            Text(hostedBroadcastsSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: showHostedBroadcastsExpanded ? "chevron.up.circle.fill" : "chevron.down.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                if showHostedBroadcastsExpanded {
                    if viewModel.hostedSessions.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "video.badge.plus")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                            Text("No hosted streams yet")
                                .font(.subheadline.weight(.semibold))
                            Text("Go live to start your first broadcast. Ended streams with replays will appear here.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    } else {
                        Divider()

                        ForEach(viewModel.visibleHostedSessions) { session in
                            hostedBroadcastRow(session)
                        }

                        if viewModel.hasMoreHostedSessions {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.showMoreHostedSessions()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "ellipsis.circle.fill")
                                    Text("Show \(min(viewModel.remainingHostedSessionCount, LiveSessionsViewModel.hostedSessionsPageSize)) more")
                                    Spacer(minLength: 0)
                                    Text("\(viewModel.hostedSessions.count) total")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .tint(.indigo)
                        }
                    }
                }
            }
        }
    }

    private var hostedBroadcastsSummary: String {
        let hosted = viewModel.hostedSessions
        guard !hosted.isEmpty else {
            return "Your live and saved replays will show here."
        }
        let liveCount = hosted.filter { viewModel.isLiveSession($0) }.count
        let replayCount = hosted.filter { liveReplayIsReady(for: $0) }.count
        if liveCount > 0 {
            return "\(hosted.count) hosted · \(liveCount) live now · \(replayCount) replay ready"
        }
        return "\(hosted.count) hosted · \(replayCount) replay ready"
    }

    @ViewBuilder
    private func hostedBroadcastRow(_ session: LiveSessionRecord) -> some View {
        let isLive = viewModel.isLiveSession(session)
        let replayReady = liveReplayIsReady(for: session)
        let archiveState = LiveArchiveDisplayState(rawStatus: session.archiveStatus)
        let sessionKey = liveSessionActionKey(for: session)
        let isDeleting = viewModel.isDeleting(session)
        let isOpeningReplay = openingReplaySessionKey == sessionKey
        let isSharingReplay = sharingReplaySessionKey == sessionKey
        let isPostingReplay = postingReplaySessionKey == sessionKey
        let replayActionTitle = replayReady ? "Watch Replay" : "Preparing Replay"
        let replayActionHint = archiveState == .failed
            ? "Replay unavailable"
            : "Unlocks when replay is ready"

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                LiveHostAvatarBadge(
                    name: session.hostName ?? "You",
                    isLive: isLive
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title ?? "Untitled Session")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        LiveModernStatusPill(
                            title: (session.status ?? "unknown").uppercased(),
                            isLive: isLive
                        )
                        if let archiveState {
                            LiveModernChip(
                                title: archiveState.title,
                                systemImage: archiveState == .ready ? "play.circle.fill" : "externaldrive.fill",
                                tint: archiveState.tint
                            )
                        }
                    }
                    if let createdAt = session.createdAt?.dateValue() {
                        Text(createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 8
            ) {
                if isLive {
                    LiveStudioActionTile(
                        title: "Open Studio",
                        systemImage: "dot.radiowaves.left.and.right",
                        tint: LivePalette.onAir
                    ) {
                        activeRoom = LiveRoomRoute(
                            id: liveRoomRouteId(for: session),
                            session: session
                        )
                    }
                } else {
                    LiveStudioActionTile(
                        title: isOpeningReplay ? "Opening..." : replayActionTitle,
                        systemImage: "play.rectangle.fill",
                        tint: replayReady ? .green : .orange,
                        isLoading: isOpeningReplay,
                        isDisabled: !replayReady || isSharingReplay || isPostingReplay
                    ) {
                        Task { await openReplay(for: session) }
                    }
                }

                if isLive {
                    LiveStudioActionTile(
                        title: "Invite",
                        systemImage: "paperplane.fill",
                        tint: .blue
                    ) {
                        Task { await shareLive(for: session) }
                    }
                    LiveStudioActionTile(
                        title: postingLiveToMindLoomSessionKey == liveSessionActionKey(for: session)
                            ? "Sharing..."
                            : "Share to MindLoom",
                        systemImage: "sparkles",
                        tint: .indigo,
                        isLoading: postingLiveToMindLoomSessionKey == liveSessionActionKey(for: session)
                    ) {
                        Task { await shareLiveToMindLoom(for: session) }
                    }
                } else {
                    LiveStudioActionTile(
                        title: isSharingReplay ? "Preparing..." : (replayReady ? "Share Replay" : "Share When Ready"),
                        systemImage: "link",
                        tint: replayReady ? .blue : .orange,
                        isLoading: isSharingReplay,
                        isDisabled: !replayReady || isOpeningReplay || isPostingReplay
                    ) {
                        Task { await shareReplay(for: session) }
                    }
                    LiveStudioActionTile(
                        title: isPostingReplay
                            ? "Posting..."
                            : (replayReady ? "Post to MindLoom" : "Post When Ready"),
                        systemImage: "sparkles",
                        tint: replayReady ? .indigo : .orange,
                        isLoading: isPostingReplay,
                        isDisabled: !replayReady || isOpeningReplay || isSharingReplay
                    ) {
                        Task { await postReplayToMindLoom(for: session) }
                    }
                }

                if !isLive {
                    LiveStudioActionTile(
                        title: isDeleting ? "Deleting..." : "Delete",
                        systemImage: "trash",
                        tint: .red,
                        isLoading: isDeleting,
                        isDisabled: isDeleting
                    ) {
                        pendingBroadcastDeletion = session
                    }
                }
            }

            if !isLive, let archiveState, archiveState != .ready {
                Text(archiveState == .notConfigured
                     ? "This stream was not recorded. Set a valid private archive bucket, then start a new broadcast to create a replay."
                     : "\(archiveState.detail). \(replayActionHint).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var hostStudioSection: some View {
        LiveModernCard {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showHostStudioExpanded.toggle()
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Broadcast Studio")
                                .font(.headline.weight(.bold))
                            Text(liveStudioSupportSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: showHostStudioExpanded ? "chevron.up.circle.fill" : "chevron.down.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                if showHostStudioExpanded {
                    Divider()

                    TextField("Stream title", text: $viewModel.hostSessionTitle)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.tertiarySystemGroupedBackground))
                        )

                    VStack(alignment: .leading, spacing: 10) {
                        if viewModel.canLinkEvents(user: user) {
                            hostEventLinkPicker
                        }

                        Picker("Who can watch?", selection: $viewModel.hostViewAccessMode) {
                            ForEach(viewModel.availableHostViewAccessModes) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        Text(viewModel.hostViewAccessMode.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Picker("Who can go on stage?", selection: $viewModel.hostStageAccessMode) {
                            ForEach(viewModel.availableHostStageAccessModes) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        Text(viewModel.hostStageAccessMode.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if viewModel.hostViewAccessMode == .inviteOnly {
                            Text("Invite Only works with host-approved entry, so viewers need a stage request path to get into the room.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Picker("Replay access after live", selection: $viewModel.hostReplayVisibility) {
                            Text(LiveReplayVisibility.ownerOnly.title).tag(LiveReplayVisibility.ownerOnly)
                            Text(LiveReplayVisibility.sharedLink.title).tag(LiveReplayVisibility.sharedLink)
                            Text(LiveReplayVisibility.followersOnly.title).tag(LiveReplayVisibility.followersOnly)
                            Text(LiveReplayVisibility.public.title).tag(LiveReplayVisibility.public)
                        }
                        .pickerStyle(.menu)
                        Text(viewModel.hostReplayVisibility.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if viewModel.hostViewAccessMode.isOpenToFeedAudience {
                            Toggle("Notify followers when live starts", isOn: $viewModel.hostNotifyFollowers)
                                .font(.subheadline)
                        }
                        if viewModel.hostLinkedEvent != nil {
                            Label("Accepted guests of this event get a push when you go live.", systemImage: "bell.badge.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: viewModel.hostViewAccessMode) { _, newMode in
                        viewModel.hostReplayVisibility = LiveReplayVisibility.defaultValue(for: newMode)
                        guard !viewModel.availableHostStageAccessModes.contains(viewModel.hostStageAccessMode) else { return }
                        viewModel.hostStageAccessMode = .requestToJoin
                    }

                    if let active = viewModel.activeHostedSession(for: user.uid) {
                        HStack(spacing: 8) {
                            LiveModernChip(title: "You are live", systemImage: "dot.radiowaves.left.and.right", tint: LivePalette.onAir)
                            Text(active.title ?? "Untitled Session")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }
                        LiveModernPrimaryButton(
                            title: "End Stream",
                            systemImage: "stop.fill",
                            tint: .red,
                            isLoading: viewModel.isHostOperationInProgress
                        ) {
                            Task { await viewModel.endLiveSession(session: active, user: user) }
                        }
                    } else {
                        LiveModernPrimaryButton(
                            title: "Go Live",
                            systemImage: "video.fill",
                            tint: LivePalette.accent,
                            isLoading: viewModel.isHostOperationInProgress
                        ) {
                            if CommunityTermsAcceptance.isAccepted(uid: user.uid) {
                                showBroadcastPrecheck = true
                            } else {
                                showHostCommunityTerms = true
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var hostEventLinkPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Stream for an event", selection: Binding(
                    get: { viewModel.hostLinkedEventId },
                    set: { newValue in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if newValue.isEmpty {
                                viewModel.unlinkHostEvent()
                            } else {
                                viewModel.linkHostEvent(id: newValue)
                            }
                        }
                    }
                )) {
                    Text("No event (standalone)").tag("")
                    ForEach(viewModel.hostLinkableEvents, id: \.id) { event in
                        Text(hostEventPickerLabel(event)).tag(event.id ?? "")
                    }
                }
                .pickerStyle(.menu)
                if viewModel.isLoadingHostLinkableEvents {
                    ProgressView().controlSize(.small)
                }
            }

            if let event = viewModel.hostLinkedEvent {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.headline)
                        .foregroundStyle(LivePalette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.title ?? "Untitled Event")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Text(hostLinkedEventDetail(event))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LivePalette.accent.opacity(0.08))
                )
            } else if !viewModel.isLoadingHostLinkableEvents && viewModel.hostLinkableEvents.isEmpty {
                Text("Create an event to stream privately to its accepted guests.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func hostEventPickerLabel(_ event: EventRecord) -> String {
        let title = (event.title ?? "Untitled Event").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let date = event.eventDateTime?.dateValue() else { return title }
        return "\(title) · \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    private func hostLinkedEventDetail(_ event: EventRecord) -> String {
        var parts: [String] = []
        if let date = event.eventDateTime?.dateValue() {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        if let place = (event.locationName ?? event.locationAddress)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !place.isEmpty {
            parts.append(place)
        }
        parts.append(viewModel.hostViewAccessMode == .acceptedEventVolunteers
                     ? "Only accepted guests can watch"
                     : "Linked to this event")
        return parts.joined(separator: " · ")
    }

    private var liveStudioSupportSummary: String {
        switch user.role {
        case .organizer:
            return "Stream to everyone, or link one of your events so only its accepted guests can watch and join the stage."
        case .employer:
            return "Employer streams can be used for hiring updates, candidate Q&A, and live company sessions."
        case .volunteer:
            return "Volunteer streams can be used for community updates, collaborations, and live room participation."
        case .user:
            return "MindLoom and community users can go live, invite an audience, and share saved replays."
        default:
            return "Live Studio is ready for hosting, guest invites, and saved replays."
        }
    }

    private func liveShareURL(for session: LiveSessionRecord) -> URL {
        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return canonicalLiveShareURL(sessionId: sessionId, hostId: hostId)
    }

    private func liveSessionActionKey(for session: LiveSessionRecord) -> String {
        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !sessionId.isEmpty { return sessionId }
        let channel = (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !channel.isEmpty { return channel }
        return liveRoomRouteId(for: session)
    }

    @MainActor
    private func refreshLiveStudio() async {
        await viewModel.refresh(user: user)
        pulseHeroAndHaptics()
        lastKnownLiveCount = viewModel.liveCount
    }

    @MainActor
    private func pulseHeroAndHaptics() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()

        heroPulse = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            heroPulse = false
        }
    }

    @MainActor
    private func replayPlaybackRoute(
        for session: LiveSessionRecord,
        routeId: String,
        shareAccessToken: String? = nil
    ) async throws -> LiveArchivePlaybackRoute {
        // A replay share token is validated server-side; the session doc may not be readable for that viewer.
        let hasShareToken = !(shareAccessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasShareToken || liveReplayIsReady(for: session) else {
            throw LiveRepositoryError.functionsFailure("Replay playback is not ready yet.")
        }

        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else {
            throw LiveRepositoryError.missingSessionId
        }

        let signedReplayUrl = try await liveRepository.createReplayAccessLink(
            sessionId: sessionId,
            purpose: .playback,
            shareAccessToken: shareAccessToken
        )

        return LiveArchivePlaybackRoute(
            id: routeId,
            session: session,
            url: signedReplayUrl,
            shareAccessToken: shareAccessToken
        )
    }

    @MainActor
    private func openReplay(for session: LiveSessionRecord) async {
        let sessionKey = liveSessionActionKey(for: session)
        openingReplaySessionKey = sessionKey
        defer { openingReplaySessionKey = nil }

        do {
            activeReplay = try await replayPlaybackRoute(
                for: session,
                routeId: "\(session.id ?? liveRoomRouteId(for: session))-replay"
            )
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareLive(for session: LiveSessionRecord) async {
        let sessionKey = liveSessionActionKey(for: session)
        sharingLiveSessionKey = sessionKey
        defer { sharingLiveSessionKey = nil }

        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else {
            viewModel.errorMessage = LiveRepositoryError.missingSessionId.localizedDescription
            return
        }

        do {
            let signedShareURL = try await liveRepository.createShareAccessLink(
                sessionId: sessionId,
                kind: .live
            )
            let cleanTitle = (session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanHost = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
            shareItems = [
                "\(cleanHost) is live now: \(cleanTitle)",
                signedShareURL,
            ]
            showShareSheet = true
            viewModel.statusMessage = "Audience link is ready. Viewers can open it in the app or continue on the web."
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareReplay(for session: LiveSessionRecord) async {
        guard session.resolvedReplayVisibility.allowsLinkSharing else {
            pendingListVisibilityPrompt = LiveListVisibilityPromptContext(prompt: .shareLink, session: session)
            return
        }
        let sessionKey = liveSessionActionKey(for: session)
        sharingReplaySessionKey = sessionKey
        defer { sharingReplaySessionKey = nil }

        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else {
            viewModel.errorMessage = LiveRepositoryError.missingSessionId.localizedDescription
            return
        }

        do {
            let signedReplayUrl = try await liveRepository.createShareAccessLink(
                sessionId: sessionId,
                kind: .replay
            )
            let cleanTitle = (session.title ?? "Replay").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanHost = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
            shareItems = [
                "\(cleanHost) shared a live replay: \(cleanTitle)",
                signedReplayUrl,
            ]
            showShareSheet = true
            viewModel.statusMessage = "Replay link is ready. Viewers can open it in the app or watch it on the web."
            viewModel.errorMessage = nil
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func postReplayToMindLoom(for session: LiveSessionRecord) async {
        guard postingReplaySessionKey == nil else { return }
        guard session.resolvedReplayVisibility.isWatchableFromMindLoom else {
            pendingListVisibilityPrompt = LiveListVisibilityPromptContext(prompt: .mindLoom, session: session)
            return
        }
        let sessionKey = liveSessionActionKey(for: session)
        postingReplaySessionKey = sessionKey
        defer { postingReplaySessionKey = nil }

        guard liveReplayIsReady(for: session) else {
            viewModel.errorMessage = "Replay playback is not ready yet."
            return
        }

        let sessionId = resolvedMindLoomSessionId(session: session)
        guard !sessionId.isEmpty else {
            viewModel.errorMessage = "Live replay session id is missing."
            return
        }

        do {
            let alignedSession = hostAlignedLiveSession(session)
            _ = try await communityRepository.createMindLoomReplayPost(
                user: user,
                session: alignedSession,
                sessionId: sessionId
            )
            viewModel.statusMessage = "Posted to MindLoom."
            viewModel.errorMessage = nil
            showMindLoomActionToast("Posted to MindLoom.")
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareLiveToMindLoom(for session: LiveSessionRecord) async {
        guard postingLiveToMindLoomSessionKey == nil else { return }
        let sessionKey = liveSessionActionKey(for: session)
        postingLiveToMindLoomSessionKey = sessionKey
        defer { postingLiveToMindLoomSessionKey = nil }

        guard viewModel.isLiveSession(session) else {
            viewModel.errorMessage = "Share to MindLoom is only available while the stream is live."
            return
        }
        guard viewModel.isHostedByCurrentUser(session) else {
            viewModel.errorMessage = "Only the broadcaster can share this stream to MindLoom."
            return
        }

        let sessionId = resolvedMindLoomSessionId(session: session)
        guard !sessionId.isEmpty else {
            viewModel.errorMessage = "Live session id is missing."
            return
        }

        do {
            let alignedSession = hostAlignedLiveSession(session)
            _ = try await communityRepository.createMindLoomLiveSessionPost(
                user: user,
                session: alignedSession,
                sessionId: sessionId
            )
            viewModel.statusMessage = "Shared to MindLoom."
            viewModel.errorMessage = nil
            showMindLoomActionToast("Shared to MindLoom.")
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func showMindLoomActionToast(_ message: String) {
        mindLoomActionToast = message
        let token = UUID()
        mindLoomActionToastToken = token
        Task {
            try? await Task.sleep(for: .seconds(3))
            await MainActor.run {
                guard mindLoomActionToastToken == token else { return }
                mindLoomActionToast = nil
            }
        }
    }

    @MainActor
    private func applyListVisibilityAndContinue(
        _ visibility: LiveReplayVisibility,
        context: LiveListVisibilityPromptContext
    ) async {
        pendingListVisibilityPrompt = nil
        let sessionId = (context.session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else { return }
        do {
            try await liveRepository.setReplayVisibility(
                sessionId: sessionId,
                hostUid: user.uid,
                visibility: visibility
            )
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
            return
        }
        var updated = context.session
        updated.replayVisibility = visibility.rawValue
        switch context.prompt {
        case .shareLink:
            await shareReplay(for: updated)
        case .mindLoom:
            await postReplayToMindLoom(for: updated)
        }
        await viewModel.refresh(user: user)
    }

    @MainActor
    private func openLiveRoom(for session: LiveSessionRecord) {
        guard viewModel.isLiveSession(session) else {
            viewModel.statusMessage = "This live session is no longer active."
            return
        }
        guard viewModel.canWatchLiveSession(session) else {
            viewModel.errorMessage = "You do not have access to watch this live session."
            return
        }
        activeRoom = LiveRoomRoute(
            id: liveRoomRouteId(for: session),
            session: session
        )
    }

    private func handlePendingDeepLinkIfNeeded() {
        guard let request = deepLinkManager.pendingRequest else { return }
        guard case let .liveSession(sessionId, hostId, accessToken) = request.destination else { return }
        guard deepLinkManager.claim(requestId: request.id) else { return }
        Task {
            await openLiveSessionFromDeepLink(
                sessionId: sessionId,
                hostId: hostId,
                accessToken: accessToken,
                requestId: request.id
            )
        }
    }

    /// Swapping rooms tears down the shared Agora engine, which would drop a host's broadcast.
    @MainActor
    private func canReplacePresentedRoom(with sessionId: String) -> Bool {
        if let hostedSessionId = LiveRoomActivity.hostedBroadcastSessionId {
            if hostedSessionId != sessionId {
                viewModel.statusMessage = "End your broadcast before opening another stream."
            }
            return false
        }
        if LiveRoomActivity.isRoomOpen && activeRoom == nil {
            viewModel.statusMessage = "Close the current stream before opening another."
            return false
        }
        return true
    }

    @MainActor
    private func dismissPresentedRoomIfNeeded(for sessionId: String, presentingReplay: Bool = false) async -> Bool {
        guard canReplacePresentedRoom(with: sessionId) else { return false }
        var didDismiss = false
        if let current = activeRoom {
            if !presentingReplay && resolvedMindLoomSessionId(session: current.session) == sessionId {
                return false
            }
            activeRoom = nil
            didDismiss = true
        }
        if activeReplay != nil {
            activeReplay = nil
            didDismiss = true
        }
        if didDismiss {
            // Let the old room's onDisappear leave the channel before the new room joins.
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        return true
    }

    @MainActor
    private func openLiveSessionFromDeepLink(
        sessionId: String,
        hostId: String?,
        accessToken: String?,
        requestId: UUID
    ) async {
        func finish() {
            deepLinkManager.consume(requestId: requestId)
        }

        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            finish()
            return
        }

        guard canReplacePresentedRoom(with: cleanSessionId) else {
            finish()
            return
        }

        await viewModel.refresh(user: user)

        let cleanAccessToken = (accessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var shareResolution: LiveShareAccessResolution?
        if !cleanAccessToken.isEmpty {
            do {
                let resolution = try await liveRepository.resolveShareAccessToken(cleanAccessToken)
                guard resolution.sessionId == cleanSessionId else {
                    viewModel.errorMessage = "This live link does not match the session."
                    finish()
                    return
                }
                shareResolution = resolution
            } catch {
                // An expired or revoked link falls back to the viewer's normal access below.
                shareResolution = nil
            }
        }

        var hasLiveInvite = false
        if let shareResolution, shareResolution.resolvedState == .live {
            do {
                try await liveRepository.grantShareViewerAccess(
                    sessionId: cleanSessionId,
                    shareAccessToken: cleanAccessToken
                )
                hasLiveInvite = true
            } catch {
                viewModel.errorMessage = AppErrorMapper.message(from: error)
                finish()
                return
            }
        }
        let hasReplayLink = shareResolution?.resolvedState == .replay

        let fetchedSession = (try? await liveRepository.fetchLiveSession(sessionId: cleanSessionId)) ?? nil
        let cachedSession = viewModel.sessions.first {
            (($0.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) == cleanSessionId
        }
        let resolvedSession: LiveSessionRecord? = fetchedSession
            ?? cachedSession
            ?? ((hasLiveInvite || hasReplayLink) ? shareResolution.map {
                liveSessionFromShareResolution($0, sessionId: cleanSessionId)
            } : nil)

        guard let resolvedSession else {
            viewModel.errorMessage = shareResolution?.message
                ?? "This live session could not be found, or you don't have access to it."
            finish()
            return
        }

        let sessionHostId = resolvedLiveSessionHostUid(resolvedSession)
        let linkHostIds = [hostId, shareResolution?.hostId]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if sessionHostId.isEmpty || linkHostIds.contains(where: { $0 != sessionHostId }) {
            viewModel.errorMessage = "This live link does not match the broadcaster for this session."
            finish()
            return
        }

        if viewModel.isLiveSession(resolvedSession) {
            if resolvedSession.resolvedViewAccessMode == .acceptedEventVolunteers {
                _ = await viewModel.verifyEventGuestAccess(for: resolvedSession)
            } else if !hasLiveInvite {
                _ = await viewModel.verifyInvitedViewerAccess(for: resolvedSession)
            }
            guard viewModel.canWatchLiveSession(resolvedSession, hasValidatedShareToken: hasLiveInvite) else {
                viewModel.errorMessage = "You do not have access to this live session."
                finish()
                return
            }
            guard await dismissPresentedRoomIfNeeded(for: cleanSessionId) else {
                finish()
                return
            }
            activeRoom = LiveRoomRoute(
                id: liveRoomRouteId(for: resolvedSession),
                session: resolvedSession,
                shareAccessToken: hasLiveInvite ? cleanAccessToken : nil
            )
            finish()
            return
        }

        let canOpenReplay = hasReplayLink
            || (liveReplayIsReady(for: resolvedSession) && viewModel.canViewReplay(resolvedSession))
        if canOpenReplay {
            guard await dismissPresentedRoomIfNeeded(for: cleanSessionId, presentingReplay: true) else {
                finish()
                return
            }
            do {
                activeReplay = try await replayPlaybackRoute(
                    for: resolvedSession,
                    routeId: "\(cleanSessionId)-deep-link-replay",
                    shareAccessToken: hasReplayLink ? cleanAccessToken : nil
                )
            } catch {
                viewModel.errorMessage = AppErrorMapper.message(from: error)
            }
            finish()
            return
        }

        switch shareResolution?.resolvedState {
        case .processing:
            viewModel.statusMessage = "The replay is still processing. Try the link again in a few minutes."
        case .restricted:
            viewModel.statusMessage = shareResolution?.message ?? "The host has turned off link access to this replay."
        default:
            viewModel.statusMessage = shareResolution?.replayAvailable == true
                ? "This live stream has ended. Open the broadcaster's replay from Live."
                : "This live stream has ended."
        }
        finish()
    }

    private func liveSessionFromShareResolution(
        _ resolution: LiveShareAccessResolution,
        sessionId: String
    ) -> LiveSessionRecord {
        var record = LiveSessionRecord()
        record.id = sessionId
        record.hostId = resolution.hostId
        record.hostUid = resolution.hostId
        record.hostName = resolution.hostName
        record.title = resolution.title
        switch resolution.resolvedState {
        case .live:
            record.status = "LIVE"
            record.agoraChannelName = resolution.channelName
        case .replay:
            record.status = "ENDED"
            record.archiveStatus = "READY"
            record.replayVisibility = LiveReplayVisibility.sharedLink.rawValue
        default:
            record.status = "ENDED"
        }
        return record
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

private struct LiveListVisibilityPromptContext: Identifiable {
    let prompt: LiveReplayVisibilityPrompt
    let session: LiveSessionRecord

    var id: String { "\(prompt.rawValue)-\(session.id ?? "")" }
}

private enum LiveReplayVisibilityPrompt: String, Identifiable {
    case shareLink
    case mindLoom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shareLink: return "Turn on replay link sharing?"
        case .mindLoom: return "Make the replay viewable on MindLoom?"
        }
    }

    var options: [LiveReplayVisibility] {
        switch self {
        case .shareLink: return [.sharedLink, .public]
        case .mindLoom: return [.public, .followersOnly]
        }
    }

    func buttonTitle(for visibility: LiveReplayVisibility) -> String {
        switch visibility {
        case .sharedLink: return "Anyone with the link"
        case .public: return "Public"
        case .followersOnly: return "Followers only"
        case .ownerOnly: return "Only me"
        }
    }

    func message(current: LiveReplayVisibility) -> String {
        switch self {
        case .shareLink:
            return "Your replay is set to \(current.title). Replay links only open while link sharing is on."
        case .mindLoom:
            return "Your replay is set to \(current.title), so MindLoom viewers couldn't play it."
        }
    }
}

private struct LiveRoomRoute: Identifiable {
    let id: String
    let session: LiveSessionRecord
    let shareAccessToken: String?

    init(id: String, session: LiveSessionRecord, shareAccessToken: String? = nil) {
        self.id = id
        self.session = session
        self.shareAccessToken = shareAccessToken
    }
}

private struct LiveSystemShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {
        // No incremental updates needed; the sheet is recreated whenever new items are shared.
    }
}

private struct MindLoomLiveRoomView: View {
    let session: LiveSessionRecord
    let currentUser: AppSessionUser
    let shareAccessToken: String?

    init(
        session: LiveSessionRecord,
        currentUser: AppSessionUser,
        shareAccessToken: String? = nil
    ) {
        self.session = session
        self.currentUser = currentUser
        self.shareAccessToken = shareAccessToken
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var liveRoomViewModel = LiveRoomRealtimeViewModel()
    @StateObject private var agoraViewModel = LiveAgoraRoomViewModel()
    @State private var showComments = false
    @State private var showTools = false
    @State private var activeReplay: LiveArchivePlaybackRoute?
    @State private var pulseLiveBadge = false
    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []
    @State private var showImmersiveChrome = true
    @State private var isSharingLive = false
    @State private var isResolvingReplay = false
    @State private var isSharingReplay = false
    @State private var isPostingReplayToMindLoom = false
    @State private var isPostingLiveToMindLoom = false
    @State private var didAttemptAutoJoinRoom = false
    @State private var connectTask: Task<Void, Never>?
    @State private var showEndStreamConfirmation = false
    @State private var mindLoomActionToast: String?
    @State private var mindLoomActionToastToken = UUID()
    @State private var isFullScreenRequested = false
    @State private var isFollowingHost: Bool?
    @State private var isUpdatingFollow = false
    @State private var isChatComposerFocused = false
    @State private var showFullScreenChat = true
    @State private var pendingReplayVisibilityPrompt: LiveReplayVisibilityPrompt?
    @State private var isRegisteredAsOpenRoom = false
    @State private var pendingSafetyAction: LiveRoomSafetyAction?
    @State private var liveReportTarget: ContentReportTarget?
    @State private var confirmBlockHost = false
    @State private var blockedUserIds: Set<String> = []
    @State private var showCommunityTerms = false

    private let liveRepository = LiveRepository()
    private let communityRepository = CommunityRepository()

    private var visibleLiveComments: [LiveRoomCommentRecord] {
        guard !blockedUserIds.isEmpty else { return liveRoomViewModel.comments }
        return liveRoomViewModel.comments.filter { !blockedUserIds.contains($0.authorId) }
    }

    private func submitLiveReport(
        target: ContentReportTarget,
        reason: ContentReportReason,
        details: String,
        alsoBlock: Bool
    ) async -> Bool {
        do {
            try await ContentSafetyActions.submitReport(target: target, reporter: currentUser, reason: reason, details: details)
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
            return false
        }
        if alsoBlock {
            await blockLiveUser(
                userId: target.reportedUid,
                name: target.reportedName,
                leaveRoom: target.reportedUid == sessionHostUid
            )
        }
        showMindLoomActionToast("Thanks for reporting. We review reports within 24 hours.")
        return true
    }

    private func blockLiveUser(userId: String, name: String, leaveRoom: Bool) async {
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUserId.isEmpty, cleanUserId != currentUser.uid else { return }
        do {
            try await ContentSafetyActions.block(
                blocker: currentUser,
                blockedUid: cleanUserId,
                blockedName: name,
                profileImageUrl: nil
            )
            blockedUserIds.insert(cleanUserId)
            if leaveRoom {
                dismiss()
            }
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func sendLiveComment(_ text: String) {
        guard CommunityTermsAcceptance.isAccepted(uid: currentUser.uid) else {
            showCommunityTerms = true
            return
        }
        liveRoomViewModel.sendComment(text: text)
    }

    private func deleteLiveComment(_ comment: LiveRoomCommentRecord) async {
        guard !resolvedSessionId.isEmpty else { return }
        do {
            try await liveRepository.deleteLiveComment(sessionId: resolvedSessionId, commentId: comment.id)
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private var usesViewerWatchLayout: Bool {
        !isCurrentUserSessionHost && !agoraViewModel.isHost && !agoraViewModel.isStageParticipant
    }

    private var chromeAutoHideKey: String {
        "\(showImmersiveChrome)-\(agoraViewModel.isJoined)-\(usesViewerWatchLayout)"
    }

    private var displaySessionTitle: String {
        let title = (session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Live Session" : title
    }

    private var displayHostName: String {
        let name = (session.hostName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Host" : name
    }

    private var sessionHostUid: String {
        resolvedLiveSessionHostUid(session)
    }

    private var isCurrentUserSessionHost: Bool {
        !sessionHostUid.isEmpty && sessionHostUid == currentUser.uid.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedSessionId: String {
        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !sessionId.isEmpty { return sessionId }
        return (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var reportStreamAction: (() -> Void)? {
        guard !isCurrentUserSessionHost else { return nil }
        return { pendingSafetyAction = .reportStream }
    }

    private var blockHostAction: (() -> Void)? {
        guard !isCurrentUserSessionHost, !sessionHostUid.isEmpty else { return nil }
        return { pendingSafetyAction = .blockHost }
    }

    var body: some View {
        safetyLayer(roomBody)
    }

    private func safetyLayer<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    agoraViewModel.pausePublishingForBackground()
                case .active:
                    agoraViewModel.resumePublishingAfterBackground()
                default:
                    break
                }
            }
            .onChange(of: showTools) { _, isShowing in
                guard !isShowing, let action = pendingSafetyAction else { return }
                pendingSafetyAction = nil
                switch action {
                case .reportStream:
                    liveReportTarget = ContentReportTarget(
                        kind: .liveStream,
                        reportedUid: sessionHostUid,
                        reportedName: displayHostName,
                        contextLabel: "Live stream: \(displaySessionTitle)",
                        contentPath: resolvedSessionId.isEmpty ? nil : "live_sessions/\(resolvedSessionId)"
                    )
                case .blockHost:
                    confirmBlockHost = true
                }
            }
            .sheet(item: $liveReportTarget) { target in
                ContentReportSheet(
                    target: target,
                    isAlreadyBlocked: blockedUserIds.contains(target.reportedUid)
                ) { reason, details, alsoBlock in
                    await submitLiveReport(target: target, reason: reason, details: details, alsoBlock: alsoBlock)
                }
            }
            .confirmationDialog(
                "Block \(displayHostName)?",
                isPresented: $confirmBlockHost,
                titleVisibility: .visible
            ) {
                Button("Block and Leave", role: .destructive) {
                    Task { await blockLiveUser(userId: sessionHostUid, name: displayHostName, leaveRoom: true) }
                }
            } message: {
                Text("You'll leave this stream and won't see their posts, comments or live streams.")
            }
            .task {
                if let blocked = try? await UserSafetyRepository().fetchBlockedUserIds(uid: currentUser.uid) {
                    blockedUserIds = blocked
                }
            }
            .sheet(isPresented: $showCommunityTerms) {
                CommunityTermsSheet {
                    CommunityTermsAcceptance.accept(uid: currentUser.uid)
                }
            }
    }

    private var liveCommentsSheet: some View {
        LiveRoomCommentsSheet(
            comments: visibleLiveComments,
            canSend: liveRoomViewModel.canComment,
            composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
            statusMessage: liveRoomViewModel.commentComposerStatus,
            hostDisplayName: session.hostName ?? "Host",
            hostUserId: session.hostId ?? session.hostUid ?? "",
            isSessionActive: liveRoomViewModel.isSessionActive,
            onSend: { text in
                sendLiveComment(text)
            },
            currentUserId: currentUser.uid,
            blockedUserIds: blockedUserIds,
            sessionPath: resolvedSessionId.isEmpty ? "" : "live_sessions/\(resolvedSessionId)",
            onDeleteComment: { comment in
                await deleteLiveComment(comment)
            },
            onSubmitReport: { target, reason, details, alsoBlock in
                await submitLiveReport(target: target, reason: reason, details: details, alsoBlock: alsoBlock)
            },
            onBlockUser: { userId, name in
                await blockLiveUser(userId: userId, name: name, leaveRoom: userId == sessionHostUid)
            }
        )
    }

    private var roomBody: some View {
        GeometryReader { proxy in
            Group {
                if usesViewerWatchLayout {
                    viewerWatchRoom(proxy: proxy)
                } else {
                    immersiveRoom(proxy: proxy)
                }
            }
            .overlay(alignment: .top) {
                if let toast = mindLoomActionToast {
                    LiveMindLoomSuccessToast(message: toast)
                        .padding(.horizontal, 14)
                        .padding(.top, max(12, proxy.safeAreaInsets.top + 8))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: mindLoomActionToast)
        }
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(.dark)
        .onAppear {
            if !isRegisteredAsOpenRoom {
                isRegisteredAsOpenRoom = true
                LiveRoomActivity.roomDidAppear()
            }
            UIApplication.shared.isIdleTimerDisabled = true
            agoraViewModel.configure(
                session: session,
                currentUser: currentUser,
                shareAccessToken: shareAccessToken
            )
            connectTask?.cancel()
            connectTask = Task {
                // Invite-only rules read the server-written invited_viewers marker, so it must exist before listeners attach.
                let cleanShareToken = (shareAccessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanShareToken.isEmpty, !isCurrentUserSessionHost, !resolvedSessionId.isEmpty {
                    try? await liveRepository.grantShareViewerAccess(
                        sessionId: resolvedSessionId,
                        shareAccessToken: cleanShareToken
                    )
                }
                guard !Task.isCancelled else { return }
                let currentUserName = await liveRepository.fetchLiveIdentityDisplayName(for: currentUser)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    liveRoomViewModel.connect(
                        session: session,
                        currentUserId: currentUser.uid,
                        currentUserName: currentUserName,
                        isHost: isCurrentUserSessionHost
                    )
                }
                guard !Task.isCancelled else { return }
                await autoJoinIfNeeded()
            }
        }
        .onChange(of: agoraViewModel.isHost) { _, isHost in
            liveRoomViewModel.updateHostRole(isHost)
        }
        .onChange(of: liveRoomViewModel.isSessionActive) { _, isActive in
            guard !isActive else { return }
            agoraViewModel.handleSessionEndedRemotely()
        }
        .onChange(of: liveRoomViewModel.isCurrentUserBlocked) { _, isBlocked in
            guard isBlocked else { return }
            agoraViewModel.leaveChannel()
        }
        .onChange(of: liveRoomViewModel.currentUserJoinRequest?.status) { oldStatus, newStatus in
            // The host revoked stage access; drop to audience instead of publishing until the token expires.
            guard oldStatus == .accepted, newStatus != .accepted else { return }
            agoraViewModel.leaveStage()
        }
        .task {
            await loadHostFollowState()
        }
        .task(id: chromeAutoHideKey) {
            guard usesViewerWatchLayout, showImmersiveChrome, agoraViewModel.isJoined else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showImmersiveChrome = false
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if isFullScreenRequested {
                requestInterfaceOrientation(.portrait)
                isFullScreenRequested = false
            }
            connectTask?.cancel()
            connectTask = nil
            liveRoomViewModel.disconnect()
            agoraViewModel.leaveChannel()
            didAttemptAutoJoinRoom = false
            if isRegisteredAsOpenRoom {
                isRegisteredAsOpenRoom = false
                LiveRoomActivity.roomDidDisappear()
            }
        }
        .sheet(isPresented: $showComments) {
            NavigationStack {
                liveCommentsSheet
            }
            .presentationDetents([.fraction(0.45), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showTools) {
            NavigationStack {
                LiveRoomToolsSheet(
                    sessionTitle: (session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Live Session" : (session.title ?? "Live Session"),
                    hostName: session.hostName ?? "Host",
                    shareURL: liveShareURL,
                    shareText: shareText,
                    isHost: agoraViewModel.isHost,
                    canShareLive: canHostShareLive,
                    isSharingLive: isSharingLive,
                    viewAccessMode: liveRoomViewModel.viewAccessMode,
                    stageAccessMode: liveRoomViewModel.stageAccessMode,
                    replayVisibility: liveRoomViewModel.replayVisibility,
                    isSessionActive: liveRoomViewModel.isSessionActive,
                    archiveStatus: liveRoomViewModel.archiveStatus,
                    archivePrimaryFile: liveRoomViewModel.archivePrimaryFile,
                    archiveObjectPrefix: liveRoomViewModel.archiveObjectPrefix,
                    isReplayPlaybackReady: liveRoomViewModel.isReplayPlaybackReady,
                    viewerCount: liveRoomViewModel.viewerCount,
                    activeViewers: liveRoomViewModel.activeViewers,
                    blockedViewers: liveRoomViewModel.blockedViewers,
                    joinRequests: liveRoomViewModel.joinRequests,
                    chatEnabled: liveRoomViewModel.chatEnabled,
                    canShareReplay: canHostShareReplay,
                    isSharingReplay: isSharingReplay,
                    canPostReplayToMindLoom: canHostPostReplayToMindLoom,
                    isPostingReplayToMindLoom: isPostingReplayToMindLoom,
                    canShareLiveToMindLoom: canHostShareLiveToMindLoom,
                    isPostingLiveToMindLoom: isPostingLiveToMindLoom,
                    currentUserVisibleInAudience: liveRoomViewModel.currentUserVisibleInAudience,
                    canToggleAudienceVisibility: !agoraViewModel.isHost,
                    onToggleChat: { isEnabled in
                        liveRoomViewModel.setChatEnabled(
                            isEnabled,
                            hostUid: sessionHostUid
                        )
                    },
                    onSetViewerBlocked: { viewerId, displayName, isBlocked in
                        liveRoomViewModel.setViewerBlocked(
                            userId: viewerId,
                            displayName: displayName,
                            isBlocked: isBlocked,
                            hostUid: sessionHostUid
                        )
                    },
                    onSetReplayVisibility: { visibility in
                        liveRoomViewModel.setReplayVisibility(
                            visibility,
                            hostUid: sessionHostUid
                        )
                    },
                    onSetJoinRequestStatus: { viewerId, status in
                        liveRoomViewModel.setJoinRequestStatus(
                            viewerId: viewerId,
                            status: status,
                            hostUid: sessionHostUid
                        )
                    },
                    onShareLive: {
                        Task { await shareLiveLink() }
                    },
                    onShareReplay: {
                        Task { await shareReplayLink() }
                    },
                    onPostReplayToMindLoom: {
                        Task { await postReplayToMindLoom() }
                    },
                    onShareLiveToMindLoom: {
                        Task { await shareLiveToMindLoom() }
                    },
                    onSetCurrentUserVisibleInAudience: { isVisible in
                        liveRoomViewModel.setCurrentUserVisibleInAudience(isVisible)
                    },
                    onReportStream: reportStreamAction,
                    onBlockHost: blockHostAction
                )
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $activeReplay) { route in
            NavigationStack {
                LiveReplayWatchView(route: route, currentUser: currentUser)
            }
        }
        .sheet(isPresented: $showShareSheet) {
            LiveSystemShareSheet(activityItems: shareItems)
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
        .confirmationDialog(
            "End this live stream?",
            isPresented: $showEndStreamConfirmation,
            titleVisibility: .visible
        ) {
            Button("End Stream", role: .destructive) {
                Task {
                    await agoraViewModel.endStream()
                    if agoraViewModel.errorMessage == nil {
                        dismiss()
                    }
                }
            }
            Button("Keep Streaming", role: .cancel) {}
        } message: {
            Text("Viewers will be disconnected, the room will close, and the replay will start processing.")
        }
        .confirmationDialog(
            pendingReplayVisibilityPrompt?.title ?? "",
            isPresented: Binding(
                get: { pendingReplayVisibilityPrompt != nil },
                set: { if !$0 { pendingReplayVisibilityPrompt = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingReplayVisibilityPrompt
        ) { prompt in
            ForEach(prompt.options) { visibility in
                Button(prompt.buttonTitle(for: visibility)) {
                    Task { await applyVisibilityAndContinue(visibility, prompt: prompt) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message(current: liveRoomViewModel.replayVisibility))
        }
    }

    @MainActor
    private func applyVisibilityAndContinue(
        _ visibility: LiveReplayVisibility,
        prompt: LiveReplayVisibilityPrompt
    ) async {
        pendingReplayVisibilityPrompt = nil
        guard await liveRoomViewModel.applyReplayVisibility(visibility, hostUid: sessionHostUid) else { return }
        switch prompt {
        case .shareLink:
            await shareReplayLink()
        case .mindLoom:
            await postReplayToMindLoom()
        }
    }

    // MARK: - Viewer watch layout

    @ViewBuilder
    private func viewerWatchRoom(proxy: GeometryProxy) -> some View {
        let isLandscape = proxy.size.width > proxy.size.height
        if isLandscape || isFullScreenRequested {
            viewerPlayer(isFullScreen: true)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .onChange(of: isLandscape) { wasLandscape, nowLandscape in
                    if wasLandscape && !nowLandscape {
                        isFullScreenRequested = false
                    }
                }
        } else {
            VStack(spacing: 0) {
                viewerPlayer(isFullScreen: false)
                    .frame(width: proxy.size.width, height: proxy.size.width * 9 / 16)
                    .clipped()

                if !isChatComposerFocused {
                    viewerWatchDetails
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Divider()

                LiveWatchChatPanel(
                    comments: visibleLiveComments,
                    canSend: liveRoomViewModel.canComment,
                    composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
                    statusMessage: liveRoomViewModel.commentComposerStatus,
                    hostDisplayName: displayHostName,
                    hostUserId: session.hostId ?? session.hostUid ?? "",
                    isSessionActive: liveRoomViewModel.isSessionActive,
                    isComposerFocused: $isChatComposerFocused,
                    onSend: { text in
                        sendLiveComment(text)
                    }
                )
            }
            .animation(.easeInOut(duration: 0.2), value: isChatComposerFocused)
            .background(Color(.systemBackground).ignoresSafeArea())
        }
    }

    @ViewBuilder
    private func viewerPlayer(isFullScreen: Bool) -> some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            if agoraViewModel.isJoined {
                LiveAgoraVideoSurface(viewModel: agoraViewModel)
                    .ignoresSafeArea()
            }

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showImmersiveChrome.toggle()
                    }
                }

            viewerPlayerStateOverlay

            if showImmersiveChrome || !agoraViewModel.isJoined {
                viewerPlayerChrome(isFullScreen: isFullScreen)
                    .transition(.opacity)
            }

            if isFullScreen,
               showFullScreenChat,
               liveRoomViewModel.chatEnabled || !liveRoomViewModel.comments.isEmpty {
                LiveRoomInlineChatOverlay(
                    comments: visibleLiveComments,
                    canSend: liveRoomViewModel.canComment,
                    composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
                    hostDisplayName: displayHostName,
                    hostUserId: session.hostId ?? session.hostUid ?? "",
                    onSend: { text in
                        sendLiveComment(text)
                    },
                    onExpand: {
                        showComments = true
                    }
                )
                .frame(maxWidth: 340)
                .padding(.leading, 12)
                .padding(.bottom, 52)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showImmersiveChrome)
        .animation(.easeInOut(duration: 0.2), value: showFullScreenChat)
    }

    @ViewBuilder
    private var viewerPlayerStateOverlay: some View {
        if !liveRoomViewModel.isSessionActive {
            VStack(spacing: 10) {
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text("This live stream has ended")
                    .font(.headline)
                    .foregroundStyle(.white)
                if liveRoomViewModel.isReplayPlaybackReady, canCurrentUserOpenReplay {
                    Button {
                        Task { await openReplay() }
                    } label: {
                        Label(isResolvingReplay ? "Opening..." : "Watch replay", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(Capsule(style: .continuous).fill(LivePalette.accentGradient))
                    }
                    .buttonStyle(.plain)
                    .disabled(isResolvingReplay)
                } else if let archiveMessage = liveRoomViewModel.archiveStatusMessage {
                    Text(archiveMessage)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
        } else if liveRoomViewModel.isCurrentUserBlocked {
            Label("You can't watch this stream", systemImage: "hand.raised.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
        } else if !agoraViewModel.isJoined {
            if agoraViewModel.isBusy || !didAttemptAutoJoinRoom {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    Text(agoraViewModel.statusMessage ?? "Connecting to live stream...")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            } else {
                VStack(spacing: 10) {
                    Button {
                        Task { await agoraViewModel.primaryButtonTapped() }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.title.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 68, height: 68)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Watch live")
                    if let message = agoraViewModel.statusMessage, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func viewerPlayerChrome(isFullScreen: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                playerIconButton(systemImage: "chevron.down", label: isFullScreen ? "Exit full screen" : "Close") {
                    if isFullScreen {
                        setFullScreen(false)
                    } else {
                        dismiss()
                    }
                }

                if isFullScreen {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(displaySessionTitle)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        Text(displayHostName)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                }

                Spacer(minLength: 0)

                if agoraViewModel.isJoined {
                    playerIconButton(
                        systemImage: agoraViewModel.streamAudioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                        label: agoraViewModel.streamAudioEnabled ? "Mute" : "Unmute"
                    ) {
                        agoraViewModel.toggleStreamAudio()
                    }
                }

                if isFullScreen {
                    playerIconButton(
                        systemImage: showFullScreenChat ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right",
                        label: showFullScreenChat ? "Hide chat" : "Show chat"
                    ) {
                        showFullScreenChat.toggle()
                    }
                }

                playerIconButton(systemImage: "gearshape.fill", label: "Stream details") {
                    showTools = true
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .background(
                LinearGradient(colors: [Color.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            )

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                if liveRoomViewModel.isSessionActive {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                        Text("LIVE")
                            .font(.caption2.weight(.heavy))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(LivePalette.onAirGradient))

                    Text("\(LiveStreamFormat.compactCount(liveRoomViewModel.viewerCount)) watching")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                }

                Spacer(minLength: 0)

                playerIconButton(
                    systemImage: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    label: isFullScreen ? "Exit full screen" : "Full screen"
                ) {
                    setFullScreen(!isFullScreen)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .padding(.top, 24)
            .background(
                LinearGradient(colors: [.clear, Color.black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            )
        }
    }

    private func playerIconButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.black.opacity(0.35)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var viewerWatchDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(displaySessionTitle)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)
                Text(viewerMetadataLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                LiveChannelAvatar(name: displayHostName, size: 40, isLive: liveRoomViewModel.isSessionActive)
                VStack(alignment: .leading, spacing: 1) {
                    Text(displayHostName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("@\(sanitizedHandle(from: session.hostUsername ?? displayHostName))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let isFollowingHost {
                    Button {
                        Task { await toggleFollowHost() }
                    } label: {
                        Group {
                            if isUpdatingFollow {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(isFollowingHost ? .primary : .white)
                            } else {
                                Text(isFollowingHost ? "Following" : "Follow")
                            }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(isFollowingHost ? Color.primary : Color.white)
                        .frame(minWidth: 84)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 14)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isFollowingHost ? AnyShapeStyle(Color(.tertiarySystemFill)) : AnyShapeStyle(LivePalette.accentGradient))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isUpdatingFollow)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    watchActionChip(
                        systemImage: liveRoomViewModel.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                        title: LiveStreamFormat.compactCount(liveRoomViewModel.likeCount),
                        isActive: liveRoomViewModel.isLiked,
                        isDisabled: !liveRoomViewModel.isSessionActive || liveRoomViewModel.isCurrentUserBlocked
                    ) {
                        liveRoomViewModel.toggleLike()
                    }

                    if canViewerShareStream {
                        ShareLink(item: liveShareURL, message: Text(shareText)) {
                            watchActionChipLabel(systemImage: "arrowshape.turn.up.right", title: "Share", isActive: false)
                        }
                        .buttonStyle(.plain)
                    }

                    if liveRoomViewModel.isSessionActive {
                        viewerStageChip
                    }

                    if agoraViewModel.isJoined {
                        watchActionChip(
                            systemImage: agoraViewModel.speakerRouteEnabled ? "speaker.wave.3.fill" : "iphone",
                            title: agoraViewModel.speakerRouteEnabled ? "Speaker" : "Earpiece",
                            isActive: false
                        ) {
                            agoraViewModel.toggleSpeakerRoute()
                        }
                    }

                    watchActionChip(systemImage: "info.circle", title: "Details", isActive: false) {
                        showTools = true
                    }
                }
            }

            if let stageMessage = liveRoomViewModel.stageRequestStatusMessage {
                Text(stageMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var viewerStageChip: some View {
        if liveRoomViewModel.canJoinStageDirectly {
            watchActionChip(systemImage: "person.crop.circle.badge.plus", title: "Join stage", isActive: false) {
                Task { await agoraViewModel.joinStage() }
            }
        } else if liveRoomViewModel.currentUserJoinRequest?.status == .pending {
            watchActionChip(systemImage: "hourglass", title: "Request pending", isActive: true) {
                liveRoomViewModel.cancelStageRequest()
            }
        } else if liveRoomViewModel.canRequestStageJoin {
            watchActionChip(systemImage: "hand.raised", title: "Ask to join", isActive: false) {
                liveRoomViewModel.requestStageAccess(hostUid: session.hostId ?? session.hostUid ?? "")
            }
        }
    }

    private var viewerMetadataLine: String {
        var parts: [String] = []
        if liveRoomViewModel.isSessionActive {
            parts.append("\(LiveStreamFormat.compactCount(liveRoomViewModel.viewerCount)) watching now")
            if let started = LiveStreamFormat.relative(broadcastAnchorDate) {
                parts.append("Started streaming \(started)")
            }
        } else {
            parts.append("Stream ended")
            if let streamed = LiveStreamFormat.relative((session.endedAt ?? session.startTime ?? session.createdAt)?.dateValue()) {
                parts.append("Streamed \(streamed)")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func watchActionChip(
        systemImage: String,
        title: String,
        isActive: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            watchActionChipLabel(systemImage: systemImage, title: title, isActive: isActive)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }

    private func watchActionChipLabel(systemImage: String, title: String, isActive: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule(style: .continuous).fill(Color(.tertiarySystemFill)))
    }

    private func handleCloseTapped() {
        if agoraViewModel.isHost, liveRoomViewModel.isSessionActive, agoraViewModel.isJoined {
            showEndStreamConfirmation = true
        } else {
            dismiss()
        }
    }

    private func setFullScreen(_ enabled: Bool) {
        isFullScreenRequested = enabled
        showImmersiveChrome = true
        requestInterfaceOrientation(enabled ? .landscapeRight : .portrait)
    }

    private func requestInterfaceOrientation(_ orientation: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return
        }
        scene.windows.first(where: \.isKeyWindow)?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { _ in }
    }

    @MainActor
    private func loadHostFollowState() async {
        guard !isCurrentUserSessionHost else { return }
        let hostUid = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostUid.isEmpty else { return }
        isFollowingHost = (try? await communityRepository.isFollowing(currentUid: currentUser.uid, targetUid: hostUid)) ?? false
    }

    @MainActor
    private func toggleFollowHost() async {
        guard let current = isFollowingHost, !isUpdatingFollow else { return }
        let hostUid = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostUid.isEmpty else { return }
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }
        do {
            try await communityRepository.setFollow(currentUid: currentUser.uid, targetUid: hostUid, follow: !current)
            isFollowingHost = !current
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @ViewBuilder
    private func immersiveRoom(proxy: GeometryProxy) -> some View {
        ZStack {
            if agoraViewModel.isJoined {
                LiveAgoraVideoSurface(viewModel: agoraViewModel)
                    .ignoresSafeArea()
            } else {
                LinearGradient(
                    colors: LivePalette.stageBackdrop,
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

            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showImmersiveChrome.toggle()
                    }
                }

            if liveRoomViewModel.isSessionActive,
               !agoraViewModel.isJoined,
               agoraViewModel.isBusy || !didAttemptAutoJoinRoom {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text(agoraViewModel.statusMessage ?? "Connecting to live stream...")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                )
            }

            if agoraViewModel.isHost,
               let warning = agoraViewModel.networkHealth.warningMessage,
               liveRoomViewModel.isSessionActive,
               showImmersiveChrome {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(warning)
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.leading)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.orange.opacity(0.88))
                )
                .padding(.horizontal, 14)
                .padding(.top, 58)
                .frame(maxHeight: .infinity, alignment: .top)
            }

            VStack(spacing: 0) {
                if showImmersiveChrome {
                    Group {
                        if usesStudioControls {
                            studioTopBar
                        } else {
                            topBar
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer(minLength: 0)

                if usesStudioControls {
                    VStack(alignment: .leading, spacing: 10) {
                        if showImmersiveChrome {
                            VStack(alignment: .leading, spacing: 10) {
                                if liveRoomViewModel.chatEnabled || !liveRoomViewModel.comments.isEmpty {
                                    LiveRoomInlineChatOverlay(
                                        comments: visibleLiveComments,
                                        canSend: liveRoomViewModel.canComment,
                                        composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
                                        hostDisplayName: session.hostName ?? "Host",
                                        hostUserId: sessionHostUid,
                                        onSend: { text in
                                            sendLiveComment(text)
                                        },
                                        onExpand: {
                                            showComments = true
                                        }
                                    )
                                }

                                if agoraViewModel.isHost {
                                    audienceStrip
                                }

                                bottomInfo
                            }
                            .frame(maxWidth: min(proxy.size.width * 0.78, 340), alignment: .leading)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        studioControlBar
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, max(12, proxy.safeAreaInsets.bottom + 4))
                } else {
                    HStack(alignment: .bottom, spacing: 10) {
                        if showImmersiveChrome {
                            VStack(alignment: .leading, spacing: 10) {
                                if liveRoomViewModel.chatEnabled || !liveRoomViewModel.comments.isEmpty {
                                    LiveRoomInlineChatOverlay(
                                        comments: visibleLiveComments,
                                        canSend: liveRoomViewModel.canComment,
                                        composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
                                        hostDisplayName: session.hostName ?? "Host",
                                        hostUserId: sessionHostUid,
                                        onSend: { text in
                                            sendLiveComment(text)
                                        },
                                        onExpand: {
                                            showComments = true
                                        }
                                    )
                                }
                                bottomInfo
                            }
                            .frame(maxWidth: min(proxy.size.width * 0.74, 320), alignment: .leading)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        Spacer(minLength: 0)

                        actionRail
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, max(20, proxy.safeAreaInsets.bottom + 10))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showImmersiveChrome)
    }

    /// Broadcasters and on-stage guests get the YouTube Studio style bottom control bar.
    private var usesStudioControls: Bool {
        isCurrentUserSessionHost || agoraViewModel.isHost || agoraViewModel.isStageParticipant
    }

    private var isStudioActionBusy: Bool {
        isSharingLive || isResolvingReplay || isSharingReplay || isPostingReplayToMindLoom || isPostingLiveToMindLoom
    }

    @ViewBuilder
    private var studioTopBar: some View {
        HStack(spacing: 8) {
            LiveGlassIconButton(systemImage: "xmark") {
                handleCloseTapped()
            }

            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .opacity(liveRoomViewModel.isSessionActive && pulseLiveBadge ? 1 : 0.45)
                    Text(liveRoomViewModel.isSessionActive ? "LIVE" : "ENDED")
                        .font(.caption.weight(.heavy))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(liveRoomViewModel.isSessionActive ? AnyShapeStyle(LivePalette.onAirGradient) : AnyShapeStyle(Color.gray.opacity(0.85)))

                if liveRoomViewModel.isSessionActive {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(formattedBroadcastDuration(at: context.date))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                    }
                }
            }
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.5))
            .clipShape(Capsule(style: .continuous))
            .onAppear {
                guard liveRoomViewModel.isSessionActive else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulseLiveBadge = true
                }
            }

            studioMetricPill(
                title: LiveStreamFormat.compactCount(liveRoomViewModel.viewerCount),
                systemImage: "eye.fill",
                tint: .white
            )

            if agoraViewModel.isHost, agoraViewModel.isJoined {
                Image(systemName: agoraViewModel.networkHealth.icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(networkHealthTint(for: agoraViewModel.networkHealth))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.black.opacity(0.5)))
                    .accessibilityLabel("Network \(agoraViewModel.networkHealth.title)")
            }

            Spacer(minLength: 0)

            if agoraViewModel.isHost, liveRoomViewModel.isSessionActive {
                Button {
                    showEndStreamConfirmation = true
                } label: {
                    Text(agoraViewModel.isEndingStream ? "Ending…" : "End")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule(style: .continuous).fill(Color.red))
                }
                .buttonStyle(.plain)
                .disabled(agoraViewModel.isEndingStream || !agoraViewModel.isJoined)
                .opacity(agoraViewModel.isEndingStream || !agoraViewModel.isJoined ? 0.6 : 1)
            } else if shouldShowArchivePill, let archiveState = liveRoomViewModel.archiveDisplayState {
                Label(
                    archiveState.compactTitle,
                    systemImage: archiveState == .ready ? "play.circle.fill" : "externaldrive.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.96))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(archiveState.tint.opacity(0.26)))
            }
        }
    }

    private var studioControlBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if agoraViewModel.isHost || agoraViewModel.isStageParticipant {
                    studioControl(
                        systemImage: agoraViewModel.micEnabled ? "mic.fill" : "mic.slash.fill",
                        title: agoraViewModel.micEnabled ? "Mic" : "Muted",
                        isWarning: !agoraViewModel.micEnabled
                    ) {
                        Task { await agoraViewModel.toggleMic() }
                    }
                    studioControl(
                        systemImage: agoraViewModel.cameraEnabled ? "video.fill" : "video.slash.fill",
                        title: agoraViewModel.cameraEnabled ? "Camera" : "Cam off",
                        isWarning: !agoraViewModel.cameraEnabled
                    ) {
                        Task { await agoraViewModel.toggleCamera() }
                    }
                    studioControl(
                        systemImage: "camera.rotate.fill",
                        title: "Flip",
                        isDisabled: !agoraViewModel.canSwitchCamera
                    ) {
                        agoraViewModel.switchCamera()
                    }
                }

                studioControl(
                    systemImage: "text.bubble.fill",
                    title: liveRoomViewModel.commentCount > 0
                        ? LiveStreamFormat.compactCount(liveRoomViewModel.commentCount)
                        : "Chat"
                ) {
                    showComments = true
                }

                if agoraViewModel.isHost {
                    studioControl(
                        systemImage: liveRoomViewModel.chatEnabled
                            ? "bubble.left.and.bubble.right.fill"
                            : "bubble.left.and.exclamationmark.bubble.right.fill",
                        title: liveRoomViewModel.chatEnabled ? "Chat on" : "Chat off",
                        isWarning: !liveRoomViewModel.chatEnabled,
                        isDisabled: !liveRoomViewModel.isSessionActive
                    ) {
                        liveRoomViewModel.setChatEnabled(!liveRoomViewModel.chatEnabled, hostUid: sessionHostUid)
                    }
                }

                if liveRoomViewModel.isSessionActive {
                    if canHostShareLive {
                        studioControl(
                            systemImage: "person.badge.plus",
                            title: isSharingLive ? "…" : "Invite",
                            isDisabled: isStudioActionBusy
                        ) {
                            Task { await shareLiveLink() }
                        }
                    }
                    if canHostShareLiveToMindLoom {
                        studioControl(
                            systemImage: "sparkles",
                            title: isPostingLiveToMindLoom ? "…" : "MindLoom",
                            tint: .yellow,
                            isDisabled: isStudioActionBusy
                        ) {
                            Task { await shareLiveToMindLoom() }
                        }
                    }
                    if !agoraViewModel.isHost, agoraViewModel.isStageParticipant {
                        studioControl(
                            systemImage: "person.crop.circle.badge.minus",
                            title: "Leave stage",
                            isWarning: true
                        ) {
                            agoraViewModel.leaveStage()
                        }
                    }
                } else {
                    if isCurrentUserSessionHost, liveRoomViewModel.isReplayPlaybackReady {
                        studioControl(
                            systemImage: "play.rectangle.fill",
                            title: isResolvingReplay ? "…" : "Replay",
                            isDisabled: isStudioActionBusy
                        ) {
                            Task { await openReplay() }
                        }
                    }
                    if canHostShareReplay {
                        studioControl(
                            systemImage: "arrowshape.turn.up.right.fill",
                            title: isSharingReplay ? "…" : "Share",
                            isDisabled: isStudioActionBusy
                        ) {
                            Task { await shareReplayLink() }
                        }
                    }
                    if canHostPostReplayToMindLoom {
                        studioControl(
                            systemImage: "sparkles",
                            title: isPostingReplayToMindLoom ? "…" : "MindLoom",
                            tint: .yellow,
                            isDisabled: isStudioActionBusy
                        ) {
                            Task { await postReplayToMindLoom() }
                        }
                    }
                }

                studioControl(
                    systemImage: "ellipsis",
                    title: "More",
                    badge: agoraViewModel.isHost ? liveRoomViewModel.pendingJoinRequestCount : 0
                ) {
                    showTools = true
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
        .environment(\.colorScheme, .dark)
    }

    private func studioControl(
        systemImage: String,
        title: String,
        tint: Color = .white,
        isWarning: Bool = false,
        isDisabled: Bool = false,
        badge: Int = 0,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isWarning ? Color.white : tint)
                    .frame(width: 42, height: 42)
                    .background(
                        Circle().fill(isWarning ? Color.red.opacity(0.85) : Color.white.opacity(0.14))
                    )
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text("\(badge)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange))
                                .offset(x: 4, y: -4)
                        }
                    }
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
            }
            .frame(minWidth: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var topBar: some View {
        HStack(spacing: 10) {
            LiveGlassIconButton(systemImage: "chevron.left") {
                handleCloseTapped()
            }

            HStack(spacing: 6) {
                Label(liveRoomViewModel.isSessionActive ? "LIVE" : "ENDED", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(liveRoomViewModel.isSessionActive ? AnyShapeStyle(LivePalette.onAirGradient) : AnyShapeStyle(Color.gray.opacity(0.8))))
                    .scaleEffect(liveRoomViewModel.isSessionActive ? (pulseLiveBadge ? 1.08 : 1.0) : 1.0)
                    .onAppear {
                        guard liveRoomViewModel.isSessionActive else { return }
                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                            pulseLiveBadge = true
                        }
                    }

                if liveRoomViewModel.isSessionActive {
                    broadcastDurationPill
                }

                if agoraViewModel.isHost, agoraViewModel.isJoined {
                    studioMetricPill(
                        title: agoraViewModel.networkHealth.title,
                        systemImage: agoraViewModel.networkHealth.icon,
                        tint: networkHealthTint(for: agoraViewModel.networkHealth)
                    )
                }

                studioMetricPill(
                    title: "\(liveRoomViewModel.viewerCount)",
                    systemImage: "eye.fill",
                    tint: .white
                )
            }

            Spacer(minLength: 0)

            if shouldShowArchivePill,
               let archiveState = liveRoomViewModel.archiveDisplayState {
                Label(
                    archiveState.compactTitle,
                    systemImage: archiveState == .ready ? "play.circle.fill" : "externaldrive.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.96))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(archiveState.tint.opacity(0.26)))
            }

            LiveGlassIconButton(systemImage: "slider.horizontal.3") {
                showTools = true
            }
            .overlay(alignment: .topTrailing) {
                if agoraViewModel.isHost, liveRoomViewModel.pendingJoinRequestCount > 0 {
                    Text("\(liveRoomViewModel.pendingJoinRequestCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange))
                        .offset(x: 6, y: -6)
                }
            }
        }
    }

    private var shouldShowArchivePill: Bool {
        guard let archiveState = liveRoomViewModel.archiveDisplayState else { return false }
        if archiveState == .notConfigured {
            return liveRoomViewModel.isCurrentUserHost
        }
        return true
    }

    @ViewBuilder
    private var broadcastDurationPill: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            studioMetricPill(
                title: formattedBroadcastDuration(at: context.date),
                systemImage: "clock.fill",
                tint: .white
            )
        }
    }

    private var broadcastAnchorDate: Date? {
        session.startTime?.dateValue() ?? session.createdAt?.dateValue()
    }

    private func formattedBroadcastDuration(at now: Date) -> String {
        guard let anchor = broadcastAnchorDate else { return "00:00" }
        let elapsed = max(0, now.timeIntervalSince(anchor))
        let totalSeconds = Int(elapsed.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    @ViewBuilder
    private var bottomInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text((session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Live Session" : (session.title ?? "Live Session"))
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.45), radius: 4, x: 0, y: 1)

            HStack(spacing: 8) {
                Text("@\(sanitizedHandle(from: session.hostName ?? "host"))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if liveRoomViewModel.isSessionActive {
                    Text("•")
                        .foregroundStyle(.white.opacity(0.7))
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(formattedBroadcastDuration(at: context.date))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                }
            }

            HStack(spacing: 14) {
                Label("\(liveRoomViewModel.viewerCount)", systemImage: "eye.fill")
                Label("\(liveRoomViewModel.likeCount)", systemImage: "heart.fill")
                Label("\(liveRoomViewModel.commentCount)", systemImage: "bubble.left.fill")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(1)

            if let roomStatusSummaryLine {
                Text(roomStatusSummaryLine)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
            }

            if !agoraViewModel.isJoined, liveRoomViewModel.isSessionActive {
                LiveModernCapsuleButton(
                    title: agoraViewModel.primaryButtonTitle,
                    systemImage: "play.fill",
                    tint: .pink,
                    isProminent: true,
                    isLoading: agoraViewModel.isBusy,
                    isDisabled: agoraViewModel.isBusy || agoraViewModel.isEndingStream
                ) {
                    Task { await agoraViewModel.primaryButtonTapped() }
                }
            } else if !liveRoomViewModel.isSessionActive,
                      liveRoomViewModel.isReplayPlaybackReady,
                      canCurrentUserOpenReplay {
                LiveModernCapsuleButton(
                    title: isResolvingReplay ? "Opening..." : "Watch Replay",
                    systemImage: "play.circle.fill",
                    tint: .green,
                    isProminent: true,
                    isLoading: isResolvingReplay,
                    isDisabled: isResolvingReplay || isSharingReplay || isPostingReplayToMindLoom
                ) {
                    Task { await openReplay() }
                }
            }

            if let statusMessage = liveRoomViewModel.statusMessage, !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.green.opacity(0.95))
                    .lineLimit(2)
            } else if let statusMessage = agoraViewModel.statusMessage, !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.green.opacity(0.95))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var audienceStrip: some View {
        let members = liveRoomViewModel.activeViewers.filter { viewer in
            let role = viewer.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return role != "HOST"
        }
        if !members.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Watching now")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.82))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(members.prefix(12)) { viewer in
                            Text(viewer.displayName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.black.opacity(0.42))
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                                        )
                                )
                                .opacity(viewer.isVisibleToAudience ? 1 : 0.72)
                        }
                        if members.count > 12 {
                            Text("+\(members.count - 12)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actionRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
            if agoraViewModel.isJoined, !agoraViewModel.isHost {
                liveRailIconButton(
                    systemImage: agoraViewModel.isJoined ? "rectangle.portrait.and.arrow.right" : "play.fill",
                    caption: agoraViewModel.isJoined ? "Leave" : "Join",
                    tint: agoraViewModel.isJoined ? .white : .pink,
                    isDisabled: agoraViewModel.isBusy || agoraViewModel.isEndingStream
                ) {
                    Task { await agoraViewModel.primaryButtonTapped() }
                }
            }

            liveRailIconButton(
                systemImage: liveRoomViewModel.isLiked ? "heart.fill" : "heart",
                caption: "\(liveRoomViewModel.likeCount)",
                tint: liveRoomViewModel.isLiked ? .pink : .white,
                isDisabled: !liveRoomViewModel.isSessionActive || liveRoomViewModel.isCurrentUserBlocked
            ) {
                liveRoomViewModel.toggleLike()
            }

            liveRailIconButton(
                systemImage: "text.bubble.fill",
                caption: "\(liveRoomViewModel.commentCount)",
                tint: .white
            ) {
                showComments = true
            }

            liveRailIconButton(
                systemImage: "slider.horizontal.3",
                caption: agoraViewModel.isHost && liveRoomViewModel.pendingJoinRequestCount > 0
                    ? "\(liveRoomViewModel.pendingJoinRequestCount)"
                    : "Tools",
                tint: .white
            ) {
                showTools = true
            }

            if liveRoomViewModel.isSessionActive {
                if canHostShareLive {
                    liveRailIconButton(
                        systemImage: "paperplane.fill",
                        caption: isSharingLive ? "..." : "Invite",
                        tint: .white,
                        isDisabled: isSharingLive || isResolvingReplay || isSharingReplay || isPostingReplayToMindLoom || isPostingLiveToMindLoom
                    ) {
                        Task { await shareLiveLink() }
                    }
                } else if canViewerShareStream {
                    ShareLink(item: liveShareURL) {
                        liveRailIconStack(systemImage: "square.and.arrow.up", caption: "Share", tint: .white)
                    }
                    .buttonStyle(.plain)
                }

                if canHostShareLiveToMindLoom {
                    liveRailIconButton(
                        systemImage: "sparkles",
                        caption: isPostingLiveToMindLoom ? "..." : "MindLoom",
                        tint: .yellow,
                        isDisabled: isSharingLive || isResolvingReplay || isSharingReplay || isPostingReplayToMindLoom || isPostingLiveToMindLoom
                    ) {
                        Task { await shareLiveToMindLoom() }
                    }
                }
            } else {
                if canHostShareReplay {
                    liveRailIconButton(
                        systemImage: "square.and.arrow.up",
                        caption: isSharingReplay ? "..." : "Share",
                        tint: .white,
                        isDisabled: isSharingReplay || isResolvingReplay || isPostingReplayToMindLoom
                    ) {
                        Task { await shareReplayLink() }
                    }
                }

                if canHostPostReplayToMindLoom {
                    liveRailIconButton(
                        systemImage: "sparkles",
                        caption: isPostingReplayToMindLoom ? "..." : "MindLoom",
                        tint: .yellow,
                        isDisabled: isSharingReplay || isResolvingReplay || isPostingReplayToMindLoom
                    ) {
                        Task { await postReplayToMindLoom() }
                    }
                }
            }

            if agoraViewModel.isHost || agoraViewModel.isStageParticipant {
                liveRailIconButton(
                    systemImage: agoraViewModel.micIcon,
                    caption: agoraViewModel.micEnabled ? "Mic" : "Muted",
                    tint: agoraViewModel.micEnabled ? .white : .red
                ) {
                    Task { await agoraViewModel.toggleMic() }
                }

                liveRailIconButton(
                    systemImage: agoraViewModel.cameraIcon,
                    caption: agoraViewModel.cameraEnabled ? "Cam" : "Off",
                    tint: agoraViewModel.cameraEnabled ? .white : .orange
                ) {
                    Task { await agoraViewModel.toggleCamera() }
                }

                liveRailIconButton(
                    systemImage: "camera.rotate.fill",
                    caption: "Flip",
                    tint: .white,
                    isDisabled: !agoraViewModel.canSwitchCamera
                ) {
                    agoraViewModel.switchCamera()
                }

                if agoraViewModel.isHost {
                    liveRailIconButton(
                        systemImage: liveRoomViewModel.chatEnabled
                            ? "bubble.left.and.bubble.right.fill"
                            : "bubble.left.and.exclamationmark.bubble.right.fill",
                        caption: liveRoomViewModel.chatEnabled ? "Chat" : "Off",
                        tint: liveRoomViewModel.chatEnabled ? .white : .orange,
                        isDisabled: !liveRoomViewModel.isSessionActive
                    ) {
                        liveRoomViewModel.setChatEnabled(!liveRoomViewModel.chatEnabled, hostUid: sessionHostUid)
                    }

                    liveRailIconButton(
                        systemImage: "xmark.circle.fill",
                        caption: agoraViewModel.isEndingStream ? "..." : "End",
                        tint: .red,
                        isDisabled: agoraViewModel.isEndingStream || !agoraViewModel.isJoined
                    ) {
                        showEndStreamConfirmation = true
                    }
                }
            } else if agoraViewModel.isJoined {
                liveRailIconButton(
                    systemImage: agoraViewModel.streamAudioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    caption: agoraViewModel.streamAudioEnabled ? "Sound" : "Mute",
                    tint: agoraViewModel.streamAudioEnabled ? .white : .orange
                ) {
                    agoraViewModel.toggleStreamAudio()
                }

                liveRailIconButton(
                    systemImage: agoraViewModel.speakerRouteEnabled ? "speaker.wave.3.fill" : "speaker.fill",
                    caption: agoraViewModel.speakerRouteEnabled ? "Speaker" : "Phone",
                    tint: .white
                ) {
                    agoraViewModel.toggleSpeakerRoute()
                }
            }

            if !agoraViewModel.isHost, liveRoomViewModel.isSessionActive {
                if agoraViewModel.isStageParticipant {
                    liveRailIconButton(systemImage: "person.crop.circle.badge.minus", caption: "Stage", tint: .orange) {
                        agoraViewModel.leaveStage()
                    }
                } else if liveRoomViewModel.canJoinStageDirectly {
                    liveRailIconButton(systemImage: "person.crop.circle.badge.plus", caption: "Stage", tint: .orange) {
                        Task { await agoraViewModel.joinStage() }
                    }
                } else if liveRoomViewModel.currentUserJoinRequest?.status == .pending {
                    liveRailIconButton(systemImage: "hourglass", caption: "Pending", tint: .orange) {
                        liveRoomViewModel.cancelStageRequest()
                    }
                } else if liveRoomViewModel.canRequestStageJoin {
                    liveRailIconButton(systemImage: "hand.raised.fill", caption: "Ask", tint: .orange) {
                        liveRoomViewModel.requestStageAccess(
                            hostUid: session.hostId ?? session.hostUid ?? ""
                        )
                    }
                }
            }
            }
        }
        .frame(maxHeight: 420)
    }

    private var liveShareURL: URL {
        let sessionId = (session.id ?? resolvedSessionId).trimmingCharacters(in: .whitespacesAndNewlines)
        let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return canonicalLiveShareURL(sessionId: sessionId, hostId: hostId)
    }

    private var shareText: String {
        let title = (session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines)
        let host = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
        if liveRoomViewModel.isSessionActive {
            return "\(host) is live now: \(title). Open in the app first, or continue on the web from the same audience link."
        }
        if liveRoomViewModel.isReplayPlaybackReady {
            return "\(host) shared a live replay on MindLoom: \(title). The shared link now opens in the app or on the web."
        }
        return "\(host) shared a live session on MindLoom: \(title). Open at \(liveShareURL.absoluteString)"
    }

    /// Event-only rooms reject share-link viewers, so an invite link would never open.
    private var canHostShareLive: Bool {
        isCurrentUserSessionHost
            && liveRoomViewModel.isSessionActive
            && liveRoomViewModel.viewAccessMode != .acceptedEventVolunteers
    }

    private var canHostShareReplay: Bool {
        isCurrentUserSessionHost && !liveRoomViewModel.isSessionActive && liveRoomViewModel.isReplayPlaybackReady
    }

    private var canHostPostReplayToMindLoom: Bool {
        isCurrentUserSessionHost && liveRoomViewModel.isReplayPlaybackReady
    }

    private var canHostShareLiveToMindLoom: Bool {
        isCurrentUserSessionHost
            && liveRoomViewModel.isSessionActive
            && liveRoomViewModel.viewAccessMode.isOpenToFeedAudience
    }

    /// Followers-only access is confirmed server-side when the playback link is minted.
    private var canCurrentUserOpenReplay: Bool {
        isCurrentUserSessionHost || liveRoomViewModel.replayVisibility.isWatchableFromMindLoom
    }

    /// Plain (unsigned) links only help recipients who could already open the stream.
    private var canViewerShareStream: Bool {
        liveRoomViewModel.isSessionActive
            ? liveRoomViewModel.viewAccessMode.isOpenToFeedAudience
            : liveRoomViewModel.replayVisibility == .public
    }

    /// The room's realtime fields are fresher than the record the room was opened with.
    private var currentSessionSnapshot: LiveSessionRecord {
        var snapshot = hostAlignedLiveSession(session)
        snapshot.replayVisibility = liveRoomViewModel.replayVisibility.rawValue
        snapshot.viewAccessMode = liveRoomViewModel.viewAccessMode.rawValue
        if let archiveStatus = liveRoomViewModel.archiveStatus {
            snapshot.archiveStatus = archiveStatus
        }
        if let archivePrimaryFile = liveRoomViewModel.archivePrimaryFile {
            snapshot.archivePrimaryFile = archivePrimaryFile
        }
        return snapshot
    }

    private var mindLoomSessionId: String {
        resolvedMindLoomSessionId(session: session, overrideSessionId: resolvedSessionId)
    }

    @MainActor
    private func autoJoinIfNeeded() async {
        guard !didAttemptAutoJoinRoom else { return }
        guard liveRoomViewModel.isSessionActive else { return }
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        guard liveRoomViewModel.isSessionActive else { return }
        guard !liveRoomViewModel.isCurrentUserBlocked else { return }
        didAttemptAutoJoinRoom = true
        await agoraViewModel.primaryButtonTapped()
    }

    @MainActor
    private func signedReplayPlaybackRoute() async throws -> LiveArchivePlaybackRoute {
        guard liveRoomViewModel.isReplayPlaybackReady else {
            throw LiveRepositoryError.functionsFailure("Replay playback is not ready yet.")
        }

        let signedReplayUrl = try await liveRepository.createReplayAccessLink(
            sessionId: resolvedSessionId,
            purpose: .playback,
            shareAccessToken: shareAccessToken
        )

        return LiveArchivePlaybackRoute(
            id: "\(resolvedSessionId)-room-replay",
            session: currentSessionSnapshot,
            url: signedReplayUrl,
            shareAccessToken: shareAccessToken
        )
    }

    @MainActor
    private func openReplay() async {
        isResolvingReplay = true
        defer { isResolvingReplay = false }

        do {
            activeReplay = try await signedReplayPlaybackRoute()
            liveRoomViewModel.errorMessage = nil
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareLiveLink() async {
        guard canHostShareLive else { return }
        isSharingLive = true
        defer { isSharingLive = false }

        do {
            let signedLiveUrl = try await liveRepository.createShareAccessLink(
                sessionId: resolvedSessionId,
                kind: .live
            )
            let cleanTitle = (session.title ?? "Live Session").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanHost = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
            shareItems = [
                "\(cleanHost) is live now: \(cleanTitle)",
                signedLiveUrl,
            ]
            showShareSheet = true
            liveRoomViewModel.statusMessage = "Audience link is ready. Viewers can open it in the app or continue on the web."
            liveRoomViewModel.errorMessage = nil
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareReplayLink() async {
        guard canHostShareReplay else { return }
        guard liveRoomViewModel.replayVisibility.allowsLinkSharing else {
            pendingReplayVisibilityPrompt = .shareLink
            return
        }
        isSharingReplay = true
        defer { isSharingReplay = false }

        do {
            let signedReplayUrl = try await liveRepository.createShareAccessLink(
                sessionId: resolvedSessionId,
                kind: .replay
            )
            let cleanTitle = (session.title ?? "Replay").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanHost = (session.hostName ?? "Host").trimmingCharacters(in: .whitespacesAndNewlines)
            shareItems = [
                "\(cleanHost) shared a live replay: \(cleanTitle)",
                signedReplayUrl,
            ]
            showShareSheet = true
            liveRoomViewModel.statusMessage = "Replay link is ready. Viewers can open it in the app or watch it on the web."
            liveRoomViewModel.errorMessage = nil
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func postReplayToMindLoom() async {
        guard canHostPostReplayToMindLoom else { return }
        guard liveRoomViewModel.isReplayPlaybackReady else { return }
        guard !isPostingReplayToMindLoom else { return }
        guard liveRoomViewModel.replayVisibility.isWatchableFromMindLoom else {
            pendingReplayVisibilityPrompt = .mindLoom
            return
        }
        isPostingReplayToMindLoom = true
        defer { isPostingReplayToMindLoom = false }

        let sessionId = mindLoomSessionId
        guard !sessionId.isEmpty else {
            liveRoomViewModel.errorMessage = "Live replay session id is missing."
            return
        }

        do {
            let alignedSession = currentSessionSnapshot
            _ = try await communityRepository.createMindLoomReplayPost(
                user: currentUser,
                session: alignedSession,
                sessionId: sessionId
            )
            liveRoomViewModel.statusMessage = "Posted to MindLoom."
            liveRoomViewModel.errorMessage = nil
            showMindLoomActionToast("Posted to MindLoom.")
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @MainActor
    private func shareLiveToMindLoom() async {
        guard canHostShareLiveToMindLoom else { return }
        guard !isPostingLiveToMindLoom else { return }
        isPostingLiveToMindLoom = true
        defer { isPostingLiveToMindLoom = false }

        let sessionId = mindLoomSessionId
        guard !sessionId.isEmpty else {
            liveRoomViewModel.errorMessage = "Live session id is missing."
            return
        }

        do {
            let alignedSession = currentSessionSnapshot
            _ = try await communityRepository.createMindLoomLiveSessionPost(
                user: currentUser,
                session: alignedSession,
                sessionId: sessionId
            )
            liveRoomViewModel.statusMessage = "Shared to MindLoom."
            liveRoomViewModel.errorMessage = nil
            showMindLoomActionToast("Shared to MindLoom.")
        } catch {
            liveRoomViewModel.errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func showMindLoomActionToast(_ message: String) {
        mindLoomActionToast = message
        let token = UUID()
        mindLoomActionToastToken = token
        Task {
            try? await Task.sleep(for: .seconds(3))
            await MainActor.run {
                guard mindLoomActionToastToken == token else { return }
                mindLoomActionToast = nil
            }
        }
    }

    @ViewBuilder
    private func liveRailIconButton(
        systemImage: String,
        caption: String,
        tint: Color,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            liveRailIconStack(systemImage: systemImage, caption: caption, tint: tint)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }

    @ViewBuilder
    private func liveRailIconStack(systemImage: String, caption: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.52))
                    .overlay(Circle().stroke(Color.white.opacity(0.24), lineWidth: 1))
                    .frame(width: 50, height: 50)
                Image(systemName: systemImage)
                    .font(.body.weight(.bold))
                    .foregroundStyle(tint)
            }
            Text(caption)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: 58)
        }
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
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.52))
                .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.22), lineWidth: 1))
        )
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

    private var roomStatusSummaryLine: String? {
        var parts: [String] = []
        if liveRoomViewModel.isSessionActive {
            parts.append("\(liveRoomViewModel.viewerCount) watching")
        } else {
            parts.append("Stream ended")
        }
        if let audiencePreviewLine = liveRoomViewModel.audiencePreviewLine {
            parts.append(audiencePreviewLine)
        }
        if !liveRoomViewModel.chatEnabled {
            parts.append("Chat off")
        } else if liveRoomViewModel.isCurrentUserBlocked {
            parts.append("Interactions blocked")
        }
        if let archiveMessage = liveRoomViewModel.archiveStatusMessage {
            parts.append(archiveMessage)
        }
        if let stageRequestStatusMessage = liveRoomViewModel.stageRequestStatusMessage {
            parts.append(stageRequestStatusMessage)
        }
        if agoraViewModel.isHost,
           agoraViewModel.isJoined,
           let warning = agoraViewModel.networkHealth.warningMessage {
            parts.append(warning)
        }
        let joined = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return joined.isEmpty ? nil : joined
    }

    private func studioMetricPill(title: String, systemImage: String, tint: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint.opacity(0.96))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.18)))
    }

    private var roomHealthTitle: String {
        if agoraViewModel.isHost,
           agoraViewModel.isJoined,
           agoraViewModel.networkHealth.isDegraded {
            return "Network \(agoraViewModel.networkHealth.title.lowercased())"
        }
        if agoraViewModel.isBusy {
            return "Syncing"
        }
        if liveRoomViewModel.isSessionActive && agoraViewModel.isJoined {
            return agoraViewModel.isHost ? "Broadcasting" : "Watching"
        }
        if liveRoomViewModel.isSessionActive {
            return "Standby"
        }
        return "Ended"
    }

    private var roomHealthTint: Color {
        if agoraViewModel.isHost,
           agoraViewModel.isJoined,
           agoraViewModel.networkHealth.isDegraded {
            return networkHealthTint(for: agoraViewModel.networkHealth)
        }
        if agoraViewModel.isBusy {
            return .orange
        }
        if liveRoomViewModel.isSessionActive && agoraViewModel.isJoined {
            return .green
        }
        if liveRoomViewModel.isSessionActive {
            return .yellow
        }
        return .secondary
    }

    private var roomHealthIcon: String {
        if agoraViewModel.isHost,
           agoraViewModel.isJoined,
           agoraViewModel.networkHealth.isDegraded {
            return agoraViewModel.networkHealth.icon
        }
        if agoraViewModel.isBusy {
            return "arrow.triangle.2.circlepath"
        }
        if liveRoomViewModel.isSessionActive && agoraViewModel.isJoined {
            return "checkmark.circle.fill"
        }
        if liveRoomViewModel.isSessionActive {
            return "antenna.radiowaves.left.and.right"
        }
        return "stop.circle.fill"
    }

    private func networkHealthTint(for health: LiveStreamNetworkHealth) -> Color {
        switch health {
        case .unknown:
            return .white.opacity(0.85)
        case .excellent, .good:
            return .green
        case .fair:
            return .orange
        case .poor:
            return .red
        }
    }
}

private struct LiveAgoraVideoSurface: View {
    @ObservedObject var viewModel: LiveAgoraRoomViewModel

    var body: some View {
#if canImport(AgoraRtcKit)
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                Group {
                    if viewModel.remoteParticipants.isEmpty {
                        if viewModel.shouldShowPrimaryLocalPreview {
                            LiveAgoraCanvasHost(sourceView: viewModel.localVideoView)
                                .background(Color.black)
                        } else {
                            Color.black
                        }
                    } else if viewModel.remoteParticipants.count == 1,
                              let participant = viewModel.remoteParticipants.first {
                        LiveAgoraCanvasHost(sourceView: participant.view)
                            .background(Color.black)
                    } else {
                        let count = viewModel.remoteParticipants.count
                        let columnCount = 2
                        let rowCount = Int((Double(count) / Double(columnCount)).rounded(.up))
                        let spacing: CGFloat = 4
                        let tileHeight = (proxy.size.height - spacing * CGFloat(rowCount - 1)) / CGFloat(rowCount)
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columnCount),
                                spacing: spacing
                            ) {
                                ForEach(viewModel.remoteParticipants) { participant in
                                    LiveAgoraCanvasHost(sourceView: participant.view)
                                        .frame(height: max(90, tileHeight))
                                        .clipped()
                                }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .background(Color.black)
                    }
                }
                .ignoresSafeArea()

                if viewModel.shouldShowFloatingLocalPreview {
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
        }
#else
        Color.black
#endif
    }
}

private struct LiveAgoraRemoteParticipant: Identifiable {
    let id: String
    let uid: UInt
    let view: UIView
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
    @Published private(set) var speakerRouteEnabled = true
    @Published private(set) var streamAudioEnabled = true
    @Published private(set) var networkHealth: LiveStreamNetworkHealth = .unknown

#if canImport(AgoraRtcKit)
    let localVideoView = UIView(frame: .zero)
#else
    let localVideoView = UIView(frame: .zero)
#endif
    @Published private(set) var remoteParticipants: [LiveAgoraRemoteParticipant] = []

    private let repository = LiveRepository()
    private var currentSession: LiveSessionRecord?
    private var currentUser: AppSessionUser?
    private var currentChannelName = ""
    private var isCurrentUserHost = false
    private var currentJoinRole: LiveRtcJoinRole = .viewer
    private var canPublishToStage = false
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 2
    private var shareAccessToken: String?
    private var suppressReconnect = false
    private var hasJoinedChannel = false
    private var isPausedForBackground = false

#if canImport(AgoraRtcKit)
    private var engine: AgoraRtcEngineKit?
    private var isBroadcaster = false
#endif

    var primaryButtonTitle: String {
        isJoined ? "Leave Stream" : "Join Stream"
    }

    var shouldShowPrimaryLocalPreview: Bool {
        remoteParticipants.isEmpty && isJoined && cameraEnabled && isBroadcaster
    }

    var shouldShowFloatingLocalPreview: Bool {
        !remoteParticipants.isEmpty && isJoined && cameraEnabled && isBroadcaster
    }

    var isHost: Bool {
        isCurrentUserHost
    }

    var isStageParticipant: Bool {
        isJoined && isBroadcaster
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

    func configure(
        session: LiveSessionRecord,
        currentUser: AppSessionUser,
        shareAccessToken: String? = nil
    ) {
        currentSession = session
        self.currentUser = currentUser
        self.shareAccessToken = shareAccessToken?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let channel = (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        currentChannelName = channel
        let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isCurrentUserHost = !hostId.isEmpty && hostId == currentUser.uid
        micEnabled = isCurrentUserHost
        cameraEnabled = isCurrentUserHost
        speakerRouteEnabled = true
        streamAudioEnabled = true
        isEndingStream = false
        currentJoinRole = isCurrentUserHost ? .publisher : .viewer
        canPublishToStage = isCurrentUserHost
        remoteParticipants = []
#if canImport(AgoraRtcKit)
        isBroadcaster = isCurrentUserHost
#endif
        statusMessage = nil
        errorMessage = nil
        networkHealth = .unknown
        suppressReconnect = false
        hasJoinedChannel = false
        isPausedForBackground = false
    }

    /// Background audio keeps the engine running, so a publisher's mic and camera would stay live
    /// after they leave the app.
    func pausePublishingForBackground() {
#if canImport(AgoraRtcKit)
        guard let engine, isBroadcaster, !isPausedForBackground else { return }
        isPausedForBackground = true
        engine.muteLocalAudioStream(true)
        engine.muteLocalVideoStream(true)
        engine.stopPreview()
#endif
    }

    func resumePublishingAfterBackground() {
        guard isPausedForBackground else { return }
        isPausedForBackground = false
#if canImport(AgoraRtcKit)
        guard let engine, isBroadcaster else { return }
        if cameraEnabled {
            configureLocalVideo(engine: engine)
            engine.startPreview()
        }
        engine.muteLocalAudioStream(!micEnabled)
        engine.muteLocalVideoStream(!cameraEnabled)
#endif
    }

    func primaryButtonTapped() async {
        if isJoined {
            leaveChannel()
        } else {
            reconnectAttempts = 0
            await joinChannel(requestedRole: isCurrentUserHost ? .publisher : .viewer)
        }
    }

    func leaveChannel() {
        suppressReconnect = true
        if isCurrentUserHost, let currentSession {
            LiveRoomActivity.hostBroadcastDidStop(
                sessionId: resolvedMindLoomSessionId(session: currentSession, overrideSessionId: currentSession.id)
            )
        }
#if canImport(AgoraRtcKit)
        if let engine = engine {
            engine.muteLocalAudioStream(true)
            engine.muteLocalVideoStream(true)
            engine.stopPreview()
            engine.leaveChannel(nil)
        }
        AgoraRtcEngineKit.destroy()
        engine = nil
        remoteParticipants = []
        isBroadcaster = false
#endif
        isJoined = false
        isBusy = false
        isEndingStream = false
        isPausedForBackground = false
        micEnabled = isCurrentUserHost
        cameraEnabled = isCurrentUserHost
        speakerRouteEnabled = true
        streamAudioEnabled = true
        currentJoinRole = isCurrentUserHost ? .publisher : .viewer
        canPublishToStage = isCurrentUserHost
        if statusMessage != nil {
            statusMessage = "Disconnected from live room."
        }
        networkHealth = .unknown
    }

    func joinStage() async {
        guard !isCurrentUserHost else { return }
        if isJoined {
            leaveChannel()
        }
        micEnabled = true
        reconnectAttempts = 0
        await joinChannel(requestedRole: .publisher)
    }

    func leaveStage() {
#if canImport(AgoraRtcKit)
        guard !isCurrentUserHost, let engine, isBroadcaster else { return }
        micEnabled = false
        cameraEnabled = false
        demoteToAudience(using: engine)
        // Reconnects and token renewals use the join role, so it must follow the demotion.
        currentJoinRole = .viewer
        canPublishToStage = false
#endif
    }

    private func joinChannel(requestedRole: LiveRtcJoinRole) async {
        guard !isBusy else { return }
        suppressReconnect = false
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
            guard let currentSession else {
                errorMessage = "Live session context is missing."
                return
            }
            let sessionId = resolvedMindLoomSessionId(
                session: currentSession,
                overrideSessionId: currentSession.id
            )
            guard !sessionId.isEmpty else {
                errorMessage = "Live session id is missing."
                return
            }
            let rtc = try await repository.getRtcCredentials(
                sessionId: sessionId,
                channelName: channel,
                uid: user.uid,
                requestedRole: requestedRole,
                shareAccessToken: shareAccessToken
            )
            let appId = resolveAgoraAppId(serverProvidedAppId: rtc.appId)
            guard !appId.isEmpty else {
                throw NSError(
                    domain: "agora.join",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Missing Agora App ID. Set AGORA_APP_ID in VolunteersAppiOS/Config/ClientKeys.xcconfig or include appId in getAgoraRtcToken response."]
                )
            }

            let engine = setupEngine(appId: appId)
            currentJoinRole = rtc.requestedRole
            canPublishToStage = rtc.canPublish
            let shouldPublish = rtc.canPublish
            let mediaRole: AgoraClientRole = shouldPublish ? .broadcaster : .audience
            engine.setClientRole(mediaRole)
            isBroadcaster = shouldPublish
            engine.setEnableSpeakerphone(true)
            speakerRouteEnabled = engine.isSpeakerphoneEnabled()
            streamAudioEnabled = true
            // joinStage turns the mic on up front; a reconnect keeps the guest's own mute choice.
            if !shouldPublish && !isCurrentUserHost {
                micEnabled = false
                cameraEnabled = false
            }

            if cameraEnabled && shouldPublish {
                configureLocalVideo(engine: engine)
                engine.startPreview()
            } else {
                engine.stopPreview()
            }
            engine.muteLocalAudioStream(!micEnabled || !shouldPublish)
            engine.muteLocalVideoStream(!cameraEnabled || !shouldPublish)
            engine.muteAllRemoteAudioStreams(false)

            statusMessage = shouldPublish ? "Joining stage..." : "Joining \(channel)..."
            let joinCode = engine.joinChannel(byToken: rtc.token, channelId: channel, info: nil, uid: rtc.agoraUid) { [weak self] _, _, _ in
                Task { @MainActor in
                    self?.isJoined = true
                    self?.hasJoinedChannel = true
                    self?.statusMessage = shouldPublish ? "Connected on stage." : "Connected to \(channel)."
                }
            }

            guard joinCode == 0 else {
                throw NSError(
                    domain: "agora.join",
                    code: Int(joinCode),
                    userInfo: [NSLocalizedDescriptionKey: "Agora join failed with code \(joinCode)."]
                )
            }
            if isCurrentUserHost {
                LiveRoomActivity.hostBroadcastDidStart(sessionId: sessionId)
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            statusMessage = nil
            leaveChannel()
            await endSessionAfterFailedHostStart()
        }
#endif
    }

    /// The session doc goes live (and followers are notified) before the host's first join, so a
    /// host who never got on air must not leave a dead room listed as live.
    private func endSessionAfterFailedHostStart() async {
        guard isCurrentUserHost, !hasJoinedChannel, let user = currentUser, let currentSession else { return }
        let sessionId = resolvedMindLoomSessionId(session: currentSession, overrideSessionId: currentSession.id)
        guard !sessionId.isEmpty else { return }
        do {
            try await repository.endLiveSession(sessionId: sessionId, hostUid: user.uid)
            errorMessage = "We couldn't connect your broadcast, so this live session was ended. Please try going live again."
        } catch {
            #if DEBUG
            print("Ending unstarted live session failed: \(error.localizedDescription)")
            #endif
        }
    }

    func toggleMic() async {
#if !canImport(AgoraRtcKit)
        errorMessage = "Agora SDK is not linked."
        return
#else
        guard isCurrentUserHost || canPublishToStage else {
            errorMessage = "Stage approval is required before you can enable the microphone."
            return
        }
        guard isJoined else {
            statusMessage = "Join stream first."
            return
        }
        guard isBroadcaster else {
            statusMessage = "Join the stage first."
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
        guard isCurrentUserHost || canPublishToStage else {
            errorMessage = "Stage approval is required before you can enable the camera."
            return
        }
        guard isJoined else {
            statusMessage = "Join stream first."
            return
        }
        guard isBroadcaster else {
            statusMessage = "Join the stage first."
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

    func toggleSpeakerRoute() {
#if canImport(AgoraRtcKit)
        guard let engine, isJoined else { return }
        speakerRouteEnabled.toggle()
        engine.setEnableSpeakerphone(speakerRouteEnabled)
        statusMessage = speakerRouteEnabled ? "Speaker enabled." : "Audio routed to earpiece."
#endif
    }

    func toggleStreamAudio() {
#if canImport(AgoraRtcKit)
        guard let engine, isJoined else { return }
        let next = !streamAudioEnabled
        streamAudioEnabled = next
        engine.muteAllRemoteAudioStreams(!next)
        statusMessage = next ? "Live audio enabled." : "Live audio muted."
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
        guard let currentSession else {
            errorMessage = "Live session context is missing."
            return
        }
        let sessionId = resolvedMindLoomSessionId(
            session: currentSession,
            overrideSessionId: currentSession.id
        )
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

    func handleSessionEndedRemotely() {
        if isJoined {
            leaveChannel()
        }
        statusMessage = "This live stream has ended."
    }

#if canImport(AgoraRtcKit)
    private func setupEngine(appId: String) -> AgoraRtcEngineKit {
        if let engine = engine {
            return engine
        }
        let created = AgoraRtcEngineKit.sharedEngine(withAppId: appId, delegate: self)
        created.setChannelProfile(.liveBroadcasting)
        created.enableVideo()
        created.enableAudio()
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

    private func configureRemoteVideo(engine: AgoraRtcEngineKit, uid: UInt, view: UIView) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = uid
        canvas.view = view
        canvas.renderMode = isBroadcaster ? .hidden : .fit
        engine.setupRemoteVideo(canvas)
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
        let fromClient = ClientRuntimeConfig.agoraAppId
        if !fromClient.isEmpty {
            return fromClient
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

#if canImport(AgoraRtcKit)
    private func refreshRtcToken(using engine: AgoraRtcEngineKit) async {
        guard isJoined,
              let user = currentUser,
              let currentSession else { return }
        let channel = currentChannelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionId = resolvedMindLoomSessionId(
            session: currentSession,
            overrideSessionId: currentSession.id
        )
        guard !channel.isEmpty, !sessionId.isEmpty else { return }

        do {
            let rtc = try await repository.getRtcCredentials(
                sessionId: sessionId,
                channelName: channel,
                uid: user.uid,
                requestedRole: currentJoinRole,
                shareAccessToken: shareAccessToken
            )
            engine.renewToken(rtc.token)
            statusMessage = "Stream connection refreshed."
            errorMessage = nil
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
#endif

    private func handleRtcConnectionDrop() async {
        guard !suppressReconnect, !isEndingStream else { return }
        guard reconnectAttempts < maxReconnectAttempts else {
            errorMessage = "Live connection lost. Tap Join Stream to reconnect."
            leaveChannel()
            return
        }
        reconnectAttempts += 1
        isJoined = false
        statusMessage = "Reconnecting to live stream..."
#if canImport(AgoraRtcKit)
        // Agora rejects joinChannel while still in a failed channel; suppress the resulting
        // .disconnected callback so it doesn't start a second reconnect.
        suppressReconnect = true
        engine?.leaveChannel(nil)
#endif
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard !Task.isCancelled, !isEndingStream else { return }
#if canImport(AgoraRtcKit)
        // leaveChannel() during the wait means the user left; don't rejoin behind their back.
        guard engine != nil else { return }
#endif
        await joinChannel(requestedRole: currentJoinRole)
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
            let existing = self.remoteParticipants.first(where: { $0.uid == uid })
            let participantView = existing?.view ?? UIView(frame: .zero)
            participantView.backgroundColor = .black
            self.configureRemoteVideo(engine: engine, uid: uid, view: participantView)
            if existing == nil {
                self.remoteParticipants.append(
                    LiveAgoraRemoteParticipant(
                        id: String(uid),
                        uid: uid,
                        view: participantView
                    )
                )
            }
            self.remoteParticipants.sort { $0.uid < $1.uid }
            if !self.isCurrentUserHost {
                self.statusMessage = "Live video is now playing."
            }
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didOfflineOfUid uid: UInt, reason: AgoraUserOfflineReason) {
        Task { @MainActor in
            self.remoteParticipants.removeAll { $0.uid == uid }
            self.statusMessage = self.remoteParticipants.isEmpty ? "Publisher left. Waiting for stream..." : "A stage participant left."
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didOccurError errorCode: AgoraErrorCode) {
        Task { @MainActor in
            self.errorMessage = "Agora error: \(errorCode.rawValue)"
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, tokenPrivilegeWillExpire token: String) {
        Task { @MainActor in
            await self.refreshRtcToken(using: engine)
        }
    }

    nonisolated func rtcEngine(
        _ engine: AgoraRtcEngineKit,
        connectionChangedTo state: AgoraConnectionState,
        reason: AgoraConnectionChangedReason
    ) {
        Task { @MainActor in
            switch state {
            case .failed:
                await self.handleRtcConnectionDrop()
            case .disconnected:
                guard !self.suppressReconnect, !self.isEndingStream else { return }
                await self.handleRtcConnectionDrop()
            case .connected:
                self.reconnectAttempts = 0
            default:
                break
            }
        }
    }

    nonisolated func rtcEngine(
        _ engine: AgoraRtcEngineKit,
        networkQuality uid: UInt,
        txQuality: AgoraNetworkQuality,
        rxQuality: AgoraNetworkQuality
    ) {
        Task { @MainActor in
            guard self.isJoined else { return }
            let quality: AgoraNetworkQuality
            if self.isCurrentUserHost || uid == 0 {
                quality = txQuality
            } else {
                quality = rxQuality
            }
            self.networkHealth = LiveStreamNetworkHealth.fromAgoraQuality(Int(quality.rawValue))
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
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var viewerCount = 0
    @Published private(set) var viewers: [LiveViewerPresenceRecord] = []
    @Published private(set) var blockedViewers: [LiveBlockedViewerRecord] = []
    @Published private(set) var sessionStatus = "LIVE"
    @Published private(set) var chatEnabled = true
    @Published private(set) var isCurrentUserBlocked = false
    @Published private(set) var viewAccessMode: LiveViewAccessMode = .public
    @Published private(set) var stageAccessMode: LiveStageAccessMode = .requestToJoin
    @Published private(set) var replayVisibility: LiveReplayVisibility = .ownerOnly
    @Published private(set) var notifyFollowers = true
    @Published private(set) var archiveStatus: String?
    @Published private(set) var archiveUploadStatus: String?
    @Published private(set) var archivePrimaryFile: String?
    @Published private(set) var archiveObjectPrefix: String?
    @Published private(set) var archiveError: String?
    @Published private(set) var joinRequests: [LiveJoinRequestRecord] = []
    @Published private(set) var currentUserJoinRequest: LiveJoinRequestRecord?
    @Published private(set) var currentUserVisibleInAudience = true

    private let repository = LiveRepository()
    private var sessionListener: ListenerRegistration?
    private var likesListener: ListenerRegistration?
    private var commentsListener: ListenerRegistration?
    private var viewersListener: ListenerRegistration?
    private var blockedUsersListener: ListenerRegistration?
    private var joinRequestsListener: ListenerRegistration?
    private var currentUserJoinRequestListener: ListenerRegistration?
    private var viewerHeartbeatTask: Task<Void, Never>?
    private var sessionId = ""
    private var currentUserId = ""
    private var currentUserName = ""
    private var sessionHostUid = ""
    private(set) var isCurrentUserHost = false
    private var lastCommentSentAt: Date?
    private var recentCommentSentAt: [Date] = []
    private let commentMinInterval: TimeInterval = 2
    private let commentMaxPerMinute = 10

    var pendingJoinRequestCount: Int {
        joinRequests.filter { $0.status == .pending }.count
    }

    deinit {
        sessionListener?.remove()
        likesListener?.remove()
        commentsListener?.remove()
        viewersListener?.remove()
        blockedUsersListener?.remove()
        joinRequestsListener?.remove()
        currentUserJoinRequestListener?.remove()
        viewerHeartbeatTask?.cancel()
    }

    var isSessionActive: Bool {
        repository.isLiveSessionActive(sessionStatus)
    }

    var canComment: Bool {
        isSessionActive && chatEnabled && !isCurrentUserBlocked
    }

    var commentComposerPlaceholder: String {
        if isCurrentUserBlocked {
            return "You can’t comment in this stream"
        }
        if !chatEnabled {
            return "Live chat is off"
        }
        if !isSessionActive {
            return "Live stream ended"
        }
        return "Add a comment..."
    }

    var commentComposerStatus: String? {
        if isCurrentUserBlocked {
            return "The host removed you from interacting in this stream."
        }
        if !chatEnabled {
            return "The host has turned off live chat."
        }
        if !isSessionActive {
            return "This stream has ended. You can still read the chat replay."
        }
        return nil
    }

    var canRequestStageJoin: Bool {
        !isCurrentUserHost
            && isSessionActive
            && !isCurrentUserBlocked
            && (stageAccessMode == .requestToJoin || stageAccessMode == .approvedVolunteers)
            && currentUserJoinRequest?.status != .accepted
    }

    var canJoinStageDirectly: Bool {
        !isCurrentUserHost
            && isSessionActive
            && !isCurrentUserBlocked
            && (
                currentUserJoinRequest?.status == .accepted ||
                stageAccessMode == .openToAcceptedVolunteers
            )
    }

    var canHostApproveJoinRequests: Bool {
        isCurrentUserHost && isSessionActive
    }

    var stageRequestStatusMessage: String? {
        guard !isCurrentUserHost else { return nil }
        if stageAccessMode == .hostOnly {
            return "Only the broadcaster can join the stage."
        }
        switch currentUserJoinRequest?.status {
        case .pending:
            return "Your stage request is pending host approval."
        case .accepted:
            return "You are approved to join the stage."
        case .rejected:
            return "Your stage request was declined."
        case .canceled:
            return "You canceled your stage request."
        case .none:
            if stageAccessMode == .approvedVolunteers {
                return "The host must approve you before you can join the stage."
            }
            if stageAccessMode == .openToAcceptedVolunteers {
                return "Accepted event guests can join the stage directly."
            }
            if stageAccessMode == .requestToJoin {
                return "Ask to join the stage and the host can bring you in."
            }
            return nil
        }
    }

    var archiveDisplayState: LiveArchiveDisplayState? {
        LiveArchiveDisplayState(rawStatus: archiveStatus)
    }

    var isReplayPlaybackReady: Bool {
        archiveDisplayState == .ready
    }

    var archiveStatusMessage: String? {
        if !isCurrentUserHost, archiveDisplayState == .notConfigured {
            return nil
        }
        if let humanized = humanizeLiveArchiveMessage(
            archiveError,
            isHost: isCurrentUserHost,
            state: archiveDisplayState
        ) {
            return humanized
        }
        guard let archiveDisplayState else { return nil }
        switch archiveDisplayState {
        case .notConfigured:
            return isCurrentUserHost
                ? "Replay isn’t enabled on the server yet. Live streaming still works."
                : nil
        case .ready:
            return "Replay ready"
        case .processing:
            if let archiveUploadStatus, !archiveUploadStatus.isEmpty {
                return "Processing replay (\(archiveUploadStatus.lowercased()))"
            }
            return archiveDisplayState.detail
        default:
            return archiveDisplayState.detail
        }
    }

    var activeViewers: [LiveViewerPresenceRecord] {
        repository.activeViewers(from: viewers)
    }

    private var activeAudienceMembers: [LiveViewerPresenceRecord] {
        activeViewers.filter { viewer in
            let role = viewer.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return role != "HOST"
        }
    }

    var visibleAudienceMembers: [LiveViewerPresenceRecord] {
        activeAudienceMembers.filter(\.isVisibleToAudience)
    }

    var audiencePreviewLine: String? {
        let previewMembers = isCurrentUserHost ? activeAudienceMembers : visibleAudienceMembers
        let names = Array(previewMembers.map(\.displayName).prefix(3))
        guard !names.isEmpty else { return nil }
        let remaining = previewMembers.count - names.count
        let hiddenCount = isCurrentUserHost
            ? activeAudienceMembers.filter { !$0.isVisibleToAudience }.count
            : 0

        let baseLine: String
        if remaining > 0 {
            baseLine = "\(names.joined(separator: ", ")) and \(remaining) more watching"
        } else {
            baseLine = "\(names.joined(separator: ", ")) watching"
        }
        guard hiddenCount > 0 else { return baseLine }
        return "\(baseLine) (\(hiddenCount) private)"
    }

    func connect(
        session: LiveSessionRecord,
        currentUserId: String,
        currentUserName: String,
        isHost: Bool
    ) {
        let sessionId = (session.id ?? session.agoraChannelName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanUserId.isEmpty else { return }

        let normalizedUserName = currentUserName.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasActiveObservers = sessionListener != nil || likesListener != nil || commentsListener != nil || viewersListener != nil
        if hasActiveObservers
            && self.sessionId == cleanSessionId
            && self.currentUserId == cleanUserId
            && self.currentUserName == normalizedUserName
            && self.isCurrentUserHost == isHost {
            return
        }

        disconnect()
        self.sessionId = cleanSessionId
        self.currentUserId = cleanUserId
        self.currentUserName = normalizedUserName
        self.isCurrentUserHost = isHost
        self.sessionHostUid = resolvedLiveSessionHostUid(session)
        self.sessionStatus = session.status ?? "LIVE"
        self.statusMessage = nil
        self.chatEnabled = session.chatEnabled ?? true
        self.viewAccessMode = session.resolvedViewAccessMode
        self.stageAccessMode = session.resolvedStageAccessMode
        self.replayVisibility = session.resolvedReplayVisibility
        self.notifyFollowers = session.followerNotificationsEnabled
        self.archiveStatus = session.archiveStatus
        self.archiveUploadStatus = session.archiveUploadStatus
        self.archivePrimaryFile = session.archivePrimaryFile
        self.archiveObjectPrefix = session.archiveObjectPrefix
        self.archiveError = session.archiveError
        self.currentUserVisibleInAudience = true
        self.errorMessage = nil

        sessionListener = repository.observeLiveSession(
            sessionId: cleanSessionId,
            onUpdate: { [weak self] session in
                guard let self else { return }
                Task { @MainActor in
                    self.sessionStatus = session?.status ?? self.sessionStatus
                    self.chatEnabled = session?.chatEnabled ?? true
                    self.viewAccessMode = session?.resolvedViewAccessMode ?? self.viewAccessMode
                    self.stageAccessMode = session?.resolvedStageAccessMode ?? self.stageAccessMode
                    self.replayVisibility = session?.resolvedReplayVisibility ?? self.replayVisibility
                    self.notifyFollowers = session?.followerNotificationsEnabled ?? self.notifyFollowers
                    self.archiveStatus = session?.archiveStatus
                    self.archiveUploadStatus = session?.archiveUploadStatus
                    self.archivePrimaryFile = session?.archivePrimaryFile
                    self.archiveObjectPrefix = session?.archiveObjectPrefix
                    self.archiveError = session?.archiveError
                    if self.isSessionActive {
                        if self.viewerHeartbeatTask == nil {
                            self.viewerHeartbeatTask = Task { [weak self] in
                                guard let self else { return }
                                await self.pushViewerPresenceLoop()
                            }
                        }
                    } else {
                        self.viewerHeartbeatTask?.cancel()
                        self.viewerHeartbeatTask = nil
                        let sessionId = self.sessionId
                        let currentUserId = self.currentUserId
                        if !sessionId.isEmpty && !currentUserId.isEmpty {
                            Task {
                                try? await self.repository.clearLiveViewerPresence(sessionId: sessionId, userId: currentUserId)
                            }
                        }
                    }
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { @MainActor in
                    #if DEBUG
                    print("Live session document listener error: \(error.localizedDescription)")
                    #endif
                    // Ended sessions with owner-only replays stop being readable by viewers, so the ENDED
                    // snapshot never arrives; a denial on an active session means it ended or access was revoked.
                    let nsError = error as NSError
                    if nsError.domain == FirestoreErrorDomain,
                       nsError.code == FirestoreErrorCode.permissionDenied.rawValue,
                       !self.isCurrentUserHost,
                       self.isSessionActive {
                        self.sessionStatus = "ENDED"
                        self.statusMessage = "This live stream has ended or is no longer available."
                        return
                    }
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )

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
                    // Ended sessions only expose chat history to replay viewers; a denial there is expected.
                    guard self.isSessionActive else { return }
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
                    // Ended sessions only expose chat history to replay viewers; a denial there is expected.
                    guard self.isSessionActive else { return }
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )

        viewersListener = repository.observeLiveViewers(
            sessionId: cleanSessionId,
            onUpdate: { [weak self] records in
                guard let self else { return }
                Task { @MainActor in
                    self.viewers = records
                    self.viewerCount = self.repository.activeViewerCount(from: records)
                    self.currentUserVisibleInAudience = records.first(where: { $0.userId == cleanUserId })?.isVisibleToAudience ?? true
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { @MainActor in
                    // Ended sessions only expose chat history to replay viewers; a denial there is expected.
                    guard self.isSessionActive else { return }
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )

        refreshModerationListeners()

        currentUserJoinRequestListener = repository.observeCurrentUserJoinRequest(
            sessionId: cleanSessionId,
            userId: cleanUserId,
            onUpdate: { [weak self] request in
                guard let self else { return }
                Task { @MainActor in
                    self.currentUserJoinRequest = request
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { @MainActor in
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )

        if isSessionActive {
            viewerHeartbeatTask = Task { [weak self] in
                guard let self else { return }
                await self.pushViewerPresenceLoop()
            }
        }
    }

    func updateHostRole(_ isHost: Bool) {
        guard isCurrentUserHost != isHost else { return }
        isCurrentUserHost = isHost
        refreshModerationListeners()
        guard !sessionId.isEmpty, !currentUserId.isEmpty, isSessionActive else { return }
        viewerHeartbeatTask?.cancel()
        viewerHeartbeatTask = Task { [weak self] in
            guard let self else { return }
            await self.pushViewerPresenceLoop()
        }
    }

    private func refreshModerationListeners() {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanUserId.isEmpty else { return }

        blockedUsersListener?.remove()
        blockedUsersListener = nil
        joinRequestsListener?.remove()
        joinRequestsListener = nil

        if isCurrentUserHost {
            blockedUsersListener = repository.observeBlockedLiveViewers(
                sessionId: cleanSessionId,
                onUpdate: { [weak self] records in
                    guard let self else { return }
                    Task { @MainActor in
                        let wasBlocked = self.isCurrentUserBlocked
                        self.blockedViewers = records
                        let blockedIds = Set(records.map(\.userId))
                        self.isCurrentUserBlocked = blockedIds.contains(cleanUserId)
                        if self.isCurrentUserBlocked && !wasBlocked {
                            self.errorMessage = "You have been removed from interacting in this live stream."
                        }
                    }
                },
                onError: { [weak self] error in
                    guard let self else { return }
                    Task { @MainActor in
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            )

            let hostUid = sessionHostUid.isEmpty ? cleanUserId : sessionHostUid
            joinRequestsListener = repository.observeLiveJoinRequests(
                sessionId: cleanSessionId,
                hostId: hostUid,
                onUpdate: { [weak self] requests in
                    guard let self else { return }
                    Task { @MainActor in
                        self.joinRequests = requests
                    }
                },
                onError: { [weak self] error in
                    guard let self else { return }
                    Task { @MainActor in
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            )
        } else {
            blockedUsersListener = repository.observeCurrentUserBlockedFromLive(
                sessionId: cleanSessionId,
                userId: cleanUserId,
                onUpdate: { [weak self] isBlocked in
                    guard let self else { return }
                    Task { @MainActor in
                        let wasBlocked = self.isCurrentUserBlocked
                        self.isCurrentUserBlocked = isBlocked
                        if isBlocked && !wasBlocked {
                            self.errorMessage = "You have been removed from interacting in this live stream."
                        }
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
    }

    func disconnect() {
        viewerHeartbeatTask?.cancel()
        viewerHeartbeatTask = nil

        let existingSessionId = sessionId
        let existingUserId = currentUserId

        sessionListener?.remove()
        likesListener?.remove()
        commentsListener?.remove()
        viewersListener?.remove()
        blockedUsersListener?.remove()
        joinRequestsListener?.remove()
        currentUserJoinRequestListener?.remove()
        sessionListener = nil
        likesListener = nil
        commentsListener = nil
        viewersListener = nil
        blockedUsersListener = nil
        joinRequestsListener = nil
        currentUserJoinRequestListener = nil

        if !existingSessionId.isEmpty && !existingUserId.isEmpty {
            Task {
                try? await repository.clearLiveViewerPresence(sessionId: existingSessionId, userId: existingUserId)
            }
        }

        sessionId = ""
        currentUserId = ""
        currentUserName = ""
        likeCount = 0
        commentCount = 0
        comments = []
        isLiked = false
        statusMessage = nil
        viewerCount = 0
        viewers = []
        blockedViewers = []
        chatEnabled = true
        isCurrentUserBlocked = false
        viewAccessMode = .public
        stageAccessMode = .requestToJoin
        replayVisibility = .ownerOnly
        notifyFollowers = true
        archiveStatus = nil
        archiveUploadStatus = nil
        archivePrimaryFile = nil
        archiveObjectPrefix = nil
        archiveError = nil
        joinRequests = []
        currentUserJoinRequest = nil
        currentUserVisibleInAudience = true
    }

    func toggleLike() {
        guard isSessionActive && !isCurrentUserBlocked else { return }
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

    func sendComment(text: String) {
        guard canComment else { return }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard !sessionId.isEmpty else { return }
        guard !currentUserId.isEmpty else { return }
        let authorName = currentUserName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authorName.isEmpty else {
            errorMessage = "Your live profile is still loading. Try again in a moment."
            return
        }
        guard canSendCommentNow() else {
            errorMessage = "You're commenting too quickly. Please wait a moment."
            return
        }

        errorMessage = nil
        Task {
            do {
                try await repository.postLiveComment(
                    sessionId: sessionId,
                    authorId: currentUserId,
                    authorName: authorName,
                    text: cleanText
                )
                await MainActor.run {
                    self.recordCommentSent()
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    private func canSendCommentNow() -> Bool {
        let now = Date()
        if let lastCommentSentAt, now.timeIntervalSince(lastCommentSentAt) < commentMinInterval {
            return false
        }
        recentCommentSentAt = recentCommentSentAt.filter { now.timeIntervalSince($0) < 60 }
        return recentCommentSentAt.count < commentMaxPerMinute
    }

    private func recordCommentSent() {
        let now = Date()
        lastCommentSentAt = now
        recentCommentSentAt.append(now)
        recentCommentSentAt = recentCommentSentAt.filter { now.timeIntervalSince($0) < 60 }
    }

    func setChatEnabled(_ isEnabled: Bool, hostUid: String) {
        guard isCurrentUserHost else { return }
        guard !sessionId.isEmpty else { return }
        errorMessage = nil
        let previous = chatEnabled
        chatEnabled = isEnabled

        Task {
            do {
                try await repository.setLiveChatEnabled(
                    sessionId: sessionId,
                    hostUid: hostUid,
                    isEnabled: isEnabled
                )
            } catch {
                await MainActor.run {
                    self.chatEnabled = previous
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func requestStageAccess(hostUid: String) {
        guard canRequestStageJoin else { return }
        guard !sessionId.isEmpty, !currentUserId.isEmpty else { return }
        errorMessage = nil

        Task {
            do {
                try await repository.submitLiveJoinRequest(
                    sessionId: sessionId,
                    hostUid: hostUid,
                    volunteerId: currentUserId,
                    volunteerName: currentUserName
                )
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func cancelStageRequest() {
        guard !sessionId.isEmpty, !currentUserId.isEmpty else { return }
        errorMessage = nil

        Task {
            do {
                try await repository.cancelLiveJoinRequest(sessionId: sessionId, userId: currentUserId)
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func setJoinRequestStatus(viewerId: String, status: LiveJoinRequestStatus, hostUid: String) {
        guard isCurrentUserHost else { return }
        let cleanViewerId = viewerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanViewerId.isEmpty else { return }
        errorMessage = nil

        Task {
            do {
                try await repository.setLiveJoinRequestStatus(
                    sessionId: sessionId,
                    hostUid: hostUid,
                    viewerId: cleanViewerId,
                    status: status
                )
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func setReplayVisibility(_ visibility: LiveReplayVisibility, hostUid: String) {
        Task { _ = await applyReplayVisibility(visibility, hostUid: hostUid) }
    }

    /// Persists the visibility before returning so follow-up share/post calls see the new value server-side.
    @discardableResult
    func applyReplayVisibility(_ visibility: LiveReplayVisibility, hostUid: String) async -> Bool {
        guard isCurrentUserHost else { return false }
        let previous = replayVisibility
        replayVisibility = visibility
        errorMessage = nil
        do {
            try await repository.setReplayVisibility(
                sessionId: sessionId,
                hostUid: hostUid,
                visibility: visibility
            )
            return true
        } catch {
            replayVisibility = previous
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func setViewerBlocked(userId: String, displayName: String, isBlocked: Bool, hostUid: String) {
        guard isCurrentUserHost else { return }
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUserId.isEmpty, cleanUserId != currentUserId else { return }
        errorMessage = nil

        Task {
            do {
                try await repository.setViewerBlocked(
                    sessionId: sessionId,
                    hostUid: hostUid,
                    viewerId: cleanUserId,
                    viewerDisplayName: displayName,
                    isBlocked: isBlocked
                )
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func setCurrentUserVisibleInAudience(_ isVisible: Bool) {
        guard !isCurrentUserHost else {
            currentUserVisibleInAudience = true
            return
        }
        guard !sessionId.isEmpty, !currentUserId.isEmpty else { return }
        let previous = currentUserVisibleInAudience
        currentUserVisibleInAudience = isVisible
        errorMessage = nil

        Task {
            do {
                try await repository.setLiveViewerVisibility(
                    sessionId: sessionId,
                    userId: currentUserId,
                    isVisibleToAudience: isVisible
                )
            } catch {
                await MainActor.run {
                    self.currentUserVisibleInAudience = previous
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    // The server ends host sessions whose presence heartbeat goes stale, so transient failures
    // must keep retrying instead of silently stopping the loop.
    private func pushViewerPresenceLoop() async {
        let heartbeatInterval: UInt64 = 25
        var consecutiveFailures = 0

        while !Task.isCancelled {
            guard !sessionId.isEmpty, !currentUserId.isEmpty, isSessionActive else { return }

            do {
                try await repository.upsertLiveViewerPresence(
                    sessionId: sessionId,
                    userId: currentUserId,
                    displayName: currentUserName,
                    isHost: isCurrentUserHost,
                    isVisibleToAudience: currentUserVisibleInAudience
                )
                consecutiveFailures = 0
            } catch {
                guard !Task.isCancelled else { return }
                let nsError = error as NSError
                if nsError.domain == FirestoreErrorDomain,
                   nsError.code == FirestoreErrorCode.permissionDenied.rawValue {
                    errorMessage = isCurrentUserHost
                        ? "Your live presence couldn’t be verified, so the stream may end automatically. Make sure your profile name is set, then restart the stream."
                        : "Your viewer presence couldn’t be verified for this stream."
                    return
                }
                consecutiveFailures += 1
                if consecutiveFailures == 3 {
                    errorMessage = AppErrorMapper.message(from: error)
                }
            }

            let delaySeconds = consecutiveFailures == 0
                ? heartbeatInterval
                : min(heartbeatInterval, UInt64(1) << UInt64(min(consecutiveFailures, 4)))
            try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
        }
    }
}

private struct LiveRoomInlineChatOverlay: View {
    private let maxVisibleComments = 8
    private let maxCommentLength = 500
    private let bottomAnchor = "inline-live-chat-bottom"

    let comments: [LiveRoomCommentRecord]
    let canSend: Bool
    let composerPlaceholder: String
    let hostDisplayName: String
    let hostUserId: String
    let onSend: (String) -> Void
    let onExpand: () -> Void

    @State private var draft = ""

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedHostName: String {
        hostDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var normalizedHostUserId: String {
        hostUserId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var recentComments: [LiveRoomCommentRecord] {
        comments
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
            .suffix(maxVisibleComments)
            .map { $0 }
    }

    private func isHostComment(_ comment: LiveRoomCommentRecord) -> Bool {
        if !normalizedHostUserId.isEmpty {
            return comment.authorId.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedHostUserId
        }
        return comment.authorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedHostName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onExpand) {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.caption.weight(.bold))
                    Text("Live chat")
                        .font(.caption.weight(.bold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(.white.opacity(0.9))
            }
            .buttonStyle(.plain)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        if recentComments.isEmpty {
                            Text(canSend ? "Say hello to start the chat." : "Chat is read-only.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))
                                .padding(.vertical, 4)
                        } else {
                            ForEach(recentComments) { comment in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(comment.authorName)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(isHostComment(comment) ? LivePalette.teal : .white.opacity(0.92))
                                    Text(comment.text)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.95))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.black.opacity(0.42))
                                )
                            }
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(bottomAnchor)
                    }
                }
                .frame(maxHeight: 168)
                .onAppear {
                    scrollToLatest(proxy, animated: false)
                }
                .onChange(of: comments.count) { _, _ in
                    scrollToLatest(proxy, animated: true)
                }
            }

            if canSend {
                HStack(spacing: 8) {
                    TextField(composerPlaceholder, text: $draft)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.black.opacity(0.45))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                                )
                        )
                        .onChange(of: draft) { _, newValue in
                            if newValue.count > maxCommentLength {
                                draft = String(newValue.prefix(maxCommentLength))
                            }
                        }

                    Button {
                        let clean = trimmedDraft
                        guard !clean.isEmpty else { return }
                        onSend(clean)
                        draft = ""
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.pink.gradient))
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmedDraft.isEmpty)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.28))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !recentComments.isEmpty else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        }
    }
}

private struct LiveWatchChatPanel: View {
    private enum ChatMode: String, CaseIterable, Identifiable {
        case top
        case live

        var id: String { rawValue }

        var title: String {
            switch self {
            case .top: return "Top chat"
            case .live: return "Live chat"
            }
        }
    }

    private let maxCommentLength = 500
    private let bottomAnchor = "watch-chat-bottom"

    let comments: [LiveRoomCommentRecord]
    let canSend: Bool
    let composerPlaceholder: String
    let statusMessage: String?
    let hostDisplayName: String
    let hostUserId: String
    let isSessionActive: Bool
    @Binding var isComposerFocused: Bool
    let onSend: (String) -> Void

    @State private var draft = ""
    @State private var chatMode: ChatMode = .live
    @FocusState private var composerFocused: Bool

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isHostComment(_ comment: LiveRoomCommentRecord) -> Bool {
        let hostId = hostUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hostId.isEmpty {
            return comment.authorId.trimmingCharacters(in: .whitespacesAndNewlines) == hostId
        }
        return comment.authorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == hostDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var displayedComments: [LiveRoomCommentRecord] {
        switch chatMode {
        case .live:
            return comments.sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        case .top:
            return comments.sorted { lhs, rhs in
                let lhsIsHost = isHostComment(lhs)
                let rhsIsHost = isHostComment(rhs)
                if lhsIsHost != rhsIsHost {
                    return lhsIsHost
                }
                return (lhs.createdAt ?? .distantPast) > (rhs.createdAt ?? .distantPast)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Chat", selection: $chatMode) {
                        ForEach(ChatMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isSessionActive ? chatMode.title : "Chat replay")
                            .font(.subheadline.weight(.bold))
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
                Text("\(comments.count) messages")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if displayedComments.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                Text(canSend ? "Welcome to live chat! Say hi." : "No messages yet.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        } else {
                            ForEach(displayedComments) { comment in
                                chatRow(comment)
                            }
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(bottomAnchor)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .onAppear { scrollToLatest(proxy, animated: false) }
                .onChange(of: comments.count) { _, _ in scrollToLatest(proxy, animated: true) }
                .onChange(of: chatMode) { _, _ in scrollToLatest(proxy, animated: false) }
                .onChange(of: composerFocused) { _, _ in scrollToLatest(proxy, animated: true) }
            }

            Divider()

            if let statusMessage, !statusMessage.isEmpty, !canSend {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            } else {
                HStack(spacing: 10) {
                    TextField(composerPlaceholder, text: $draft, axis: .vertical)
                        .lineLimit(1...3)
                        .font(.subheadline)
                        .focused($composerFocused)
                        .submitLabel(.send)
                        .onSubmit(send)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule(style: .continuous).fill(Color(.tertiarySystemFill)))
                        .disabled(!canSend)
                        .onChange(of: draft) { _, newValue in
                            if newValue.count > maxCommentLength {
                                draft = String(newValue.prefix(maxCommentLength))
                            }
                        }

                    Button(action: send) {
                        Image(systemName: "paperplane.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(trimmedDraft.isEmpty ? Color.secondary : Color.accentColor)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmedDraft.isEmpty || !canSend)
                    .accessibilityLabel("Send message")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .onChange(of: composerFocused) { _, focused in
            isComposerFocused = focused
        }
    }

    private func chatRow(_ comment: LiveRoomCommentRecord) -> some View {
        let isHost = isHostComment(comment)
        return HStack(alignment: .top, spacing: 10) {
            LiveChannelAvatar(name: comment.authorName, size: 24)
            Text("\(Text(comment.authorName).fontWeight(.semibold).foregroundStyle(isHost ? LivePalette.accent : Color.secondary))  \(comment.text)")
                .font(.footnote)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            .modifier(LiveHostCommentHighlight(isHost: isHost))
            Spacer(minLength: 0)
        }
    }

    private func send() {
        let clean = trimmedDraft
        guard canSend, !clean.isEmpty else { return }
        onSend(clean)
        draft = ""
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard chatMode == .live else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        }
    }
}

private struct LiveHostCommentHighlight: ViewModifier {
    let isHost: Bool

    func body(content: Content) -> some View {
        if isHost {
            content
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.yellow.opacity(0.9))
                )
                .environment(\.colorScheme, .light)
        } else {
            content
        }
    }
}

private struct LiveRoomCommentsSheet: View {
    private enum ChatMode: String, CaseIterable, Identifiable {
        case top
        case live

        var id: String { rawValue }

        var title: String {
            switch self {
            case .top: return "Top chat"
            case .live: return "Live chat"
            }
        }
    }

    private let maxCommentLength = 500
    private let liveChatBottomAnchor = "live-chat-bottom-anchor"
    let comments: [LiveRoomCommentRecord]
    let canSend: Bool
    let composerPlaceholder: String
    let statusMessage: String?
    let hostDisplayName: String
    let hostUserId: String
    let isSessionActive: Bool
    let onSend: (String) -> Void
    let currentUserId: String
    let blockedUserIds: Set<String>
    let sessionPath: String
    let onDeleteComment: (LiveRoomCommentRecord) async -> Void
    let onSubmitReport: (ContentReportTarget, ContentReportReason, String, Bool) async -> Bool
    let onBlockUser: (String, String) async -> Void

    @State private var text = ""
    @State private var chatMode: ChatMode
    @State private var reportTarget: ContentReportTarget?
    @State private var pendingDeleteComment: LiveRoomCommentRecord?
    @State private var pendingBlockComment: LiveRoomCommentRecord?
    @State private var showTerms = false
    @Environment(\.dismiss) private var dismiss

    init(
        comments: [LiveRoomCommentRecord],
        canSend: Bool,
        composerPlaceholder: String,
        statusMessage: String?,
        hostDisplayName: String,
        hostUserId: String,
        isSessionActive: Bool,
        onSend: @escaping (String) -> Void,
        currentUserId: String,
        blockedUserIds: Set<String>,
        sessionPath: String,
        onDeleteComment: @escaping (LiveRoomCommentRecord) async -> Void,
        onSubmitReport: @escaping (ContentReportTarget, ContentReportReason, String, Bool) async -> Bool,
        onBlockUser: @escaping (String, String) async -> Void
    ) {
        self.currentUserId = currentUserId
        self.blockedUserIds = blockedUserIds
        self.sessionPath = sessionPath
        self.onDeleteComment = onDeleteComment
        self.onSubmitReport = onSubmitReport
        self.onBlockUser = onBlockUser
        self.comments = comments
        self.canSend = canSend
        self.composerPlaceholder = composerPlaceholder
        self.statusMessage = statusMessage
        self.hostDisplayName = hostDisplayName
        self.hostUserId = hostUserId
        self.isSessionActive = isSessionActive
        self.onSend = onSend
        _chatMode = State(initialValue: isSessionActive ? .live : .top)
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedHostName: String {
        hostDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var normalizedHostUserId: String {
        hostUserId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isHostComment(_ comment: LiveRoomCommentRecord) -> Bool {
        if !normalizedHostUserId.isEmpty {
            return comment.authorId.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedHostUserId
        }
        return comment.authorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedHostName
    }

    private var displayedComments: [LiveRoomCommentRecord] {
        switch chatMode {
        case .live:
            return comments.sorted { lhs, rhs in
                (lhs.createdAt ?? .distantPast) < (rhs.createdAt ?? .distantPast)
            }
        case .top:
            return comments.sorted { lhs, rhs in
                let lhsIsHost = isHostComment(lhs)
                let rhsIsHost = isHostComment(rhs)
                if lhsIsHost != rhsIsHost {
                    return lhsIsHost
                }
                return (lhs.createdAt ?? .distantPast) > (rhs.createdAt ?? .distantPast)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    VStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(isSessionActive ? "Live Chat" : "Chat Replay")
                                    .font(.headline.weight(.bold))
                                Spacer(minLength: 0)
                                Text("\(displayedComments.count) messages")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(isSessionActive
                                 ? "Switch between Top chat and Live chat, then jump back into the stream anytime."
                                 : "Saved chat stays with the replay, similar to a live chat replay panel.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Picker("Chat Mode", selection: $chatMode) {
                            ForEach(ChatMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        if !isSessionActive {
                            HStack {
                                Label("Chat Replay", systemImage: "arrow.trianglehead.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if displayedComments.isEmpty {
                                VStack(spacing: 10) {
                                    Image(systemName: isSessionActive ? "bubble.left.and.bubble.right" : "text.bubble")
                                        .font(.title2)
                                        .foregroundStyle(.secondary)
                                    Text(canSend
                                         ? "No messages yet. Start the conversation."
                                         : "No chat replay is available yet for this stream.")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(isSessionActive
                                         ? "Messages sent here appear in the live room and can stay with replay."
                                         : "Replay chat appears here after the stream has messages to save.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity, minHeight: 180)
                            } else {
                                ForEach(displayedComments) { comment in
                                    let isHostComment = isHostComment(comment)
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(comment.authorName)
                                                .font(.caption.weight(.semibold))
                                            if isHostComment {
                                                Text("HOST")
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundStyle(LivePalette.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(
                                                        Capsule(style: .continuous)
                                                            .fill(LivePalette.accent.opacity(0.12))
                                                    )
                                            }
                                            Spacer(minLength: 0)
                                            Text((comment.createdAt ?? Date()).formatted(date: .omitted, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            liveCommentActionsMenu(comment)
                                        }
                                        Text(comment.text)
                                            .font(.subheadline)
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Color(.secondarySystemGroupedBackground))
                                    )
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(liveChatBottomAnchor)
                        }
                        .padding(14)
                    }
                    .onAppear {
                        scrollToLatestIfNeeded(proxy, animated: false)
                    }
                    .onChange(of: comments.count) { _, _ in
                        scrollToLatestIfNeeded(proxy, animated: true)
                    }
                    .onChange(of: displayedComments.last?.id) { _, _ in
                        scrollToLatestIfNeeded(proxy, animated: true)
                    }
                    .onChange(of: chatMode) { _, _ in
                        scrollToLatestIfNeeded(proxy, animated: false)
                    }

                    if let statusMessage, !statusMessage.isEmpty {
                        HStack {
                            Text(statusMessage)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                    }

                    HStack(spacing: 8) {
                        TextField(composerPlaceholder, text: $text, axis: .vertical)
                            .lineLimit(1...3)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                            .disabled(!canSend)
                            .onChange(of: text) { _, newValue in
                                if newValue.count > maxCommentLength {
                                    text = String(newValue.prefix(maxCommentLength))
                                }
                            }

                        Button("Send") {
                            let clean = trimmedText
                            guard !clean.isEmpty else { return }
                            guard CommunityTermsAcceptance.isAccepted(uid: currentUserId) else {
                                showTerms = true
                                return
                            }
                            onSend(clean)
                            text = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmedText.isEmpty || !canSend)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thinMaterial)

                    HStack {
                        Spacer()
                        Text("\(trimmedText.count)/\(maxCommentLength)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                    }
                }
            }
        }
        .navigationTitle("Live Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
        .sheet(item: $reportTarget) { target in
            ContentReportSheet(
                target: target,
                isAlreadyBlocked: blockedUserIds.contains(target.reportedUid)
            ) { reason, details, alsoBlock in
                await onSubmitReport(target, reason, details, alsoBlock)
            }
        }
        .sheet(isPresented: $showTerms) {
            CommunityTermsSheet {
                CommunityTermsAcceptance.accept(uid: currentUserId)
            }
        }
        .confirmationDialog(
            "Delete this comment?",
            isPresented: Binding(
                get: { pendingDeleteComment != nil },
                set: { if !$0 { pendingDeleteComment = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let comment = pendingDeleteComment else { return }
                pendingDeleteComment = nil
                Task { await onDeleteComment(comment) }
            }
            Button("Cancel", role: .cancel) { pendingDeleteComment = nil }
        }
        .confirmationDialog(
            "Block \(pendingBlockComment?.authorName ?? "this user")?",
            isPresented: Binding(
                get: { pendingBlockComment != nil },
                set: { if !$0 { pendingBlockComment = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Block", role: .destructive) {
                guard let comment = pendingBlockComment else { return }
                pendingBlockComment = nil
                Task { await onBlockUser(comment.authorId, comment.authorName) }
            }
            Button("Cancel", role: .cancel) { pendingBlockComment = nil }
        } message: {
            Text("You won't see their comments, posts or live streams.")
        }
    }

    @ViewBuilder
    private func liveCommentActionsMenu(_ comment: LiveRoomCommentRecord) -> some View {
        let authorId = comment.authorId.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOwnComment = !authorId.isEmpty && authorId == currentUserId
        let isHost = !normalizedHostUserId.isEmpty && normalizedHostUserId == currentUserId
        let canDelete = isOwnComment || isHost
        let canReport = !authorId.isEmpty && !isOwnComment

        if canDelete || canReport {
            Menu {
                if canReport {
                    Button {
                        reportTarget = ContentReportTarget(
                            kind: .liveComment,
                            reportedUid: authorId,
                            reportedName: comment.authorName,
                            contextLabel: "Live comment: \(ContentReportTarget.preview(comment.text))",
                            contentPath: sessionPath.isEmpty ? nil : "\(sessionPath)/comments/\(comment.id)"
                        )
                    } label: {
                        Label("Report Comment", systemImage: "flag")
                    }
                    if !blockedUserIds.contains(authorId) {
                        Button(role: .destructive) {
                            pendingBlockComment = comment
                        } label: {
                            Label("Block \(comment.authorName)", systemImage: "hand.raised")
                        }
                    }
                }
                if canDelete {
                    Button(role: .destructive) {
                        pendingDeleteComment = comment
                    } label: {
                        Label("Delete Comment", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Comment options")
        }
    }

    private func scrollToLatestIfNeeded(_ proxy: ScrollViewProxy, animated: Bool) {
        guard chatMode == .live, !displayedComments.isEmpty else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(liveChatBottomAnchor, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(liveChatBottomAnchor, anchor: .bottom)
            }
        }
    }
}

private enum LiveRoomSafetyAction {
    case reportStream
    case blockHost
}

private struct LiveRoomToolsSheet: View {
    let sessionTitle: String
    let hostName: String
    let shareURL: URL
    let shareText: String
    let isHost: Bool
    let canShareLive: Bool
    let isSharingLive: Bool
    let viewAccessMode: LiveViewAccessMode
    let stageAccessMode: LiveStageAccessMode
    let replayVisibility: LiveReplayVisibility
    let isSessionActive: Bool
    let archiveStatus: String?
    let archivePrimaryFile: String?
    let archiveObjectPrefix: String?
    let isReplayPlaybackReady: Bool
    let viewerCount: Int
    let activeViewers: [LiveViewerPresenceRecord]
    let blockedViewers: [LiveBlockedViewerRecord]
    let joinRequests: [LiveJoinRequestRecord]
    let chatEnabled: Bool
    let canShareReplay: Bool
    let isSharingReplay: Bool
    let canPostReplayToMindLoom: Bool
    let isPostingReplayToMindLoom: Bool
    let canShareLiveToMindLoom: Bool
    let isPostingLiveToMindLoom: Bool
    let currentUserVisibleInAudience: Bool
    let canToggleAudienceVisibility: Bool
    let onToggleChat: (Bool) -> Void
    let onSetViewerBlocked: (String, String, Bool) -> Void
    let onSetReplayVisibility: (LiveReplayVisibility) -> Void
    let onSetJoinRequestStatus: (String, LiveJoinRequestStatus) -> Void
    let onShareLive: () -> Void
    let onShareReplay: () -> Void
    let onPostReplayToMindLoom: () -> Void
    let onShareLiveToMindLoom: () -> Void
    let onSetCurrentUserVisibleInAudience: (Bool) -> Void
    let onReportStream: (() -> Void)?
    let onBlockHost: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var selectedReplayVisibility: LiveReplayVisibility

    private var moderationCandidates: [LiveViewerPresenceRecord] {
        var byId: [String: LiveViewerPresenceRecord] = [:]
        for viewer in activeViewers {
            let cleanId = viewer.userId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanId.isEmpty else { continue }
            let role = viewer.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard role != "HOST" else { continue }
            byId[cleanId] = viewer
        }
        return byId.values.sorted { lhs, rhs in
            let lhsVisibility = lhs.isVisibleToAudience ? 0 : 1
            let rhsVisibility = rhs.isVisibleToAudience ? 0 : 1
            if lhsVisibility != rhsVisibility {
                return lhsVisibility < rhsVisibility
            }
            let l = lhs.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let r = rhs.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return l < r
        }
    }

    private var blockedIds: Set<String> {
        Set(blockedViewers.map(\.userId))
    }

    private var pendingJoinRequests: [LiveJoinRequestRecord] {
        joinRequests.filter { $0.status == .pending }
    }

    private var visibleAudienceMembers: [LiveViewerPresenceRecord] {
        moderationCandidates.filter { viewer in
            viewer.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != "HOST"
                && viewer.isVisibleToAudience
        }
    }

    init(
        sessionTitle: String,
        hostName: String,
        shareURL: URL,
        shareText: String,
        isHost: Bool,
        canShareLive: Bool,
        isSharingLive: Bool,
        viewAccessMode: LiveViewAccessMode,
        stageAccessMode: LiveStageAccessMode,
        replayVisibility: LiveReplayVisibility,
        isSessionActive: Bool,
        archiveStatus: String?,
        archivePrimaryFile: String?,
        archiveObjectPrefix: String?,
        isReplayPlaybackReady: Bool,
        viewerCount: Int,
        activeViewers: [LiveViewerPresenceRecord],
        blockedViewers: [LiveBlockedViewerRecord],
        joinRequests: [LiveJoinRequestRecord],
        chatEnabled: Bool,
        canShareReplay: Bool,
        isSharingReplay: Bool,
        canPostReplayToMindLoom: Bool,
        isPostingReplayToMindLoom: Bool,
        canShareLiveToMindLoom: Bool,
        isPostingLiveToMindLoom: Bool,
        currentUserVisibleInAudience: Bool,
        canToggleAudienceVisibility: Bool,
        onToggleChat: @escaping (Bool) -> Void,
        onSetViewerBlocked: @escaping (String, String, Bool) -> Void,
        onSetReplayVisibility: @escaping (LiveReplayVisibility) -> Void,
        onSetJoinRequestStatus: @escaping (String, LiveJoinRequestStatus) -> Void,
        onShareLive: @escaping () -> Void,
        onShareReplay: @escaping () -> Void,
        onPostReplayToMindLoom: @escaping () -> Void,
        onShareLiveToMindLoom: @escaping () -> Void,
        onSetCurrentUserVisibleInAudience: @escaping (Bool) -> Void,
        onReportStream: (() -> Void)? = nil,
        onBlockHost: (() -> Void)? = nil
    ) {
        self.onReportStream = onReportStream
        self.onBlockHost = onBlockHost
        self.sessionTitle = sessionTitle
        self.hostName = hostName
        self.shareURL = shareURL
        self.shareText = shareText
        self.isHost = isHost
        self.canShareLive = canShareLive
        self.isSharingLive = isSharingLive
        self.viewAccessMode = viewAccessMode
        self.stageAccessMode = stageAccessMode
        self.replayVisibility = replayVisibility
        self.isSessionActive = isSessionActive
        self.archiveStatus = archiveStatus
        self.archivePrimaryFile = archivePrimaryFile
        self.archiveObjectPrefix = archiveObjectPrefix
        self.isReplayPlaybackReady = isReplayPlaybackReady
        self.viewerCount = viewerCount
        self.activeViewers = activeViewers
        self.blockedViewers = blockedViewers
        self.joinRequests = joinRequests
        self.chatEnabled = chatEnabled
        self.canShareReplay = canShareReplay
        self.isSharingReplay = isSharingReplay
        self.canPostReplayToMindLoom = canPostReplayToMindLoom
        self.isPostingReplayToMindLoom = isPostingReplayToMindLoom
        self.canShareLiveToMindLoom = canShareLiveToMindLoom
        self.isPostingLiveToMindLoom = isPostingLiveToMindLoom
        self.currentUserVisibleInAudience = currentUserVisibleInAudience
        self.canToggleAudienceVisibility = canToggleAudienceVisibility
        self.onToggleChat = onToggleChat
        self.onSetViewerBlocked = onSetViewerBlocked
        self.onSetReplayVisibility = onSetReplayVisibility
        self.onSetJoinRequestStatus = onSetJoinRequestStatus
        self.onShareLive = onShareLive
        self.onShareReplay = onShareReplay
        self.onPostReplayToMindLoom = onPostReplayToMindLoom
        self.onShareLiveToMindLoom = onShareLiveToMindLoom
        self.onSetCurrentUserVisibleInAudience = onSetCurrentUserVisibleInAudience
        _selectedReplayVisibility = State(initialValue: replayVisibility)
    }

    var body: some View {
        List {
            if !isHost, onReportStream != nil || onBlockHost != nil {
                Section("Safety") {
                    if let onReportStream {
                        Button(role: .destructive) {
                            onReportStream()
                            dismiss()
                        } label: {
                            Label("Report this live stream", systemImage: "flag")
                        }
                    }
                    if let onBlockHost {
                        Button(role: .destructive) {
                            onBlockHost()
                            dismiss()
                        } label: {
                            Label("Block \(hostName)", systemImage: "hand.raised")
                        }
                    }
                }
            }

            Section("Stream") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(sessionTitle)
                        .font(.headline)
                    Text("Hosted by \(hostName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(shareText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label("Watch Access: \(viewAccessMode.title)", systemImage: "eye")
                    Label("Stage Access: \(stageAccessMode.title)", systemImage: "person.crop.rectangle.stack.fill")
                    Label("Replay Visibility: \(replayVisibility.title)", systemImage: "play.rectangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if isSessionActive {
                    if canShareLive {
                        Button(action: onShareLive) {
                            Label(isSharingLive ? "Preparing Audience Link..." : "Invite Audience", systemImage: "square.and.arrow.up")
                        }
                        .disabled(isSharingLive)
                    } else if viewAccessMode.isOpenToFeedAudience {
                        ShareLink(item: shareURL, subject: Text("Join my live stream")) {
                            Label("Share Stream", systemImage: "square.and.arrow.up")
                        }
                    }
                } else if canShareReplay {
                    Button(action: onShareReplay) {
                        Label(isSharingReplay ? "Preparing Replay Link..." : "Share Replay Link", systemImage: "square.and.arrow.up")
                    }
                    .disabled(isSharingReplay || isPostingReplayToMindLoom)
                }

                if !isSessionActive, canPostReplayToMindLoom {
                    Button(action: onPostReplayToMindLoom) {
                        Label(
                            isPostingReplayToMindLoom ? "Posting to MindLoom..." : "Post to MindLoom",
                            systemImage: "sparkles"
                        )
                    }
                    .disabled(isPostingReplayToMindLoom || isSharingReplay)
                }

                if isSessionActive, canShareLiveToMindLoom {
                    Button(action: onShareLiveToMindLoom) {
                        Label(
                            isPostingLiveToMindLoom ? "Sharing to MindLoom..." : "Share to MindLoom",
                            systemImage: "sparkles"
                        )
                    }
                    .disabled(isPostingLiveToMindLoom || isSharingLive)
                }

                Button {
                    UIPasteboard.general.string = shareURL.absoluteString
                    copied = true
                } label: {
                    Label(
                        copied ? "Link Copied" : (isSessionActive ? "Copy Audience Link" : "Copy Session Link"),
                        systemImage: copied ? "checkmark.circle.fill" : "link"
                    )
                }
            }

            Section("Audience Snapshot") {
                Label("Active viewers: \(viewerCount)", systemImage: "person.2.fill")
                Label("Visible audience: \(visibleAudienceMembers.count)", systemImage: "person.crop.circle.badge.checkmark")
                Label("Blocked from stream: \(blockedViewers.count)", systemImage: "hand.raised.fill")
                Label(chatEnabled ? "Live chat is enabled" : "Live chat is off", systemImage: chatEnabled ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.exclamationmark.bubble.right.fill")
            }

            if canToggleAudienceVisibility {
                Section("Audience Privacy") {
                    Toggle(
                        "Show me in the audience list",
                        isOn: Binding(
                            get: { currentUserVisibleInAudience },
                            set: { onSetCurrentUserVisibleInAudience($0) }
                        )
                    )

                    Text("Turning this off keeps your viewer count active, but hides your name from the public audience list.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Visible Audience") {
                if visibleAudienceMembers.isEmpty {
                    Text("No viewers are sharing their names right now.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(visibleAudienceMembers) { viewer in
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(viewer.displayName)
                                    .font(.subheadline.weight(.semibold))
                                Text("Watching live")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }

            if isHost {
                Section("Replay Storage") {
                    if let archiveStatus, !archiveStatus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label("Archive Status: \(archiveStatus)", systemImage: "externaldrive.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let archiveObjectPrefix, !archiveObjectPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Storage Path")
                                .font(.caption.weight(.semibold))
                            Text(archiveObjectPrefix)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    if let archivePrimaryFile, !archivePrimaryFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Primary Replay File")
                                .font(.caption.weight(.semibold))
                            Text(archivePrimaryFile)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    if isReplayPlaybackReady {
                        Text("Replay playback inside the app opens through a short-lived signed link. Posting to MindLoom also uses a signed replay URL instead of exposing the raw archive file.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if (archiveStatus == nil || archiveStatus?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true)
                        && (archiveObjectPrefix == nil || archiveObjectPrefix?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true)
                        && (archivePrimaryFile == nil || archivePrimaryFile?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true) {
                        Text("Replay storage details will appear here after the archive service starts and finishes processing.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Replay Controls") {
                    Picker("Replay Visibility", selection: $selectedReplayVisibility) {
                        Text(LiveReplayVisibility.ownerOnly.title).tag(LiveReplayVisibility.ownerOnly)
                        Text(LiveReplayVisibility.sharedLink.title).tag(LiveReplayVisibility.sharedLink)
                        Text(LiveReplayVisibility.followersOnly.title).tag(LiveReplayVisibility.followersOnly)
                        Text(LiveReplayVisibility.public.title).tag(LiveReplayVisibility.public)
                    }
                    .pickerStyle(.menu)
                    .onChange(of: selectedReplayVisibility) { _, newValue in
                        guard newValue != replayVisibility else { return }
                        onSetReplayVisibility(newValue)
                    }
                    .onChange(of: replayVisibility) { _, confirmed in
                        if selectedReplayVisibility != confirmed {
                            selectedReplayVisibility = confirmed
                        }
                    }

                    if canShareReplay {
                        Button(action: onShareReplay) {
                            Label(isSharingReplay ? "Preparing Replay Link..." : "Share Replay Link", systemImage: "paperplane.fill")
                        }
                        .disabled(isSharingReplay || isPostingReplayToMindLoom)
                    }

                    if canPostReplayToMindLoom {
                        Button(action: onPostReplayToMindLoom) {
                            Label(isPostingReplayToMindLoom ? "Posting to MindLoom..." : "Post to MindLoom", systemImage: "sparkles")
                        }
                        .disabled(isPostingReplayToMindLoom || isSharingReplay)

                        Text("Posting to MindLoom turns this replay into a regular video post viewers can discover from the feed.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if canShareLive {
                    Section("Live Sharing") {
                        Button(action: onShareLive) {
                            Label(isSharingLive ? "Preparing Browser + App Link..." : "Invite For App And Web", systemImage: "paperplane.fill")
                        }
                        .disabled(isSharingLive || isPostingLiveToMindLoom)

                        if canShareLiveToMindLoom {
                            Button(action: onShareLiveToMindLoom) {
                                Label(isPostingLiveToMindLoom ? "Sharing To MindLoom..." : "Share to MindLoom", systemImage: "sparkles")
                            }
                            .disabled(isPostingLiveToMindLoom || isSharingLive)

                            Text("Share to MindLoom posts a live announcement to your feed so followers can discover and join this stream.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text("The invite button prepares a signed link that opens in Volunteers App first and still lets viewers continue on the web without downloading.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Guest Stage Requests") {
                    if pendingJoinRequests.isEmpty {
                        Text("No pending requests right now.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pendingJoinRequests) { request in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(request.volunteerName)
                                    .font(.subheadline.weight(.semibold))
                                Text("Requested to join the stage")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    Button("Approve") {
                                        onSetJoinRequestStatus(request.volunteerId, .accepted)
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button("Decline") {
                                        onSetJoinRequestStatus(request.volunteerId, .rejected)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }

                Section("Chat Controls") {
                    Toggle(isOn: Binding(
                        get: { chatEnabled },
                        set: { onToggleChat($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Enable Live Chat")
                            Text("Turn viewer comments on or off during the stream.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Active Viewers") {
                    if moderationCandidates.isEmpty {
                        Text("No active viewers right now.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(moderationCandidates) { viewer in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(viewer.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    Text(viewer.isVisibleToAudience ? "Watching live" : "Watching live privately")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button(blockedIds.contains(viewer.userId) ? "Unblock" : "Block") {
                                    onSetViewerBlocked(
                                        viewer.userId,
                                        viewer.displayName,
                                        !blockedIds.contains(viewer.userId)
                                    )
                                }
                                .buttonStyle(.bordered)
                                .tint(blockedIds.contains(viewer.userId) ? .green : .red)
                            }
                        }
                    }
                }

                if !blockedViewers.isEmpty {
                    Section("Blocked From Stream") {
                        ForEach(blockedViewers) { blocked in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(blocked.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    Text(blocked.createdAt?.formatted(date: .abbreviated, time: .shortened) ?? "Blocked")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button("Unblock") {
                                    onSetViewerBlocked(blocked.userId, blocked.displayName, false)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            } else {
                Section("About This Stream") {
                    Text(chatEnabled
                        ? "Live chat is currently enabled by the host."
                        : "Live chat is currently turned off by the host.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Live Tools")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }
}
