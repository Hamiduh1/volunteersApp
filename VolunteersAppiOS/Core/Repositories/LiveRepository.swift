import Foundation
import FirebaseFirestore
import FirebaseFunctions

private enum LiveShareRoute {
    static let preferredHost = "softsolutionstech.com"
}

enum LiveRepositoryError: LocalizedError {
    case missingChannel
    case missingSessionId
    case missingUid
    case tokenNotFound
    case tokenFunctionNotFound
    case replayLinkNotFound
    case replayLinkInvalid
    case commentTooLong
    case titleTooLong
    case functionsFailure(String)

    var errorDescription: String? {
        switch self {
        case .missingChannel:
            return "Session channel is missing."
        case .missingSessionId:
            return "Live session id is missing."
        case .missingUid:
            return "Current user id is missing."
        case .tokenNotFound:
            return "Token response was empty."
        case .tokenFunctionNotFound:
            return "Token function is not deployed. Deploy Cloud Functions and try again."
        case .replayLinkNotFound:
            return "Replay access link was empty."
        case .replayLinkInvalid:
            return "Replay access link is invalid."
        case .commentTooLong:
            return "Live comments must be 500 characters or fewer."
        case .titleTooLong:
            return "Live session titles must be 120 characters or fewer."
        case .functionsFailure(let message):
            return message
        }
    }
}

enum LiveReplayAccessPurpose: String {
    case playback
    case share
}

enum LiveShareAccessKind: String {
    case live
    case replay
}

struct LiveShareAccessResolution: Sendable {
    enum State: String, Sendable {
        case live
        case replay
        case ended
        case processing
        case restricted
        case unknown
    }

    let state: String
    let sessionId: String
    let hostId: String
    let title: String
    let hostName: String
    let playbackURL: URL?
    let channelName: String?
    let replayAvailable: Bool
    let message: String?

    var resolvedState: State { State(rawValue: state) ?? .unknown }
}

struct LiveRtcCredentials {
    let token: String
    let appId: String?
    let requestedRole: LiveRtcJoinRole
    let canPublish: Bool
    /// Server-assigned Agora uid the token is bound to; joining with any other uid fails.
    let agoraUid: UInt
}

final class LiveRepository {
    private enum LiveSessionStatus {
        static let live = "LIVE"
        static let ended = "ENDED"
    }

    // Firestore allows at most 30 OR branches after query normalization.
    // Never combine `hostId in` with `status in` (e.g. 10 x 9 = 90).
    private static let liveStatusesForHostInQuery = ["LIVE", "live", "active"]
    private static let endedStatusesForHostInQuery = ["ENDED", "ended", "completed"]
    private static let maxFollowingDiscoveryHosts = 30

    private let viewerPresenceStaleAfter: TimeInterval = 90
    private let db = Firestore.firestore()

    func fetchLiveSessions(
        currentUserId: String,
        followingIds: Set<String> = [],
        limit: Int = 100
    ) async throws -> [LiveSessionRecord] {
        let queries = discoverableSessionQueries(
            currentUserId: currentUserId,
            followingIds: followingIds,
            limit: limit
        )

        var merged: [String: LiveSessionRecord] = [:]
        for query in queries {
            do {
                let snapshot = try await query.getDocuments()
                for document in snapshot.documents {
                    guard let session = parseLiveSession(document) else { continue }
                    let key = session.id ?? document.documentID
                    merged[key] = session
                }
            } catch {
                #if DEBUG
                print("Live discovery fetch skipped a query: \(error.localizedDescription)")
                #endif
            }
        }

        return Array(merged.values).sorted(by: liveSessionSort)
    }

    @discardableResult
    func observeLiveSessions(
        currentUserId: String,
        followingIds: Set<String> = [],
        limit: Int = 100,
        onUpdate: @escaping ([LiveSessionRecord]) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration {
        let queries = discoverableSessionQueries(
            currentUserId: currentUserId,
            followingIds: followingIds,
            limit: limit
        )

        var cacheByQuery: [Int: [String: LiveSessionRecord]] = [:]
        let syncQueue = DispatchQueue(label: "live.sessions.discovery.merge")
        var registrations: [ListenerRegistration] = []
        let totalQueries = queries.count

        for (index, query) in queries.enumerated() {
            let registration = query.addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    #if DEBUG
                    print("Live discovery listener failed [query \(index)]: \(error.localizedDescription)")
                    #endif
                    syncQueue.async {
                        cacheByQuery[index] = [:]
                        let mergedCount = cacheByQuery.values.reduce(0) { $0 + $1.count }
                        if mergedCount == 0 && cacheByQuery.count >= totalQueries {
                            DispatchQueue.main.async {
                                onError(error)
                            }
                        }
                    }
                    return
                }
                guard let self, let snapshot else { return }

                syncQueue.async {
                    var bucket: [String: LiveSessionRecord] = [:]
                    for document in snapshot.documents {
                        guard let session = self.parseLiveSession(document) else { continue }
                        let key = session.id ?? document.documentID
                        bucket[key] = session
                    }
                    cacheByQuery[index] = bucket

                    var merged: [String: LiveSessionRecord] = [:]
                    for bucket in cacheByQuery.values {
                        for (key, session) in bucket {
                            merged[key] = session
                        }
                    }

                    let sessions = Array(merged.values).sorted(by: self.liveSessionSort)
                    DispatchQueue.main.async {
                        onUpdate(sessions)
                    }
                }
            }
            registrations.append(registration)
        }

