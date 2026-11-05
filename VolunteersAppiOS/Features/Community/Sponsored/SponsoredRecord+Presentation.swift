import Foundation
import MapKit
import FirebaseFirestore

enum SponsoredFeedLayout: String, CaseIterable, Identifiable {
    case shops
    case discover

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shops: return "Shops"
        case .discover: return "Discover"
        }
    }

    /// Ads use "Ads" (not shopping); garage keeps "Shops".
    func collectionTabTitle(forGarage: Bool) -> String {
        switch self {
        case .shops: return forGarage ? "Shops" : "Board"
        case .discover: return "Discover"
        }
    }

    func sectionHeaderTitle(forGarage: Bool) -> String {
        switch self {
        case .shops: return forGarage ? "Garage Shops" : "Board"
        case .discover: return "Discover"
        }
    }

    var iconName: String {
        switch self {
        case .shops: return "storefront.fill"
        case .discover: return "square.grid.3x3.fill"
        }
    }

    func collectionTabIcon(forGarage: Bool) -> String {
        switch self {
        case .shops: return forGarage ? "storefront.fill" : "megaphone.fill"
        case .discover: return "square.grid.3x3.fill"
        }
    }
}

struct SponsoredAdCollection: Identifiable {
    let id: String
    let title: String
    let ownerId: String
    let items: [AdvertisementRecord]
    let mediaCount: Int
}

struct SponsoredGarageCollection: Identifiable {
    let id: String
    let title: String
    let ownerId: String
    let items: [GarageSaleRecord]
    let mediaCount: Int
}

struct SponsoredAdMediaTile: Identifiable {
    let id: String
    let ad: AdvertisementRecord
    let media: GarageSaleMediaRecord
    let mediaIndex: Int
    let listingMedia: [GarageSaleMediaRecord]

    init(ad: AdvertisementRecord, media: GarageSaleMediaRecord, mediaIndex: Int, listingMedia: [GarageSaleMediaRecord]) {
        self.ad = ad
        self.media = media
        self.mediaIndex = mediaIndex
        self.listingMedia = listingMedia
        let rowId = ad.sponsoredStableRowId
        let url = (media.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = "ad|\(rowId)|\(mediaIndex)|\(url)"
    }
}

struct SponsoredGarageMediaTile: Identifiable {
    let id: String
    let sale: GarageSaleRecord
    let media: GarageSaleMediaRecord
    let mediaIndex: Int
    let listingMedia: [GarageSaleMediaRecord]

    init(sale: GarageSaleRecord, media: GarageSaleMediaRecord, mediaIndex: Int, listingMedia: [GarageSaleMediaRecord]) {
        self.sale = sale
        self.media = media
        self.mediaIndex = mediaIndex
        self.listingMedia = listingMedia
        let rowId = sale.sponsoredStableRowId
        let url = (media.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = "garage|\(rowId)|\(mediaIndex)|\(url)"
    }
}

enum SponsoredHubSupport {
    static func isPubliclyVisibleAd(_ ad: AdvertisementRecord) -> Bool {
        if ad.isDeleted == true { return false }
        let status = (ad.status ?? "ACTIVE").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if ["DELETED", "REMOVED", "INACTIVE", "REJECTED", "HIDDEN", "ARCHIVED", "CLOSED", "DISABLED"].contains(status) {
            return false
        }
        // The cleanup job runs hourly; hide ads whose time is up in the meantime.
        return !ad.bulletinIsExpired
    }

