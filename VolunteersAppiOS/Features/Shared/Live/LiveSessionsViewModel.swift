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
        rawValue.capitalized
    }
}

@MainActor
final class LiveSessionsViewModel: ObservableObject {
    @Published private(set) var sessions: [LiveSessionRecord] = []
    @Published var query = ""
    @Published var statusFilter: LiveSessionStatusFilter = .all
    @Published var hostSessionTitle = ""
    @Published var hostViewAccessMode: LiveViewAccessMode = .public
    @Published var hostStageAccessMode: LiveStageAccessMode = .requestToJoin
    @Published var hostReplayVisibility: LiveReplayVisibility = .ownerOnly
    @Published var hostNotifyFollowers = true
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
    static let hostedSessionsPageSize = 4

    @Published private(set) var hostedSessionsVisibleLimit = hostedSessionsPageSize

    private let repository = LiveRepository()
    private let safetyRepository = UserSafetyRepository()
    private var sessionsListener: ListenerRegistration?
    private var currentUserId = ""
    private var followingIds: Set<String> = []

    deinit {
        sessionsListener?.remove()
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
        if !hostId.isEmpty, hostId == currentUserId {
            return true
        }
        if hasValidatedShareToken {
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
        if !hostId.isEmpty, hostId == currentUserId {
            return true
        }
        if hasValidatedShareToken {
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
                followingIds = try await repository.fetchFollowingIds(currentUserId: currentUserId)
                blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: currentUserId)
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
    }

    func startLiveSession(user: AppSessionUser) async {
        guard canHostLive(user: user) else {
            errorMessage = "This account cannot host live sessions yet."
            return
        }
        if hostViewAccessMode == .acceptedEventVolunteers || hostStageAccessMode == .openToAcceptedVolunteers {
            errorMessage = "Event-only live access needs an event-linked launch path. Use Everyone, Followers, or Invite Only for this in-app broadcast."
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
                    notifyFollowers: hostNotifyFollowers
                )
            )
            hostSessionTitle = ""
            hostViewAccessMode = .public
            hostStageAccessMode = .requestToJoin
            hostReplayVisibility = .ownerOnly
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
            return canViewReplay(session)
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

        switch session.resolvedViewAccessMode {
        case .public:
            return true
        case .followersOnly:
            return !hostId.isEmpty && followingIds.contains(hostId)
        case .inviteOnly:
            // Invite-only rooms should not leak through the general live directory.
            // Invitees can still open them through a direct share path / approval flow.
            return false
        case .acceptedEventVolunteers:
            // Event-linked discovery needs event application context before we can safely
            // surface these rooms in the generic list.
            return false
        }
    }
}
