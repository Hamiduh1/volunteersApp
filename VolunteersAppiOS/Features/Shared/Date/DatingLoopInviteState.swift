import Foundation

enum DatingLoopInviteState: Equatable {
    case none
    case pending
    case accepted(chatId: String?)

    var isPending: Bool {
        if case .pending = self { return true }
        return false
    }

    var isAccepted: Bool {
        if case .accepted = self { return true }
        return false
    }

    var actionTitle: String {
        switch self {
        case .none:
            return "Send Chat Invitation"
        case .pending:
            return "Already sent"
        case .accepted:
            return "Connected"
        }
    }

    var isActionEnabled: Bool {
        self == .none
    }
}

enum BlindDateInviteState: Equatable {
    case none
    case pending
    case accepted

    var isAccepted: Bool {
        if case .accepted = self { return true }
        return false
    }

    var actionTitle: String {
        switch self {
        case .none:
            return "Send Blind Date Invitation"
        case .pending:
            return "Already sent"
        case .accepted:
            return "Connected"
        }
    }

    var isActionEnabled: Bool {
        self == .none
    }
}

struct DatingProfileCompleteness {
    let fraction: Double
    let completedSteps: Int
    let totalSteps: Int
    let missingSteps: [String]

    var percentLabel: String {
        "\(Int(round(fraction * 100)))%"
    }
}

enum DatingProfileCompletenessCalculator {
    static func evaluate(
        name: String,
        bio: String,
        country: String,
        existingPhotoCount: Int,
        pendingPhotoCount: Int
    ) -> DatingProfileCompleteness {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let photoCount = existingPhotoCount + pendingPhotoCount

        var steps: [(Bool, String)] = [
            (!trimmedName.isEmpty, "Add your name"),
            (trimmedBio.count >= 20, "Write a bio (20+ characters)"),
            (!trimmedCountry.isEmpty, "Choose your country"),
            (photoCount >= 2, "Add at least 2 photos"),
        ]

        let completed = steps.filter(\.0).count
        let total = max(steps.count, 1)
        let missing = steps.filter { !$0.0 }.map(\.1)

        return DatingProfileCompleteness(
            fraction: Double(completed) / Double(total),
            completedSteps: completed,
            totalSteps: total,
            missingSteps: missing
        )
    }
}
