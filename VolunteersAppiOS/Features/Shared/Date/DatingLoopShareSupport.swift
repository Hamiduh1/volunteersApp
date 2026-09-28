import Foundation

enum DatingLoopShareSupport {
    static let webURL = URL(string: "https://softsolutionstech.com/join/dating-loop")!
    static let appURL = URL(string: "volunteersapp://join/dating-loop")!

    static func shareMessage(referrerUid: String? = nil) -> String {
        var lines = [
            "Join me on Volunteers App Dating Loop.",
            "Download the app: https://softsolutionstech.com",
            "",
            "After install:",
            "1. Open the app and sign in.",
            "2. Go to Community Hub.",
            "3. Open Dating Hub.",
            "4. Tap Dating Loop.",
        ]
        if let referrerUid = referrerUid?.trimmingCharacters(in: .whitespacesAndNewlines), !referrerUid.isEmpty {
            lines.append("")
            lines.append("Invite link: https://softsolutionstech.com/join/dating-loop?ref=\(referrerUid)")
        } else {
            lines.append("")
            lines.append("Invite link: https://softsolutionstech.com/join/dating-loop")
        }
        return lines.joined(separator: "\n")
    }
}
