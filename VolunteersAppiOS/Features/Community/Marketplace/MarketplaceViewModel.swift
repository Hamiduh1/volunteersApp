import Foundation
import Combine
import FirebaseFirestore

@MainActor
final class MarketplaceViewModel: ObservableObject {
    @Published private(set) var items: [MarketplaceItemRecord] = []
    @Published private(set) var blockedUserIds: Set<String> = []
    @Published private(set) var sentInvitationUserIds: Set<String> = []
    @Published private(set) var savedItemIds: Set<String> = []
    @Published private(set) var sellerSummaries: [String: MarketplaceSellerSummary] = [:]
    @Published var selectedCategory: String = "All"
    @Published var searchQuery: String = ""
    @Published var sortOption: MarketplaceSortOption = .newest
    @Published private(set) var currentUserLocation: (Double, Double)?
    private var currentUserId: String = ""
    @Published private(set) var isLoading = false
    @Published private(set) var isPosting = false
    @Published private(set) var buyingItemIds: Set<String> = []
    /// Nil until loaded; reset after a purchase so the next visit refetches.
    @Published private(set) var sales: [MarketplaceItemRecord]?
    @Published private(set) var purchases: [MarketplaceItemRecord]?
    @Published private(set) var buyerOrders: [MarketplaceOrderRecord] = []
    @Published private(set) var sellerOrders: [MarketplaceOrderRecord] = []
    @Published private(set) var deletingItemIds: Set<String> = []
    @Published private(set) var updatingItemIds: Set<String> = []
    @Published private(set) var marketplacePlatformFeeRate: Double = 0.02
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    /// Listing pages on screen; the feed leaves error alerts to them so two alerts don't compete.
    @Published var openListingPageCount = 0
    /// Post / edit sheet validation or write failures (not the full-screen feed `errorMessage`).
    @Published var listingFormError: String?

    private let repository = CommunityRepository()
    private let safetyRepository = UserSafetyRepository()
    private let paymentsRepository = PaymentsRepository()
    private var itemsListener: ListenerRegistration?
    private var sentInvitationsListener: ListenerRegistration?
    private var savesListener: ListenerRegistration?
    private var sellerSummaryRequests: Set<String> = []
    private var refreshInFlight = false
    private var lastRefreshAt: Date?
    private let minRefreshInterval: TimeInterval = 1.5
    /// A Firestore listener can deliver its cached snapshot after a callable has already created a listing.
    /// Keep the server-confirmed item visible until the listener receives the live document (or the
    /// server confirms it was soft-deleted). Do not drop solely because of a short timer.
    private var pendingCreatedListings: [String: MarketplaceItemRecord] = [:]

    var categories: [String] {
        ["All", "Electronics", "Furniture", "Home Goods", "Clothing", "Books", "Other"]
    }

    var savedItems: [MarketplaceItemRecord] {
        itemsVisibleTo(viewerId: currentUserId).filter { savedItemIds.contains($0.id ?? "") }
    }

    func isSaved(_ item: MarketplaceItemRecord) -> Bool {
        savedItemIds.contains(item.id ?? "")
    }

    /// Asking prices of other live listings in the same category and condition. Shown only with enough
    /// comparable listings that the range means something.
    func similarPriceRange(category: String, condition: MarketplaceCondition?) -> ClosedRange<Double>? {
        let prices = itemsVisibleTo(viewerId: currentUserId)
            .filter { ($0.sellerId ?? "") != currentUserId }
            .filter { ($0.category ?? "").caseInsensitiveCompare(category) == .orderedSame }
            .filter { condition == nil || $0.marketplaceCondition == condition }
            .compactMap(\.price)
            .filter { $0 > 0 }
            .sorted()
        guard prices.count >= 3 else { return nil }
        let low = prices[prices.count / 4]
        let high = prices[(prices.count * 3) / 4]
        return low...max(low, high)
    }

