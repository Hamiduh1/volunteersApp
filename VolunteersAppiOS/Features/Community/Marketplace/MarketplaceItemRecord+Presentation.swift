import Foundation
import FirebaseFirestore

struct MarketplaceCheckoutStart {
    let checkoutURL: URL?
    let alreadyPaid: Bool
}

enum MarketplacePurchaseOutcome {
    case purchased
    case soldToSomeoneElse
    case removed
    /// Stripe hasn't confirmed yet, or the buyer closed checkout without paying.
    case waiting
}

/// Private buyer/seller order projection at `marketplace_orders/{orderId}`.
struct MarketplaceOrderRecord: Identifiable {
    var id: String { orderId }
    var orderId: String
    var itemId: String
    var buyerId: String
    var sellerId: String
    var title: String
    var amountUsd: Double
    var status: String
    var fulfillmentStatus: String
    var imageUrl: String?
    var soldAt: Timestamp?
    var helpReason: String?
    var helpMessage: String?

    var isOpenForBuyerHelp: Bool {
        let value = status.uppercased()
        return value == "PAID" || value == "DELIVERED"
    }

    var canSellerMarkDelivered: Bool { status.uppercased() == "PAID" }
    var canSellerRespondToHelp: Bool { status.uppercased() == "HELP_REQUESTED" }

    var asMarketplaceItemRecord: MarketplaceItemRecord {
        MarketplaceItemRecord(
            id: itemId,
            title: title,
            description: nil,
            price: amountUsd,
            category: nil,
            sellerName: nil,
            sellerId: sellerId,
            sellerPhone: nil,
            imageUrls: imageUrl.map { [$0] },
            media: nil,
            locationName: nil,
            countryCode: nil,
            latitude: nil,
            longitude: nil,
            status: status.uppercased() == "REFUNDED" ? "AVAILABLE" : "SOLD",
            timestamp: soldAt,
            condition: nil,
            buyerId: buyerId,
            soldAt: soldAt
        )
    }

