import Foundation

enum DatingRelationshipGoal: String, CaseIterable, Identifiable {
    case longTerm = "LONG_TERM"
    case longTermOpenToShort = "LONG_TERM_OPEN_TO_SHORT"
    case shortTermOpenToLong = "SHORT_TERM_OPEN_TO_LONG"
    case shortTerm = "SHORT_TERM"
    case newFriends = "NEW_FRIENDS"
    case figuringOut = "FIGURING_OUT"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .longTerm: return "Long-term partner"
        case .longTermOpenToShort: return "Long-term, open to short"
        case .shortTermOpenToLong: return "Short-term, open to long"
        case .shortTerm: return "Short-term fun"
        case .newFriends: return "New friends"
        case .figuringOut: return "Still figuring it out"
        }
    }

    var emoji: String {
        switch self {
        case .longTerm: return "💘"
        case .longTermOpenToShort: return "😍"
        case .shortTermOpenToLong: return "🥂"
        case .shortTerm: return "🎉"
        case .newFriends: return "👋"
        case .figuringOut: return "🤔"
        }
    }

    static func from(_ raw: String) -> DatingRelationshipGoal? {
        DatingRelationshipGoal(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }
}

enum DatingProfileCatalog {
    static let maxInterests = 5
    static let maxPrompts = 3
    static let maxPromptAnswerLength = 150
    static let maxShortFieldLength = 60
    /// Mirrors the `dating_comments` rule.
    static let maxCommentLength = 300
    static let minimumAge = 18
    static let maximumAge = 99
    static let superLikesPerDay = 1

    static let interests: [String] = [
        "Volunteering", "Community service", "Mentoring", "Environment", "Education",
        "Faith", "Church", "Health & wellness", "Fitness", "Running", "Yoga", "Hiking",
        "Football", "Basketball", "Dancing", "Music", "Afrobeats", "Karaoke", "Movies",
        "Comedy", "Reading", "Writing", "Podcasts", "Photography", "Art", "Fashion",
        "Cooking", "Foodie", "Coffee", "Travel", "Road trips", "Beach", "Nature",
        "Gardening", "Pets", "Gaming", "Board games", "Tech", "Entrepreneurship", "Languages"
    ]

    static let promptQuestions: [String] = [
        "A cause I care about…",
        "My favorite way to volunteer…",
        "My ideal Sunday…",
        "I'm happiest when…",
        "The way to win me over…",
        "Green flags I look for…",
        "My simple pleasures…",
        "Two truths and a lie…",
        "I'm looking for someone who…",
        "Together, we could…"
    ]

    static func age(from birthDate: Date, now: Date = Date()) -> Int {
        Calendar.current.dateComponents([.year], from: birthDate, to: now).year ?? 0
    }

    static var latestAllowedBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -minimumAge, to: Date()) ?? Date()
    }

    static var earliestAllowedBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -(maximumAge + 1), to: Date()) ?? Date.distantPast
    }

    static var defaultBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    }
}

extension DatingProfileRecord {
    var nameWithAge: String {
        if let age, age >= DatingProfileCatalog.minimumAge {
            return "\(displayName), \(age)"
        }
        return displayName
    }

    var goal: DatingRelationshipGoal? {
        DatingRelationshipGoal.from(relationshipGoal)
    }

    var answeredPrompts: [DatingPrompt] {
        prompts.filter { !$0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