    func toggleSave(_ item: MarketplaceItemRecord) async {
        let itemId = (item.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !itemId.isEmpty, !currentUserId.isEmpty else { return }
        let willSave = !savedItemIds.contains(itemId)
        if willSave {
            savedItemIds.insert(itemId)
        } else {
            savedItemIds.remove(itemId)
        }
        do {
            try await repository.setMarketplaceSave(uid: currentUserId, itemId: itemId, saved: willSave)
        } catch {
            if willSave {
                savedItemIds.remove(itemId)
            } else {
                savedItemIds.insert(itemId)
            }
            errorMessage = isPermissionDenied(error)
                ? "Saving items isn't available yet. Try again after the next update."
                : AppErrorMapper.message(from: error)
        }
    }

    func loadSellerSummary(for sellerId: String) async {
        let cleanId = sellerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty, sellerSummaries[cleanId] == nil, !sellerSummaryRequests.contains(cleanId) else { return }
        sellerSummaryRequests.insert(cleanId)
        defer { sellerSummaryRequests.remove(cleanId) }
        if let summary = try? await repository.fetchMarketplaceSellerSummary(uid: cleanId) {
            sellerSummaries[cleanId] = summary
        }
    }

    func liveListingCount(for sellerId: String) -> Int {
        items.filter { ($0.sellerId ?? "") == sellerId }.count
    }

    var filteredItems: [MarketplaceItemRecord] {
        let categoryFiltered: [MarketplaceItemRecord]
        if selectedCategory == "All" {
            categoryFiltered = items
        } else {
            categoryFiltered = items.filter { ($0.category ?? "").caseInsensitiveCompare(selectedCategory) == .orderedSame }
        }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let searchFiltered: [MarketplaceItemRecord]
        if query.isEmpty {
            searchFiltered = categoryFiltered
        } else {
            searchFiltered = categoryFiltered.filter { item in
                let fields = [
                    item.title ?? "",
                    item.description ?? "",
                    item.sellerName ?? "",
                    item.category ?? "",
                    item.locationName ?? ""
                ]
                return fields.joined(separator: " ").lowercased().contains(query)
            }
        }

        return searchFiltered.filter { item in
            let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sellerId.isEmpty else { return true }
            if sellerId == currentUserId { return true }
            return !blockedUserIds.contains(sellerId)
        }
    }

    var displayItems: [MarketplaceItemRecord] {
        let location = currentUserLocation.map { (latitude: $0.0, longitude: $0.1) }
        return MarketplaceListingSort.apply(sortOption, to: filteredItems, userLocation: location)
    }

    func itemsVisibleTo(viewerId: String) -> [MarketplaceItemRecord] {
        let cleanViewerId = viewerId.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sellerId.isEmpty else { return true }
            if !cleanViewerId.isEmpty, sellerId == cleanViewerId { return true }
            return !blockedUserIds.contains(sellerId)
        }
    }

    var hasActiveFilters: Bool {
        selectedCategory != "All"
            || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || sortOption != .newest
    }

    var hasUserLocation: Bool {
        currentUserLocation != nil
    }

    var needsLocationForNearestSort: Bool {
        sortOption == .nearest && !hasUserLocation
    }

    static let maxActivePostsPerSeller = 3

    var myListingCount: Int {
        guard !currentUserId.isEmpty else { return 0 }
        return items.filter { ($0.sellerId ?? "") == currentUserId }.count
    }

    var canCreateMarketplacePost: Bool {
        myListingCount < Self.maxActivePostsPerSeller
    }

    var marketplacePostLimitMessage: String {
        "Marketplace is limited to \(Self.maxActivePostsPerSeller) quick posts per seller. Open a Garage Shop in Sponsored for unlimited listings and richer galleries."
    }

