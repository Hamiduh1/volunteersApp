import Foundation
import Combine

enum StripeConnectRedirectOutcome: Equatable {
    case returned
    case refreshRequired
    case success
    case failure
}

enum AppDeepLinkDestination: Equatable {
    case datingLoop(referrerUid: String?)
    case blindDate(referrerUid: String?)
    case stripeConnectOnboarding(outcome: StripeConnectRedirectOutcome)
    case liveSession(sessionId: String, hostId: String?, accessToken: String?)
    case mindLoom(authorId: String?, postId: String?)
}

struct AppDeepLinkRequest: Equatable, Identifiable {
    let id: UUID
    let destination: AppDeepLinkDestination
    let sourceURL: URL

    init(destination: AppDeepLinkDestination, sourceURL: URL) {
        self.id = UUID()
        self.destination = destination
        self.sourceURL = sourceURL
    }
}

@MainActor
final class DeepLinkManager: ObservableObject {
    @Published private(set) var pendingRequest: AppDeepLinkRequest?
    private var claimedRequestIds = Set<UUID>()

    /// Several live screens can observe the same request; only the first caller wins, and it
    /// must claim before any `await` so a second screen can't start a duplicate open.
    func claim(requestId: UUID) -> Bool {
        guard pendingRequest?.id == requestId else { return false }
        return claimedRequestIds.insert(requestId).inserted
    }

    func handle(url: URL) {
        guard let destination = parse(url: url) else { return }
        pendingRequest = AppDeepLinkRequest(destination: destination, sourceURL: url)
    }

    /// Handle Connect before the Stripe SDK gets a URL callback. This keeps Connect
    /// onboarding separate from the SDK's `volunteersapp://stripe-redirect` bank flow.
    @discardableResult
    func handleStripeConnectOnboarding(url: URL) -> Bool {
        guard case let .stripeConnectOnboarding(outcome) = parse(url: url) else { return false }
        pendingRequest = AppDeepLinkRequest(
            destination: .stripeConnectOnboarding(outcome: outcome),
            sourceURL: url
        )
        return true
    }

    func consume(requestId: UUID) {
        claimedRequestIds.remove(requestId)
        guard pendingRequest?.id == requestId else { return }
        pendingRequest = nil
    }

    /// IDs from URLs and pushes flow into Firestore document paths, where `/` or other
    /// path characters raise an Objective-C exception that Swift `try` cannot catch.
    nonisolated static func isValidDocumentId(_ raw: String?) -> Bool {
        guard let raw, (1...128).contains(raw.count) else { return false }
        return raw.unicodeScalars.allSatisfy { scalar in
            (scalar.isASCII && CharacterSet.alphanumerics.contains(scalar))
                || scalar == "_"
                || scalar == "-"
        }
    }