    static func make(id: String, data: [String: Any]) -> MarketplaceOrderRecord? {
        let orderId = ((data["orderId"] as? String) ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
        let itemId = ((data["itemId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let buyerId = ((data["buyerId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sellerId = ((data["sellerId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !orderId.isEmpty, !itemId.isEmpty, !buyerId.isEmpty, !sellerId.isEmpty else { return nil }
        let amount = MarketplaceItemRecord.parseFirestoreNumeric(data["amountUsd"]) ?? 0
        return MarketplaceOrderRecord(
            orderId: orderId,
            itemId: itemId,
            buyerId: buyerId,
            sellerId: sellerId,
            title: ((data["title"] as? String) ?? "Marketplace item").trimmingCharacters(in: .whitespacesAndNewlines),
            amountUsd: amount,
            status: ((data["status"] as? String) ?? "PAID").trimmingCharacters(in: .whitespacesAndNewlines),
            fulfillmentStatus: ((data["fulfillmentStatus"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            imageUrl: (data["imageUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            soldAt: data["soldAt"] as? Timestamp,
            helpReason: data["helpReason"] as? String,
            helpMessage: data["helpMessage"] as? String
        )
    }
}

/// One photo or video in the order the seller arranged it; the first entry is the cover.
enum MarketplaceMediaEditEntry {
    case existing(GarageSaleMediaRecord)
    case new(CommunityAttachmentDraft)
}

enum MarketplaceExpiryText {
    static func label(daysLeft: Int) -> String {
        switch daysLeft {
        case 0: return "Expires today"
        case 1: return "Expires tomorrow"
        default: return "Expires in \(daysLeft) days"
        }
    }

    static var policy: String {
        "Listings are removed automatically \(MarketplaceItemRecord.maxListingAgeDays) days after posting."
    }
}

enum MarketplaceCondition: String, CaseIterable, Identifiable {
    case new = "NEW"
    case likeNew = "LIKE_NEW"
    case good = "GOOD"
    case fair = "FAIR"

    var id: String { rawValue }

    init?(storedValue: String?) {
        let normalized = (storedValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")
        guard let match = MarketplaceCondition(rawValue: normalized) else { return nil }
        self = match
    }

    var title: String {
        switch self {
        case .new: return "New"
        case .likeNew: return "Like New"
        case .good: return "Good"
        case .fair: return "Fair"
        }
    }

    var detail: String {
        switch self {
        case .new: return "Unused, in original packaging"
        case .likeNew: return "Used once or twice, no wear"
        case .good: return "Light wear, works perfectly"
        case .fair: return "Visible wear, still works"
        }
    }
}

struct MarketplaceSellerSummary: Equatable {
    let uid: String
    let name: String
    let photoUrl: String?
    let memberSince: Date?
}

enum MarketplaceShareSupport {
    static func listingMessage(for item: MarketplaceItemRecord) -> String {
        let title = (item.title ?? "Marketplace item").trimmingCharacters(in: .whitespacesAndNewlines)
        let seller = item.marketplaceSellerDisplayName
        var lines = [
            "\(title) — \(item.marketplaceFormattedPrice)",
            "Sold by \(seller) on Volunteers Marketplace."
        ]
        if let location = item.locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            lines.append("Location: \(location)")
        }
        return lines.joined(separator: "\n")
    }
}

enum MarketplaceSortOption: String, CaseIterable, Identifiable {
    case newest
    case priceLow
    case priceHigh
    case nearest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: return "Newest"
        case .priceLow: return "Price: Low to High"
        case .priceHigh: return "Price: High to Low"
        case .nearest: return "Nearest"
        }
    }

    var shortTitle: String {
        switch self {
        case .newest: return "Newest"
        case .priceLow: return "Price ↑"
        case .priceHigh: return "Price ↓"
        case .nearest: return "Nearest"
        }
    }

    var iconName: String {
        switch self {
        case .newest: return "clock.arrow.circlepath"
        case .priceLow: return "arrow.up.right"
        case .priceHigh: return "arrow.down.right"
        case .nearest: return "location.fill"
        }
    }
}

enum MarketplaceListingSort {
    static func apply(
        _ sort: MarketplaceSortOption,
        to items: [MarketplaceItemRecord],
        userLocation: (latitude: Double, longitude: Double)?
    ) -> [MarketplaceItemRecord] {
        switch sort {
        case .newest:
            return items.sorted {
                ($0.timestamp?.dateValue() ?? .distantPast) > ($1.timestamp?.dateValue() ?? .distantPast)
            }
        case .priceLow:
            return items.sorted { ($0.price ?? 0) < ($1.price ?? 0) }
        case .priceHigh:
            return items.sorted { ($0.price ?? 0) > ($1.price ?? 0) }
        case .nearest:
            guard let userLocation else {
                return apply(.newest, to: items, userLocation: nil)
            }
            return items.sorted { lhs, rhs in
                let left = distanceKm(for: lhs, from: userLocation) ?? .greatestFiniteMagnitude
                let right = distanceKm(for: rhs, from: userLocation) ?? .greatestFiniteMagnitude
                if left == right {
                    return (lhs.timestamp?.dateValue() ?? .distantPast) > (rhs.timestamp?.dateValue() ?? .distantPast)
                }
                return left < right
            }
        }
    }

    static func filter(_ items: [MarketplaceItemRecord], query: String) -> [MarketplaceItemRecord] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return items }
        return items.filter { item in
            [
                item.title ?? "",
                item.description ?? "",
                item.category ?? "",
                item.locationName ?? ""
            ]
            .joined(separator: " ")
            .lowercased()
            .contains(clean)
        }
    }

    private static func distanceKm(
        for item: MarketplaceItemRecord,
        from userLocation: (latitude: Double, longitude: Double)
    ) -> Double? {
        guard let lat = item.latitude, let lng = item.longitude, !(lat == 0 && lng == 0) else {
            return nil
        }
        let earthRadiusKm = 6371.0
        let dLat = (lat - userLocation.latitude) * Double.pi / 180.0
        let dLon = (lng - userLocation.longitude) * Double.pi / 180.0
        let a =
            sin(dLat / 2) * sin(dLat / 2) +
            cos(userLocation.latitude * Double.pi / 180.0) * cos(lat * Double.pi / 180.0) *
            sin(dLon / 2) * sin(dLon / 2)
        return earthRadiusKm * 2 * asin(sqrt(a))
    }
}

enum MarketplaceCategoryStyle {
    static func iconName(for category: String?) -> String {
        switch (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "electronics": return "desktopcomputer"
        case "furniture": return "sofa.fill"
        case "clothing": return "tshirt.fill"
        case "books": return "book.fill"
        case "home goods": return "house.fill"
        default: return "tag.fill"
        }
    }
}

extension MarketplaceItemRecord {
    var marketplaceFormattedPrice: String {
        MarketplaceCurrency.format(price ?? 0)
    }

    var marketplaceRelativePostedLabel: String? {
        guard let date = timestamp?.dateValue() else { return nil }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }

    var marketplaceCondition: MarketplaceCondition? {
        MarketplaceCondition(storedValue: condition)
    }

    var marketplaceCoverMedia: GarageSaleMediaRecord? {
        let media = normalizedMarketplaceMedia
        return media.first { $0.marketplaceNormalizedType == "image" } ?? media.first
    }
}

enum MarketplaceCurrency {
    static func format(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }
}

extension MarketplaceItemRecord {
    var normalizedMarketplaceMedia: [GarageSaleMediaRecord] {
        if let media, !media.isEmpty {
            return media.compactMap { item in
                let url = (item.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return nil }
                let type = (item.type ?? "image").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return GarageSaleMediaRecord(
                    url: url,
                    type: type.isEmpty ? "image" : type,
                    name: name.isEmpty ? "Attachment" : name
                )
            }
        }

        return (imageUrls ?? []).enumerated().compactMap { idx, raw in
            let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { return nil }
            return GarageSaleMediaRecord(url: url, type: "image", name: "Image \(idx + 1)")
        }
    }

    var marketplaceSellerDisplayName: String {
        let seller = (sellerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return seller.isEmpty ? "Seller" : seller
    }
}

extension GarageSaleMediaRecord {
    var marketplaceNormalizedType: String {
        let type = (self.type ?? "image").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return type.isEmpty ? "image" : type
    }

    var marketplaceURL: URL? {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    var marketplaceDisplayName: String {
        let name = (self.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return marketplaceNormalizedType == "video" ? "Video" : "Image"
    }
}

enum MarketplaceSellerProfileSupport {
    static func listings(
        from items: [MarketplaceItemRecord],
        sellerId: String,
        sellerName: String
    ) -> [MarketplaceItemRecord] {
        let cleanId = sellerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = sellerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = items.filter { item in
            let itemSellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanId.isEmpty {
                return itemSellerId == cleanId
            }
            return item.marketplaceSellerDisplayName.lowercased() == cleanName
        }

        return MarketplaceListingSort.apply(.newest, to: filtered, userLocation: nil)
    }

    static func sortedListings(
        _ listings: [MarketplaceItemRecord],
        sort: MarketplaceSortOption,
        query: String,
        userLocation: (latitude: Double, longitude: Double)?
    ) -> [MarketplaceItemRecord] {
        let searched = MarketplaceListingSort.filter(listings, query: query)
        return MarketplaceListingSort.apply(sort, to: searched, userLocation: userLocation)
    }
}

extension String {
    var marketplaceInitials: String {
        let parts = split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }.joined()
        if !letters.isEmpty { return letters.uppercased() }
        return String(prefix(2)).uppercased()
    }
}