    func isInvitationSent(to userId: String) -> Bool {
        let cleanId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return false }
        return sentInvitationUserIds.contains(cleanId)
    }

    func clearFilters() {
        selectedCategory = "All"
        searchQuery = ""
        sortOption = .newest
    }

    deinit {
        itemsListener?.remove()
        sentInvitationsListener?.remove()
        savesListener?.remove()
    }

    func startListening(user: AppSessionUser) {
        if currentUserId != user.uid {
            pendingCreatedListings.removeAll()
        }
        currentUserId = user.uid
        itemsListener?.remove()
        sentInvitationsListener?.remove()
        savesListener?.remove()
        savesListener = repository.observeMarketplaceSaves(uid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self, case .success(let ids) = result else { return }
                self.savedItemIds = ids
            }
        }
        isLoading = true
        errorMessage = nil

        itemsListener = repository.observeMarketplaceItems(limit: 120) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.isLoading = false
                switch result {
                case .success(let rows):
                    self.applyMarketplaceFeed(rows)
                case .failure(let err):
                    self.errorMessage = AppErrorMapper.message(from: err)
                    // Self-heal when the composite index / listener fails so a
                    // just-posted listing is not left only in a pending merge.
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if let latest = try? await self.repository.fetchMarketplaceItems() {
                            self.applyMarketplaceFeed(latest)
                        }
                    }
                }
            }
        }

        sentInvitationsListener = repository.observeSentMarketplaceInvitations(senderUid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let recipientIds):
                    self.sentInvitationUserIds = recipientIds
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }

        Task {
            await refresh(user: user)
        }
    }

    func stopListening() {
        itemsListener?.remove()
        itemsListener = nil
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
        savesListener?.remove()
        savesListener = nil
    }

    func refreshUserLocation(user: AppSessionUser) async {
        do {
            if let location = try await repository.fetchUserLocation(uid: user.uid) {
                currentUserLocation = location
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Pull-to-refresh: profile/geo baseline + one-shot fetch so list updates even if the listener hiccups.
    func refresh(user: AppSessionUser) async {
        if refreshInFlight { return }
        if let last = lastRefreshAt, Date().timeIntervalSince(last) < minRefreshInterval { return }
        refreshInFlight = true
        lastRefreshAt = Date()
        currentUserId = user.uid
        errorMessage = nil

        defer { refreshInFlight = false }

        await refreshUserLocation(user: user)
        await refreshPublicFees()

        // Always merge a one-shot fetch so a successful post is not stuck behind
        // a stale listener snapshot (especially right after create).
        do {
            let latest = try await repository.fetchMarketplaceItems()
            applyMarketplaceFeed(latest)
        } catch {
            if items.isEmpty {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }

        do {
            blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: user.uid)
        } catch {
            if !isPermissionDenied(error) {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }

        do {
            sentInvitationUserIds = try await repository.fetchSentMarketplaceInvitations(senderUid: user.uid)
        } catch {
            if !isPermissionDenied(error) {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    func clearListingFormError() {
        listingFormError = nil
    }

    func updateCurrentUserLocation(latitude: Double, longitude: Double) {
        currentUserLocation = (latitude, longitude)
    }

    func post(
        user: AppSessionUser,
        title: String,
        description: String,
        category: String,
        price: Double,
        sellerPhone: String,
        shareSellerPhone: Bool,
        locationName: String,
        latitude: Double,
        longitude: Double,
        media: [CommunityAttachmentDraft],
        condition: MarketplaceCondition? = nil
    ) async -> Bool {
        guard !isPosting else { return false }
        guard canCreateMarketplacePost else {
            listingFormError = marketplacePostLimitMessage
            return false
        }

        isPosting = true
        listingFormError = nil
        statusMessage = nil
        defer { isPosting = false }

        do {
            let itemId = try await repository.createMarketplaceItem(
                user: user,
                title: title,
                description: description,
                category: category,
                price: price,
                sellerPhone: sellerPhone,
                shareSellerPhone: shareSellerPhone,
                locationName: locationName,
                latitude: latitude,
                longitude: longitude,
                media: media,
                condition: condition
            )
            await mergeCreatedListingIntoFeed(itemId: itemId)
            // Connect is required when a buyer pays, not when the listing goes live.
            if let reminder = await commercePayoutSetupReminder(uid: user.uid) {
                statusMessage = "Your listing is live. \(reminder)"
            } else {
                statusMessage = "Your listing is live."
            }
            return true
        } catch {
            listingFormError = AppErrorMapper.message(from: error)
            return false
        }
    }

    /// Ensures a just-created listing appears even if the realtime listener is slow or filtered.
    private func mergeCreatedListingIntoFeed(itemId: String) async {
        let cleanId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return }
        if let created = try? await repository.fetchMarketplaceItem(itemId: cleanId) {
            pendingCreatedListings[cleanId] = created
            if let idx = items.firstIndex(where: { $0.id == cleanId }) {
                items[idx] = created
            } else {
                items.insert(created, at: 0)
            }
            verifyCreatedListingAfterListenerCatchUp(itemId: cleanId)
            return
        }
        // Fall back to a full fetch if the single-doc read races the server timestamp.
        if let latest = try? await repository.fetchMarketplaceItems() {
            applyMarketplaceFeed(latest)
        }
    }

    /// Merges a listener/fetch update without letting an older local-cache snapshot hide a listing the
    /// server just confirmed. Pending rows stay until Firestore includes them.
    private func applyMarketplaceFeed(_ rows: [MarketplaceItemRecord]) {
        let liveIds = Set(rows.compactMap(\.id))
        var mergedRows = rows

        for itemId in pendingCreatedListings.keys where liveIds.contains(itemId) {
            pendingCreatedListings.removeValue(forKey: itemId)
        }
        for (itemId, pending) in pendingCreatedListings where !liveIds.contains(itemId) {
            if let idx = mergedRows.firstIndex(where: { $0.id == itemId }) {
                mergedRows[idx] = pending
            } else {
                mergedRows.insert(pending, at: 0)
            }
        }

        items = mergedRows
    }

    /// Only remove a just-created listing when the server document is gone or soft-deleted.
    /// Do not treat a transient parse/filter miss as "post failed".
    private func verifyCreatedListingAfterListenerCatchUp(itemId: String) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }

            do {
                let outcome = try await self.repository.fetchMarketplaceItemCreateOutcome(itemId: itemId)
                switch outcome {
                case .available(let current):
                    self.pendingCreatedListings[itemId] = current
                    if let idx = self.items.firstIndex(where: { $0.id == itemId }) {
                        self.items[idx] = current
                    } else {
                        self.items.insert(current, at: 0)
                    }
                case .removed(let reason):
                    self.pendingCreatedListings.removeValue(forKey: itemId)
                    self.items.removeAll { $0.id == itemId }
                    if let detail = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                        self.listingFormError = "Your listing was removed (\(detail)). Check your photos and try again."
                    } else {
                        self.listingFormError = "Your listing is no longer available. Check your listings before posting it again."
                    }
                case .missing:
                    // Keep the optimistic row; the listener/fetch may still catch up.
                    break
                }
            } catch {
                // Keep the already server-confirmed listing until the normal realtime listener retries.
            }
        }
    }

    func update(
        user: AppSessionUser,
        itemId: String,
        title: String,
        description: String,
        category: String,
        price: Double,
        sellerPhone: String,
        shareSellerPhone: Bool,
        locationName: String,
        latitude: Double,
        longitude: Double,
        media: [MarketplaceMediaEditEntry],
        condition: MarketplaceCondition? = nil
    ) async -> Bool {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else {
            listingFormError = "Item ID is missing."
            return false
        }
        guard !updatingItemIds.contains(cleanItemId) else { return false }
        updatingItemIds.insert(cleanItemId)
        defer { updatingItemIds.remove(cleanItemId) }

        listingFormError = nil
        statusMessage = nil

        do {
            try await repository.updateMarketplaceItem(
                user: user,
                itemId: cleanItemId,
                title: title,
                description: description,
                category: category,
                price: price,
                sellerPhone: sellerPhone,
                shareSellerPhone: shareSellerPhone,
                locationName: locationName,
                latitude: latitude,
                longitude: longitude,
                media: media,
                condition: condition
            )
            statusMessage = "Listing updated."
            return true
        } catch {
            listingFormError = AppErrorMapper.message(from: error)
            return false
        }
    }

    func delete(itemId: String) async {
        let cleanItemId = itemId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanItemId.isEmpty else { return }
        guard !deletingItemIds.contains(cleanItemId) else { return }
        deletingItemIds.insert(cleanItemId)
        defer { deletingItemIds.remove(cleanItemId) }

        errorMessage = nil
        statusMessage = nil
        do {
            try await repository.deleteMarketplaceItem(itemId: cleanItemId)
            items.removeAll { $0.id == cleanItemId }
            statusMessage = "Item removed."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @discardableResult
    /// Returns the Stripe Checkout link to open, or nil when checkout couldn't start or was already paid.
    func startCheckout(user: AppSessionUser, item: MarketplaceItemRecord) async -> URL? {
        let itemId = item.id ?? ""
        guard !itemId.isEmpty, !buyingItemIds.contains(itemId) else { return nil }
        let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard sellerId != user.uid else {
            errorMessage = "You can't buy your own listing."
            return nil
        }
        if !sellerId.isEmpty, blockedUserIds.contains(sellerId) {
            errorMessage = "Unblock this seller before buying."
            return nil
        }

        buyingItemIds.insert(itemId)
        defer { buyingItemIds.remove(itemId) }
        errorMessage = nil
        statusMessage = nil
        do {
            let start = try await repository.startMarketplaceCheckout(itemId: itemId)
            if start.alreadyPaid {
                statusMessage = "You've already paid for this item."
                return nil
            }
            return start.checkoutURL
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    /// Stripe confirms through a webhook, so give it a few seconds after the buyer leaves checkout.
    func confirmPurchase(user: AppSessionUser, itemId: String) async -> MarketplacePurchaseOutcome {
        for attempt in 0..<5 {
            if attempt > 0 {
                try? await Task.sleep(for: .seconds(2))
            }
            if let outcome = try? await repository.fetchMarketplacePurchaseOutcome(itemId: itemId, buyerUid: user.uid),
               outcome != .waiting {
                if outcome == .purchased {
                    purchases = nil
                    buyerOrders = []
                }
                return outcome
            }
        }
        return .waiting
    }

    func loadSales(user: AppSessionUser) async {
        do {
            sales = try await repository.fetchMarketplaceSales(sellerUid: user.uid)
            sellerOrders = try await repository.fetchMarketplaceOrders(field: "sellerId", uid: user.uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func loadPurchases(user: AppSessionUser) async {
        do {
            let orders = try await repository.fetchMarketplaceOrders(field: "buyerId", uid: user.uid)
            buyerOrders = orders
            purchases = orders.map(\.asMarketplaceItemRecord)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func markOrderDelivered(user: AppSessionUser, orderId: String) async {
        do {
            try await repository.markMarketplaceOrderDelivered(orderId: orderId)
            statusMessage = "Marked as delivered."
            await loadSales(user: user)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func requestOrderHelp(user: AppSessionUser, orderId: String, reason: String, message: String?) async {
        do {
            try await repository.requestMarketplaceOrderHelp(orderId: orderId, reason: reason, message: message)
            statusMessage = "Help request sent."
            await loadPurchases(user: user)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func respondToOrderHelp(user: AppSessionUser, orderId: String, approveRefund: Bool, note: String?) async {
        do {
            try await repository.respondMarketplaceOrderHelp(
                orderId: orderId,
                action: approveRefund ? "APPROVE_REFUND" : "DECLINE",
                note: note
            )
            statusMessage = approveRefund ? "Refund approved." : "Help request declined."
            await loadSales(user: user)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func sendChatInvitation(user: AppSessionUser, item: MarketplaceItemRecord) async {
        errorMessage = nil
        statusMessage = nil
        let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sellerId.isEmpty else {
            errorMessage = "Seller info missing."
            return
        }
        guard !isInvitationSent(to: sellerId) else {
            statusMessage = "Invitation already sent."
            return
        }

        do {
            let message = try await repository.sendMarketplaceChatInvitation(sender: user, item: item)
            sentInvitationUserIds.insert(sellerId)
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func distanceText(for item: MarketplaceItemRecord) -> String? {
        guard let userLocation = currentUserLocation else { return nil }
        guard let lat = item.latitude, let lng = item.longitude else { return nil }
        if lat == 0 && lng == 0 { return nil }

        let distanceKm = calculateDistanceKm(
            lat1: userLocation.0,
            lon1: userLocation.1,
            lat2: lat,
            lon2: lng
        )
        if distanceKm < 1 {
            return "<1 km away"
        }
        return "\(roundToOneDecimal(distanceKm)) km away"
    }

    private func calculateDistanceKm(
        lat1: Double,
        lon1: Double,
        lat2: Double,
        lon2: Double
    ) -> Double {
        let earthRadiusKm = 6371.0
        let dLat = (lat2 - lat1) * Double.pi / 180.0
        let dLon = (lon2 - lon1) * Double.pi / 180.0
        let a =
            sin(dLat / 2) * sin(dLat / 2) +
            cos(lat1 * Double.pi / 180.0) * cos(lat2 * Double.pi / 180.0) *
            sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * asin(sqrt(a))
        return earthRadiusKm * c
    }

    private func roundToOneDecimal(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private func refreshPublicFees() async {
        if let fees = try? await repository.fetchSponsoredHubPublicFees() {
            marketplacePlatformFeeRate = fees.marketplacePlatinumFeeRate
        }
    }

    /// Soft reminder after post — listing is allowed without Connect; checkout still needs Seller earnings.
    private func commercePayoutSetupReminder(uid: String) async -> String? {
        do {
            let setupStatus = try await paymentsRepository.fetchCommerceSettlementSetupStatus(uid: uid)
            if setupStatus.hasStripeCommerceSettlementLane {
                return nil
            }
            if setupStatus.stripeSupportedForProfile {
                return "Finish Seller earnings in Payment Methods before a buyer can pay. Mobile money receive routes do not pay Marketplace earnings."
            }
            return "Seller payouts need Stripe in a supported country. Open Payment Methods when you're ready to get paid."
        } catch {
            return "Finish Seller earnings in Payment Methods before a buyer can pay."
        }
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain, nsError.code == FirestoreErrorCode.permissionDenied.rawValue {
            return true
        }
        return nsError.localizedDescription.lowercased().contains("permission")
    }
}
