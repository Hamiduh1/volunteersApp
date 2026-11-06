import Foundation
import Combine
import FirebaseCore
import FirebaseFirestore

enum LiveSessionStatusFilter: String, CaseIterable, Identifiable {
    case all
    case live
    case scheduled
    case ended

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .live: return "Live"
        case .scheduled: return "Upcoming"
        case .ended: return "My replays"
        }
    }
}

@MainActor
final class LiveSessionsViewModel: ObservableObject {
    @Published private(set) var sessions: [LiveSessionRecord] = []
    /// Live event-only streams for events this user is approved for; they never appear in the public directory.
    @Published private(set) var eventGuestSessions: [EventLiveSessionSummary] = []
    @Published var query = ""
    @Published var statusFilter: LiveSessionStatusFilter = .all
    @Published var hostSessionTitle = ""
    @Published var hostViewAccessMode: LiveViewAccessMode = .public
    @Published var hostStageAccessMode: LiveStageAccessMode = .requestToJoin
    @Published var hostReplayVisibility: LiveReplayVisibility = .followersOnly
    @Published var hostNotifyFollowers = true
    /// Organizer event the next broadcast is linked to; empty for a standalone stream.
    @Published private(set) var hostLinkedEventId = ""
    @Published private(set) var hostLinkableEvents: [EventRecord] = []
    @Published private(set) var isLoadingHostLinkableEvents = false
    @Published var isLoading = false
    @Published var isRequestingToken = false
    @Published var isHostOperationInProgress = false
    @Published private(set) var requestingSessionKey: String?
    @Published private(set) var deletingSessionKey: String?
    @Published var statusMessage: String?
    @Published var tokenStatusMessage: String?
    @Published var tokenPreview = ""
    @Published var errorMessage: String?
    @Published private(set) var blockedUserIds: Set<String> = []
    /// Session id → active viewer count for "N watching" on live cards.
    @Published private(set) var viewerCounts: [String: Int] = [:]
    static let hostedSessionsPageSize = 4

    @Published private(set) var hostedSessionsVisibleLimit = hostedSessionsPageSize

    private let repository = LiveRepository()
    private let safetyRepository = UserSafetyRepository()
    private let organizerRepository = OrganizerRepository()
    /// Event-only streams never come back from list queries; these were verified against the guest's application.
    private var verifiedEventGuestSessionIds: Set<String> = []
    private var invitedViewerSessionIds: Set<String> = []
    private var sessionsListener: ListenerRegistration?
    private var viewerCountsTask: Task<Void, Never>?
    private var currentUserId = ""
    private var followingIds: Set<String> = []
    private static let viewerCountRefreshSeconds: UInt64 = 30
    private static let maxViewerCountLookups = 20

    deinit {
        sessionsListener?.remove()
        viewerCountsTask?.cancel()
    }

    /// YouTube-style shelves for viewers (the host's own broadcasts live in "Your Broadcasts").
    var liveNowSessions: [LiveSessionRecord] {
        discoverSessions
            .filter { isLiveSession($0) }
            .sorted { lhs, rhs in
                let lhsViewers = viewerCount(for: lhs) ?? 0
                let rhsViewers = viewerCount(for: rhs) ?? 0
                if lhsViewers != rhsViewers { return lhsViewers > rhsViewers }
                return hostedSessionDate(lhs) > hostedSessionDate(rhs)
            }
    }

    var upcomingSessions: [LiveSessionRecord] {
        discoverSessions
            .filter { !isLiveSession($0) && matchesStatus($0.status, filter: .scheduled) }
            .sorted { hostedSessionDate($0) < hostedSessionDate($1) }
    }

    var pastStreamSessions: [LiveSessionRecord] {
        discoverSessions
            .filter { !isLiveSession($0) && !matchesStatus($0.status, filter: .scheduled) }
            .sorted { hostedSessionDate($0) > hostedSessionDate($1) }
    }