        return MergedListenerRegistration(registrations)
    }

    private func discoverableSessionQueries(
        currentUserId: String,
        followingIds: Set<String>,
        limit: Int
    ) -> [Query] {
        let collection = db.collection(FirestoreCollection.liveSessions.rawValue)
        let perQueryLimit = min(max(limit, 1), 50)
        let cleanUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        var queries: [Query] = []

        if !cleanUserId.isEmpty {
            queries.append(
                collection
                    .whereField("hostId", isEqualTo: cleanUserId)
                    .limit(to: perQueryLimit)
            )
            // Older broadcasts may only contain the legacy hostUid field.
            // Keep them visible to their broadcaster after the hostId migration.
            queries.append(
                collection
                    .whereField("hostUid", isEqualTo: cleanUserId)
                    .limit(to: perQueryLimit)
            )
        }

        queries.append(
            contentsOf: Self.liveStatusesForHostInQuery.map { status in
                collection
                    .whereField("viewAccessMode", isEqualTo: LiveViewAccessMode.public.rawValue)
                    .whereField("status", isEqualTo: status)
                    .limit(to: perQueryLimit)
            }
        )

        queries.append(
            contentsOf: Self.endedStatusesForHostInQuery.map { status in
                collection
                    .whereField("replayVisibility", isEqualTo: LiveReplayVisibility.public.rawValue)
                    .whereField("status", isEqualTo: status)
                    .limit(to: perQueryLimit)
            }
        )

        // Followers-only discovery must be one host per query so Firestore rules can validate access.
        let following = Array(
            followingIds
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != cleanUserId }
                .prefix(Self.maxFollowingDiscoveryHosts)
        )
        for hostId in following {
            for status in Self.liveStatusesForHostInQuery {
                queries.append(
                    collection
                        .whereField("hostId", isEqualTo: hostId)
                        .whereField("viewAccessMode", isEqualTo: LiveViewAccessMode.followersOnly.rawValue)
                        .whereField("status", isEqualTo: status)
                        .limit(to: perQueryLimit)
                )
            }
            for status in Self.endedStatusesForHostInQuery {
                queries.append(
                    collection
                        .whereField("hostId", isEqualTo: hostId)
                        .whereField("replayVisibility", isEqualTo: LiveReplayVisibility.followersOnly.rawValue)
                        .whereField("status", isEqualTo: status)
                        .limit(to: perQueryLimit)
                )
            }
        }

        return queries
    }

    func getRtcToken(
        sessionId: String,
        channelName: String,
        uid: String,
        requestedRole: LiveRtcJoinRole = .viewer
    ) async throws -> String {
        let credentials = try await getRtcCredentials(
            sessionId: sessionId,
            channelName: channelName,
            uid: uid,
            requestedRole: requestedRole
        )
        return credentials.token
    }

    func getRtcCredentials(
        sessionId: String,
        channelName: String,
        uid: String,
        requestedRole: LiveRtcJoinRole = .viewer,
        shareAccessToken: String? = nil
    ) async throws -> LiveRtcCredentials {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanChannel = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { throw LiveRepositoryError.missingSessionId }
        guard !cleanChannel.isEmpty else { throw LiveRepositoryError.missingChannel }
        guard !cleanUid.isEmpty else { throw LiveRepositoryError.missingUid }

        do {
            var payload: [String: Any] = [
                "sessionId": cleanSessionId,
                "channelName": cleanChannel,
                "uid": 0,
                "requestedRole": requestedRole.rawValue,
            ]
            let cleanShareToken = (shareAccessToken ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanShareToken.isEmpty {
                payload["shareAccessToken"] = cleanShareToken
            }

            let result = try await FunctionsService.shared.call(
                function: .getAgoraRtcToken,
                data: payload,
                requiresAppCheck: true
            )
            if let token = parseToken(from: result), !token.isEmpty {
                let appId = parseAppId(from: result)
                let serverRole = parseLiveJoinRole(from: result) ?? requestedRole
                let canPublish = parseCanPublish(from: result) ?? (serverRole == .publisher)
                return LiveRtcCredentials(
                    token: token,
                    appId: appId,
                    requestedRole: serverRole,
                    canPublish: canPublish,
                    agoraUid: parseAgoraUid(from: result) ?? 0
                )
            }
            throw LiveRepositoryError.tokenNotFound
        } catch let error as LiveRepositoryError {
            throw error
        } catch let nsError as NSError {
            if nsError.domain == FunctionsErrorDomain,
               nsError.code == FunctionsErrorCode.notFound.rawValue {
                throw LiveRepositoryError.tokenFunctionNotFound
            }
            if let message = nsError.userInfo[NSLocalizedDescriptionKey] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LiveRepositoryError.functionsFailure(message)
            }
            throw LiveRepositoryError.functionsFailure(nsError.localizedDescription)
        }
    }

    func createReplayAccessLink(
        sessionId: String,
        purpose: LiveReplayAccessPurpose = .playback,
        shareAccessToken: String? = nil
    ) async throws -> URL {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { throw LiveRepositoryError.missingSessionId }

        var requestData: [String: Any] = [
            "sessionId": cleanSessionId,
            "purpose": purpose.rawValue,
        ]
        let cleanShareToken = (shareAccessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if purpose == .playback, !cleanShareToken.isEmpty {
            requestData["shareAccessToken"] = cleanShareToken
        }

        do {
            let payload = try await FunctionsService.shared.callMap(
                function: .createLiveReplayAccessLink,
                data: requestData,
                requiresAppCheck: true
            )

            let urlString = replayAccessUrl(from: payload)
            guard !urlString.isEmpty else { throw LiveRepositoryError.replayLinkNotFound }
            guard let url = URL(string: urlString) else { throw LiveRepositoryError.replayLinkInvalid }
            return url
        } catch let error as LiveRepositoryError {
            throw error
        } catch let nsError as NSError {
            if let message = nsError.userInfo[NSLocalizedDescriptionKey] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LiveRepositoryError.functionsFailure(message)
            }
            throw LiveRepositoryError.functionsFailure(nsError.localizedDescription)
        }
    }

    func createShareAccessLink(
        sessionId: String,
        kind: LiveShareAccessKind = .live
    ) async throws -> URL {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { throw LiveRepositoryError.missingSessionId }

        do {
            let payload = try await FunctionsService.shared.callMap(
                function: .createLiveShareAccessLink,
                data: [
                    "sessionId": cleanSessionId,
                    "kind": kind.rawValue,
                ],
                requiresAppCheck: true
            )

            let urlString = shareAccessUrl(from: payload)
            guard !urlString.isEmpty else { throw LiveRepositoryError.replayLinkNotFound }
            guard let url = URL(string: urlString) else { throw LiveRepositoryError.replayLinkInvalid }
            return url
        } catch let error as LiveRepositoryError {
            throw error
        } catch let nsError as NSError {
            if let message = nsError.userInfo[NSLocalizedDescriptionKey] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LiveRepositoryError.functionsFailure(message)
            }
            throw LiveRepositoryError.functionsFailure(nsError.localizedDescription)
        }
    }

    /// Validates a signed invite link server-side so Firestore rules let this viewer read the
    /// session, chat, likes and presence. Must run before room listeners attach.
    func grantShareViewerAccess(sessionId: String, shareAccessToken: String) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = shareAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanToken.isEmpty else { return }
        do {
            _ = try await FunctionsService.shared.callMap(
                function: .grantLiveShareViewerAccess,
                data: [
                    "sessionId": cleanSessionId,
                    "shareAccessToken": cleanToken,
                ],
                requiresAppCheck: true
            )
        } catch let nsError as NSError {
            if let message = nsError.userInfo[NSLocalizedDescriptionKey] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LiveRepositoryError.functionsFailure(message)
            }
            throw LiveRepositoryError.functionsFailure(nsError.localizedDescription)
        }
    }

    /// One-shot "N watching" count for discovery cards (no listener).
    func fetchActiveViewerCount(sessionId: String) async -> Int? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }
        let threshold = Timestamp(date: Date().addingTimeInterval(-viewerPresenceStaleAfter))
        guard let snapshot = try? await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("viewers")
            .whereField("lastSeenAt", isGreaterThanOrEqualTo: threshold)
            .limit(to: 500)
            .getDocuments() else { return nil }
        let viewers = snapshot.documents.compactMap(parseLiveViewer)
        return activeViewerCount(from: viewers)
    }

    /// Deletes an ended broadcast through the server so private archive data
    /// and live-session subcollections cannot be orphaned by a client delete.
    func deleteLiveBroadcast(sessionId: String) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { throw LiveRepositoryError.missingSessionId }

        do {
            _ = try await FunctionsService.shared.callMap(
                function: .deleteLiveBroadcast,
                data: ["sessionId": cleanSessionId],
                requiresAppCheck: true
            )
        } catch let error as LiveRepositoryError {
            throw error
        } catch let nsError as NSError {
            if let message = nsError.userInfo[NSLocalizedDescriptionKey] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LiveRepositoryError.functionsFailure(message)
            }
            throw LiveRepositoryError.functionsFailure(nsError.localizedDescription)
        }
    }

    func fetchLiveIdentityDisplayName(for user: AppSessionUser) async -> String {
        // Rules reject placeholder names when the profile has a real one, so retry before falling back.
        var resolvedIdentity = try? await fetchUserIdentity(for: user)
        if resolvedIdentity == nil {
            try? await Task.sleep(nanoseconds: 500_000_000)
            resolvedIdentity = try? await fetchUserIdentity(for: user)
        }
        if let resolved = resolvedIdentity {
            let displayName = resolved.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !displayName.isEmpty {
                return displayName
            }

            let username = resolved.username.trimmingCharacters(in: .whitespacesAndNewlines)
            if !username.isEmpty {
                return username
            }
        }

        let email = (user.email ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty {
            return email
        }

        return "User"
    }

    func resolveShareAccessToken(_ token: String) async throws -> LiveShareAccessResolution {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw LiveRepositoryError.replayLinkInvalid }

        var components = URLComponents(string: liveShareAccessResolverBaseURL)
        components?.queryItems = [URLQueryItem(name: "token", value: cleanToken)]
        guard let url = components?.url else { throw LiveRepositoryError.replayLinkInvalid }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw LiveRepositoryError.functionsFailure("Could not validate the live share link.")
        }

        let payload = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let state = (payload["state"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let serverMessage = (payload["error"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // ended / processing / restricted come back as 4xx with a body describing the session,
        // so the app can explain what happened instead of showing a generic failure.
        let isDescribedTerminalState = ["ended", "processing", "restricted"].contains(state)
        if !(200...299).contains(http.statusCode), !isDescribedTerminalState {
            throw LiveRepositoryError.functionsFailure(
                serverMessage?.isEmpty == false ? serverMessage! : "This live share link is invalid or expired."
            )
        }

        let sessionId = (payload["sessionId"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hostId = (payload["hostId"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (payload["title"] as? String ?? "Live Session")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hostName = (payload["hostName"] as? String ?? "Host")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let replayAvailable = (payload["replayAvailable"] as? Bool) ?? false

        var playbackURL: URL?
        var channelName: String?
        if let web = payload["web"] as? [String: Any] {
            if let playback = (web["playbackUrl"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !playback.isEmpty {
                playbackURL = URL(string: playback)
            }
            let resolvedChannel = (web["channelName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            channelName = resolvedChannel?.isEmpty == false ? resolvedChannel : nil
        }

        guard !sessionId.isEmpty else { throw LiveRepositoryError.missingSessionId }
        return LiveShareAccessResolution(
            state: state,
            sessionId: sessionId,
            hostId: hostId,
            title: title.isEmpty ? "Live Session" : title,
            hostName: hostName.isEmpty ? "Host" : hostName,
            playbackURL: playbackURL,
            channelName: channelName,
            replayAvailable: replayAvailable,
            message: isDescribedTerminalState ? serverMessage : nil
        )
    }

    private var liveShareAccessResolverBaseURL: String {
        "https://us-central1-volunteersapp-968b2.cloudfunctions.net/resolveLiveShareAccess"
    }

    func startLiveSession(
        user: AppSessionUser,
        title: String,
        configuration: LiveSessionStartConfiguration
    ) async throws -> LiveSessionRecord {
        let cleanHostUid = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHostUid.isEmpty else { throw LiveRepositoryError.missingUid }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanTitle.count <= 120 else { throw LiveRepositoryError.titleTooLong }
        let finalTitle = cleanTitle.isEmpty ? "Live Session" : cleanTitle
        let channel = "live-\(cleanHostUid)-\(Int(Date().timeIntervalSince1970))"
        let hostIdentity = try await fetchUserIdentity(for: user)

        let existingSnapshot = try? await db.collection(FirestoreCollection.liveSessions.rawValue)
            .whereField("hostId", isEqualTo: cleanHostUid)
            .limit(to: 20)
            .getDocuments()

        if let existingSnapshot,
           let existing = existingSnapshot.documents.compactMap(parseLiveSession).first(where: { isLiveSessionActive($0.status) }) {
            if let sessionId = existing.id,
               await isHostPresenceFresh(sessionId: sessionId, hostId: cleanHostUid) {
                return existing
            }
            if let sessionId = existing.id?.trimmingCharacters(in: .whitespacesAndNewlines),
               !sessionId.isEmpty {
                try? await endLiveSession(sessionId: sessionId, hostUid: cleanHostUid)
            }
        }

        let ref = db.collection(FirestoreCollection.liveSessions.rawValue).document()
        let sharePath = liveSharePath(sessionId: ref.documentID, hostUid: cleanHostUid)
        let shareUrl = liveShareUrl(sessionId: ref.documentID, hostUid: cleanHostUid)
        try await ref.setData([
            "agoraChannelName": channel,
            "channelName": channel,
            "hostId": cleanHostUid,
            "hostUid": cleanHostUid,
            "hostName": hostIdentity.displayName,
            "hostUsername": hostIdentity.username,
            "title": finalTitle,
            "status": LiveSessionStatus.live,
            "chatEnabled": true,
            "sourceType": configuration.sourceType.rawValue,
            "sourceId": configuration.sourceId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            "viewAccessMode": configuration.viewAccessMode.rawValue,
            "stageAccessMode": configuration.stageAccessMode.rawValue,
            "replayVisibility": configuration.replayVisibility.rawValue,
            "notifyFollowers": configuration.notifyFollowers,
            "sharePath": sharePath,
            "shareUrl": shareUrl,
            "createdAt": FieldValue.serverTimestamp(),
            "startTime": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: true)

        let created = try await ref.getDocument()
        if let data = created.data(),
           let parsed = parseLiveSessionSnapshot(documentId: ref.documentID, data: data) {
            return parsed
        }
        return LiveSessionRecord(
            id: ref.documentID,
            agoraChannelName: channel,
            hostId: cleanHostUid,
            hostUid: cleanHostUid,
            hostName: hostIdentity.displayName,
            hostUsername: hostIdentity.username,
            title: finalTitle,
            status: LiveSessionStatus.live,
            chatEnabled: true,
            sourceType: configuration.sourceType.rawValue,
            sourceId: configuration.sourceId,
            viewAccessMode: configuration.viewAccessMode.rawValue,
            stageAccessMode: configuration.stageAccessMode.rawValue,
            replayVisibility: configuration.replayVisibility.rawValue,
            notifyFollowers: configuration.notifyFollowers,
            sharePath: sharePath,
            shareUrl: shareUrl,
            createdAt: Timestamp(date: Date()),
            startTime: Timestamp(date: Date()),
            updatedAt: Timestamp(date: Date()),
            endedAt: nil,
            archiveStatus: nil,
            archiveUploadStatus: nil,
            archivePlaybackUrl: nil,
            archivePrimaryFile: nil,
            archiveFileCount: nil,
            archiveResourceId: nil,
            archiveSid: nil,
            archiveRecorderUid: nil,
            archiveObjectPrefix: nil,
            archiveStartedAt: nil,
            archiveStoppedAt: nil,
            archiveReadyAt: nil,
            archiveError: nil
        )
    }

    func endLiveSession(sessionId: String, hostUid: String) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }

        let ref = db.collection(FirestoreCollection.liveSessions.rawValue).document(cleanSessionId)
        let snap = try await ref.getDocument()
        let hostId = (snap.data() ?? [:]).firstNonEmptyString(keys: ["hostId", "hostUid"])
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hostId, !hostId.isEmpty, hostId != cleanHostUid {
            throw LiveRepositoryError.functionsFailure("Only the host can end this live session.")
        }

        try await ref.setData([
            "status": LiveSessionStatus.ended,
            "endedAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    @discardableResult
    func observeLiveSession(
        sessionId: String,
        onUpdate: @escaping (LiveSessionRecord?) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let self, let snapshot else {
                    onUpdate(nil)
                    return
                }
                guard let data = snapshot.data() else {
                    onUpdate(nil)
                    return
                }
                onUpdate(self.parseLiveSessionSnapshot(documentId: snapshot.documentID, data: data))
            }
    }

    func fetchLiveSession(sessionId: String) async throws -> LiveSessionRecord? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }

        let snapshot = try await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .getDocument()
        guard let data = snapshot.data() else { return nil }
        return parseLiveSessionSnapshot(documentId: snapshot.documentID, data: data)
    }

    /// Mirrors the server/rules check: event live access is keyed by events/{eventId}/applications/{uid}.
    func hasApprovedEventApplication(eventId: String, uid: String) async -> Bool {
        let cleanEventId = eventId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEventId.isEmpty, !cleanUid.isEmpty else { return false }
        guard let snapshot = try? await db.collection(FirestoreCollection.events.rawValue)
            .document(cleanEventId)
            .collection("applications")
            .document(cleanUid)
            .getDocument(),
              let data = snapshot.data() else { return false }
        let status = (data["status"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return ["approved", "accepted", "attended", "completed"].contains(status)
    }

    /// Server-written marker for viewers admitted by a host share link; they keep watch access after the link expires.
    func isInvitedLiveViewer(sessionId: String, uid: String) async -> Bool {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanUid.isEmpty else { return false }
        let snapshot = try? await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("invited_viewers")
            .document(cleanUid)
            .getDocument()
        return snapshot?.exists == true
    }

    func currentUserFollows(hostUid: String, currentUserId: String) async throws -> Bool {
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrentUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHostUid.isEmpty, !cleanCurrentUserId.isEmpty else { return false }
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanHostUid)
            .collection(FirestoreSubcollection.followers.rawValue)
            .document(cleanCurrentUserId)
            .getDocument()
        return snapshot.exists
    }

    func fetchFollowingIds(currentUserId: String) async throws -> Set<String> {
        let cleanCurrentUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentUserId.isEmpty else { return [] }
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanCurrentUserId)
            .collection(FirestoreSubcollection.following.rawValue)
            .getDocuments()
        return Set(snapshot.documents.map(\.documentID))
    }

    @discardableResult
    func observeLiveLikes(
        sessionId: String,
        onUpdate: @escaping (Set<String>) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("likes")
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let snapshot else {
                    onUpdate([])
                    return
                }
                let ids = Set(
                    snapshot.documents.compactMap { doc -> String? in
                        let data = doc.data()
                        if let userId = data.firstNonEmptyString(keys: ["userId", "uid", "authorId"]) {
                            return userId
                        }
                        let docId = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
                        return docId.isEmpty ? nil : docId
                    }
                )
                onUpdate(ids)
            }
    }

    @discardableResult
    func observeLiveComments(
        sessionId: String,
        onUpdate: @escaping ([LiveRoomCommentRecord]) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("comments")
            .order(by: "createdAt", descending: false)
            .limit(toLast: 200)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let snapshot else {
                    onUpdate([])
                    return
                }
                let comments = snapshot.documents.compactMap(self.parseLiveComment)
                onUpdate(comments)
            }
    }

    /// One-shot chat history for replays; replays don't need a live listener.
    func fetchLiveComments(sessionId: String, limit: Int = 500) async throws -> [LiveRoomCommentRecord] {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return [] }
        let snapshot = try await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("comments")
            .order(by: "createdAt", descending: false)
            .limit(to: limit)
            .getDocuments()
        return snapshot.documents.compactMap(parseLiveComment)
    }

    @discardableResult
    func observeLiveViewers(
        sessionId: String,
        onUpdate: @escaping ([LiveViewerPresenceRecord]) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("viewers")
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let self, let snapshot else {
                    onUpdate([])
                    return
                }
                let viewers = snapshot.documents.compactMap(self.parseLiveViewer)
                onUpdate(viewers)
            }
    }

    @discardableResult
    func observeBlockedLiveViewers(
        sessionId: String,
        onUpdate: @escaping ([LiveBlockedViewerRecord]) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection(FirestoreSubcollection.blockedUsers.rawValue)
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let self, let snapshot else {
                    onUpdate([])
                    return
                }
                let blocked = snapshot.documents.compactMap(self.parseBlockedLiveViewer)
                onUpdate(blocked)
            }
    }

    @discardableResult
    func observeCurrentUserBlockedFromLive(
        sessionId: String,
        userId: String,
        onUpdate: @escaping (Bool) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanUserId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection(FirestoreSubcollection.blockedUsers.rawValue)
            .document(cleanUserId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                onUpdate(snapshot?.exists == true)
            }
    }

    func setLiveLike(sessionId: String, userId: String, isLiked: Bool) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanUserId.isEmpty else { throw LiveRepositoryError.missingUid }

        let ref = db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("likes")
            .document(cleanUserId)

        if isLiked {
            try await ref.setData([
                "userId": cleanUserId,
                "createdAt": FieldValue.serverTimestamp()
            ], merge: true)
        } else {
            try await ref.delete()
        }
    }

    func postLiveComment(
        sessionId: String,
        authorId: String,
        authorName: String,
        text: String
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthorId = authorId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthorName = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanSessionId.isEmpty else { return }
        guard !cleanAuthorId.isEmpty else { throw LiveRepositoryError.missingUid }
        guard !cleanText.isEmpty else { return }
        guard cleanText.count <= 500 else { throw LiveRepositoryError.commentTooLong }

        try await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("comments")
            .addDocument(data: [
                "authorId": cleanAuthorId,
                "authorName": cleanAuthorName.isEmpty ? "User" : cleanAuthorName,
                "text": cleanText,
                "createdAt": FieldValue.serverTimestamp()
            ])
    }

    func upsertLiveViewerPresence(
        sessionId: String,
        userId: String,
        displayName: String,
        isHost: Bool,
        isVisibleToAudience: Bool
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanUserId.isEmpty else { throw LiveRepositoryError.missingUid }

        let ref = db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("viewers")
            .document(cleanUserId)

        try await ref.setData([
            "userId": cleanUserId,
            "displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Viewer" : displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            "role": isHost ? "HOST" : "VIEWER",
            "isVisibleToAudience": isHost ? true : isVisibleToAudience,
            "joinedAt": FieldValue.serverTimestamp(),
            "lastSeenAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    func setLiveViewerVisibility(
        sessionId: String,
        userId: String,
        isVisibleToAudience: Bool
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanUserId.isEmpty else { throw LiveRepositoryError.missingUid }

        try await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("viewers")
            .document(cleanUserId)
            .setData([
                "userId": cleanUserId,
                "isVisibleToAudience": isVisibleToAudience,
                "lastSeenAt": FieldValue.serverTimestamp()
            ], merge: true)
    }

    func clearLiveViewerPresence(sessionId: String, userId: String) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanUserId.isEmpty else { return }

        try await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("viewers")
            .document(cleanUserId)
            .delete()
    }

    func setLiveChatEnabled(sessionId: String, hostUid: String, isEnabled: Bool) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanHostUid.isEmpty else { throw LiveRepositoryError.missingUid }

        let ref = db.collection(FirestoreCollection.liveSessions.rawValue).document(cleanSessionId)
        let snap = try await ref.getDocument()
        let hostId = (snap.data() ?? [:]).firstNonEmptyString(keys: ["hostId", "hostUid"])
        if let hostId, !hostId.isEmpty, hostId != cleanHostUid {
            throw LiveRepositoryError.functionsFailure("Only the host can change live chat settings.")
        }

        try await ref.setData([
            "chatEnabled": isEnabled,
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    func setReplayVisibility(
        sessionId: String,
        hostUid: String,
        visibility: LiveReplayVisibility
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanHostUid.isEmpty else { throw LiveRepositoryError.missingUid }

        let ref = db.collection(FirestoreCollection.liveSessions.rawValue).document(cleanSessionId)
        let snap = try await ref.getDocument()
        let hostId = (snap.data() ?? [:]).firstNonEmptyString(keys: ["hostId", "hostUid"])
        if let hostId, !hostId.isEmpty, hostId != cleanHostUid {
            throw LiveRepositoryError.functionsFailure("Only the host can change replay visibility.")
        }

        try await ref.setData([
            "replayVisibility": visibility.rawValue,
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    @discardableResult
    func observeLiveJoinRequests(
        sessionId: String,
        hostId: String,
        onUpdate: @escaping ([LiveJoinRequestRecord]) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostId = hostId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanHostId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.joinRequests.rawValue)
            .whereField("streamId", isEqualTo: cleanSessionId)
            .whereField("hostId", isEqualTo: cleanHostId)
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let self, let snapshot else {
                    onUpdate([])
                    return
                }
                let requests = snapshot.documents.compactMap(self.parseLiveJoinRequest)
                    .sorted { lhs, rhs in
                        let l = lhs.createdAt ?? .distantPast
                        let r = rhs.createdAt ?? .distantPast
                        return l > r
                    }
                onUpdate(requests)
            }
    }

    @discardableResult
    func observeCurrentUserJoinRequest(
        sessionId: String,
        userId: String,
        onUpdate: @escaping (LiveJoinRequestRecord?) -> Void,
        onError: @escaping (Error) -> Void
    ) -> ListenerRegistration? {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanUserId.isEmpty else { return nil }

        return db.collection(FirestoreCollection.joinRequests.rawValue)
            .whereField("streamId", isEqualTo: cleanSessionId)
            .whereField("volunteerId", isEqualTo: cleanUserId)
            .limit(to: 1)
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onError(error)
                    return
                }
                guard let self, let snapshot, let document = snapshot.documents.first else {
                    onUpdate(nil)
                    return
                }
                onUpdate(self.parseLiveJoinRequest(documentId: document.documentID, data: document.data()))
            }
    }

    func submitLiveJoinRequest(
        sessionId: String,
        hostUid: String,
        volunteerId: String,
        volunteerName: String
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVolunteerId = volunteerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVolunteerName = volunteerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanVolunteerId.isEmpty else { throw LiveRepositoryError.missingUid }

        let docId = liveJoinRequestDocumentId(sessionId: cleanSessionId, userId: cleanVolunteerId)
        let ref = db.collection(FirestoreCollection.joinRequests.rawValue).document(docId)
        let existing = try await ref.getDocument()
        if existing.exists {
            let currentStatus = (existing.data()?["status"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if currentStatus == LiveJoinRequestStatus.pending.rawValue
                || currentStatus == LiveJoinRequestStatus.accepted.rawValue {
                return
            }
            try await ref.updateData([
                "volunteerName": cleanVolunteerName.isEmpty ? "Viewer" : cleanVolunteerName,
                "status": LiveJoinRequestStatus.pending.rawValue,
                "updatedAt": FieldValue.serverTimestamp(),
            ])
            return
        }

        try await ref.setData([
            "streamId": cleanSessionId,
            "hostId": cleanHostUid,
            "volunteerId": cleanVolunteerId,
            "volunteerName": cleanVolunteerName.isEmpty ? "Viewer" : cleanVolunteerName,
            "status": LiveJoinRequestStatus.pending.rawValue,
            "requestedRole": LiveRtcJoinRole.publisher.rawValue,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: false)
    }

    func cancelLiveJoinRequest(sessionId: String, userId: String) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanUserId.isEmpty else { return }
        let ref = db.collection(FirestoreCollection.joinRequests.rawValue)
            .document(liveJoinRequestDocumentId(sessionId: cleanSessionId, userId: cleanUserId))
        try await ref.setData([
            "status": LiveJoinRequestStatus.canceled.rawValue,
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    func setLiveJoinRequestStatus(
        sessionId: String,
        hostUid: String,
        viewerId: String,
        status: LiveJoinRequestStatus
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanViewerId = viewerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanHostUid.isEmpty else { throw LiveRepositoryError.missingUid }
        guard !cleanViewerId.isEmpty else { throw LiveRepositoryError.functionsFailure("Viewer id is missing.") }

        let ref = db.collection(FirestoreCollection.joinRequests.rawValue)
            .document(liveJoinRequestDocumentId(sessionId: cleanSessionId, userId: cleanViewerId))
        try await ref.setData([
            "streamId": cleanSessionId,
            "hostId": cleanHostUid,
            "volunteerId": cleanViewerId,
            "status": status.rawValue,
            "requestedRole": LiveRtcJoinRole.publisher.rawValue,
            "updatedAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    func setViewerBlocked(
        sessionId: String,
        hostUid: String,
        viewerId: String,
        viewerDisplayName: String,
        isBlocked: Bool
    ) async throws {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostUid = hostUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanViewerId = viewerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanViewerDisplayName = viewerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else { return }
        guard !cleanHostUid.isEmpty else { throw LiveRepositoryError.missingUid }
        guard !cleanViewerId.isEmpty else { throw LiveRepositoryError.functionsFailure("Viewer id is missing.") }

        let sessionRef = db.collection(FirestoreCollection.liveSessions.rawValue).document(cleanSessionId)
        let snap = try await sessionRef.getDocument()
        let hostId = (snap.data() ?? [:]).firstNonEmptyString(keys: ["hostId", "hostUid"])
        if let hostId, !hostId.isEmpty, hostId != cleanHostUid {
            throw LiveRepositoryError.functionsFailure("Only the host can moderate viewers in this live stream.")
        }

        let blockedRef = sessionRef
            .collection(FirestoreSubcollection.blockedUsers.rawValue)
            .document(cleanViewerId)

        if isBlocked {
            try await blockedRef.setData([
                "userId": cleanViewerId,
                "displayName": cleanViewerDisplayName.isEmpty ? "Viewer" : cleanViewerDisplayName,
                "blockedByUid": cleanHostUid,
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ], merge: true)
            try? await clearLiveViewerPresence(sessionId: cleanSessionId, userId: cleanViewerId)
        } else {
            try await blockedRef.delete()
        }
    }

    func activeViewerCount(from viewers: [LiveViewerPresenceRecord], now: Date = Date()) -> Int {
        activeViewers(from: viewers, now: now)
            .filter { viewer in
                viewer.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != "HOST"
            }
            .count
    }

    func activeViewers(
        from viewers: [LiveViewerPresenceRecord],
        now: Date = Date()
    ) -> [LiveViewerPresenceRecord] {
        let threshold = now.addingTimeInterval(-viewerPresenceStaleAfter)
        return viewers
            .filter { viewer in
                let cleanUserId = viewer.userId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanUserId.isEmpty, let lastSeenAt = viewer.lastSeenAt else { return false }
                return lastSeenAt >= threshold
            }
            .sorted(by: activeViewerSort)
    }

    func isLiveSessionActive(_ status: String?) -> Bool {
        let normalized = (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "live" || normalized == "active" || normalized == "started"
    }

    func isHostPresenceFresh(sessionId: String, hostId: String) async -> Bool {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostId = hostId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty, !cleanHostId.isEmpty else { return false }

        let viewerRef = db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .collection("viewers")
            .document(cleanHostId)
        let viewerSnap = try? await viewerRef.getDocument()
        if let lastSeenAt = viewerSnap?.data()?["lastSeenAt"] as? Timestamp {
            return Date().timeIntervalSince(lastSeenAt.dateValue()) <= viewerPresenceStaleAfter
        }

        let sessionSnap = try? await db.collection(FirestoreCollection.liveSessions.rawValue)
            .document(cleanSessionId)
            .getDocument()
        if let updatedAt = sessionSnap?.data()?["updatedAt"] as? Timestamp {
            return Date().timeIntervalSince(updatedAt.dateValue()) <= viewerPresenceStaleAfter
        }
        return false
    }

    private func parseLiveSession(_ doc: QueryDocumentSnapshot) -> LiveSessionRecord? {
        let data = doc.data()
        return parseLiveSessionSnapshot(documentId: doc.documentID, data: data)
    }

    private func parseLiveSessionSnapshot(documentId: String, data: [String: Any]) -> LiveSessionRecord? {
        if let decoded = try? Firestore.Decoder().decode(LiveSessionRecord.self, from: data) {
            return LiveSessionRecord(
                id: decoded.id ?? documentId,
                agoraChannelName: decoded.agoraChannelName,
                hostId: decoded.hostId,
                hostUid: decoded.hostUid,
                hostName: decoded.hostName,
                hostUsername: decoded.hostUsername,
                title: decoded.title,
                status: decoded.status,
                chatEnabled: decoded.chatEnabled,
                sourceType: decoded.sourceType,
                sourceId: decoded.sourceId,
                viewAccessMode: decoded.viewAccessMode,
                stageAccessMode: decoded.stageAccessMode,
                replayVisibility: decoded.replayVisibility,
                notifyFollowers: decoded.notifyFollowers,
                sharePath: decoded.sharePath,
                shareUrl: decoded.shareUrl,
                createdAt: decoded.createdAt,
                startTime: decoded.startTime,
                updatedAt: decoded.updatedAt,
                endedAt: decoded.endedAt,
                archiveStatus: decoded.archiveStatus,
                archiveUploadStatus: decoded.archiveUploadStatus,
                archivePlaybackUrl: nil,
                archivePrimaryFile: decoded.archivePrimaryFile,
                archiveFileCount: decoded.archiveFileCount,
                archiveResourceId: decoded.archiveResourceId,
                archiveSid: decoded.archiveSid,
                archiveRecorderUid: decoded.archiveRecorderUid,
                archiveObjectPrefix: decoded.archiveObjectPrefix,
                archiveStartedAt: decoded.archiveStartedAt,
                archiveStoppedAt: decoded.archiveStoppedAt,
                archiveReadyAt: decoded.archiveReadyAt,
                archiveError: decoded.archiveError
            )
        }

        let channel = data.firstNonEmptyString(keys: ["agoraChannelName", "channelName", "agoraChannel", "streamChannel", "channel"])
        let hostName = data.firstNonEmptyString(keys: ["hostName", "hostDisplayName", "hostUsername", "hostEmail"])
        let hostId = data.firstNonEmptyString(keys: ["hostId", "hostUid", "organizerId", "userId"])
        let hostUid = data.firstNonEmptyString(keys: ["hostUid", "hostId", "organizerId", "userId"])
        let hostUsername = data.firstNonEmptyString(keys: ["hostUsername", "username"])
        let title = data.firstNonEmptyString(keys: ["title", "sessionTitle", "name"]) ?? "Untitled Session"
        let status = data.firstNonEmptyString(keys: ["status", "state"]) ?? "unknown"
        let chatEnabled = data["chatEnabled"] as? Bool
        let sourceType = data.firstNonEmptyString(keys: ["sourceType"])
        let sourceId = data.firstNonEmptyString(keys: ["sourceId"])
        let viewAccessMode = data.firstNonEmptyString(keys: ["viewAccessMode"])
        let stageAccessMode = data.firstNonEmptyString(keys: ["stageAccessMode"])
        let replayVisibility = data.firstNonEmptyString(keys: ["replayVisibility"])
        let notifyFollowers = data["notifyFollowers"] as? Bool
        let sharePath = data.firstNonEmptyString(keys: ["sharePath"])
        let shareUrl = data.firstNonEmptyString(keys: ["shareUrl", "publicShareUrl"])
        let archiveStatus = data.firstNonEmptyString(keys: ["archiveStatus"])
        let archiveUploadStatus = data.firstNonEmptyString(keys: ["archiveUploadStatus"])
        // Replay object URLs are stored server-side only (`server_archive/runtime`).
        let archivePlaybackUrl: String? = nil
        let archivePrimaryFile = data.firstNonEmptyString(keys: ["archivePrimaryFile"])
        let archiveResourceId = data.firstNonEmptyString(keys: ["archiveResourceId"])
        let archiveSid = data.firstNonEmptyString(keys: ["archiveSid"])
        let archiveRecorderUid = data.firstNonEmptyString(keys: ["archiveRecorderUid"])
        let archiveObjectPrefix = data.firstNonEmptyString(keys: ["archiveObjectPrefix"])
        let archiveError = data.firstNonEmptyString(keys: ["archiveError"])
        let archiveFileCount = data.firstInt(keys: ["archiveFileCount"])
        let createdAtDate = data.firstDate(keys: [
            "createdAt",
            "timestamp",
            "startTime",
            "startedAt",
            "createdAtMs",
            "timestampMs"
        ])
        let createdAtTimestamp = createdAtDate.map { Timestamp(date: $0) }
        let startTime = data.firstDate(keys: ["startTime", "startedAt"]).map { Timestamp(date: $0) }
        let updatedAt = data.firstDate(keys: ["updatedAt"]).map { Timestamp(date: $0) }
        let endedAt = data.firstDate(keys: ["endedAt", "finishedAt", "endTime"]).map { Timestamp(date: $0) }
        let archiveStartedAt = data.firstDate(keys: ["archiveStartedAt"]).map { Timestamp(date: $0) }
        let archiveStoppedAt = data.firstDate(keys: ["archiveStoppedAt"]).map { Timestamp(date: $0) }
        let archiveReadyAt = data.firstDate(keys: ["archiveReadyAt"]).map { Timestamp(date: $0) }

        return LiveSessionRecord(
            id: documentId,
            agoraChannelName: channel,
            hostId: hostId,
            hostUid: hostUid,
            hostName: hostName,
            hostUsername: hostUsername,
            title: title,
            status: status,
            chatEnabled: chatEnabled,
            sourceType: sourceType,
            sourceId: sourceId,
            viewAccessMode: viewAccessMode,
            stageAccessMode: stageAccessMode,
            replayVisibility: replayVisibility,
            notifyFollowers: notifyFollowers,
            sharePath: sharePath,
            shareUrl: shareUrl,
            createdAt: createdAtTimestamp,
            startTime: startTime,
            updatedAt: updatedAt,
            endedAt: endedAt,
            archiveStatus: archiveStatus,
            archiveUploadStatus: archiveUploadStatus,
            archivePlaybackUrl: archivePlaybackUrl,
            archivePrimaryFile: archivePrimaryFile,
            archiveFileCount: archiveFileCount,
            archiveResourceId: archiveResourceId,
            archiveSid: archiveSid,
            archiveRecorderUid: archiveRecorderUid,
            archiveObjectPrefix: archiveObjectPrefix,
            archiveStartedAt: archiveStartedAt,
            archiveStoppedAt: archiveStoppedAt,
            archiveReadyAt: archiveReadyAt,
            archiveError: archiveError
        )
    }

    private func parseToken(from result: Any?) -> String? {
        if let token = (result as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            return token
        }

        guard let map = result as? [String: Any] else { return nil }
        for key in ["token", "rtcToken", "agoraRtcToken", "agora_token"] {
            if let token = (map[key] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !token.isEmpty {
                return token
            }
        }
        if let nested = map["data"] as? [String: Any],
           let token = parseToken(from: nested) {
            return token
        }
        if let nested = map["result"] as? [String: Any],
           let token = parseToken(from: nested) {
            return token
        }
        return nil
    }

    private func parseAppId(from result: Any?) -> String? {
        if let appId = (result as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !appId.isEmpty,
           appId.count > 12 {
            return appId
        }

        guard let map = result as? [String: Any] else { return nil }
        for key in ["appId", "agoraAppId", "agora_app_id", "app_id"] {
            if let appId = (map[key] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !appId.isEmpty {
                return appId
            }
        }
        if let nested = map["data"] as? [String: Any],
           let appId = parseAppId(from: nested) {
            return appId
        }
        if let nested = map["result"] as? [String: Any],
           let appId = parseAppId(from: nested) {
            return appId
        }
        return nil
    }

    private func replayAccessUrl(from payload: [String: Any]) -> String {
        for key in ["playbackUrl", "mediaUrl", "directPlaybackUrl", "accessUrl", "url", "signedUrl"] {
            if let value = (payload[key] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }

        if let nested = payload["data"] as? [String: Any] {
            let nestedUrl = replayAccessUrl(from: nested)
            if !nestedUrl.isEmpty {
                return nestedUrl
            }
        }

        if let nested = payload["result"] as? [String: Any] {
            let nestedUrl = replayAccessUrl(from: nested)
            if !nestedUrl.isEmpty {
                return nestedUrl
            }
        }

        return ""
    }

    private func shareAccessUrl(from payload: [String: Any]) -> String {
        for key in ["shareUrl", "accessUrl", "url", "signedUrl"] {
            if let value = (payload[key] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }

        if let nested = payload["data"] as? [String: Any] {
            let nestedUrl = shareAccessUrl(from: nested)
            if !nestedUrl.isEmpty {
                return nestedUrl
            }
        }

        if let nested = payload["result"] as? [String: Any] {
            let nestedUrl = shareAccessUrl(from: nested)
            if !nestedUrl.isEmpty {
                return nestedUrl
            }
        }

        return ""
    }

    private func parseLiveJoinRole(from result: Any?) -> LiveRtcJoinRole? {
        guard let map = result as? [String: Any] else { return nil }
        for key in ["requestedRole", "role", "rtcRole"] {
            if let raw = (map[key] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
               let role = LiveRtcJoinRole(rawValue: raw) {
                return role
            }
        }
        if let nested = map["data"] as? [String: Any] {
            return parseLiveJoinRole(from: nested)
        }
        if let nested = map["result"] as? [String: Any] {
            return parseLiveJoinRole(from: nested)
        }
        return nil
    }

    private func parseAgoraUid(from result: Any?) -> UInt? {
        guard let map = result as? [String: Any] else { return nil }
        if let number = map["uid"] as? NSNumber, number.int64Value > 0 {
            return UInt(number.int64Value)
        }
        if let text = map["uid"] as? String, let value = UInt(text.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 {
            return value
        }
        if let nested = map["data"] as? [String: Any] {
            return parseAgoraUid(from: nested)
        }
        if let nested = map["result"] as? [String: Any] {
            return parseAgoraUid(from: nested)
        }
        return nil
    }

    private func parseCanPublish(from result: Any?) -> Bool? {
        guard let map = result as? [String: Any] else { return nil }
        for key in ["canPublish", "stageAccessGranted"] {
            if let value = map[key] as? Bool {
                return value
            }
        }
        if let nested = map["data"] as? [String: Any] {
            return parseCanPublish(from: nested)
        }
        if let nested = map["result"] as? [String: Any] {
            return parseCanPublish(from: nested)
        }
        return nil
    }

    private func parseLiveComment(_ doc: QueryDocumentSnapshot) -> LiveRoomCommentRecord? {
        let data = doc.data()
        let authorId = data.firstNonEmptyString(keys: ["authorId", "userId", "uid"]) ?? ""
        let authorName = data.firstNonEmptyString(keys: ["authorName", "displayName", "name"]) ?? "User"
        let text = data.firstNonEmptyString(keys: ["text", "message", "body"]) ?? ""
        guard !text.isEmpty else { return nil }

        let createdAt = data.firstDate(keys: ["createdAt", "timestamp", "sentAt", "updatedAt"])
        return LiveRoomCommentRecord(
            id: doc.documentID,
            authorId: authorId,
            authorName: authorName,
            text: text,
            createdAt: createdAt
        )
    }

    private func parseLiveViewer(_ doc: QueryDocumentSnapshot) -> LiveViewerPresenceRecord? {
        let data = doc.data()
        let userId = data.firstNonEmptyString(keys: ["userId", "uid"]) ?? doc.documentID
        let displayName = data.firstNonEmptyString(keys: ["displayName", "authorName", "name", "username"]) ?? "Viewer"
        let role = data.firstNonEmptyString(keys: ["role"]) ?? "VIEWER"
        let isVisibleToAudience = data["isVisibleToAudience"] as? Bool ?? true

        return LiveViewerPresenceRecord(
            id: doc.documentID,
            userId: userId,
            displayName: displayName,
            role: role,
            isVisibleToAudience: isVisibleToAudience,
            joinedAt: data.firstDate(keys: ["joinedAt", "createdAt"]),
            lastSeenAt: data.firstDate(keys: ["lastSeenAt", "updatedAt", "joinedAt", "createdAt"])
        )
    }

    private func parseBlockedLiveViewer(_ doc: QueryDocumentSnapshot) -> LiveBlockedViewerRecord? {
        let data = doc.data()
        let userId = data.firstNonEmptyString(keys: ["userId", "uid"]) ?? doc.documentID
        guard !userId.isEmpty else { return nil }
        let displayName = data.firstNonEmptyString(keys: ["displayName", "name", "username"]) ?? "Viewer"
        let blockedByUid = data.firstNonEmptyString(keys: ["blockedByUid", "blockedBy"]) ?? ""
        return LiveBlockedViewerRecord(
            id: doc.documentID,
            userId: userId,
            displayName: displayName,
            blockedByUid: blockedByUid,
            createdAt: data.firstDate(keys: ["createdAt", "blockedAt", "updatedAt"])
        )
    }

    private func parseLiveJoinRequest(_ doc: QueryDocumentSnapshot) -> LiveJoinRequestRecord? {
        parseLiveJoinRequest(documentId: doc.documentID, data: doc.data())
    }

    private func parseLiveJoinRequest(documentId: String, data: [String: Any]) -> LiveJoinRequestRecord? {
        let streamId = data.firstNonEmptyString(keys: ["streamId", "sessionId"]) ?? ""
        let hostId = data.firstNonEmptyString(keys: ["hostId", "ownerId"]) ?? ""
        let volunteerId = data.firstNonEmptyString(keys: ["volunteerId", "userId"]) ?? ""
        guard !streamId.isEmpty, !volunteerId.isEmpty else { return nil }
        let volunteerName = data.firstNonEmptyString(keys: ["volunteerName", "displayName", "name"]) ?? "Viewer"
        let status = LiveJoinRequestStatus(rawValue: data.firstNonEmptyString(keys: ["status"]))
        let requestedRole = LiveRtcJoinRole(rawValue: data.firstNonEmptyString(keys: ["requestedRole"]) ?? "") ?? .publisher
        return LiveJoinRequestRecord(
            id: documentId,
            streamId: streamId,
            hostId: hostId,
            volunteerId: volunteerId,
            volunteerName: volunteerName,
            status: status,
            requestedRole: requestedRole,
            createdAt: data.firstDate(keys: ["createdAt"]),
            updatedAt: data.firstDate(keys: ["updatedAt", "createdAt"])
        )
    }

    private func liveSessionSort(lhs: LiveSessionRecord, rhs: LiveSessionRecord) -> Bool {
        let lhsDate = lhs.startTime?.dateValue()
            ?? lhs.createdAt?.dateValue()
            ?? lhs.updatedAt?.dateValue()
            ?? .distantPast
        let rhsDate = rhs.startTime?.dateValue()
            ?? rhs.createdAt?.dateValue()
            ?? rhs.updatedAt?.dateValue()
            ?? .distantPast
        return lhsDate > rhsDate
    }

    private func activeViewerSort(lhs: LiveViewerPresenceRecord, rhs: LiveViewerPresenceRecord) -> Bool {
        let lhsRole = lhs.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let rhsRole = rhs.role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if lhsRole != rhsRole {
            return lhsRole == "HOST"
        }

        let lhsLastSeen = lhs.lastSeenAt ?? .distantPast
        let rhsLastSeen = rhs.lastSeenAt ?? .distantPast
        if lhsLastSeen != rhsLastSeen {
            return lhsLastSeen > rhsLastSeen
        }

        let lhsJoined = lhs.joinedAt ?? .distantPast
        let rhsJoined = rhs.joinedAt ?? .distantPast
        if lhsJoined != rhsJoined {
            return lhsJoined > rhsJoined
        }

        let lhsName = lhs.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rhsName = rhs.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lhsName != rhsName {
            return lhsName < rhsName
        }

        return lhs.userId < rhs.userId
    }

    private func fetchUserIdentity(for user: AppSessionUser) async throws -> (displayName: String, username: String) {
        let userDoc = try await db.collection(FirestoreCollection.users.rawValue).document(user.uid).getDocument()
        let data = userDoc.data() ?? [:]
        let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let displayName = data.firstNonEmptyString(keys: ["name", "username", "email"])
            ?? (!email.isEmpty ? email : "Host")
        let username = data.firstNonEmptyString(keys: ["username", "name", "email"]) ?? displayName
        return (displayName, username)
    }

    private func liveSharePath(sessionId: String, hostUid: String) -> String {
        var components = URLComponents()
        components.path = "/live"
        components.queryItems = [
            URLQueryItem(name: "sessionId", value: sessionId),
            URLQueryItem(name: "hostId", value: hostUid)
        ]
        return components.string ?? "/live"
    }

    private func liveShareUrl(sessionId: String, hostUid: String) -> String {
        var components = URLComponents()
        components.scheme = "https"
        components.host = LiveShareRoute.preferredHost
        components.path = "/live"
        components.queryItems = [
            URLQueryItem(name: "sessionId", value: sessionId),
            URLQueryItem(name: "hostId", value: hostUid)
        ]
        return components.url?.absoluteString ?? "https://\(LiveShareRoute.preferredHost)/live"
    }

    private func liveJoinRequestDocumentId(sessionId: String, userId: String) -> String {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(cleanSessionId)_\(cleanUserId)"
    }
}

private final class MergedListenerRegistration: NSObject, ListenerRegistration {
    private let registrations: [ListenerRegistration]

    init(_ registrations: [ListenerRegistration]) {
        self.registrations = registrations
    }

    func remove() {
        registrations.forEach { $0.remove() }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return isEmpty ? [] : [self] }
        var chunks: [[Element]] = []
        chunks.reserveCapacity((count / size) + 1)
        var index = startIndex
        while index < endIndex {
            let end = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            chunks.append(Array(self[index..<end]))
            index = end
        }
        return chunks
    }
}

private extension Dictionary where Key == String, Value == Any {
    func firstNonEmptyString(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    func firstDate(keys: [String]) -> Date? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp.dateValue()
            }
            if let date = self[key] as? Date {
                return date
            }
            if let number = self[key] as? NSNumber {
                let raw = number.doubleValue
                if raw > 1_000_000_000_000 {
                    return Date(timeIntervalSince1970: raw / 1000.0)
                }
                if raw > 0 {
                    return Date(timeIntervalSince1970: raw)
                }
            }
        }
        return nil
    }

    func firstInt(keys: [String]) -> Int? {
        for key in keys {
            if let value = self[key] as? Int {
                return value
            }
            if let value = self[key] as? NSNumber {
                return value.intValue
            }
            if let value = self[key] as? Double, value.isFinite {
                return Int(value.rounded(.towardZero))
            }
        }
        return nil
    }
}
