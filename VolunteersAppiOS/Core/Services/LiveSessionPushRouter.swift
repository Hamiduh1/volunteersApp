import Foundation
import Combine

extension Notification.Name {
    /// Posted when the user opens a live-stream push notification.
    static let liveSessionOpenRequested = Notification.Name("LiveSessionOpenRequested")
}

/// Routes live-stream and dating activity push taps into `DeepLinkManager` so home tabs can open them directly.
@MainActor
final class LiveSessionPushRouter: ObservableObject {
    private var deepLinkManager: DeepLinkManager?
    private var observers: [NSObjectProtocol] = []
    private let communityRepository = CommunityRepository()

    init() {
        observers.append(
            NotificationCenter.default.addObserver(
                forName: .liveSessionOpenRequested,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                Task { @MainActor in
                    await self.handleLiveSessionOpen(userInfo: note.userInfo)
                }
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(
                forName: .datingHubOpenRequested,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                Task { @MainActor in
                    self.handleDatingHubOpen(userInfo: note.userInfo)
                }
            }
        )
    }

    func handleDatingHubOpen(userInfo: [AnyHashable: Any]?) {
        let type = Self.flattenStringFields(userInfo ?? [:])["type"] ?? ""
        guard let deepLinkManager, let url = DatingPushRoute.deepLinkURL(forType: type) else { return }
        deepLinkManager.handle(url: url)
    }

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func bind(deepLinkManager: DeepLinkManager) {
        self.deepLinkManager = deepLinkManager
    }

    func handleLiveSessionOpen(userInfo: [AnyHashable: Any]?) async {
        guard let deepLinkManager else { return }
        let flat = Self.flattenStringFields(userInfo ?? [:])
        let type = (flat["type"] ?? "").lowercased()

        switch type {
        case "livestream":
            guard let sessionId = resolvedLiveSessionId(from: flat), !sessionId.isEmpty else { return }
            let hostId = resolvedLiveHostId(from: flat)
            let accessToken = resolvedLiveAccessToken(from: flat)
            deepLinkManager.openLiveSession(
                sessionId: sessionId,
                hostId: hostId,
                accessToken: accessToken
            )
        case "jokespost":
            await openLiveSessionFromMindLoomPostNotification(flat: flat, deepLinkManager: deepLinkManager)
        default:
            break
        }
    }

    private func openLiveSessionFromMindLoomPostNotification(
        flat: [String: String],
        deepLinkManager: DeepLinkManager
    ) async {
        // For MindLoom posts `referenceId` is the post id, so only explicit session keys count here.
        if let sessionId = resolvedLiveSessionId(from: flat, includeReferenceId: false), !sessionId.isEmpty {
            deepLinkManager.openLiveSession(
                sessionId: sessionId,
                hostId: resolvedLiveHostId(from: flat),
                accessToken: resolvedLiveAccessToken(from: flat)
            )
            return
        }

        let authorId = (flat["actorid"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let postId = (flat["referenceid"] ?? flat["jokeid"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard DeepLinkManager.isValidDocumentId(authorId),
              DeepLinkManager.isValidDocumentId(postId) else { return }

        guard let post = try? await communityRepository.fetchMindLoomPost(authorId: authorId, postId: postId) else {
            // Still open MindLoom so a new-post notification is not a dead tap.
            deepLinkManager.openMindLoom(authorId: authorId, postId: postId)
            return
        }

        if let sessionId = post.liveSessionPostId, !sessionId.isEmpty {
            let hostId = (post.sourceLiveHostId ?? authorId).trimmingCharacters(in: .whitespacesAndNewlines)
            deepLinkManager.openLiveSession(
                sessionId: sessionId,
                hostId: hostId.isEmpty ? nil : hostId,
                accessToken: nil
            )
            return
        }

        deepLinkManager.openMindLoom(authorId: authorId, postId: postId)
    }

    private func resolvedLiveSessionId(from flat: [String: String], includeReferenceId: Bool = true) -> String? {
        let candidates = [
            flat["sessionid"],
            flat["livesessionid"],
            includeReferenceId ? flat["referenceid"] : nil,
        ]
        for candidate in candidates {
            let trimmed = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                // Push payloads are untrusted; a malformed id would otherwise reach Firestore paths.
                return DeepLinkManager.isValidDocumentId(trimmed) ? trimmed : nil
            }
        }
        return nil
    }

    private func resolvedLiveHostId(from flat: [String: String]) -> String? {
        let trimmed = (flat["hostid"] ?? flat["actorid"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func resolvedLiveAccessToken(from flat: [String: String]) -> String? {
        let trimmed = (flat["token"] ?? flat["accesstoken"] ?? flat["sharetoken"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func flattenStringFields(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        var out: [String: String] = [:]

        func ingest(key: String, value: Any) {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cleanKey.isEmpty, cleanKey != "aps" else { return }
            if let string = value as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    out[cleanKey] = trimmed
                }
            } else if let number = value as? NSNumber {
                out[cleanKey] = number.stringValue
            }
        }

        for (anyKey, value) in userInfo {
            guard let key = anyKey as? String else { continue }
            ingest(key: key, value: value)
        }

        if let dataDict = userInfo["data"] as? [String: Any] {
            for (key, value) in dataDict {
                ingest(key: key, value: value)
            }
        }

        return out
    }
}