    func openLiveSession(
        sessionId: String,
        hostId: String? = nil,
        accessToken: String? = nil
    ) {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidDocumentId(cleanSessionId) else { return }

        var components = URLComponents()
        components.scheme = "volunteersapp"
        components.host = "live"
        var queryItems = [URLQueryItem(name: "sessionId", value: cleanSessionId)]
        let rawHostId = (hostId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostId = Self.isValidDocumentId(rawHostId) ? rawHostId : ""
        if !cleanHostId.isEmpty {
            queryItems.append(URLQueryItem(name: "hostId", value: cleanHostId))
        }
        let cleanAccessToken = (accessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAccessToken.isEmpty {
            queryItems.append(URLQueryItem(name: "token", value: cleanAccessToken))
        }
        components.queryItems = queryItems

        let sourceURL = components.url ?? URL(string: "volunteersapp://live?sessionId=\(cleanSessionId)")!
        pendingRequest = AppDeepLinkRequest(
            destination: .liveSession(
                sessionId: cleanSessionId,
                hostId: cleanHostId.isEmpty ? nil : cleanHostId,
                accessToken: cleanAccessToken.isEmpty ? nil : cleanAccessToken
            ),
            sourceURL: sourceURL
        )
    }

    /// Opens MindLoom for a creator post notification (non-live).
    func openMindLoom(authorId: String? = nil, postId: String? = nil) {
        let cleanAuthorId = (authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPostId = (postId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let validAuthor = Self.isValidDocumentId(cleanAuthorId) ? cleanAuthorId : ""
        let validPost = Self.isValidDocumentId(cleanPostId) ? cleanPostId : ""

        var components = URLComponents()
        components.scheme = "volunteersapp"
        components.host = "mindloom"
        var queryItems: [URLQueryItem] = []
        if !validAuthor.isEmpty {
            queryItems.append(URLQueryItem(name: "authorId", value: validAuthor))
        }
        if !validPost.isEmpty {
            queryItems.append(URLQueryItem(name: "postId", value: validPost))
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        let sourceURL = components.url ?? URL(string: "volunteersapp://mindloom")!
        pendingRequest = AppDeepLinkRequest(
            destination: .mindLoom(
                authorId: validAuthor.isEmpty ? nil : validAuthor,
                postId: validPost.isEmpty ? nil : validPost
            ),
            sourceURL: sourceURL
        )
    }

    private func parse(url: URL) -> AppDeepLinkDestination? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let scheme = (components.scheme ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let host = (components.host ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let path = components.path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let webPath: String = {
            if path.count > 1 && path.hasSuffix("/") {
                return String(path.dropLast())
            }
            return path
        }()
        let ref = components.queryItems?.first(where: { $0.name.lowercased() == "ref" })?.value
        func validDocumentIdQueryValue(named name: String) -> String? {
            let value = components.queryItems?.first(where: { $0.name.lowercased() == name })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Self.isValidDocumentId(value) ? value : nil
        }
        let liveSessionId = validDocumentIdQueryValue(named: "sessionid")
        let liveHostId = validDocumentIdQueryValue(named: "hostid")
        let liveAccessToken = components.queryItems?.first(where: { item in
            let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return key == "token" || key == "accesstoken" || key == "sharetoken"
        })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripeOutcome = stripeConnectOutcome(from: components.queryItems)

        if scheme == "volunteersapp" {
            // volunteersapp://join/blind-date
            // volunteersapp://blind-date
            // volunteersapp://blinddate
            let normalizedPath = path.replacingOccurrences(of: "//", with: "/")
            if (host == "live" || (host == "join" && normalizedPath == "/live") || normalizedPath == "/live"),
               let liveSessionId,
               !liveSessionId.isEmpty {
                return .liveSession(
                    sessionId: liveSessionId,
                    hostId: liveHostId?.isEmpty == false ? liveHostId : nil,
                    accessToken: liveAccessToken?.isEmpty == false ? liveAccessToken : nil
                )
            }
            if host == "stripe-connect"
                || (host == "stripe" && normalizedPath == "/connect/return")
                || (host == "stripe" && normalizedPath == "/connect/refresh") {
                return .stripeConnectOnboarding(outcome: stripeOutcome)
            }
            if (host == "join" && normalizedPath == "/blind-date")
                || host == "blind-date"
                || host == "blinddate"
                || normalizedPath == "/blind-date"
                || normalizedPath == "/blinddate" {
                return .blindDate(referrerUid: ref)
            }
            if (host == "join" && normalizedPath == "/dating-loop")
                || host == "dating-loop"
                || host == "datingloop"
                || normalizedPath == "/dating-loop"
                || normalizedPath == "/datingloop" {
                return .datingLoop(referrerUid: ref)
            }
            if host == "mindloom"
                || (host == "join" && normalizedPath == "/mindloom")
                || normalizedPath == "/mindloom" {
                let authorId = validDocumentIdQueryValue(named: "authorid")
                let postId = validDocumentIdQueryValue(named: "postid")
                return .mindLoom(authorId: authorId, postId: postId)
            }
        }

        if scheme == "https" || scheme == "http" {
            // https://softsolutionstech.com/join/blind-date
            // Keep legacy host parsing for backwards compatibility.
            let supportedHosts = Set([
                "softsolutionstech.com",
                "www.softsolutionstech.com",
                "volunteersapp.com",
                "www.volunteersapp.com",
                "volunteersapp-968b2.web.app",
                "volunteersapp-968b2.firebaseapp.com"
            ])
            if supportedHosts.contains(host) {
                switch webPath {
                case "/live":
                    if let liveSessionId, !liveSessionId.isEmpty {
                        return .liveSession(
                            sessionId: liveSessionId,
                            hostId: liveHostId?.isEmpty == false ? liveHostId : nil,
                            accessToken: liveAccessToken?.isEmpty == false ? liveAccessToken : nil
                        )
                    }
                case "/stripe/connect/return":
                    return .stripeConnectOnboarding(outcome: stripeOutcome)
                case "/stripe/connect/refresh":
                    return .stripeConnectOnboarding(outcome: .refreshRequired)
                case "/stripe/connect/success":
                    return .stripeConnectOnboarding(outcome: .success)
                case "/stripe/connect/failure", "/stripe/connect/failurez":
                    return .stripeConnectOnboarding(outcome: .failure)
                default:
                    break
                }
            }
            if supportedHosts.contains(host)
                && (webPath == "/join/blind-date" || webPath == "/blind-date") {
                return .blindDate(referrerUid: ref)
            }
            if supportedHosts.contains(host)
                && (webPath == "/join/dating-loop" || webPath == "/dating-loop") {
                return .datingLoop(referrerUid: ref)
            }
        }

        return nil
    }

    private func stripeConnectOutcome(from queryItems: [URLQueryItem]?) -> StripeConnectRedirectOutcome {
        let rawValue = queryItems?
            .first(where: { item in
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return key == "result" || key == "status" || key == "outcome"
            })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""

        switch rawValue {
        case "refresh", "refresh_required", "retry":
            return .refreshRequired
        case "success", "completed", "complete":
            return .success
        case "failure", "failed", "cancelled", "canceled":
            return .failure
        default:
            return .returned
        }
    }
}
