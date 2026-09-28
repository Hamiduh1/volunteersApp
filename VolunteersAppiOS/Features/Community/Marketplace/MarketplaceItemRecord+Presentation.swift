import Foundation
import FirebaseFirestore

enum MarketplaceFeedLayout: String, CaseIterable, Identifiable {
    case posts
    case discover

    var id: String { rawValue }

    init(storedRawValue: String) {
        let normalized = storedRawValue == "shops" ? Self.posts.rawValue : storedRawValue
        self = MarketplaceFeedLayout(rawValue: normalized) ?? .posts
    }

    var title: String {
        switch self {
        case .posts: return "Posts"
        case .discover: return "Discover"
        }
    }

    var iconName: String {
        switch self {
        case .posts: return "square.and.pencil"
        case .discover: return "square.grid.3x3.fill"
        }
    }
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

struct MarketplaceProfileMediaTile: Identifiable {
    let id: String
    let listing: MarketplaceItemRecord
    let media: GarageSaleMediaRecord
    let mediaIndex: Int
    let listingMedia: [GarageSaleMediaRecord]

    init(listing: MarketplaceItemRecord, media: GarageSaleMediaRecord, mediaIndex: Int, listingMedia: [GarageSaleMediaRecord]) {
        self.listing = listing
        self.media = media
        self.mediaIndex = mediaIndex
        self.listingMedia = listingMedia
        let listingId = listing.marketplaceStableRowId
        let url = (media.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = "\(listingId)|\(mediaIndex)|\(url)"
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

    static func mediaTiles(for listings: [MarketplaceItemRecord]) -> [MarketplaceProfileMediaTile] {
        listings.flatMap { listing in
            let media = listing.normalizedMarketplaceMedia
            return media.enumerated().map { index, record in
                MarketplaceProfileMediaTile(
                    listing: listing,
                    media: record,
                    mediaIndex: index,
                    listingMedia: media
                )
            }
        }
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
