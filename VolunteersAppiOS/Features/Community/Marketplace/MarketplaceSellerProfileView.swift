import FirebaseCore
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
    @State private var shopTab: ShopTab = .live

    private enum ShopTab: String, CaseIterable, Identifiable {
        case live = "Live"
        case sold = "Sold"
        case purchases = "Purchases"
        var id: String { rawValue }
    }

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
                if isOwnShop {
                    Picker("Show", selection: $shopTab) {
                        ForEach(ShopTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                switch shopTab {
                case .live:
                    if baseSellerListings.count > 3 {
                        searchRow
                    }
                    if isOwnShop, !baseSellerListings.isEmpty {
                        Label(MarketplaceExpiryText.policy, systemImage: "hourglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    listingsGrid
                case .sold:
                    historyList(
                        viewModel.sales,
                        emptyTitle: "No sales yet",
                        emptyDetail: "Items you sell show up here.",
                        dateLabel: "Sold"
                    )
                case .purchases:
                    historyList(
                        viewModel.purchases,
                        emptyTitle: "No purchases yet",
                        emptyDetail: "Items you buy show up here, so you can message the seller about pickup.",
                        dateLabel: "Bought"
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(isOwnShop ? "My listings" : displayName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            switch shopTab {
            case .live: await viewModel.refresh(user: user)
            case .sold: await viewModel.loadSales(user: user)
            case .purchases: await viewModel.loadPurchases(user: user)
            }
        }
        .task {
            await viewModel.loadSellerSummary(for: sellerId)
        }
        .task(id: shopTab) {
            switch shopTab {
            case .live: break
            case .sold: if viewModel.sales == nil { await viewModel.loadSales(user: user) }
            case .purchases: if viewModel.purchases == nil { await viewModel.loadPurchases(user: user) }
            }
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

extension MarketplaceSellerProfileView {
    @ViewBuilder
    private func historyList(
        _ records: [MarketplaceItemRecord]?,
        emptyTitle: String,
        emptyDetail: String,
        dateLabel: String
    ) -> some View {
        if let records {
            if records.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "bag", description: Text(emptyDetail))
                    .padding(.top, 24)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(records, id: \.marketplaceStableRowId) { record in
                        Button {
                            selectedListing = record
                        } label: {
                            MarketplaceHistoryRow(item: record, dateLabel: dateLabel)
                        }
                        .buttonStyle(.plain)
                        if record.marketplaceStableRowId != records.last?.marketplaceStableRowId {
                            Divider().padding(.leading, 78)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }
}

private struct MarketplaceHistoryRow: View {
    let item: MarketplaceItemRecord
    let dateLabel: String

    var body: some View {
        HStack(spacing: 12) {
            Color(.tertiarySystemFill)
                .overlay { MarketplaceCoverImage(media: item.marketplaceCoverMedia) }
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title ?? "Untitled")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(item.marketplaceFormattedPrice)
                .font(.subheadline.weight(.bold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        guard let date = item.soldAt?.dateValue() else { return dateLabel }
        return "\(dateLabel) \(date.formatted(date: .abbreviated, time: .omitted))"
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
