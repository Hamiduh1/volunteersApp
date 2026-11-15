import SwiftUI
import FirebaseCore
import FirebaseFirestore

/// Must match `BULLETIN_AD_TYPES` in Cloud Functions. Only `.ad` pays the listing fee.
enum BulletinAdType: String, CaseIterable, Identifiable {
    case lost = "LOST"
    case found = "FOUND"
    case notice = "NOTICE"
    case document = "DOCUMENT"
    case ad = "AD"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lost: return "Lost"
        case .found: return "Found"
        case .notice: return "Notice"
        case .document: return "Document"
        case .ad: return "Ad"
        }
    }

    var pickerSubtitle: String {
        switch self {
        case .lost: return "You lost something or someone"
        case .found: return "You found something"
        case .notice: return "Event, alert or community news"
        case .document: return "Lost or found ID, passport, papers"
        case .ad: return "Advertise a service or business"
        }
    }

    var iconName: String {
        switch self {
        case .lost: return "magnifyingglass"
        case .found: return "hand.raised.fill"
        case .notice: return "megaphone.fill"
        case .document: return "doc.text.fill"
        case .ad: return "tag.fill"
        }
    }

    var tint: Color {
        switch self {
        case .lost: return .red
        case .found: return .green
        case .notice: return .blue
        case .document: return .indigo
        case .ad: return .orange
        }
    }

    var isFree: Bool { self != .ad }

    /// Ads list a service's hours instead of a date.
    var usesDate: Bool { self != .ad }

    var titlePlaceholder: String {
        switch self {
        case .lost: return "Lost passport – John Doe"
        case .found: return "Found black backpack at bus stop"
        case .notice: return "Community clean-up this Saturday"
        case .document: return "Ghana Card – Ama K."
        case .ad: return "Phone screen repair, same day"
        }
    }

    var descriptionPlaceholder: String {
        switch self {
        case .lost: return "Dark blue passport in a brown leather cover."
        case .found: return "Describe it without giving away every detail, so the owner can prove it's theirs."
        case .notice: return "What's happening and who it's for."
        case .document: return "Type of document and where it was. Never post ID numbers."
        case .ad: return "What you offer, prices and how to book."
        }
    }

    var wherePlaceholder: String {
        switch self {
        case .lost, .found, .document: return "Kotoka Airport, Terminal 3"
        case .notice: return "Oxford Street, Osu"
        case .ad: return "East Legon and nearby"
        }
    }

    func whereLabel(documentState: BulletinDocumentState?) -> String {
        switch self {
        case .lost: return "Last seen"
        case .found: return "Found at"
        case .notice: return "Where"
        case .document: return documentState == .found ? "Found at" : "Last seen"
        case .ad: return "Area"
        }
    }

    var whenLabel: String {
        switch self {
        case .notice: return "Date"
        case .ad: return "Hours"
        default: return "When"
        }
    }
}

enum BulletinDocumentState: String, CaseIterable, Identifiable {
    case lost = "LOST"
    case found = "FOUND"

    var id: String { rawValue }
    var title: String { self == .lost ? "I lost it" : "I found it" }
}

enum BulletinContactMethod: String, CaseIterable, Identifiable {
    case chat = "CHAT"
    case call = "CALL"
    case whatsapp = "WHATSAPP"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chat: return "Chat"
        case .call: return "Call"
        case .whatsapp: return "WhatsApp"
        }
    }

    var iconName: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .call: return "phone.fill"
        case .whatsapp: return "message.fill"
        }
    }
}

/// Must match `BULLETIN_DURATION_DAYS` in Cloud Functions.
enum BulletinDuration: Int, CaseIterable, Identifiable {
    case week = 7
    case month = 30

    var id: Int { rawValue }
    var title: String { "\(rawValue) days" }
}

struct BulletinAdDraft {
    var type: BulletinAdType
    var documentState: BulletinDocumentState?
    var title: String
    var description: String
    var locationName: String
    var happenedAt: Date?
    var timeNote: String
    var contactMethods: [BulletinContactMethod]
    var phone: String
    var targetUrl: String
    var duration: BulletinDuration

    var isFoundDocument: Bool { type == .document && documentState == .found }
}

enum BulletinPostResult {
    case posted(String)
    case checkout(URL)
    case awaitingMobileMoney(String)
}

enum BulletinAdPayment: Equatable {
    case card
    case mobileMoney(methodId: String)
}