    static func isPendingAdForOwner(_ ad: AdvertisementRecord, ownerId: String) -> Bool {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwnerId.isEmpty else { return false }
        let adOwnerId = (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard adOwnerId == cleanOwnerId else { return false }
        if ad.isDeleted == true { return false }

        let status = (ad.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let paymentStatus = (ad.paymentStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status == "INACTIVE" { return true }
        if paymentStatus.hasPrefix("AWAITING") || paymentStatus == "COLLECTION_PENDING" {
            return true
        }
        return false
    }

    static func visibleAdvertisements(
        from ads: [AdvertisementRecord],
        blockedUserIds: Set<String>
    ) -> [AdvertisementRecord] {
        ads.filter { ad in
            guard isPubliclyVisibleAd(ad) else { return false }
            let ownerId = (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ownerId.isEmpty else { return true }
            return !blockedUserIds.contains(ownerId)
        }
    }

    static func pendingAdvertisements(
        from ads: [AdvertisementRecord],
        ownerId: String
    ) -> [AdvertisementRecord] {
        ads.filter { isPendingAdForOwner($0, ownerId: ownerId) }
            .sorted {
                ($0.timestamp?.dateValue() ?? .distantPast) > ($1.timestamp?.dateValue() ?? .distantPast)
            }
    }

    static func adCollections(from ads: [AdvertisementRecord]) -> [SponsoredAdCollection] {
        var order: [String] = []
        var buckets: [String: [AdvertisementRecord]] = [:]
        var titles: [String: String] = [:]
        var ownerIds: [String: String] = [:]
        var mediaCounts: [String: Int] = [:]

        for ad in ads {
            let key = adCollectionKey(for: ad)
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
                titles[key] = ad.sponsoredAdvertiserDisplayName
                ownerIds[key] = (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                mediaCounts[key] = 0
            }
            buckets[key, default: []].append(ad)
            mediaCounts[key, default: 0] += ad.normalizedSponsoredMedia.count
        }

        return order.compactMap { key in
            guard let items = buckets[key], let title = titles[key] else { return nil }
            return SponsoredAdCollection(
                id: key,
                title: title,
                ownerId: ownerIds[key] ?? "",
                items: items,
                mediaCount: mediaCounts[key] ?? 0
            )
        }
    }

    static func garageCollections(
        from sales: [GarageSaleRecord],
        shopProfiles: [String: GarageShopProfileRecord] = [:],
        viewerId: String = ""
    ) -> [SponsoredGarageCollection] {
        let visibleSales = visibleGarageSales(from: sales, shopProfiles: shopProfiles, viewerId: viewerId)
        var order: [String] = []
        var buckets: [String: [GarageSaleRecord]] = [:]
        var titles: [String: String] = [:]
        var ownerIds: [String: String] = [:]
        var mediaCounts: [String: Int] = [:]

        for sale in visibleSales {
            let key = garageCollectionKey(for: sale)
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
                let ownerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                titles[key] = garageShopTitle(for: sale, ownerId: ownerId, shopProfiles: shopProfiles)
                ownerIds[key] = ownerId
                mediaCounts[key] = 0
            }
            buckets[key, default: []].append(sale)
            mediaCounts[key, default: 0] += sale.normalizedSponsoredMedia.count
        }

        return order.compactMap { key in
            guard let items = buckets[key], let title = titles[key] else { return nil }
            return SponsoredGarageCollection(
                id: key,
                title: title,
                ownerId: ownerIds[key] ?? "",
                items: items,
                mediaCount: mediaCounts[key] ?? 0
            )
        }
    }

    static func visibleGarageSales(
        from sales: [GarageSaleRecord],
        shopProfiles: [String: GarageShopProfileRecord],
        viewerId: String,
        blockedUserIds: Set<String> = []
    ) -> [GarageSaleRecord] {
        let cleanViewerId = viewerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        return sales.filter { sale in
            let ownerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ownerId.isEmpty, sale.isDeleted != true else { return false }
            if (sale.status ?? "").uppercased() == "DELETED" { return false }
            if !blockedUserIds.isEmpty, blockedUserIds.contains(ownerId) {
                return false
            }
            // Owners keep seeing their ended sales until the cleanup job removes them.
            if !cleanViewerId.isEmpty, ownerId == cleanViewerId { return true }
            if sale.timing(now: now).isEnded { return false }
            return isGarageShopOpen(ownerId: ownerId, shopProfiles: shopProfiles)
        }
    }

    static func isGarageShopOpen(
        ownerId: String,
        shopProfiles: [String: GarageShopProfileRecord]
    ) -> Bool {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwnerId.isEmpty else { return false }
        return shopProfiles[cleanOwnerId]?.resolvedIsOpen ?? true
    }

    static func garageShopTitle(
        for sale: GarageSaleRecord,
        ownerId: String,
        shopProfiles: [String: GarageShopProfileRecord]
    ) -> String {
        let profileName = shopProfiles[ownerId]?.shopName?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !profileName.isEmpty { return profileName }
        return sale.sponsoredGarageShopName
    }

    static func adMediaTiles(for ads: [AdvertisementRecord]) -> [SponsoredAdMediaTile] {
        ads.flatMap { ad in
            let media = ad.normalizedSponsoredMedia
            return media.enumerated().map { index, record in
                SponsoredAdMediaTile(ad: ad, media: record, mediaIndex: index, listingMedia: media)
            }
        }
    }

    static func garageMediaTiles(for sales: [GarageSaleRecord]) -> [SponsoredGarageMediaTile] {
        sales.flatMap { sale in
            let media = sale.normalizedSponsoredMedia
            return media.enumerated().map { index, record in
                SponsoredGarageMediaTile(sale: sale, media: record, mediaIndex: index, listingMedia: media)
            }
        }
    }

    static func listings(for ads: [AdvertisementRecord], ownerId: String, advertiserName: String) -> [AdvertisementRecord] {
        let cleanId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = advertiserName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ads.filter { ad in
            let itemOwnerId = (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanId.isEmpty {
                return itemOwnerId == cleanId
            }
            return ad.sponsoredAdvertiserDisplayName.lowercased() == cleanName
        }
        .sorted {
            ($0.timestamp?.dateValue() ?? .distantPast) > ($1.timestamp?.dateValue() ?? .distantPast)
        }
    }

    static func listings(for sales: [GarageSaleRecord], ownerId: String, shopName: String) -> [GarageSaleRecord] {
        let cleanId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = shopName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sales.filter { sale in
            let itemOwnerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanId.isEmpty {
                return itemOwnerId == cleanId
            }
            return sale.sponsoredSellerDisplayName.lowercased() == cleanName
        }
        .sorted { GarageSaleRecord.timelineOrder($0, $1) }
    }

    private static func adCollectionKey(for ad: AdvertisementRecord) -> String {
        let ownerId = (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !ownerId.isEmpty {
            return "ad-owner-\(ownerId)"
        }
        let sponsor = ad.sponsoredAdvertiserDisplayName.lowercased()
        return "ad-sponsor-\(sponsor.isEmpty ? "unknown" : sponsor)"
    }

    private static func garageCollectionKey(for sale: GarageSaleRecord) -> String {
        let ownerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !ownerId.isEmpty {
            return "garage-owner-\(ownerId)"
        }
        let seller = sale.sponsoredSellerDisplayName.lowercased()
        return "garage-seller-\(seller.isEmpty ? "unknown" : seller)"
    }
}

extension AdvertisementRecord {
    var normalizedSponsoredMedia: [GarageSaleMediaRecord] {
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
        return (mediaUrls ?? []).enumerated().compactMap { idx, raw in
            let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { return nil }
            return GarageSaleMediaRecord(url: url, type: "image", name: "Image \(idx + 1)")
        }
    }

    var sponsoredStableRowId: String {
        if let id, !id.isEmpty { return id }
        return "ad-\(title ?? "untitled")-\(timestamp?.seconds ?? 0)"
    }

    var sponsoredAdvertiserDisplayName: String {
        let sponsor = (sponsor ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return sponsor.isEmpty ? "Volunteer App Partner" : sponsor
    }

    var sponsoredRelativePostedLabel: String? {
        guard let date = timestamp?.dateValue() else { return nil }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }

    var sponsoredPendingStatusLabel: String {
        let paymentStatus = (paymentStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if paymentStatus.hasPrefix("AWAITING") || paymentStatus == "COLLECTION_PENDING" {
            return "Awaiting listing fee payment"
        }
        let status = (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status == "INACTIVE" {
            return "Pending activation"
        }
        if let message = providerRoutingMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
            return message
        }
        return "Pending review"
    }
}

extension GarageSaleRecord {
    var normalizedSponsoredMedia: [GarageSaleMediaRecord] {
        (media ?? []).compactMap { item in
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

    var sponsoredStableRowId: String {
        if let id, !id.isEmpty { return id }
        return "sale-\(title ?? "untitled")-\(timestamp?.seconds ?? 0)"
    }

    var sponsoredGarageShopName: String {
        let shop = (shopName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !shop.isEmpty { return shop }
        return sponsoredSellerDisplayName
    }

    var sponsoredSellerDisplayName: String {
        let seller = (contactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return seller.isEmpty ? "Community Seller" : seller
    }

    var sponsoredRelativePostedLabel: String? {
        guard let date = timestamp?.dateValue() else { return nil }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }

    var sponsoredAddressLine: String {
        [address, city, state, postalCode]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    var sponsoredMapURL: URL? {
        if let lat = latitude, let lng = longitude, !(lat == 0 && lng == 0) {
            return URL(string: "http://maps.apple.com/?ll=\(lat),\(lng)")
        }
        let address = sponsoredAddressLine
        guard !address.isEmpty else { return nil }
        let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? address
        return URL(string: "http://maps.apple.com/?q=\(encoded)")
    }
}

enum SponsoredPlaceLookup {
    /// A short "street, city" name for a coordinate, or nil if the lookup fails.
    static func placeName(for coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first else { return nil }
        let street = item.addressRepresentations?
            .fullAddress(includingRegion: false, singleLine: true)?
            .split(separator: ",")
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        let parts = [street ?? item.name, item.addressRepresentations?.cityName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        return unique.isEmpty ? nil : unique.joined(separator: ", ")
    }
}
