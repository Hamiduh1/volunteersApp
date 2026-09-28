import Foundation
import Combine
import SwiftUI
import PhotosUI
import UIKit
import AVKit
import CoreLocation
import FirebaseCore

private struct MarketplaceSellerCollection: Identifiable {
    let id: String
    let sellerName: String
    let sellerId: String
    var listings: [MarketplaceItemRecord]

    var mediaCount: Int {
        listings.reduce(0) { $0 + $1.normalizedMarketplaceMedia.count }
    }
}

private struct MarketplaceMediaGalleryContext: Identifiable {
    let id = UUID()
    let items: [GarageSaleMediaRecord]
    let startIndex: Int
    let backTitle: String
}

private struct MarketplaceRetainedMediaItem: Identifiable {
    let id: String
    let record: GarageSaleMediaRecord

    init(record: GarageSaleMediaRecord, index: Int) {
        let url = (record.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (record.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = [url, name, String(index)].joined(separator: "|")
        self.record = record
    }
}

struct MarketplaceView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = MarketplaceViewModel()
    @StateObject private var locationRequester = MarketplaceLocationRequester()
    @State private var showCreateSheet = false
    @State private var editingItem: MarketplaceItemRecord?
    @State private var pendingDeleteItem: MarketplaceItemRecord?
    @State private var pendingBuyItem: MarketplaceItemRecord?
    @State private var selectedFeedListing: MarketplaceItemRecord?
    @State private var activeMediaGallery: MarketplaceMediaGalleryContext?
    @State private var hasRequestedLocation = false
    @AppStorage("marketplace.feedLayout") private var feedLayoutRaw = MarketplaceFeedLayout.posts.rawValue
    @Environment(\.openURL) private var openURL

    private var feedLayout: MarketplaceFeedLayout {
        MarketplaceFeedLayout(storedRawValue: feedLayoutRaw)
    }

    private var discoverMediaTiles: [MarketplaceProfileMediaTile] {
        MarketplaceSellerProfileSupport.mediaTiles(for: viewModel.displayItems)
    }

    private let discoverGridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                listingsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 82)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Marketplace")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    locationRequester.requestLocation()
                    Task { await viewModel.refreshUserLocation(user: user) }
                } label: {
                    Image(systemName: "location.circle")
                        .font(.headline.weight(.semibold))
                }
                .accessibilityLabel("Refresh location")

                NavigationLink {
                    AIAssistantView(context: .marketplace)
                } label: {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                .accessibilityLabel("AI Assistant")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                if viewModel.canCreateMarketplacePost {
                    showCreateSheet = true
                } else {
                    viewModel.statusMessage = viewModel.marketplacePostLimitMessage
                }
            } label: {
                Label("Create Post", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .background(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.blue, Color.cyan],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
            }
            .padding(.trailing, 16)
            .padding(.bottom, 20)
        }
        .sheet(isPresented: $showCreateSheet) {
            NavigationStack {
                MarketplaceCreateSheet(user: user, viewModel: viewModel) {
                    showCreateSheet = false
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { editingItem != nil },
            set: { if !$0 { editingItem = nil } }
        )) {
            if let item = editingItem {
                NavigationStack {
                    MarketplaceEditSheet(user: user, viewModel: viewModel, item: item) {
                        editingItem = nil
                    }
                }
            }
        }
        .sheet(item: $selectedFeedListing) { listing in
            NavigationStack {
                MarketplaceSellerListingSheet(
                    user: user,
                    viewModel: viewModel,
                    listing: listing,
                    onOpenGallery: { items, startIndex, backTitle in
                        activeMediaGallery = MarketplaceMediaGalleryContext(
                            items: items,
                            startIndex: startIndex,
                            backTitle: backTitle
                        )
                    },
                    onEdit: {
                        selectedFeedListing = nil
                        editingItem = listing
                    },
                    onDelete: {
                        pendingDeleteItem = listing
                        selectedFeedListing = nil
                    },
                    onBuy: {
                        pendingBuyItem = listing
                        selectedFeedListing = nil
                    }
                )
            }
        }
        .fullScreenCover(item: $activeMediaGallery) { context in
            MarketplaceFullscreenMediaGallery(
                items: context.items,
                startIndex: context.startIndex,
                backTitle: context.backTitle
            ) {
                activeMediaGallery = nil
            }
        }
        .confirmationDialog("Delete Item", isPresented: Binding(
            get: { pendingDeleteItem != nil },
            set: { if !$0 { pendingDeleteItem = nil } }
        ), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let itemId = pendingDeleteItem?.id, !itemId.isEmpty else {
                    pendingDeleteItem = nil
                    return
                }
                Task {
                    await viewModel.delete(itemId: itemId)
                    pendingDeleteItem = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingDeleteItem = nil }
        }
        .alert("Confirm Purchase", isPresented: Binding(
            get: { pendingBuyItem != nil },
            set: { if !$0 { pendingBuyItem = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingBuyItem = nil }
            Button(MarketplaceCheckoutFundingPreference.stripeCard.buttonTitle) {
                guard let item = pendingBuyItem else { return }
                Task {
                    let ok = await viewModel.buy(
                        user: user,
                        item: item,
                        fundingPreference: .stripeCard
                    )
                    if ok { pendingBuyItem = nil }
                }
            }
            .disabled(
                (pendingBuyItem?.id).map { viewModel.buyingItemIds.contains($0) } ?? false
            )
            if viewModel.hasVerifiedMobileMoneyCheckoutMethod {
                Button(MarketplaceCheckoutFundingPreference.afriexMobileMoney.buttonTitle) {
                    guard let item = pendingBuyItem else { return }
                    Task {
                        let ok = await viewModel.buy(
                            user: user,
                            item: item,
                            fundingPreference: .afriexMobileMoney
                        )
                        if ok { pendingBuyItem = nil }
                    }
                }
                .disabled(
                    (pendingBuyItem?.id).map { viewModel.buyingItemIds.contains($0) } ?? false
                )
            }
        } message: {
            if let item = pendingBuyItem {
                let price = item.price ?? 0
                let feeRate = viewModel.marketplacePlatformFeeRate
                let fee = price * feeRate
                let sellerNet = max(0, price - fee)
                let feePercent = feeRate * 100
                Text("""
                You're about to buy "\(item.title ?? "this item")".
                Item price: \(MarketplaceCurrency.format(price))
                Platform fee (\(String(format: "%.2g", feePercent))%): \(MarketplaceCurrency.format(fee))
                Seller receives: \(MarketplaceCurrency.format(sellerNet))

                The submitted request uses the live listing price in Firestore at confirm time (it may differ if the seller changed the price).
                Card acceptance is confirmed securely by Stripe at checkout.
                \(viewModel.hasVerifiedMobileMoneyCheckoutMethod ? "A verified mobile money method is also available for your eligible collection country." : "")
                """)
            } else {
                Text("You're about to buy this item.")
            }
        }
        .task {
            viewModel.startListening(user: user)
            if !hasRequestedLocation {
                hasRequestedLocation = true
                locationRequester.requestLocation()
            }
        }
        .onDisappear {
            viewModel.stopListening()
        }
        .refreshable { await viewModel.refresh(user: user) }
        .onReceive(locationRequester.$latestCoordinate) { coordinate in
            guard let coordinate else { return }
            viewModel.updateCurrentUserLocation(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    private var sellerCollections: [MarketplaceSellerCollection] {
        var grouped: [MarketplaceSellerCollection] = []
        var indexesBySeller: [String: Int] = [:]

        for item in viewModel.displayItems {
            let sellerName = item.marketplaceSellerDisplayName
            let sellerId = (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let groupingKey = sellerId.isEmpty ? sellerName.lowercased() : sellerId

            if let idx = indexesBySeller[groupingKey] {
                grouped[idx].listings.append(item)
            } else {
                indexesBySeller[groupingKey] = grouped.count
                grouped.append(
                    MarketplaceSellerCollection(
                        id: groupingKey,
                        sellerName: sellerName,
                        sellerId: sellerId,
                        listings: [item]
                    )
                )
            }
        }

        return grouped.sorted { lhs, rhs in
            let left = lhs.listings.compactMap { $0.timestamp?.dateValue() }.max() ?? .distantPast
            let right = rhs.listings.compactMap { $0.timestamp?.dateValue() }.max() ?? .distantPast
            return left > right
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 14) {
                Text("Marketplace Exchange")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Buy and sell with your community")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Post quick listings here. Open a Garage Shop in Sponsored for unlimited inventory.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    metricPill(
                        title: "Live",
                        value: "\(viewModel.displayItems.count)",
                        icon: "shippingbox.fill"
                    )
                    metricPill(
                        title: "Posts",
                        value: "\(sellerCollections.count)",
                        icon: "square.and.pencil"
                    )
                    metricPill(
                        title: "Media",
                        value: "\(viewModel.displayItems.reduce(0) { $0 + $1.normalizedMarketplaceMedia.count })",
                        icon: "photo.on.rectangle.angled"
                    )
                }

                if viewModel.myListingCount > 0 {
                    let mySellerName = viewModel.items
                        .first { ($0.sellerId ?? "") == user.uid }?
                        .marketplaceSellerDisplayName
                        ?? user.email?
                        .components(separatedBy: "@")
                        .first?
                        .capitalized
                        ?? "My Posts"
                    NavigationLink {
                        MarketplaceSellerProfileView(
                            user: user,
                            sellerId: user.uid,
                            sellerName: mySellerName,
                            viewModel: viewModel,
                            onOpenGallery: { items, startIndex, backTitle in
                                activeMediaGallery = MarketplaceMediaGalleryContext(
                                    items: items,
                                    startIndex: startIndex,
                                    backTitle: backTitle
                                )
                            },
                            onEditListing: { editingItem = $0 }
                        )
                    } label: {
                        Label("My posts (\(viewModel.myListingCount)/\(MarketplaceViewModel.maxActivePostsPerSeller))", systemImage: "square.and.pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var listingsCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(feedLayout == .posts ? "Seller Posts" : "Discover")
                        .font(.headline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(feedLayout == .posts ? "\(sellerCollections.count)" : "\(discoverMediaTiles.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                if !viewModel.displayItems.isEmpty {
                    Text(
                        feedLayout == .posts
                            ? "\(viewModel.displayItems.count) live posts • \(sellerCollections.count) sellers. Tap a seller to browse their posts. Need more? Open a Garage Shop in Sponsored."
                            : "Browse every photo and video across the marketplace. Tap a tile for post details."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Picker("Browse", selection: $feedLayoutRaw) {
                    ForEach(MarketplaceFeedLayout.allCases) { layout in
                        Text(layout.title).tag(layout.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                MarketplaceFilterBar(
                    categories: viewModel.categories,
                    selectedCategory: $viewModel.selectedCategory,
                    searchQuery: $viewModel.searchQuery,
                    sortOption: $viewModel.sortOption,
                    hasActiveFilters: viewModel.hasActiveFilters,
                    showNearestLocationHint: viewModel.needsLocationForNearestSort,
                    onClearFilters: { viewModel.clearFilters() },
                    onRequestLocation: {
                        locationRequester.requestLocation()
                        Task { await viewModel.refreshUserLocation(user: user) }
                    }
                )

                if let err = viewModel.errorMessage, !err.isEmpty,
                   viewModel.items.isEmpty, !viewModel.isLoading {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                        Button("Try again") {
                            Task { await viewModel.refresh(user: user) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                }

                if viewModel.isLoading && viewModel.displayItems.isEmpty {
                    if feedLayout == .discover {
                        MarketplaceDiscoverSkeletonGrid()
                    } else {
                        MarketplaceSkeletonListView()
                    }
                } else if viewModel.displayItems.isEmpty {
                    MarketplaceEmptyStateView(
                        title: viewModel.hasActiveFilters ? "No matches" : "No posts yet",
                        subtitle: viewModel.hasActiveFilters
                            ? "Try another category, search term, or sort option."
                            : "Be the first to post an item your community can buy.",
                        actionTitle: viewModel.hasActiveFilters ? "Clear Filters" : "Create Post"
                    ) {
                        if viewModel.hasActiveFilters {
                            viewModel.clearFilters()
                        } else if viewModel.canCreateMarketplacePost {
                            showCreateSheet = true
                        } else {
                            viewModel.statusMessage = viewModel.marketplacePostLimitMessage
                        }
                    }
                } else if feedLayout == .discover {
                    discoverFeedContent
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(sellerCollections) { collection in
                            collectionCard(collection)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var discoverFeedContent: some View {
        if discoverMediaTiles.isEmpty {
            Text("No photos or videos match your filters.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            LazyVGrid(columns: discoverGridColumns, spacing: 6) {
                ForEach(discoverMediaTiles) { tile in
                    Button {
                        selectedFeedListing = tile.listing
                    } label: {
                        MarketplaceDiscoverGridTile(tile: tile)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(discoverTileAccessibilityLabel(tile))
                }
            }
        }
    }

    private func discoverTileAccessibilityLabel(_ tile: MarketplaceProfileMediaTile) -> String {
        let title = tile.listing.title ?? "Listing"
        return "\(title), \(tile.listing.marketplaceFormattedPrice), \(tile.media.marketplaceNormalizedType == "video" ? "video" : "photo")"
    }

    @ViewBuilder
    private func metricPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func collectionCard(_ collection: MarketplaceSellerCollection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                MarketplaceSellerProfileView(
                    user: user,
                    sellerId: collection.sellerId,
                    sellerName: collection.sellerName,
                    viewModel: viewModel,
                    onOpenGallery: { items, startIndex, backTitle in
                        activeMediaGallery = MarketplaceMediaGalleryContext(
                            items: items,
                            startIndex: startIndex,
                            backTitle: backTitle
                        )
                    },
                    onEditListing: { editingItem = $0 }
                )
            } label: {
                sellerCollectionHeader(collection)
            }
            .buttonStyle(.plain)

            sellerCollectionPreviewGrid(collection)

            if let featured = collection.listings.first {
                Button {
                    selectedFeedListing = featured
                } label: {
                    MarketplaceCompactListingCard(
                        item: featured,
                        distanceText: viewModel.distanceText(for: featured),
                        badge: "Featured"
                    )
                }
                .buttonStyle(.plain)
            }

            if collection.listings.count > 1 {
                NavigationLink {
                    MarketplaceSellerProfileView(
                        user: user,
                        sellerId: collection.sellerId,
                        sellerName: collection.sellerName,
                        viewModel: viewModel,
                        onOpenGallery: { items, startIndex, backTitle in
                            activeMediaGallery = MarketplaceMediaGalleryContext(
                                items: items,
                                startIndex: startIndex,
                                backTitle: backTitle
                            )
                        },
                        onEditListing: { editingItem = $0 }
                    )
                } label: {
                    HStack(spacing: 8) {
                        Text("View all \(collection.listings.count) posts")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.blue.opacity(0.10))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.48))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func sellerCollectionHeader(_ collection: MarketplaceSellerCollection) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.85), Color.cyan.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(collection.sellerName.marketplaceInitials)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(collection.sellerName)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(collection.listings.count) posts • \(collection.mediaCount) photos and videos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if collection.sellerId == user.uid {
                Text("Your posts")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.blue.opacity(0.12))
                    )
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func sellerCollectionPreviewGrid(_ collection: MarketplaceSellerCollection) -> some View {
        let tiles = MarketplaceSellerProfileSupport.mediaTiles(for: collection.listings)
        let previewTiles = Array(tiles.prefix(6))
        let remainingCount = max(0, tiles.count - previewTiles.count)

        if previewTiles.isEmpty {
            EmptyView()
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(previewTiles.enumerated()), id: \.element.id) { index, tile in
                    Button {
                        activeMediaGallery = MarketplaceMediaGalleryContext(
                            items: tile.listingMedia,
                            startIndex: tile.mediaIndex,
                            backTitle: collection.sellerName
                        )
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            sellerPreviewTile(media: tile.media)
                            if index == previewTiles.count - 1, remainingCount > 0 {
                                Text("+\(remainingCount)")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color.black.opacity(0.45))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func sellerPreviewTile(media: GarageSaleMediaRecord) -> some View {
        Group {
            if media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color(uiColor: .tertiarySystemFill)
                    }
                }
            } else if media.marketplaceNormalizedType == "video" {
                ZStack {
                    LinearGradient(
                        colors: [Color.indigo.opacity(0.82), Color.cyan.opacity(0.62)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "play.fill")
                        .foregroundStyle(.white)
                }
            } else {
                Color(uiColor: .tertiarySystemFill)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct MarketplaceCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 6)
    }
}

private struct MarketplaceFilterBar: View {
    let categories: [String]
    @Binding var selectedCategory: String
    @Binding var searchQuery: String
    @Binding var sortOption: MarketplaceSortOption
    let hasActiveFilters: Bool
    let showNearestLocationHint: Bool
    let onClearFilters: () -> Void
    let onRequestLocation: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if showNearestLocationHint {
                HStack(spacing: 10) {
                    Image(systemName: "location.slash")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Location needed for Nearest sort")
                            .font(.caption.weight(.semibold))
                        Text("Showing newest until location is available.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Enable", action: onRequestLocation)
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.orange.opacity(0.22), lineWidth: 1)
                )
            }

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search listings, sellers, locations…", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )

            HStack(spacing: 8) {
                Menu {
                    ForEach(MarketplaceSortOption.allCases) { option in
                        Button {
                            sortOption = option
                        } label: {
                            Label(option.title, systemImage: option.iconName)
                        }
                    }
                } label: {
                    Label(sortOption.shortTitle, systemImage: sortOption.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.blue.opacity(0.10))
                        )
                }

                if hasActiveFilters {
                    Button(action: onClearFilters) {
                        Label("Clear", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.secondary.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { option in
                        let isActive = option == selectedCategory
                        Button {
                            selectedCategory = option
                        } label: {
                            Label(
                                option,
                                systemImage: MarketplaceCategoryStyle.iconName(for: option == "All" ? nil : option)
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isActive ? Color.black : Color.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isActive ? Color.white : Color.white.opacity(0.10))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(Color.white.opacity(isActive ? 0.0 : 0.14), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct MarketplaceEmptyStateView: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "storefront.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)

            Text(title)
                .font(.headline.weight(.semibold))

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .tint(.blue)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .padding(.vertical, 6)
    }
}

private struct MarketplaceSkeletonListView: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
                skeletonCard
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .frame(height: 210)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .frame(width: 220, height: 14)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .frame(width: 160, height: 12)

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 90, height: 24)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 120, height: 24)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 16, style: .continuous)))
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(18))
            .offset(x: isAnimating ? width * 1.2 : -width * 1.2)
            .animation(.linear(duration: 1.15).repeatForever(autoreverses: false), value: isAnimating)
        }
        .allowsHitTesting(false)
        .blendMode(.plusLighter)
    }
}

private let marketplaceMediaSelectionLimit = 20

private struct MarketplaceCreateSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let onClose: () -> Void

    @State private var title = ""
    @State private var description = ""
    @State private var category = "Other"
    @State private var price = ""
    @State private var sellerPhone = ""
    @State private var locationName = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var imageItems: [PhotosPickerItem] = []
    @State private var videoItems: [PhotosPickerItem] = []
    @State private var mediaDrafts: [CommunityAttachmentDraft] = []

    private var canPost: Bool {
        viewModel.canCreateMarketplacePost
        && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        && !mediaDrafts.isEmpty
        && !viewModel.isPosting
    }

    var body: some View {
        ScrollView { createSheetContent }
        .background(sheetBackground)
        .navigationTitle("Create Post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { createToolbarContent }
        .onChange(of: imageItems) { _, items in
            Task { await appendMedia(from: items, type: .image) }
        }
        .onChange(of: videoItems) { _, items in
            Task { await appendMedia(from: items, type: .video) }
        }
        .onAppear {
            viewModel.clearListingFormError()
        }
    }

    @ViewBuilder
    private var createSheetContent: some View {
        VStack(spacing: 16) {
            createErrorBanner
            createIntroCard
            createDetailsCard
            createLocationCard
            createMediaCard
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private var createErrorBanner: some View {
        if let err = viewModel.listingFormError, !err.isEmpty {
            Text(err)
                .font(.subheadline)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.red.opacity(0.08))
                )
        }
    }

    private var createIntroCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Create a marketplace post")
                    .font(.headline.weight(.semibold))
                Text("Marketplace is for quick posts only (\(MarketplaceViewModel.maxActivePostsPerSeller) per seller). For unlimited inventory and richer galleries, open a Garage Shop in Sponsored.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !viewModel.canCreateMarketplacePost {
                    Text(viewModel.marketplacePostLimitMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    Label("Set up seller payout destination", systemImage: "creditcard.and.123")
                        .font(.subheadline.weight(.semibold))
                }
                Text("Use the best supported payout destination for your seller market. Depending on the corridor, this can be a supported earnings account, bank deposit, or mobile money delivery.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var createDetailsCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Item Details")
                    .font(.headline.weight(.semibold))

                inputField("Title", text: $title, icon: "tag.fill")
                TextField("Description", text: $description, axis: .vertical)
                    .lineLimit(3...6)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )

                Picker("Category", selection: $category) {
                    ForEach(viewModel.categories.filter { $0 != "All" }, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                .pickerStyle(.menu)

                inputField("Price (USD)", text: $price, icon: "dollarsign.circle.fill")
                    .keyboardType(.decimalPad)
                inputField("Seller Phone", text: $sellerPhone, icon: "phone.fill")
                    .keyboardType(.phonePad)
            }
        }
    }

    private var createLocationCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Location")
                    .font(.headline.weight(.semibold))
                inputField("Location Name", text: $locationName, icon: "mappin.and.ellipse")
                inputField("Latitude (optional)", text: $latitude, icon: "location")
                    .keyboardType(.decimalPad)
                inputField("Longitude (optional)", text: $longitude, icon: "location.north.line")
                    .keyboardType(.decimalPad)
            }
        }
    }

    private var createMediaCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Photos & Videos")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(mediaDrafts.count)/\(marketplaceMediaSelectionLimit)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text("Add up to 20 photos or videos. Multi-media posts show up as swipeable collections under your seller profile in Marketplace.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    PhotosPicker(
                        selection: $imageItems,
                        maxSelectionCount: marketplaceMediaSelectionLimit,
                        matching: .images
                    ) {
                        MarketplaceMediaAddCard(icon: "photo.fill", title: "Photos")
                    }
                    .buttonStyle(.plain)

                    PhotosPicker(
                        selection: $videoItems,
                        maxSelectionCount: marketplaceMediaSelectionLimit,
                        matching: .videos
                    ) {
                        MarketplaceMediaAddCard(icon: "video.fill", title: "Videos")
                    }
                    .buttonStyle(.plain)
                }

                if mediaDrafts.isEmpty {
                    Text("Add at least one photo or video.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(mediaDrafts) { draft in
                            MarketplaceDraftMediaCard(attachment: draft) {
                                removeAttachment(draft)
                            }
                        }
                    }
                }
            }
        }
    }

    private var sheetBackground: some View {
        LinearGradient(
            colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ToolbarContentBuilder
    private var createToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Close") { onClose() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            marketplaceAssistantToolbarLink
            Button(viewModel.isPosting ? "Posting..." : "Post") {
                submitCreateListing()
            }
            .disabled(!canPost)
        }
    }

    private var marketplaceAssistantToolbarLink: some View {
        NavigationLink {
            AIAssistantView(context: .marketplaceComposer)
        } label: {
            Image(systemName: "sparkles")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.blue, Color.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
        }
    }

    private func submitCreateListing() {
        Task {
            let success = await viewModel.post(
                user: user,
                title: title,
                description: description,
                category: category,
                price: Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                sellerPhone: sellerPhone,
                locationName: locationName,
                latitude: Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                longitude: Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                media: mediaDrafts
            )
            if success { onClose() }
        }
    }

    private func appendMedia(from items: [PhotosPickerItem], type: CommunityAttachmentType) async {
        guard !items.isEmpty else { return }
        let remainingSlots = max(0, marketplaceMediaSelectionLimit - mediaDrafts.count)
        guard remainingSlots > 0 else {
            viewModel.listingFormError = "You can attach up to \(marketplaceMediaSelectionLimit) photos or videos."
            return
        }

        viewModel.clearListingFormError()
        var drafts = mediaDrafts
        for item in items.prefix(remainingSlots) {
            if type == .video, let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self) {
                do {
                    let now = Int(Date().timeIntervalSince1970 * 1000)
                    let draft = try CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                        copyingFrom: movie.url,
                        logicalFileName: "marketplace_video_\(now).mp4"
                    )
                    drafts.append(draft)
                    continue
                } catch {
                    viewModel.listingFormError = AppErrorMapper.message(from: error)
                    continue
                }
            }

            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                viewModel.listingFormError =
                    "Could not load this attachment. For video, try a shorter clip if the picker keeps timing out."
                continue
            }

            let now = Int(Date().timeIntervalSince1970 * 1000)
            let name = "marketplace_\(type.rawValue)_\(now).\(type == .image ? "jpg" : "mp4")"
            if type == .image {
                drafts.append(makeMarketplaceImageAttachmentDraft(data: data, fileName: name))
            } else {
                drafts.append(
                    CommunityAttachmentDraft(
                        type: .video,
                        data: data,
                        fileName: name,
                        contentType: "video/mp4"
                    )
                )
            }
        }
        mediaDrafts = drafts
        imageItems = []
        videoItems = []
    }

    private func removeAttachment(_ attachment: CommunityAttachmentDraft) {
        cleanupTemporaryMediaDrafts([attachment])
        mediaDrafts.removeAll { $0.id == attachment.id }
    }

    private func inputField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.blue)
            TextField(title, text: text)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct MarketplaceEditSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let item: MarketplaceItemRecord
    let onClose: () -> Void

    @State private var title: String
    @State private var description: String
    @State private var category: String
    @State private var price: String
    @State private var sellerPhone: String
    @State private var locationName: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var imageItems: [PhotosPickerItem] = []
    @State private var videoItems: [PhotosPickerItem] = []
    @State private var newMediaDrafts: [CommunityAttachmentDraft] = []
    @State private var retainedExistingMedia: [MarketplaceRetainedMediaItem]

    init(user: AppSessionUser, viewModel: MarketplaceViewModel, item: MarketplaceItemRecord, onClose: @escaping () -> Void) {
        self.user = user
        self.viewModel = viewModel
        self.item = item
        self.onClose = onClose
        _title = State(initialValue: item.title ?? "")
        _description = State(initialValue: item.description ?? "")
        _category = State(initialValue: (item.category ?? "Other").isEmpty ? "Other" : (item.category ?? "Other"))
        _price = State(initialValue: String(format: "%.2f", item.price ?? 0))
        _sellerPhone = State(initialValue: item.sellerPhone ?? "")
        _locationName = State(initialValue: item.locationName ?? "")
        _latitude = State(initialValue: item.latitude.map { String($0) } ?? "")
        _longitude = State(initialValue: item.longitude.map { String($0) } ?? "")
        _retainedExistingMedia = State(
            initialValue: item.normalizedMarketplaceMedia.enumerated().map { idx, media in
                MarketplaceRetainedMediaItem(record: media, index: idx)
            }
        )
    }

    private var totalMediaCount: Int {
        retainedExistingMedia.count + newMediaDrafts.count
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        && totalMediaCount > 0
        && !viewModel.updatingItemIds.contains(item.id ?? "")
    }

    var body: some View {
        ScrollView { editSheetContent }
        .background(sheetBackground)
        .navigationTitle("Edit Listing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { editToolbarContent }
        .onChange(of: imageItems) { _, items in
            Task { await appendMedia(from: items, type: .image) }
        }
        .onChange(of: videoItems) { _, items in
            Task { await appendMedia(from: items, type: .video) }
        }
        .onAppear {
            viewModel.clearListingFormError()
        }
    }

    @ViewBuilder
    private var editSheetContent: some View {
        VStack(spacing: 16) {
            editErrorBanner
            editIntroCard
            editDetailsCard
            editLocationCard
            savedCollectionCard
            addNewMediaCard
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private var editErrorBanner: some View {
        if let err = viewModel.listingFormError, !err.isEmpty {
            Text(err)
                .font(.subheadline)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.red.opacity(0.08))
                )
        }
    }

    private var editIntroCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Edit your listing")
                    .font(.headline.weight(.semibold))
                Text("Refresh your gallery, pricing, and details so the whole seller collection stays sharp.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var editDetailsCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Item Details")
                    .font(.headline.weight(.semibold))
                inputField("Title", text: $title, icon: "tag.fill")
                TextField("Description", text: $description, axis: .vertical)
                    .lineLimit(3...6)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )

                Picker("Category", selection: $category) {
                    ForEach(viewModel.categories.filter { $0 != "All" }, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                .pickerStyle(.menu)

                inputField("Price (USD)", text: $price, icon: "dollarsign.circle.fill")
                    .keyboardType(.decimalPad)
                inputField("Seller Phone", text: $sellerPhone, icon: "phone.fill")
                    .keyboardType(.phonePad)
            }
        }
    }

    private var editLocationCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Location")
                    .font(.headline.weight(.semibold))
                inputField("Location Name", text: $locationName, icon: "mappin.and.ellipse")
                inputField("Latitude (optional)", text: $latitude, icon: "location")
                    .keyboardType(.decimalPad)
                inputField("Longitude (optional)", text: $longitude, icon: "location.north.line")
                    .keyboardType(.decimalPad)
            }
        }
    }

    private var savedCollectionCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Saved Collection")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(retainedExistingMedia.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                if retainedExistingMedia.isEmpty {
                    Text("No saved media yet. Keep at least one photo or video on the listing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(retainedExistingMedia) { media in
                            MarketplaceRemoteMediaCard(media: media.record) {
                                retainedExistingMedia.removeAll { $0.id == media.id }
                            }
                        }
                    }
                }
            }
        }
    }

    private var addNewMediaCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Add New Media")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(totalMediaCount)/\(marketplaceMediaSelectionLimit)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text("Mix photos and videos to keep this sale looking like a modern collection instead of a single flat post.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    PhotosPicker(
                        selection: $imageItems,
                        maxSelectionCount: marketplaceMediaSelectionLimit,
                        matching: .images
                    ) {
                        MarketplaceMediaAddCard(icon: "photo.fill", title: "Photos")
                    }
                    .buttonStyle(.plain)

                    PhotosPicker(
                        selection: $videoItems,
                        maxSelectionCount: marketplaceMediaSelectionLimit,
                        matching: .videos
                    ) {
                        MarketplaceMediaAddCard(icon: "video.fill", title: "Videos")
                    }
                    .buttonStyle(.plain)
                }

                if newMediaDrafts.isEmpty {
                    Text("No new media selected yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(newMediaDrafts) { draft in
                            MarketplaceDraftMediaCard(attachment: draft) {
                                removeAttachment(draft)
                            }
                        }
                    }
                }
            }
        }
    }

    private var sheetBackground: some View {
        LinearGradient(
            colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ToolbarContentBuilder
    private var editToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Close") { onClose() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            marketplaceAssistantToolbarLink
            Button(viewModel.updatingItemIds.contains(item.id ?? "") ? "Saving..." : "Save") {
                submitListingUpdate()
            }
            .disabled(!canSave)
        }
    }

    private var marketplaceAssistantToolbarLink: some View {
        NavigationLink {
            AIAssistantView(context: .marketplaceComposer)
        } label: {
            Image(systemName: "sparkles")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.blue, Color.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
        }
    }

    private func submitListingUpdate() {
        Task {
            let success = await viewModel.update(
                user: user,
                itemId: item.id ?? "",
                title: title,
                description: description,
                category: category,
                price: Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                sellerPhone: sellerPhone,
                locationName: locationName,
                latitude: Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                longitude: Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                retainedExistingMedia: retainedExistingMedia.map(\.record),
                newMedia: newMediaDrafts
            )
            if success { onClose() }
        }
    }

    private func appendMedia(from items: [PhotosPickerItem], type: CommunityAttachmentType) async {
        guard !items.isEmpty else { return }
        let remainingSlots = max(0, marketplaceMediaSelectionLimit - totalMediaCount)
        guard remainingSlots > 0 else {
            viewModel.listingFormError = "You can attach up to \(marketplaceMediaSelectionLimit) photos or videos."
            return
        }

        viewModel.clearListingFormError()
        var drafts = newMediaDrafts
        for item in items.prefix(remainingSlots) {
            if type == .video, let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self) {
                do {
                    let now = Int(Date().timeIntervalSince1970 * 1000)
                    let draft = try CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                        copyingFrom: movie.url,
                        logicalFileName: "marketplace_video_\(now).mp4"
                    )
                    drafts.append(draft)
                    continue
                } catch {
                    viewModel.listingFormError = AppErrorMapper.message(from: error)
                    continue
                }
            }

            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                viewModel.listingFormError =
                    "Could not load this attachment. For video, try a shorter clip if the picker keeps timing out."
                continue
            }

            let now = Int(Date().timeIntervalSince1970 * 1000)
            let name = "marketplace_\(type.rawValue)_\(now).\(type == .image ? "jpg" : "mp4")"
            if type == .image {
                drafts.append(makeMarketplaceImageAttachmentDraft(data: data, fileName: name))
            } else {
                drafts.append(
                    CommunityAttachmentDraft(
                        type: .video,
                        data: data,
                        fileName: name,
                        contentType: "video/mp4"
                    )
                )
            }
        }
        newMediaDrafts = drafts
        imageItems = []
        videoItems = []
    }

    private func removeAttachment(_ attachment: CommunityAttachmentDraft) {
        cleanupTemporaryMediaDrafts([attachment])
        newMediaDrafts.removeAll { $0.id == attachment.id }
    }

    private func inputField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.blue)
            TextField(title, text: text)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

