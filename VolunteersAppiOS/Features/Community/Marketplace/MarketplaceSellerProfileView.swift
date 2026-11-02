import SwiftUI

struct MarketplaceSellerProfileView: View {
    let user: AppSessionUser
    let sellerId: String
    let sellerName: String
    @ObservedObject var viewModel: MarketplaceViewModel
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void

    @State private var profileSearchQuery = ""
    @State private var profileSortOption: MarketplaceSortOption = .newest
    @State private var selectedListing: MarketplaceItemRecord?

    private var isOwnShop: Bool {
        !sellerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sellerId == user.uid
    }

    private var sellerSummary: MarketplaceSellerSummary? {
        viewModel.sellerSummaries[sellerId]
    }

    /// The profile name wins over the copy stored on listings, which the seller's device wrote.
    private var displayName: String {
        let profileName = (sellerSummary?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return profileName.isEmpty ? sellerName : profileName
    }

    private var baseSellerListings: [MarketplaceItemRecord] {
        let source = isOwnShop ? viewModel.items : viewModel.itemsVisibleTo(viewerId: user.uid)
        return MarketplaceSellerProfileSupport.listings(from: source, sellerId: sellerId, sellerName: sellerName)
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

    private var cleanQuery: String {
        profileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if baseSellerListings.count > 3 {
                    searchRow
                }
                listingsGrid
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(isOwnShop ? "My listings" : displayName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await viewModel.refresh(user: user)
        }
        .task {
            await viewModel.loadSellerSummary(for: sellerId)
        }
        .navigationDestination(item: $selectedListing) { listing in
            MarketplaceListingDetailView(user: user, viewModel: viewModel, listing: listing, onOpenGallery: onOpenGallery)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ChatAvatarView(name: displayName, urlString: sellerSummary?.photoUrl, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(isOwnShop ? "\(displayName) (you)" : displayName)
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        let count = baseSellerListings.count
        if isOwnShop {
            parts.append("\(count) of \(MarketplaceViewModel.maxActivePostsPerSeller) listings live")
        } else {
            parts.append(count == 1 ? "1 listing" : "\(count) listings")
        }
        if let since = sellerSummary?.memberSince {
            parts.append("Member since \(since.formatted(.dateTime.month(.abbreviated).year()))")
        }
        return parts.joined(separator: " · ")
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(isOwnShop ? "Search your listings" : "Search this shop", text: $profileSearchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !cleanQuery.isEmpty {
                    Button {
                        profileSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Menu {
                Picker("Sort", selection: $profileSortOption) {
                    ForEach(MarketplaceSortOption.allCases) { option in
                        Label(option.title, systemImage: option.iconName).tag(option)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(profileSortOption == .newest ? Color.primary : ChatPalette.brand)
                    .frame(width: 42, height: 42)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .accessibilityLabel("Sort: \(profileSortOption.title)")
        }
    }

    @ViewBuilder
    private var listingsGrid: some View {
        if sellerListings.isEmpty {
            if cleanQuery.isEmpty {
                ContentUnavailableView(
                    isOwnShop ? "No live listings" : "Nothing for sale right now",
                    systemImage: "storefront",
                    description: Text(isOwnShop ? "Tap Sell on the Marketplace to list something." : "Check back later.")
                )
                .padding(.top, 24)
            } else {
                ContentUnavailableView.search(text: cleanQuery)
                    .padding(.top, 24)
            }
        } else {
            MarketplaceMasonryGrid(items: sellerListings) { item, _ in
                MarketplaceFeedCard(
                    item: item,
                    isSaved: viewModel.isSaved(item),
                    distanceText: viewModel.distanceText(for: item),
                    onOpen: { selectedListing = item },
                    onToggleSave: { Task { await viewModel.toggleSave(item) } }
                )
            }
        }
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
