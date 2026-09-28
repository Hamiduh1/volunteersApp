import Foundation

enum DateFeedLayout: String, CaseIterable, Identifiable {
    case browse
    case discover

    var id: String { rawValue }

    func tabTitle(forBlindDate: Bool) -> String {
        switch self {
        case .browse: return forBlindDate ? "Profiles" : "People"
        case .discover: return "Discover"
        }
    }

    var iconName: String {
        switch self {
        case .browse: return "person.2.fill"
        case .discover: return "square.grid.3x3.fill"
        }
    }
}

struct DatingPhotoTile: Identifiable {
    let id: String
    let profile: DatingProfileRecord
    let imageURL: String
    let imageIndex: Int
    let allImageURLs: [String]

    init(profile: DatingProfileRecord, imageURL: String, imageIndex: Int, allImageURLs: [String]) {
        self.profile = profile
        self.imageURL = imageURL
        self.imageIndex = imageIndex
        self.allImageURLs = allImageURLs
        self.id = "\(profile.id)|\(imageIndex)|\(imageURL)"
    }
}

struct BlindDatePhotoTile: Identifiable {
    let id: String
    let profile: BlindDateProfileRecord
    let imageURL: String
    let imageIndex: Int
    let allImageURLs: [String]

    init(profile: BlindDateProfileRecord, imageURL: String, imageIndex: Int, allImageURLs: [String]) {
        self.profile = profile
        self.imageURL = imageURL
        self.imageIndex = imageIndex
        self.allImageURLs = allImageURLs
        self.id = "\(profile.id)|\(imageIndex)|\(imageURL)"
    }
}

enum DateHubPresentationSupport {
    static func datingPhotoTiles(for profiles: [DatingProfileRecord]) -> [DatingPhotoTile] {
        profiles.flatMap { profile in
            let urls = profile.normalizedImageURLs
            return urls.enumerated().map { index, url in
                DatingPhotoTile(profile: profile, imageURL: url, imageIndex: index, allImageURLs: urls)
            }
        }
    }

    static func blindPhotoTiles(for profiles: [BlindDateProfileRecord]) -> [BlindDatePhotoTile] {
        profiles.flatMap { profile in
            let urls = profile.normalizedMediaURLs
            return urls.enumerated().map { index, url in
                BlindDatePhotoTile(profile: profile, imageURL: url, imageIndex: index, allImageURLs: urls)
            }
        }
    }

    static func resolveDisplayURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }

        if trimmed.lowercased().hasPrefix("gs://") {
            let value = String(trimmed.dropFirst(5))
            let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { return nil }
            let bucket = String(parts[0])
            let objectPath = String(parts[1])
            let encoded = objectPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
                .replacingOccurrences(of: "/", with: "%2F")
            guard let encoded else { return nil }
            return URL(string: "https://firebasestorage.googleapis.com/v0/b/\(bucket)/o/\(encoded)?alt=media")
        }

        return nil
    }

    static func mediaRecord(for url: String) -> GarageSaleMediaRecord {
        GarageSaleMediaRecord(url: url, type: "image", name: "Photo")
    }

    static func relativePostedLabel(_ date: Date?) -> String? {
        guard let date else { return nil }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }
}

extension DatingProfileRecord {
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Member" : trimmed
    }

    var profileInitials: String {
        displayName.marketplaceInitials
    }

    var normalizedImageURLs: [String] {
        imageUrls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var relativePostedLabel: String? {
        DateHubPresentationSupport.relativePostedLabel(createdAt)
    }

    func asDirectoryUser() -> DirectoryUserRecord {
        DirectoryUserRecord(
            id: uid,
            uid: uid,
            name: displayName,
            email: "",
            username: "",
            phoneNumber: phone,
            profileImageUrl: normalizedImageURLs.first
        )
    }
}

extension BlindDateProfileRecord {
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Member" : trimmed
    }

    var profileInitials: String {
        displayName.marketplaceInitials
    }

    var normalizedMediaURLs: [String] {
        var media: [String] = []
        let avatar = profilePictureUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !avatar.isEmpty {
            media.append(avatar)
        }
        for raw in self.media {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !media.contains(trimmed) else { continue }
            media.append(trimmed)
        }
        return media
    }

    var relativePostedLabel: String? {
        DateHubPresentationSupport.relativePostedLabel(postedAt)
    }
}
