import Foundation

extension Notification.Name {
    /// Posted when the user opens a Dating Loop or Blind Date activity notification.
    static let datingHubOpenRequested = Notification.Name("DatingHubOpenRequested")
}

/// Push `type` values sent by the dating activity triggers, mapped to the Date Hub deep links.
enum DatingPushRoute {
    static func deepLinkURL(forType rawType: String) -> URL? {
        switch rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "dating_like", "dating_super_like", "dating_match", "dating_comment":
            return URL(string: "volunteersapp://dating-loop")
        case "blind_date_invite", "blind_date_match":
            return URL(string: "volunteersapp://blind-date")
        default:
            return nil
        }
    }

    static func isDatingType(_ rawType: String) -> Bool {
        deepLinkURL(forType: rawType) != nil
    }
}
