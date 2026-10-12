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
            return "Like & invite to chat"
        case .pending:
            return "Liked · waiting for reply"
        case .accepted:
            return "Connected"
        }
    }

    var actionIconName: String {
        switch self {
        case .none:
            return "heart.fill"
        case .pending:
            return "hourglass"
        case .accepted:
            return "checkmark.circle.fill"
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
        pendingPhotoCount: Int,
        hasBirthDate: Bool = false,
        hasRelationshipGoal: Bool = false,
        interestCount: Int = 0,
        answeredPromptCount: Int = 0
    ) -> DatingProfileCompleteness {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let photoCount = existingPhotoCount + pendingPhotoCount

        let steps: [(Bool, String)] = [
            (!trimmedName.isEmpty, "Add your name"),
            (hasBirthDate, "Add your birthday"),
            (photoCount >= 2, "Add at least 2 photos"),
            (trimmedBio.count >= 20, "Write a bio (20+ characters)"),
            (!trimmedCountry.isEmpty, "Choose your country"),
            (hasRelationshipGoal, "Say what you're looking for"),
            (interestCount >= 3, "Pick at least 3 interests"),
            (answeredPromptCount >= 1, "Answer a prompt"),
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
