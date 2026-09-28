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
        case .recording: return .red
        case .processing: return .orange
        case .ready: return .green
        case .failed: return .red
        }
    }
}

private struct LiveArchivePlaybackRoute: Identifiable {
    let id: String
    let title: String
    let url: URL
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

private func resolvedLiveSessionHostUid(_ session: LiveSessionRecord, currentUid: String) -> String {
    let host = (session.hostId ?? session.hostUid ?? currentUid)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanCurrentUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
    return host.isEmpty ? cleanCurrentUid : host
}

private func hostAlignedLiveSession(_ session: LiveSessionRecord, currentUid: String) -> LiveSessionRecord {
    var aligned = session
    let hostUid = resolvedLiveSessionHostUid(session, currentUid: currentUid)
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

struct LiveSessionsView: View {
    let user: AppSessionUser
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @StateObject private var viewModel = LiveSessionsViewModel()
    @State private var activeRoom: LiveRoomRoute?
    @State private var activeReplay: LiveArchivePlaybackRoute?
    @State private var pendingLiveDeepLinkRequestId: UUID?
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var sharingLiveSessionKey: String?
    @State private var openingReplaySessionKey: String?
    @State private var sharingReplaySessionKey: String?
    @State private var postingReplaySessionKey: String?
    @State private var postingLiveToMindLoomSessionKey: String?
    @State private var showHostStudioExpanded = true
    @State private var showHostedBroadcastsExpanded = true
    @State private var showBroadcastPrecheck = false
    @State private var heroPulse = false
    @State private var lastKnownLiveCount = 0
    @State private var mindLoomActionToast: String?
    @State private var mindLoomActionToastToken = UUID()
    @State private var pendingBroadcastDeletion: LiveSessionRecord?

    private let liveRepository = LiveRepository()
    private let communityRepository = CommunityRepository()

    private var availableHostStageAccessModes: [LiveStageAccessMode] {
        LiveStageAccessMode.allCases.filter { mode in
            if mode == .openToAcceptedVolunteers {
                return false
            }
            if viewModel.hostViewAccessMode == .inviteOnly {
                return mode.supportsInviteOnlyAudienceEntry
            }
            return true
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LiveStudioHeroHeader(
                    liveCount: viewModel.liveCount,
                    canHost: viewModel.canHostLive(user: user)
                )
                .scaleEffect(heroPulse ? 1.015 : 1.0)
                .animation(.spring(response: 0.34, dampingFraction: 0.78), value: heroPulse)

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

                liveOverviewCards

                VStack(alignment: .leading, spacing: 12) {
                    LiveModernSectionHeader(
                        "Discover",
                        subtitle: "\(viewModel.filteredSessions.count) shown · \(viewModel.liveCount) live"
                    )
                    LiveModernSearchField(text: $viewModel.query)
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        ForEach(LiveSessionStatusFilter.allCases) { filter in
                            LiveFilterChip(
                                title: filter.title,
                                isSelected: viewModel.statusFilter == filter
                            ) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.statusFilter = filter
                                }
                            }
                        }
                    }
                }

                if viewModel.canHostLive(user: user) {
                    hostStudioSection
                    hostedBroadcastsSection
                }

                VStack(alignment: .leading, spacing: 12) {
                    LiveModernSectionHeader(
                        "Streams",
                        subtitle: "Tap a card to join live or open a saved replay"
                    )

                    if viewModel.isLoading && viewModel.discoverSessions.isEmpty {
                        VStack(spacing: 12) {
                            ForEach(0..<3, id: \.self) { _ in
                                LiveModernSkeletonCard()
                            }
                        }
                    } else if viewModel.discoverSessions.isEmpty {
                        LiveModernCard {
                            VStack(spacing: 8) {
                                Image(systemName: "video.slash")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text(viewModel.hostedSessions.isEmpty
                                     ? "No streams match your filters"
                                     : "No other streams match your filters")
                                    .font(.subheadline.weight(.semibold))
                                Text(viewModel.hostedSessions.isEmpty
                                     ? "Try another status filter or start your own broadcast."
                                     : "Your hosted broadcasts are listed above. Try another filter to discover more rooms.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                    } else {
                        ForEach(viewModel.discoverSessions) { session in
                            liveSessionRow(session)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Live Studio")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $activeRoom) { route in
            MindLoomLiveRoomView(
                session: route.session,
                currentUser: user,
                shareAccessToken: route.shareAccessToken
            )
        }
        .sheet(item: $activeReplay) { route in
            NavigationStack {
                LiveArchivePlayerView(title: route.title, url: route.url)
            }
        }
        .sheet(isPresented: $showShareSheet) {
            LiveSystemShareSheet(activityItems: shareItems)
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
        .sheet(isPresented: $showBroadcastPrecheck) {
            LiveBroadcastPrecheckSheet(
                onCancel: { showBroadcastPrecheck = false },
                onReady: {
                    showBroadcastPrecheck = false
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
            viewModel.startObserving(user: user)
            await viewModel.refresh(user: user)
            lastKnownLiveCount = viewModel.liveCount
            handlePendingDeepLinkIfNeeded()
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

    @ViewBuilder
    private var liveOverviewCards: some View {
        HStack(spacing: 10) {
            LiveModernStatCard(
                title: "Live Now",
                value: "\(viewModel.liveCount)",
                detail: "Active rooms",
                systemImage: "record.circle",
                tint: .red
            )
            LiveModernStatCard(
                title: "Hosting",
                value: viewModel.canHostLive(user: user) ? "Ready" : "View",
                detail: viewModel.canHostLive(user: user) ? "You can broadcast" : "Watch only",
                systemImage: "video.badge.waveform",
                tint: .blue
            )
            LiveModernStatCard(
                title: "Replays",
                value: "\(viewModel.replayReadyCount)",
                detail: "Ready to watch",
                systemImage: "play.rectangle.on.rectangle",
                tint: .green
            )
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
                        tint: .red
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
                        Picker("Who can watch?", selection: $viewModel.hostViewAccessMode) {
                            ForEach(LiveViewAccessMode.allCases.filter { $0 != .acceptedEventVolunteers }) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        Text(viewModel.hostViewAccessMode.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Picker("Who can go on stage?", selection: $viewModel.hostStageAccessMode) {
                            ForEach(availableHostStageAccessModes) { mode in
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
                        Text("Event-linked audience modes stay hidden here until a dedicated linked-launch flow is wired end to end.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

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

                        Toggle("Notify followers when live starts", isOn: $viewModel.hostNotifyFollowers)
                            .font(.subheadline)
                    }
                    .onChange(of: viewModel.hostViewAccessMode) { _, newValue in
                        guard newValue == .inviteOnly else { return }
                        guard !viewModel.hostStageAccessMode.supportsInviteOnlyAudienceEntry else { return }
                        viewModel.hostStageAccessMode = .requestToJoin
                    }

                    if let active = viewModel.activeHostedSession(for: user.uid) {
                        HStack(spacing: 8) {
                            LiveModernChip(title: "You are live", systemImage: "dot.radiowaves.left.and.right", tint: .red)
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
                            tint: .red,
                            isLoading: viewModel.isHostOperationInProgress
                        ) {
                            showBroadcastPrecheck = true
                        }
                    }
                }
            }
        }
    }

    private var liveStudioSupportSummary: String {
        switch user.role {
        case .organizer:
            return "Organizer streams can be used for event rooms, announcements, and post-event replays."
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

    @ViewBuilder
    private func liveSessionRow(_ session: LiveSessionRecord) -> some View {
        let isLive = viewModel.isLiveSession(session)
        let archiveState = LiveArchiveDisplayState(rawStatus: session.archiveStatus)
        let replayReady = liveReplayIsReady(for: session)
        let sessionKey = liveSessionActionKey(for: session)
        let isSharingLive = sharingLiveSessionKey == sessionKey
        let isOpeningReplay = openingReplaySessionKey == sessionKey
        let isSharingReplay = sharingReplaySessionKey == sessionKey
        let isPostingReplay = postingReplaySessionKey == sessionKey
        let isHost = viewModel.isHostedByCurrentUser(session)
        let canWatchReplay = !isLive && replayReady && viewModel.canViewReplay(session)
        let canShareReplay = !isLive && replayReady && isHost
        let canPostReplayToMindLoom = !isLive && replayReady && isHost
        let archiveRowMessage = {
            if archiveState == .notConfigured && !isHost {
                return nil as String?
            }
            if let humanized = humanizeLiveArchiveMessage(
                session.archiveError,
                isHost: isHost,
                state: archiveState
            ) {
                return humanized
            }
            let trimmed = (session.archiveError ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? archiveState?.detail : trimmed
        }()
        let replayAccessHint = {
            guard !isLive, archiveState == .ready else { return nil as String? }
            switch session.resolvedReplayVisibility {
            case .sharedLink:
                return isHost
                    ? "Replay access is through Share Replay. Viewers open the replay from that link."
                    : "Replay access is through the shared replay link."
            case .followersOnly where !isHost:
                return "Replay is available to the host's followers."
            default:
                return nil
            }
        }()

        LiveModernCard {
            VStack(alignment: .leading, spacing: 12) {
                LiveAnimatedSessionPreview(
                    title: session.title ?? "Untitled Session",
                    hostName: session.hostName ?? "Unknown Host",
                    isLive: isLive,
                    accent: isLive ? .red : (archiveState?.tint ?? .indigo)
                )

                HStack(alignment: .top, spacing: 12) {
                    LiveHostAvatarBadge(
                        name: session.hostName ?? "Host",
                        isLive: isLive
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.title ?? "Untitled Session")
                            .font(.headline.weight(.bold))
                            .lineLimit(2)
                        Text(session.hostName ?? "Unknown Host")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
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
                    }

                    Spacer(minLength: 0)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        LiveModernChip(
                            title: session.resolvedViewAccessMode.title,
                            systemImage: "eye",
                            tint: .blue
                        )
                        LiveModernChip(
                            title: session.resolvedStageAccessMode.title,
                            systemImage: "person.crop.rectangle.stack.fill",
                            tint: .purple
                        )
                        if !isLive {
                            LiveModernChip(
                                title: session.resolvedReplayVisibility.title,
                                systemImage: "play.rectangle.fill",
                                tint: .green
                            )
                        }
                        if let createdAt = session.createdAt?.dateValue() {
                            LiveModernChip(
                                title: createdAt.formatted(date: .abbreviated, time: .shortened),
                                systemImage: "clock",
                                tint: .secondary
                            )
                        }
                    }
                }

                if let archiveState, let archiveRowMessage {
                    Text(archiveRowMessage)
                        .font(.caption2)
                        .foregroundStyle(archiveState.tint.opacity(0.92))
                        .lineLimit(2)
                }
                if let replayAccessHint {
                    Text(replayAccessHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                VStack(spacing: 8) {
                    if isLive {
                        LiveModernPrimaryButton(
                            title: "Watch Live",
                            systemImage: "play.fill",
                            tint: .red
                        ) {
                            openLiveRoom(for: session)
                        }
                    }

                    if canWatchReplay {
                        LiveModernPrimaryButton(
                            title: isOpeningReplay ? "Opening Replay..." : "Watch Saved Replay",
                            systemImage: "play.rectangle.fill",
                            tint: .green,
                            isLoading: isOpeningReplay
                        ) {
                            Task { await openReplay(for: session) }
                        }
                        .disabled(isSharingReplay || isPostingReplay)
                    }

                    HStack(spacing: 8) {
                        if canShareReplay {
                            LiveModernSecondaryButton(
                                title: isSharingReplay ? "Preparing..." : "Share Replay",
                                systemImage: "link",
                                isLoading: isSharingReplay
                            ) {
                                Task { await shareReplay(for: session) }
                            }
                            .disabled(isOpeningReplay || isPostingReplay)
                        }

                        if isLive {
                            if isHost {
                                LiveModernSecondaryButton(
                                    title: isSharingLive ? "Preparing..." : "Invite Audience",
                                    systemImage: "person.crop.circle.badge.plus",
                                    isLoading: isSharingLive
                                ) {
                                    Task { await shareLive(for: session) }
                                }
                                .disabled(isOpeningReplay || isPostingReplay || isSharingReplay || postingLiveToMindLoomSessionKey == sessionKey)

                                LiveModernSecondaryButton(
                                    title: postingLiveToMindLoomSessionKey == sessionKey
                                        ? "Sharing..."
                                        : "Share to MindLoom",
                                    systemImage: "sparkles",
                                    isLoading: postingLiveToMindLoomSessionKey == sessionKey
                                ) {
                                    Task { await shareLiveToMindLoom(for: session) }
                                }
                                .disabled(isOpeningReplay || isPostingReplay || isSharingReplay || isSharingLive)
                            } else {
                                ShareLink(item: liveShareURL(for: session)) {
                                    Label("Share Stream", systemImage: "square.and.arrow.up")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(Color(.tertiarySystemGroupedBackground))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        } else if canPostReplayToMindLoom {
                            LiveModernSecondaryButton(
                                title: postingReplaySessionKey == sessionKey
                                    ? "Posting..."
                                    : "Post to MindLoom",
                                systemImage: "sparkles",
                                isLoading: postingReplaySessionKey == sessionKey
                            ) {
                                Task { await postReplayToMindLoom(for: session) }
                            }
                            .disabled(isOpeningReplay || isPostingReplay || isSharingReplay)
                        }

                        #if DEBUG
                        LiveModernSecondaryButton(
                            title: "RTC Token",
                            systemImage: "key.fill"
                        ) {
                            Task { await viewModel.requestToken(session: session, uid: user.uid) }
                        }
                        .disabled(viewModel.isRequestingToken)
                        #endif
                    }
                }
                .overlay(alignment: .trailing) {
                    if viewModel.isRequestingToken(for: session) {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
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
        routeId: String
    ) async throws -> LiveArchivePlaybackRoute {
        guard liveReplayIsReady(for: session) else {
            throw LiveRepositoryError.functionsFailure("Replay playback is not ready yet.")
        }

        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else {
            throw LiveRepositoryError.missingSessionId
        }

        let signedReplayUrl = try await liveRepository.createReplayAccessLink(
            sessionId: sessionId,
            purpose: .playback
        )

        return LiveArchivePlaybackRoute(
            id: routeId,
            title: session.title ?? "Replay",
            url: signedReplayUrl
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
            let alignedSession = hostAlignedLiveSession(session, currentUid: user.uid)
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
            let alignedSession = hostAlignedLiveSession(session, currentUid: user.uid)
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
        guard pendingLiveDeepLinkRequestId != request.id else { return }
        pendingLiveDeepLinkRequestId = request.id
        Task {
            await openLiveSessionFromDeepLink(
                sessionId: sessionId,
                hostId: hostId,
                accessToken: accessToken,
                requestId: request.id
            )
        }
    }

    @MainActor
    private func openLiveSessionFromDeepLink(
        sessionId: String,
        hostId: String?,
        accessToken: String?,
        requestId: UUID
    ) async {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            pendingLiveDeepLinkRequestId = nil
            deepLinkManager.consume(requestId: requestId)
            return
        }

        do {
            await viewModel.refresh(user: user)

            var hasValidatedShareToken = false
            var tokenPlaybackURL: URL?
            var shareResolution: LiveShareAccessResolution?
            let cleanAccessToken = (accessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanAccessToken.isEmpty {
                let resolution = try await liveRepository.resolveShareAccessToken(cleanAccessToken)
                if resolution.sessionId != cleanSessionId {
                    viewModel.errorMessage = "This live link does not match the session."
                    pendingLiveDeepLinkRequestId = nil
                    deepLinkManager.consume(requestId: requestId)
                    return
                }
                hasValidatedShareToken = true
                shareResolution = resolution
                tokenPlaybackURL = resolution.playbackURL
            }

            let resolvedSession: LiveSessionRecord?
            if let existing = viewModel.sessions.first(where: {
                (($0.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) == cleanSessionId
            }) {
                resolvedSession = existing
            } else if let fetched = try await LiveRepository().fetchLiveSession(sessionId: cleanSessionId) {
                resolvedSession = fetched
            } else if hasValidatedShareToken, let shareResolution {
                resolvedSession = liveSessionFromShareResolution(shareResolution, sessionId: cleanSessionId)
            } else {
                resolvedSession = nil
            }

            guard let resolvedSession else {
                viewModel.errorMessage = "This live session could not be found."
                pendingLiveDeepLinkRequestId = nil
                deepLinkManager.consume(requestId: requestId)
                return
            }

            let sessionHostId = (resolvedSession.hostId ?? resolvedSession.hostUid ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanLinkHostId = (hostId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanLinkHostId.isEmpty,
               !sessionHostId.isEmpty,
               cleanLinkHostId != sessionHostId {
                viewModel.errorMessage = "This live link does not match the broadcaster for this session."
                pendingLiveDeepLinkRequestId = nil
                deepLinkManager.consume(requestId: requestId)
                return
            }

            guard viewModel.isLiveSession(resolvedSession) else {
                if let tokenPlaybackURL {
                    activeReplay = LiveArchivePlaybackRoute(
                        id: "\(resolvedSession.id ?? cleanSessionId)-deep-link-replay",
                        title: (resolvedSession.title ?? "Replay").trimmingCharacters(in: .whitespacesAndNewlines),
                        url: tokenPlaybackURL
                    )
                    pendingLiveDeepLinkRequestId = nil
                    deepLinkManager.consume(requestId: requestId)
                    return
                }
                if liveReplayIsReady(for: resolvedSession),
                   viewModel.canAccessReplayFromShareLink(
                    resolvedSession,
                    hasValidatedShareToken: hasValidatedShareToken
                   ) {
                    activeReplay = try await replayPlaybackRoute(
                        for: resolvedSession,
                        routeId: "\(resolvedSession.id ?? cleanSessionId)-deep-link-replay"
                    )
                    pendingLiveDeepLinkRequestId = nil
                    deepLinkManager.consume(requestId: requestId)
                    return
                }
                viewModel.statusMessage = "This live session is no longer active."
                pendingLiveDeepLinkRequestId = nil
                deepLinkManager.consume(requestId: requestId)
                return
            }

            guard viewModel.canWatchLiveSession(
                resolvedSession,
                hasValidatedShareToken: hasValidatedShareToken
            ) else {
                viewModel.errorMessage = "You do not have access to this live session."
                pendingLiveDeepLinkRequestId = nil
                deepLinkManager.consume(requestId: requestId)
                return
            }

            activeRoom = LiveRoomRoute(
                id: liveRoomRouteId(for: resolvedSession),
                session: resolvedSession,
                shareAccessToken: cleanAccessToken.isEmpty ? nil : cleanAccessToken
            )
            pendingLiveDeepLinkRequestId = nil
            deepLinkManager.consume(requestId: requestId)
        } catch {
            viewModel.errorMessage = AppErrorMapper.message(from: error)
            pendingLiveDeepLinkRequestId = nil
            deepLinkManager.consume(requestId: requestId)
        }
    }

    private func liveSessionFromShareResolution(
        _ resolution: LiveShareAccessResolution,
        sessionId: String
    ) -> LiveSessionRecord {
        var record = LiveSessionRecord()
        record.id = sessionId
        record.hostId = resolution.hostId
        record.hostUid = resolution.hostId
        record.title = resolution.title
        record.status = "LIVE"
        record.agoraChannelName = resolution.channelName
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

private struct LiveArchivePlayerView: View {
    let title: String
    let url: URL

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var loadErrorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            if let loadErrorMessage {
                ContentUnavailableView(
                    "Replay Unavailable",
                    systemImage: "play.slash.fill",
                    description: Text(loadErrorMessage)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let player {
                VideoPlayer(player: player)
                    .background(Color.black)
                    .onAppear {
                        player.play()
                    }
                    .onDisappear {
                        player.pause()
                    }
            } else {
                ProgressView("Loading replay...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") {
                    dismiss()
                }
            }
        }
        .task {
            guard player == nil, loadErrorMessage == nil else { return }
            do {
                let playbackURL = try await LiveReplayPlaybackURLResolver.resolvePlaybackURL(url)
                let item = AVPlayerItem(url: playbackURL)
                let newPlayer = AVPlayer(playerItem: item)
                player = newPlayer

                NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemFailedToPlayToEndTime,
                    object: item,
                    queue: .main
                ) { notification in
                    let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)?
                        .localizedDescription
                    loadErrorMessage = message?.isEmpty == false
                        ? message
                        : "This replay file could not be played."
                }

                newPlayer.play()
            } catch {
                loadErrorMessage = AppErrorMapper.message(from: error)
            }
        }
    }
}

private enum LiveReplayPlaybackURLResolver {
    static func resolvePlaybackURL(_ url: URL) async throws -> URL {
        let absolute = url.absoluteString.lowercased()
        if absolute.contains("livereplaymedia") {
            return url
        }

        let pathExtension = url.pathExtension.lowercased()
        if ["m3u8", "mp4", "mov"].contains(pathExtension) {
            return url
        }

        let (_, response) = try await URLSession.shared.data(from: url)
        if let finalURL = response.url {
            let finalExtension = finalURL.pathExtension.lowercased()
            if ["m3u8", "mp4", "mov"].contains(finalExtension) {
                return finalURL
            }
        }

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode >= 400 {
            throw LiveRepositoryError.functionsFailure("Replay playback link returned HTTP \(httpResponse.statusCode).")
        }

        return response.url ?? url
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

    private let liveRepository = LiveRepository()
    private let communityRepository = CommunityRepository()

    private var sessionHostUid: String {
        let hostId = (session.hostId ?? session.hostUid ?? currentUser.uid)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return hostId.isEmpty ? currentUser.uid : hostId
    }

    private var isCurrentUserSessionHost: Bool {
        sessionHostUid == currentUser.uid.trimmingCharacters(in: .whitespacesAndNewlines)
    }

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
                        topBar
                            .padding(.horizontal, 14)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Spacer(minLength: 0)

                    HStack(alignment: .bottom, spacing: 10) {
                        if showImmersiveChrome {
                            VStack(alignment: .leading, spacing: 10) {
                                if liveRoomViewModel.chatEnabled || !liveRoomViewModel.comments.isEmpty {
                                    LiveRoomInlineChatOverlay(
                                        comments: liveRoomViewModel.comments,
                                        canSend: liveRoomViewModel.canComment,
                                        composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
                                        hostDisplayName: session.hostName ?? "Host",
                                        hostUserId: session.hostId ?? session.hostUid ?? "",
                                        onSend: { text in
                                            liveRoomViewModel.sendComment(text: text)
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
                            .frame(maxWidth: min(proxy.size.width * 0.74, 320), alignment: .leading)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        Spacer(minLength: 0)

                        // Keep the right-side icon rail visible even in immersive mode
                        // so mic/camera/like/share controls are never accidentally hidden.
                        actionRail
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, max(20, proxy.safeAreaInsets.bottom + 10))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showImmersiveChrome)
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
            agoraViewModel.configure(
                session: session,
                currentUser: currentUser,
                shareAccessToken: shareAccessToken
            )
            connectTask?.cancel()
            connectTask = Task {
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
        .onDisappear {
            connectTask?.cancel()
            connectTask = nil
            liveRoomViewModel.disconnect()
            agoraViewModel.leaveChannel()
            didAttemptAutoJoinRoom = false
        }
        .sheet(isPresented: $showComments) {
            NavigationStack {
                LiveRoomCommentsSheet(
                    comments: liveRoomViewModel.comments,
                    canSend: liveRoomViewModel.canComment,
                    composerPlaceholder: liveRoomViewModel.commentComposerPlaceholder,
                    statusMessage: liveRoomViewModel.commentComposerStatus,
                    hostDisplayName: session.hostName ?? "Host",
                    hostUserId: session.hostId ?? session.hostUid ?? "",
                    isSessionActive: liveRoomViewModel.isSessionActive,
                    onSend: { text in
                        liveRoomViewModel.sendComment(text: text)
                    }
                )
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
                    }
                )
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $activeReplay) { route in
            NavigationStack {
                LiveArchivePlayerView(title: route.title, url: route.url)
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
                Task { await agoraViewModel.endStream() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Viewers will be disconnected and the room will close.")
        }
    }

    @ViewBuilder
    private var topBar: some View {
        HStack(spacing: 10) {
            LiveGlassIconButton(systemImage: "chevron.left") {
                dismiss()
            }

            HStack(spacing: 6) {
                Label(liveRoomViewModel.isSessionActive ? "LIVE" : "ENDED", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(liveRoomViewModel.isSessionActive ? Color.red : Color.gray.opacity(0.8)))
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
            } else if !liveRoomViewModel.isSessionActive, liveRoomViewModel.isReplayPlaybackReady {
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
            if agoraViewModel.isJoined {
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
                } else {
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

    private var canHostShareLive: Bool {
        isCurrentUserSessionHost && liveRoomViewModel.isSessionActive
    }

    private var canHostShareReplay: Bool {
        isCurrentUserSessionHost && !liveRoomViewModel.isSessionActive && liveRoomViewModel.isReplayPlaybackReady
    }

    private var canHostPostReplayToMindLoom: Bool {
        isCurrentUserSessionHost && liveRoomViewModel.isReplayPlaybackReady
    }

    private var canHostShareLiveToMindLoom: Bool {
        isCurrentUserSessionHost && liveRoomViewModel.isSessionActive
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
            purpose: .playback
        )

        return LiveArchivePlaybackRoute(
            id: "\(resolvedSessionId)-room-replay",
            title: session.title ?? "Replay",
            url: signedReplayUrl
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
        isPostingReplayToMindLoom = true
        defer { isPostingReplayToMindLoom = false }

        let sessionId = mindLoomSessionId
        guard !sessionId.isEmpty else {
            liveRoomViewModel.errorMessage = "Live replay session id is missing."
            return
        }

        do {
            let alignedSession = hostAlignedLiveSession(session, currentUid: currentUser.uid)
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
        isPostingLiveToMindLoom = true
        defer { isPostingLiveToMindLoom = false }

        let sessionId = mindLoomSessionId
        guard !sessionId.isEmpty else {
            liveRoomViewModel.errorMessage = "Live session id is missing."
            return
        }

        do {
            let alignedSession = hostAlignedLiveSession(session, currentUid: currentUser.uid)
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
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8),
                                ],
                                spacing: 8
                            ) {
                                ForEach(viewModel.remoteParticipants) { participant in
                                    LiveAgoraCanvasHost(sourceView: participant.view)
                                        .frame(height: max(170, (proxy.size.height - 60) / 2.4))
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                            }
                            .padding(14)
                        }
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
    }

    func primaryButtonTapped() async {
        if isJoined {
            leaveChannel()
        } else {
            await joinChannel(requestedRole: isCurrentUserHost ? .publisher : .viewer)
        }
    }

    func leaveChannel() {
        suppressReconnect = true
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
        await joinChannel(requestedRole: .publisher)
    }

    func leaveStage() {
#if canImport(AgoraRtcKit)
        guard !isCurrentUserHost, let engine, isBroadcaster else { return }
        micEnabled = false
        cameraEnabled = false
        demoteToAudience(using: engine)
#endif
    }

    private func joinChannel(requestedRole: LiveRtcJoinRole) async {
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
                errorMessage = "Missing Agora App ID. Set AGORA_APP_ID in VolunteersAppiOS/Config/ClientKeys.xcconfig or include appId in getAgoraRtcToken response."
                return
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
            if shouldPublish && !isCurrentUserHost {
                micEnabled = true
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
            let joinCode = engine.joinChannel(byToken: rtc.token, channelId: channel, info: nil, uid: 0) { [weak self] _, _, _ in
                Task { @MainActor in
                    self?.isJoined = true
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
            reconnectAttempts = 0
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
        canvas.renderMode = .hidden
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
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard !Task.isCancelled else { return }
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
        self.sessionHostUid = (session.hostId ?? session.hostUid ?? currentUserId)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
        guard isCurrentUserHost else { return }
        let previous = replayVisibility
        replayVisibility = visibility
        errorMessage = nil

        Task {
            do {
                try await repository.setReplayVisibility(
                    sessionId: sessionId,
                    hostUid: hostUid,
                    visibility: visibility
                )
            } catch {
                await MainActor.run {
                    self.replayVisibility = previous
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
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

    private func pushViewerPresenceLoop() async {
        guard !sessionId.isEmpty, !currentUserId.isEmpty, isSessionActive else { return }

        do {
            try await repository.upsertLiveViewerPresence(
                sessionId: sessionId,
                userId: currentUserId,
                displayName: currentUserName,
                isHost: isCurrentUserHost,
                isVisibleToAudience: currentUserVisibleInAudience
            )
        } catch {
            await MainActor.run {
                self.errorMessage = AppErrorMapper.message(from: error)
            }
            return
        }

        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, isSessionActive else { break }
            do {
                try await repository.upsertLiveViewerPresence(
                    sessionId: sessionId,
                    userId: currentUserId,
                    displayName: currentUserName,
                    isHost: isCurrentUserHost,
                    isVisibleToAudience: currentUserVisibleInAudience
                )
            } catch {
                await MainActor.run {
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
                break
            }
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
                                        .foregroundStyle(isHostComment(comment) ? Color.red.opacity(0.95) : .white.opacity(0.92))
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

    @State private var text = ""
    @State private var chatMode: ChatMode
    @Environment(\.dismiss) private var dismiss

    init(
        comments: [LiveRoomCommentRecord],
        canSend: Bool,
        composerPlaceholder: String,
        statusMessage: String?,
        hostDisplayName: String,
        hostUserId: String,
        isSessionActive: Bool,
        onSend: @escaping (String) -> Void
    ) {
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
                                                    .foregroundStyle(.red)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(
                                                        Capsule(style: .continuous)
                                                            .fill(Color.red.opacity(0.12))
                                                    )
                                            }
                                            Spacer(minLength: 0)
                                            Text((comment.createdAt ?? Date()).formatted(date: .omitted, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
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
        onSetCurrentUserVisibleInAudience: @escaping (Bool) -> Void
    ) {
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
                    } else {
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
                        onSetReplayVisibility(newValue)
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