    func viewerCount(for session: LiveSessionRecord) -> Int? {
        guard let id = session.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return nil
        }
        return viewerCounts[id]
    }

    private func startViewerCountRefresh() {
        viewerCountsTask?.cancel()
        viewerCountsTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshViewerCounts()
                try? await Task.sleep(nanoseconds: Self.viewerCountRefreshSeconds * 1_000_000_000)
            }
        }
    }

    private func refreshViewerCounts() async {
        let liveIds = sessions
            .filter { isLiveSession($0) }
            .compactMap { $0.id?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(Self.maxViewerCountLookups)
        var updated: [String: Int] = [:]
        for id in liveIds {
            guard !Task.isCancelled else { return }
            if let count = await repository.fetchActiveViewerCount(sessionId: id) {
                updated[id] = count
            }
        }
        guard !Task.isCancelled else { return }
        viewerCounts = updated
    }

    private func refreshViewerCountsIfNewLiveSessions() {
        let hasUncounted = sessions.contains { session in
            guard isLiveSession(session),
                  let id = session.id?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else { return false }
            return viewerCounts[id] == nil
        }
        guard hasUncounted else { return }
        Task { await refreshViewerCounts() }
    }

    var hostedSessions: [LiveSessionRecord] {
        sessions
            .filter { isHostedByCurrentUser($0) }
            .sorted { lhs, rhs in
                // Do not bury a newer broadcast below an older ready replay.
                return hostedSessionDate(lhs) > hostedSessionDate(rhs)
            }
    }

    var visibleHostedSessions: [LiveSessionRecord] {
        Array(hostedSessions.prefix(hostedSessionsVisibleLimit))
    }

    var hasMoreHostedSessions: Bool {
        hostedSessions.count > hostedSessionsVisibleLimit
    }

    var remainingHostedSessionCount: Int {
        max(0, hostedSessions.count - hostedSessionsVisibleLimit)
    }

    var discoverSessions: [LiveSessionRecord] {
        filteredSessions.filter { !isHostedByCurrentUser($0) }
    }

    func isHostedByCurrentUser(_ session: LiveSessionRecord) -> Bool {
        let hostId = (session.hostId ?? session.hostUid ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !hostId.isEmpty && hostId == currentUserId
    }

    func showMoreHostedSessions() {
        hostedSessionsVisibleLimit += Self.hostedSessionsPageSize
    }

    var filteredSessions: [LiveSessionRecord] {
        let statusFiltered: [LiveSessionRecord]
        switch statusFilter {
        case .all:
            statusFiltered = sessions
        default:
            statusFiltered = sessions.filter { matchesStatus($0.status, filter: statusFilter) }
        }

        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return statusFiltered }
        return statusFiltered.filter { session in
            (session.title ?? "").lowercased().contains(cleanQuery)
                || (session.hostName ?? "").lowercased().contains(cleanQuery)
                || (session.hostId ?? "").lowercased().contains(cleanQuery)
                || (session.agoraChannelName ?? "").lowercased().contains(cleanQuery)
                || (session.status ?? "").lowercased().contains(cleanQuery)
        }
    }

    var liveCount: Int {
        sessions.filter { matchesStatus($0.status, filter: .live) }.count
    }

    var replayReadyCount: Int {
        sessions.filter { session in
            let normalized = (session.archiveStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            return normalized == "READY"
        }.count
    }

    func isLiveSession(_ session: LiveSessionRecord) -> Bool {
        matchesStatus(session.status, filter: .live)
    }

    func canViewReplay(_ session: LiveSessionRecord) -> Bool {
        let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !hostId.isEmpty, hostId == currentUserId {
            return true
        }
        if !hostId.isEmpty, blockedUserIds.contains(hostId) {
            return false
        }

        switch session.resolvedReplayVisibility {
        case .ownerOnly:
            return false
        case .sharedLink:
            return false
        case .followersOnly:
            return !hostId.isEmpty && followingIds.contains(hostId)
        case .public:
            return true
        }
    }

    func canAccessReplayFromShareLink(
        _ session: LiveSessionRecord,
        hasValidatedShareToken: Bool = false
    ) -> Bool {
        let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostId.isEmpty else { return false }
        if hostId == currentUserId {
            return true
        }
        if blockedUserIds.contains(hostId) {
            return false
        }
        if hasValidatedShareToken, session.resolvedReplayVisibility.allowsLinkSharing {
            return true
        }
        switch session.resolvedReplayVisibility {
        case .ownerOnly, .sharedLink:
            return false
        case .public:
            return true
        case .followersOnly:
            return !hostId.isEmpty && followingIds.contains(hostId)
        }
    }

    func canAccessLiveRoomFromDeepLink(
        _ session: LiveSessionRecord,
        hasValidatedShareToken: Bool = false
    ) -> Bool {
        canWatchLiveSession(session, hasValidatedShareToken: hasValidatedShareToken)
    }

    func canWatchLiveSession(
        _ session: LiveSessionRecord,
        hasValidatedShareToken: Bool = false
    ) -> Bool {
        guard isLiveSession(session) else { return false }
        let hostId = (session.hostId ?? session.hostUid ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostId.isEmpty else { return false }
        if hostId == currentUserId {
            return true
        }
        if blockedUserIds.contains(hostId) {
            return false
        }
        if hasValidatedShareToken, session.resolvedViewAccessMode != .acceptedEventVolunteers {
            return true
        }
        return canDiscoverLiveSession(session)
    }

    func canHostLive(user: AppSessionUser) -> Bool {
        switch user.role {
        case .user, .volunteer, .organizer, .employer, .owner, .admin, .associate, .support, .supportAssociate:
            return true
        default:
            return false
        }
    }

    func activeHostedSession(for uid: String) -> LiveSessionRecord? {
        sessions.first { session in
            let hostId = (session.hostId ?? session.hostUid ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return hostId == uid && matchesStatus(session.status, filter: .live)
        }
    }

    func refresh(user: AppSessionUser? = nil) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            if let user {
                currentUserId = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
                // Discovery context is best-effort; a denied side read must not block the Live screen.
                followingIds = (try? await repository.fetchFollowingIds(currentUserId: currentUserId)) ?? followingIds
                blockedUserIds = (try? await safetyRepository.fetchBlockedUserIds(uid: currentUserId)) ?? blockedUserIds
                let guestSessions = (try? await EventsRepository().fetchMyEventLiveSessions()) ?? eventGuestSessions
                eventGuestSessions = guestSessions.filter { !blockedUserIds.contains($0.hostId) }
            }
            restartSessionsListener()
            let fetched = try await repository.fetchLiveSessions(
                currentUserId: currentUserId,
                followingIds: followingIds
            )
            sessions = filterVisibleSessions(fetched)
            statusMessage = sessions.isEmpty
                ? "No streams found right now."
                : "Loaded \(sessions.count) streams (\(liveCount) live now)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func startObserving(user: AppSessionUser? = nil) {
        if let user {
            currentUserId = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        restartSessionsListener()
        startViewerCountRefresh()
        Task {
            await loadDiscoveryContext()
        }
    }

    private func loadDiscoveryContext() async {
        let cleanUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUserId.isEmpty else { return }

        do {
            followingIds = (try? await repository.fetchFollowingIds(currentUserId: cleanUserId)) ?? followingIds
            blockedUserIds = (try? await safetyRepository.fetchBlockedUserIds(uid: cleanUserId)) ?? blockedUserIds
            restartSessionsListener()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func restartSessionsListener() {
        sessionsListener?.remove()
        sessionsListener = nil

        let cleanUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUserId.isEmpty else { return }

        sessionsListener = repository.observeLiveSessions(
            currentUserId: cleanUserId,
            followingIds: followingIds,
            onUpdate: { [weak self] sessions in
                guard let self else { return }
                Task { @MainActor in
                    let visibleSessions = self.filterVisibleSessions(sessions)
                    self.sessions = visibleSessions
                    self.refreshViewerCountsIfNewLiveSessions()
                    self.statusMessage = visibleSessions.isEmpty
                        ? "No streams found right now."
                        : "Loaded \(visibleSessions.count) streams (\(self.liveCount) live now)."
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { @MainActor in
                    #if DEBUG
                    print("Live sessions listener error: \(error.localizedDescription)")
                    #endif
                    guard self.sessions.isEmpty else { return }
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        )
    }

    private func hostedSessionDate(_ session: LiveSessionRecord) -> Date {
        session.archiveReadyAt?.dateValue()
            ?? session.endedAt?.dateValue()
            ?? session.startTime?.dateValue()
            ?? session.createdAt?.dateValue()
            ?? .distantPast
    }

    func stopObserving() {
        sessionsListener?.remove()
        sessionsListener = nil
        viewerCountsTask?.cancel()
        viewerCountsTask = nil
    }

    // MARK: - Organizer event-linked broadcasts

    var hostLinkedEvent: EventRecord? {
        guard !hostLinkedEventId.isEmpty else { return nil }
        return hostLinkableEvents.first { $0.id == hostLinkedEventId }
    }

    func canLinkEvents(user: AppSessionUser) -> Bool {
        switch user.role {
        case .organizer, .employer, .owner, .admin:
            return true
        default:
            return false
        }
    }

    func loadHostLinkableEvents(user: AppSessionUser) async {
        guard canLinkEvents(user: user) else { return }
        let uid = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return }
        isLoadingHostLinkableEvents = true
        defer { isLoadingHostLinkableEvents = false }
        let events = (try? await organizerRepository.fetchHostedEvents(uid: uid, limit: 100)) ?? []
        let owned = events.filter { event in
            let ownerId = (event.organizerId ?? event.organizerUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let status = (event.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !(event.id ?? "").isEmpty
                && ownerId == uid
                && event.isDeleted != true
                && !["cancelled", "canceled", "deleted"].contains(status)
        }
        // Linked mode can be preset (e.g. "Go Live" from an event) before this list arrives.
        if let linked = hostLinkableEvents.first(where: { $0.id == hostLinkedEventId }),
           !owned.contains(where: { $0.id == linked.id }) {
            hostLinkableEvents = [linked] + owned
        } else {
            hostLinkableEvents = owned
        }
    }

    func linkHostEvent(_ event: EventRecord?) {
        guard let event, let eventId = event.id?.trimmingCharacters(in: .whitespacesAndNewlines), !eventId.isEmpty else {
            unlinkHostEvent()
            return
        }
        if !hostLinkableEvents.contains(where: { $0.id == eventId }) {
            hostLinkableEvents.insert(event, at: 0)
        }
        let previousTitle = hostLinkedEvent?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let currentTitle = hostSessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        hostLinkedEventId = eventId
        if currentTitle.isEmpty || currentTitle == previousTitle {
            hostSessionTitle = String((event.title ?? "").prefix(120))
        }
        hostViewAccessMode = .acceptedEventVolunteers
    }

    func linkHostEvent(id eventId: String) {
        linkHostEvent(hostLinkableEvents.first { $0.id == eventId })
    }

    func unlinkHostEvent() {
        let linkedTitle = hostLinkedEvent?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !linkedTitle.isEmpty, hostSessionTitle.trimmingCharacters(in: .whitespacesAndNewlines) == linkedTitle {
            hostSessionTitle = ""
        }
        hostLinkedEventId = ""
        if hostViewAccessMode == .acceptedEventVolunteers {
            hostViewAccessMode = .public
        }
        if hostStageAccessMode == .openToAcceptedVolunteers {
            hostStageAccessMode = .requestToJoin
        }
    }

    var availableHostViewAccessModes: [LiveViewAccessMode] {
        LiveViewAccessMode.allCases.filter { $0 != .acceptedEventVolunteers || !hostLinkedEventId.isEmpty }
    }

    var availableHostStageAccessModes: [LiveStageAccessMode] {
        LiveStageAccessMode.allCases.filter { mode in
            if mode == .openToAcceptedVolunteers {
                return !hostLinkedEventId.isEmpty && hostViewAccessMode == .acceptedEventVolunteers
            }
            if hostViewAccessMode == .inviteOnly {
                return mode.supportsInviteOnlyAudienceEntry
            }
            return true
        }
    }

    // MARK: - Event guest access

    /// Accepted guests reach event-only streams through push/deep links; verify before opening the room.
    func verifyEventGuestAccess(for session: LiveSessionRecord) async -> Bool {
        guard session.resolvedViewAccessMode == .acceptedEventVolunteers else { return false }
        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let eventId = (session.sourceId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty, !eventId.isEmpty, !currentUserId.isEmpty,
              session.resolvedSourceType == .organizerEvent,
              !blockedUserIds.contains(hostId) else { return false }
        if verifiedEventGuestSessionIds.contains(sessionId) { return true }
        let approved = await repository.hasApprovedEventApplication(eventId: eventId, uid: currentUserId)
        if approved { verifiedEventGuestSessionIds.insert(sessionId) }
        return approved
    }

    /// Viewers admitted through a share link return via MindLoom or after the link expires; the server still lets them in.
    func verifyInvitedViewerAccess(for session: LiveSessionRecord) async -> Bool {
        let mode = session.resolvedViewAccessMode
        guard mode == .followersOnly || mode == .inviteOnly else { return false }
        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty, !currentUserId.isEmpty else { return false }
        if invitedViewerSessionIds.contains(sessionId) { return true }
        let invited = await repository.isInvitedLiveViewer(sessionId: sessionId, uid: currentUserId)
        if invited { invitedViewerSessionIds.insert(sessionId) }
        return invited
    }

    func startLiveSession(user: AppSessionUser) async {
        // The repository's "already live" check races between two in-flight starts, so a
        // double tap must be rejected here before either call reaches Firestore.
        guard !isHostOperationInProgress else { return }
        guard canHostLive(user: user) else {
            errorMessage = "This account cannot host live sessions yet."
            return
        }
        let linkedEventId = hostLinkedEventId.trimmingCharacters(in: .whitespacesAndNewlines)
        if linkedEventId.isEmpty,
           hostViewAccessMode == .acceptedEventVolunteers || hostStageAccessMode == .openToAcceptedVolunteers {
            errorMessage = "Link one of your events to stream to its accepted guests."
            return
        }
        if !linkedEventId.isEmpty, !canLinkEvents(user: user) {
            errorMessage = "Only the event organizer can stream to an event audience."
            return
        }
        if hostStageAccessMode == .openToAcceptedVolunteers, hostViewAccessMode != .acceptedEventVolunteers {
            errorMessage = "Open stage for accepted guests needs the Accepted Event Guests audience."
            return
        }
        if hostViewAccessMode == .inviteOnly && !hostStageAccessMode.supportsInviteOnlyAudienceEntry {
            errorMessage = "Invite Only needs Request To Join or Host Approved Guests so viewers can request access in the app."
            return
        }
        guard activeHostedSession(for: user.uid) == nil else {
            errorMessage = "You already have a live session running."
            return
        }

        isHostOperationInProgress = true
        errorMessage = nil
        defer { isHostOperationInProgress = false }

        do {
            let created = try await repository.startLiveSession(
                user: user,
                title: hostSessionTitle,
                configuration: LiveSessionStartConfiguration(
                    viewAccessMode: hostViewAccessMode,
                    stageAccessMode: hostStageAccessMode,
                    replayVisibility: hostReplayVisibility,
                    notifyFollowers: hostNotifyFollowers,
                    sourceType: linkedEventId.isEmpty ? .standalone : .organizerEvent,
                    sourceId: linkedEventId.isEmpty ? nil : linkedEventId
                )
            )
            hostSessionTitle = ""
            hostLinkedEventId = ""
            hostViewAccessMode = .public
            hostStageAccessMode = .requestToJoin
            hostReplayVisibility = .followersOnly
            hostNotifyFollowers = true
            statusMessage = "Live session started: \(created.title ?? "Untitled Session")."
            await refresh(user: user)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func endLiveSession(session: LiveSessionRecord, user: AppSessionUser) async {
        guard canHostLive(user: user) else {
            errorMessage = "This account cannot manage this live session."
            return
        }
        guard let sessionId = session.id, !sessionId.isEmpty else {
            errorMessage = "Session id is missing."
            return
        }

        isHostOperationInProgress = true
        errorMessage = nil
        defer { isHostOperationInProgress = false }

        do {
            try await repository.endLiveSession(sessionId: sessionId, hostUid: user.uid)
            statusMessage = "Live session ended."
            await refresh(user: user)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isDeleting(_ session: LiveSessionRecord) -> Bool {
        deletingSessionKey == sessionKey(session)
    }

    func deleteLiveSession(session: LiveSessionRecord, user: AppSessionUser) async {
        guard isHostedByCurrentUser(session) else {
            errorMessage = "Only the broadcaster can delete this broadcast."
            return
        }
        guard !isLiveSession(session) else {
            errorMessage = "End the live stream before deleting it."
            return
        }
        guard let sessionId = session.id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sessionId.isEmpty else {
            errorMessage = "Session id is missing."
            return
        }
        guard !user.uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Current user id is missing."
            return
        }

        let key = sessionKey(session)
        deletingSessionKey = key
        errorMessage = nil
        defer { deletingSessionKey = nil }

        do {
            try await repository.deleteLiveBroadcast(sessionId: sessionId)
            sessions.removeAll { sessionKey($0) == key }
            statusMessage = "Broadcast deleted."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func requestToken(session: LiveSessionRecord, uid: String) async {
        let channel = (session.agoraChannelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channel.isEmpty else {
            errorMessage = "Session channel is missing."
            return
        }
        if !matchesStatus(session.status, filter: .live) {
            errorMessage = "RTC tokens are only available for live sessions."
            return
        }

        let key = sessionKey(session)
        requestingSessionKey = key
        isRequestingToken = true
        tokenStatusMessage = nil
        errorMessage = nil
        defer {
            requestingSessionKey = nil
            isRequestingToken = false
        }

        do {
            let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sessionId.isEmpty else {
                errorMessage = "Live session id is missing."
                return
            }
            let token = try await repository.getRtcToken(
                sessionId: sessionId,
                channelName: channel,
                uid: uid,
                requestedRole: .viewer
            )
            #if DEBUG
            tokenPreview = token
            #endif
            let channelLabel = channel.isEmpty ? "selected session" : channel
            tokenStatusMessage = "Token received for \(channelLabel)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isRequestingToken(for session: LiveSessionRecord) -> Bool {
        requestingSessionKey == sessionKey(session)
    }

    func clearTokenPreview() {
        tokenPreview = ""
        tokenStatusMessage = nil
    }

    private func sessionKey(_ session: LiveSessionRecord) -> String {
        let id = session.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !id.isEmpty { return id }
        let channel = session.agoraChannelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !channel.isEmpty { return channel }
        let title = session.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "untitled"
        let host = session.hostId?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? session.hostName?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "unknown-host"
        let created = session.createdAt?.dateValue().timeIntervalSince1970 ?? 0
        return "\(title.lowercased())::\(host.lowercased())::\(Int(created))"
    }

    private func matchesStatus(_ rawStatus: String?, filter: LiveSessionStatusFilter) -> Bool {
        let status = (rawStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch filter {
        case .all:
            return true
        case .live:
            return status.contains("live") || status.contains("active") || status.contains("started")
        case .scheduled:
            return status.contains("scheduled") || status.contains("upcoming") || status.contains("pending")
        case .ended:
            return status.contains("ended") || status.contains("completed") || status.contains("closed")
        }
    }

    private func filterVisibleSessions(_ sessions: [LiveSessionRecord]) -> [LiveSessionRecord] {
        sessions.filter { session in
            let isEnded = matchesStatus(session.status, filter: .ended)
            guard isEnded else { return canDiscoverLiveSession(session) }
            // The Live screen lists only the viewer's own replays.
            let hostId = (session.hostId ?? session.hostUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !hostId.isEmpty && hostId == currentUserId
        }
    }

    private func canDiscoverLiveSession(_ session: LiveSessionRecord) -> Bool {
        let hostId = (session.hostId ?? session.hostUid ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !hostId.isEmpty, hostId == currentUserId {
            return true
        }
        if !hostId.isEmpty, blockedUserIds.contains(hostId) {
            return false
        }

        let sessionId = (session.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isInvitedViewer = !sessionId.isEmpty && invitedViewerSessionIds.contains(sessionId)
        switch session.resolvedViewAccessMode {
        case .public:
            return true
        case .followersOnly:
            return isInvitedViewer || (!hostId.isEmpty && followingIds.contains(hostId))
        case .inviteOnly:
            // Invite-only rooms should not leak through the general live directory.
            // Invitees can still open them through a direct share path / approval flow.
            return isInvitedViewer
        case .acceptedEventVolunteers:
            return !sessionId.isEmpty && verifiedEventGuestSessionIds.contains(sessionId)
        }
    }
}
