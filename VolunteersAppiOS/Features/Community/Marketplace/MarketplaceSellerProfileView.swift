import SwiftUI

struct MarketplaceSellerProfileView: View {
    let user: AppSessionUser
    let sellerId: String
    let sellerName: String
    @ObservedObject var viewModel: MarketplaceViewModel
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void
    let onEditListing: (MarketplaceItemRecord) -> Void

    @State private var profileSearchQuery = ""
    @State private var profileSortOption: MarketplaceSortOption = .newest
    @State private var selectedListing: MarketplaceItemRecord?
    @State private var pendingBuyItem: MarketplaceItemRecord?
    @State private var pendingDeleteItem: MarketplaceItemRecord?
    @Environment(\.openURL) private var openURL

    private var baseSellerListings: [MarketplaceItemRecord] {
        let source = isOwnShop
            ? viewModel.items
            : viewModel.itemsVisibleTo(viewerId: user.uid)
        return MarketplaceSellerProfileSupport.listings(
            from: source,
            sellerId: sellerId,
            sellerName: sellerName
        )
    }

    private var sellerListings: [MarketplaceItemRecord] {
        let location = viewModel.currentUserLocation.map { (latitude: $0.0, longitude: $0.1) }
        return MarketplaceSellerProfileSupport.sortedListings(
            baseSellerListings,
            sort: profileSortOption,
            query: profileSearchQuery,
            userLocation: location
        )
    }

    private var mediaTiles: [MarketplaceProfileMediaTile] {
        MarketplaceSellerProfileSupport.mediaTiles(for: sellerListings)
    }

    private var isOwnShop: Bool {
        !sellerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sellerId == user.uid
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                profileHeader
                profileControls
                mediaGridSection
                listingsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(profileBackground)
        .navigationTitle(sellerName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await viewModel.refresh(user: user)
        }
        .sheet(item: $selectedListing) { listing in
            NavigationStack {
                MarketplaceSellerListingSheet(
                    user: user,
                    viewModel: viewModel,
                    listing: listing,
                    onOpenGallery: onOpenGallery,
                    onEdit: {
                        selectedListing = nil
                        onEditListing(listing)
                    },
                    onDelete: { pendingDeleteItem = listing; selectedListing = nil },
                    onBuy: { pendingBuyItem = listing; selectedListing = nil }
                )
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
                Text("You're about to buy \"\(item.title ?? "this item")\" for \(item.marketplaceFormattedPrice). Card acceptance is confirmed securely by Stripe at checkout.\(viewModel.hasVerifiedMobileMoneyCheckoutMethod ? " A verified mobile money method is also available for your eligible collection country." : "")")
            }
        }
    }

    private var profileBackground: some View {
        LinearGradient(
            colors: [
                Color(.systemGroupedBackground),
                Color(.secondarySystemGroupedBackground).opacity(0.45)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var profileControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search in these posts…", text: $profileSearchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                Menu {
                    ForEach(MarketplaceSortOption.allCases) { option in
                        Button {
                            profileSortOption = option
                        } label: {
                            Label(option.title, systemImage: option.iconName)
                        }
                    }
                } label: {
                    Label(profileSortOption.shortTitle, systemImage: profileSortOption.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.blue.opacity(0.10)))
                }

                if !profileSearchQuery.isEmpty || profileSortOption != .newest {
                    Button {
                        profileSearchQuery = ""
                        profileSortOption = .newest
                    } label: {
                        Text("Reset")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var profileHeader: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.88), Color.cyan.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                Text(sellerName.marketplaceInitials)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 6) {
                Text(sellerName)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(isOwnShop ? "Your marketplace posts" : "Marketplace seller")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                profileStatChip(value: "\(sellerListings.count)", label: "Posts", tint: .blue)
                profileStatChip(value: "\(mediaTiles.count)", label: "Photos", tint: .cyan)
                profileStatChip(value: categoriesCount, label: "Categories", tint: .indigo)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    private var categoriesCount: String {
        let count = Set(
            sellerListings.compactMap {
                ($0.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        ).count
        return "\(count)"
    }

    @ViewBuilder
    private var mediaGridSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Post Gallery")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(mediaTiles.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text("Tap any tile for full-screen photos and videos.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if mediaTiles.isEmpty {
                Text(profileSearchQuery.isEmpty ? "No media posted yet." : "No listings match your search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 6) {
                    ForEach(mediaTiles) { tile in
                        Button {
                            onOpenGallery(tile.listingMedia, tile.mediaIndex, sellerName)
                        } label: {
                            MarketplaceProfileGridTile(media: tile.media, price: tile.listing.price)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var listingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("All Posts")
                .font(.headline.weight(.semibold))

            if sellerListings.isEmpty {
                Text(profileSearchQuery.isEmpty ? "This seller has no active posts right now." : "No posts match your search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(sellerListings, id: \.marketplaceStableRowId) { listing in
                        Button {
                            selectedListing = listing
                        } label: {
                            MarketplaceCompactListingCard(
                                item: listing,
                                distanceText: viewModel.distanceText(for: listing),
                                badge: nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func profileStatChip(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }
}

extension MarketplaceItemRecord: Hashable {
    static func == (lhs: MarketplaceItemRecord, rhs: MarketplaceItemRecord) -> Bool {
        lhs.marketplaceStableRowId == rhs.marketplaceStableRowId
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(marketplaceStableRowId)
    }
}