private struct MarketplaceMediaAddCard: View {
    let icon: String
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 88)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct MarketplaceDraftMediaCard: View {
    let attachment: CommunityAttachmentDraft
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if attachment.type == .image, let uiImage = UIImage(data: attachment.data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .aspectRatio(4 / 5, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if attachment.type == .video {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.indigo.opacity(0.78), Color.cyan.opacity(0.55)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        VStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(.white)
                            Text(attachment.fileName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                        }
                    }
                    .aspectRatio(4 / 5, contentMode: .fit)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(attachment.fileName)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                            .padding(.horizontal, 12)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 180)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.black.opacity(0.68), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .accessibilityLabel("Remove attachment")
        }
    }
}

private struct MarketplaceRemoteMediaCard: View {
    let media: GarageSaleMediaRecord
    let onRemove: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .empty:
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 180)
                        default:
                            marketplaceRemoteFallback
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(4 / 5, contentMode: .fit)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { openURL(url) }
                } else if media.marketplaceNormalizedType == "video", let url = media.marketplaceURL {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.09, green: 0.17, blue: 0.31), Color(red: 0.15, green: 0.54, blue: 0.63)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        VStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(.white)
                            Text(media.marketplaceDisplayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                        }
                    }
                    .aspectRatio(4 / 5, contentMode: .fit)
                    .contentShape(Rectangle())
                    .onTapGesture { openURL(url) }
                } else {
                    marketplaceRemoteFallback
                }
            }

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.red.opacity(0.88), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .accessibilityLabel("Remove from listing")
        }
    }

    private var marketplaceRemoteFallback: some View {
        VStack(spacing: 12) {
            Image(systemName: media.marketplaceNormalizedType == "video" ? "video.fill" : "photo.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(media.marketplaceDisplayName)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 180)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct MarketplaceFullscreenMediaGallery: View {
    let items: [GarageSaleMediaRecord]
    let startIndex: Int
    let backTitle: String
    let onClose: () -> Void

    @State private var selection: Int
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        items: [GarageSaleMediaRecord],
        startIndex: Int,
        backTitle: String,
        onClose: @escaping () -> Void
    ) {
        self.items = items
        self.startIndex = min(max(0, startIndex), max(0, items.count - 1))
        self.backTitle = backTitle
        self.onClose = onClose
        _selection = State(initialValue: min(max(0, startIndex), max(0, items.count - 1)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if reduceMotion {
                    reduceMotionPager
                } else {
                    TabView(selection: $selection) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            galleryPage(for: item)
                                .tag(idx)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.35), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                            Text(backTitle)
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Back to \(backTitle)")
                }
                ToolbarItem(placement: .principal) {
                    if items.count > 1 {
                        Text("\(selection + 1) / \(items.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selection >= 0, selection < items.count, let url = items[selection].marketplaceURL {
                        Button {
                            openURL(url)
                        } label: {
                            Image(systemName: "safari")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .accessibilityLabel("Open in browser")
                    }
                }
            }
        }
    }

    private var reduceMotionPager: some View {
        VStack(spacing: 0) {
            galleryPage(for: items[selection])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if items.count > 1 {
                HStack(spacing: 24) {
                    Button {
                        selection = (selection - 1 + items.count) % items.count
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(items.count <= 1)
                    .accessibilityLabel("Previous item")

                    Spacer()

                    Button {
                        selection = (selection + 1) % items.count
                    } label: {
                        Label("Next", systemImage: "chevron.right")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Next item")
                }
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.55))
            }
        }
    }

    @ViewBuilder
    private func galleryPage(for media: GarageSaleMediaRecord) -> some View {
        if media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
            MarketplaceZoomableRemoteImage(url: url, accessibilityLabel: media.marketplaceDisplayName)
        } else if media.marketplaceNormalizedType == "video", let url = media.marketplaceURL {
            MarketplaceFullscreenVideoPlayer(url: url, name: media.marketplaceDisplayName)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(media.marketplaceDisplayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct MarketplaceZoomableRemoteImage: View {
    let url: URL
    let accessibilityLabel: String

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(scale)
                    .animation(.easeOut(duration: 0.2), value: scale)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint("Pinch to zoom. Double tap to reset.")
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = lastScale * value
                                scale = min(4, max(1, next))
                            }
                            .onEnded { _ in
                                lastScale = min(4, max(1, scale))
                                scale = lastScale
                            }
                    )
                    .onTapGesture(count: 2) {
                        scale = 1
                        lastScale = 1
                    }
            case .empty:
                ProgressView()
                    .tint(.white)
            default:
                VStack(spacing: 12) {
                    Image(systemName: "photo")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Could not load image")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.95))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct MarketplaceFullscreenVideoPlayer: View {
    let url: URL
    let name: String

    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let player {
                    VideoPlayer(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }

            Text(name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.48), in: Capsule(style: .continuous))
                .padding(.bottom, 24)
        }
        .onAppear {
            player = AVPlayer(url: url)
            player?.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Video: \(name)")
    }
}

private func makeMarketplaceImageAttachmentDraft(data: Data, fileName: String) -> CommunityAttachmentDraft {
    let normalizedData: Data
    if let image = UIImage(data: data),
       let jpeg = image.jpegData(compressionQuality: 0.82) {
        normalizedData = jpeg
    } else {
        normalizedData = data
    }
    return CommunityAttachmentDraft(
        type: .image,
        data: normalizedData,
        fileName: fileName,
        contentType: "image/jpeg"
    )
}

private func cleanupTemporaryMediaDrafts(_ drafts: [CommunityAttachmentDraft]) {
    for draft in drafts {
        if let temp = draft.uploadSourceFileURL {
            try? FileManager.default.removeItem(at: temp)
        }
    }
}

private final class MarketplaceLocationRequester: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var latestCoordinate: CLLocationCoordinate2D?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestLocation() {
        guard CLLocationManager.locationServicesEnabled() else { return }

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            return
        @unknown default:
            return
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        latestCoordinate = locations.last?.coordinate
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep marketplace usable even when location fails or is blocked.
        print("Marketplace location request failed: \(error.localizedDescription)")
    }
}
