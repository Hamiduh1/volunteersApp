import SwiftUI

struct SponsoredGarageShopProfileView: View {
    let user: AppSessionUser
    let ownerId: String
    let shopName: String
    @ObservedObject var viewModel: SponsoredContentViewModel
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void
    let onPay: (GarageSaleRecord) -> Void

    @State private var profileSearchQuery = ""
    @State private var selectedSale: GarageSaleRecord?

    private var shopListings: [GarageSaleRecord] {
        let source = isOwnShop
            ? viewModel.garageSales
            : viewModel.visibleGarageSales(for: user.uid)
        let base = SponsoredHubSupport.listings(
            for: source,
            ownerId: ownerId,
            shopName: shopName
        )
        let query = profileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return base }
        return base.filter { sale in
            [
                sale.title ?? "",
                sale.description ?? "",
                sale.contactName ?? "",
                sale.address ?? "",
                sale.city ?? ""
            ]
            .joined(separator: " ")
            .lowercased()
            .contains(query)
        }
    }

    private var mediaTiles: [SponsoredGarageMediaTile] {
        SponsoredHubSupport.garageMediaTiles(for: shopListings)
    }

    private var isOwnShop: Bool {
        !ownerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ownerId == user.uid
    }

    private var shopIsOpen: Bool {
        viewModel.isGarageShopPubliclyOpen(ownerId: ownerId)
    }

    private var resolvedShopName: String {
        viewModel.garageShopDisplayName(ownerId: ownerId, fallback: shopName)
    }

    private var activeAreasCount: Int {
        Set(
            shopListings
                .map { [$0.city, $0.state].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ") }
                .filter { !$0.isEmpty }
        ).count
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                profileHeader
                if isOwnShop {
                    shopAvailabilityCard
                } else if !shopIsOpen {
                    shopClosedBanner
                }
                shopCommerceNote
                profileSearchField
                mediaGridSection
                listingsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(profileBackground)
        .navigationTitle(resolvedShopName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await viewModel.refresh(for: user) }
        .sheet(item: $selectedSale) { sale in
            NavigationStack {
                SponsoredGarageDetailSheet(
                    user: user,
                    viewModel: viewModel,
                    sale: sale,
                    onPay: {
                        selectedSale = nil
                        onPay(sale)
                    }
                )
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
    private var profileHeader: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.green.opacity(0.88), Color.teal.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                Text(resolvedShopName.marketplaceInitials)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 6) {
                Text(resolvedShopName)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Label(shopIsOpen ? "Open" : "Closed", systemImage: shopIsOpen ? "door.left.hand.open" : "door.left.hand.closed")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(shopIsOpen ? .green : .orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill((shopIsOpen ? Color.green : Color.orange).opacity(0.14))
                        )
                    Text(isOwnShop ? "Your garage shop" : "Garage seller")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(
                    isOwnShop ?
                        "Keep listings fresh, share pickup details, and confirm checkout when buyers are ready." :
                        "Browse the shop gallery, open a listing, and confirm details before you pay."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                statChip(value: "\(shopListings.count)", label: "Listings", tint: .green)
                statChip(value: "\(mediaTiles.count)", label: "Media", tint: .teal)
                statChip(value: "\(activeAreasCount)", label: "Areas", tint: .mint)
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

    @ViewBuilder
    private var shopAvailabilityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Shop availability")
                        .font(.subheadline.weight(.semibold))
                    Text(shopIsOpen
                         ? "Buyers can browse your listings and start checkout."
                         : "Your shop is hidden from the public garage feed while closed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if viewModel.isUpdatingGarageShopStatus {
                    ProgressView()
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { _ = await viewModel.updateGarageShopAvailability(user: user, ownerId: ownerId, isOpen: true) }
                } label: {
                    Label("Open Shop", systemImage: "door.left.hand.open")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(shopIsOpen || viewModel.isUpdatingGarageShopStatus)

                Button {
                    Task { _ = await viewModel.updateGarageShopAvailability(user: user, ownerId: ownerId, isOpen: false) }
                } label: {
                    Label("Close Shop", systemImage: "door.left.hand.closed")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .disabled(!shopIsOpen || viewModel.isUpdatingGarageShopStatus)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var shopClosedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "door.left.hand.closed")
                .foregroundStyle(.orange)
            Text("This garage shop is closed right now. You can still review listings, but checkout is paused until the seller reopens.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
    }

    @ViewBuilder
    private var shopCommerceNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.shield.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 4) {
                Text("Checkout stays listing-led")
                    .font(.subheadline.weight(.semibold))
                Text("Buyers confirm payment from each listing they open, and pickup details stay attached to that sale.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.green.opacity(0.08))
        )
    }

    @ViewBuilder
    private var profileSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search listings…", text: $profileSearchQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var mediaGridSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Shop Gallery")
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
                            onOpenGallery(tile.listingMedia, tile.mediaIndex, shopName)
                        } label: {
                            MarketplaceProfileGridTile(media: tile.media, price: nil)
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
            HStack(alignment: .firstTextBaseline) {
                Text("All Listings")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text("Tap for contact and checkout")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if shopListings.isEmpty {
                Text(profileSearchQuery.isEmpty ? "No active listings right now." : "No listings match your search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(shopListings, id: \.sponsoredStableRowId) { sale in
                        Button {
                            selectedSale = sale
                        } label: {
                            SponsoredGarageCompactCard(sale: sale, badge: nil)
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
    private func statChip(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }
}

extension GarageSaleRecord: Hashable {
    static func == (lhs: GarageSaleRecord, rhs: GarageSaleRecord) -> Bool {
        lhs.sponsoredStableRowId == rhs.sponsoredStableRowId
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(sponsoredStableRowId)
    }
}