extension AdvertisementRecord {
    var isBulletinAd: Bool {
        !(adType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Legacy sponsored ads show as Ads.
    var bulletinType: BulletinAdType {
        BulletinAdType(rawValue: (adType ?? "").uppercased()) ?? .ad
    }

    var bulletinDocumentState: BulletinDocumentState? {
        guard bulletinType == .document else { return nil }
        return BulletinDocumentState(rawValue: (documentState ?? "").uppercased())
    }

    var isFoundDocument: Bool { bulletinDocumentState == .found }

    var isResolved: Bool { (status ?? "").uppercased() == "RESOLVED" }

    var isLostUrgent: Bool {
        !isResolved && (bulletinType == .lost || bulletinDocumentState == .lost)
    }

    var bulletinBadgeTitle: String {
        if isResolved { return bulletinType == .lost || bulletinDocumentState == .lost ? "FOUND ✓" : "RESOLVED" }
        switch bulletinDocumentState {
        case .lost: return "LOST DOCUMENT"
        case .found: return "FOUND DOCUMENT"
        case nil: return bulletinType.title.uppercased()
        }
    }

    var bulletinTint: Color {
        if isResolved { return .green }
        switch bulletinDocumentState {
        case .lost: return .red
        case .found: return .green
        case nil: return bulletinType.tint
        }
    }

    /// Bright gradient for bold cards; deep enough for white text without turning muddy.
    var bulletinBoldGradient: [Color] {
        let sunset = [Color(red: 0.98, green: 0.47, blue: 0.20), Color(red: 0.91, green: 0.26, blue: 0.47)]
        let rose = [Color(red: 0.93, green: 0.27, blue: 0.29), Color(red: 0.80, green: 0.16, blue: 0.42)]
        let mint = [Color(red: 0.13, green: 0.66, blue: 0.40), Color(red: 0.05, green: 0.56, blue: 0.58)]
        let ocean = [Color(red: 0.20, green: 0.50, blue: 0.96), Color(red: 0.36, green: 0.33, blue: 0.90)]
        let violet = [Color(red: 0.38, green: 0.35, blue: 0.92), Color(red: 0.60, green: 0.30, blue: 0.88)]
        if isResolved { return mint }
        switch bulletinDocumentState {
        case .lost: return rose
        case .found: return mint
        case nil:
            switch bulletinType {
            case .lost: return rose
            case .found: return mint
            case .notice: return ocean
            case .document: return violet
            case .ad: return sunset
            }
        }
    }

    var bulletinContactMethods: [BulletinContactMethod] {
        let hasPhone = !(ownerPhone ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let raw = contactMethods, !raw.isEmpty else {
            return hasPhone ? [.chat, .call] : [.chat]
        }
        let methods = raw.compactMap { BulletinContactMethod(rawValue: $0.uppercased()) }
        let usable = methods.filter { $0 == .chat || hasPhone }
        return BulletinContactMethod.allCases.filter { usable.contains($0) }
    }

    var bulletinIsExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt.dateValue() <= Date()
    }

    var bulletinDaysLeft: Int? {
        guard let expiresAt else { return nil }
        return max(0, Int(ceil(expiresAt.dateValue().timeIntervalSinceNow / 86_400)))
    }

    var bulletinExpiryLabel: String? {
        guard !isResolved, let days = bulletinDaysLeft else { return nil }
        switch days {
        case 0: return "Ends today"
        case 1: return "1 day left"
        default: return "\(days) days left"
        }
    }

    var bulletinLocation: String? {
        let place = (locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return place.isEmpty ? nil : place
    }

    var bulletinWhenText: String? {
        let note = (timeNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if let date = happenedAt?.dateValue() {
            parts.append(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
        }
        if !note.isEmpty { parts.append(note) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    var bulletinSnippet: String {
        let text = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.components(separatedBy: .newlines).first ?? text
    }

    var bulletinMapURL: URL? {
        guard let place = bulletinLocation,
              let encoded = place.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "https://maps.apple.com/?q=\(encoded)")
    }

    var bulletinPhoneDigits: String {
        (ownerPhone ?? "").filter { $0.isNumber || $0 == "+" }
    }

    var bulletinCallURL: URL? {
        let digits = bulletinPhoneDigits
        return digits.isEmpty ? nil : URL(string: "tel://\(digits)")
    }

    var bulletinWhatsAppURL: URL? {
        let digits = bulletinPhoneDigits.filter(\.isNumber)
        return digits.count < 7 ? nil : URL(string: "https://wa.me/\(digits)")
    }

    var bulletinShareText: String {
        var lines = ["\(bulletinBadgeTitle): \(title ?? "Ad")"]
        if let place = bulletinLocation { lines.append("\(bulletinType.whereLabel(documentState: bulletinDocumentState)): \(place)") }
        if let when = bulletinWhenText { lines.append("\(bulletinType.whenLabel): \(when)") }
        let snippet = bulletinSnippet
        if !snippet.isEmpty { lines.append(snippet) }
        lines.append("Shared from the Volunteers App board")
        return lines.joined(separator: "\n")
    }

    /// Found documents never show photos, even if an older client attached some.
    var bulletinPhotos: [GarageSaleMediaRecord] {
        isFoundDocument ? [] : normalizedSponsoredMedia.filter { ($0.type ?? "image").lowercased() == "image" }
    }

    var bulletinSearchText: String {
        [title, description, locationName, sponsor, timeNote, bulletinType.title]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()
    }
}
