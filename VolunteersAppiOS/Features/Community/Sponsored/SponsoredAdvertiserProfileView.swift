import SwiftUI

struct SponsoredAdvertiserProfileView: View {
    let user: AppSessionUser
    let ownerId: String
    let advertiserName: String
    @ObservedObject var viewModel: SponsoredContentViewModel
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void
    let onEditAd: (AdvertisementRecord) -> Void
    let onDeleteAd: (AdvertisementRecord) -> Void

    @State private var profileSearchQuery = ""
    @State private var selectedAd: AdvertisementRecord?

    private var advertiserAds: [AdvertisementRecord] {
        let source = isOwnProfile
            ? viewModel.advertisements
            : viewModel.visibleAdvertisements(for: user.uid)
        let base = SponsoredHubSupport.listings(
            for: source,
            ownerId: ownerId,
            advertiserName: advertiserName
        )
        let query = profileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return base }
        return base.filter { ad in
            [
                ad.title ?? "",
                ad.description ?? "",
                ad.sponsor ?? "",
                ad.targetUrl ?? ""
            ]
            .joined(separator: " ")
            .lowercased()
            .contains(query)
        }
    }

    private var mediaTiles: [SponsoredAdMediaTile] {
        SponsoredHubSupport.adMediaTiles(for: advertiserAds)
    }

    private var isOwnProfile: Bool {
        !ownerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ownerId == user.uid
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                profileHeader
                profileSearchField
                mediaGridSection
                listingsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(profileBackground)
        .navigationTitle(advertiserName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await viewModel.refresh(for: user) }
        .sheet(item: $selectedAd) { ad in
            NavigationStack {
                SponsoredAdDetailSheet(
                    user: user,
                    viewModel: viewModel,
                    ad: ad,
                    onEdit: {
                        selectedAd = nil
                        onEditAd(ad)
                    },
                    onDelete: {
                        selectedAd = nil
                        onDeleteAd(ad)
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
                            colors: [Color.blue.opacity(0.88), Color.cyan.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                Text(advertiserName.marketplaceInitials)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 6) {
                Text(advertiserName)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(isOwnProfile ? "Your sponsored campaigns" : "Advertiser")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                statChip(value: "\(advertiserAds.count)", label: "Ads", tint: .blue)
                statChip(value: "\(mediaTiles.count)", label: "Media", tint: .cyan)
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
    private var profileSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search campaigns…", text: $profileSearchQuery)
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
                Text("Campaign Gallery")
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
                Text(profileSearchQuery.isEmpty ? "No media posted yet." : "No campaigns match your search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 6) {
                    ForEach(mediaTiles) { tile in
                        Button {
                            onOpenGallery(tile.listingMedia, tile.mediaIndex, advertiserName)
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
            Text("All Campaigns")
                .font(.headline.weight(.semibold))

            if advertiserAds.isEmpty {
                Text(profileSearchQuery.isEmpty ? "No active campaigns right now." : "No campaigns match your search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(advertiserAds, id: \.sponsoredStableRowId) { ad in
                        Button {
                            selectedAd = ad
                        } label: {
                            SponsoredAdCompactCard(ad: ad, badge: nil)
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

extension AdvertisementRecord: Hashable {
    static func == (lhs: AdvertisementRecord, rhs: AdvertisementRecord) -> Bool {
        lhs.sponsoredStableRowId == rhs.sponsoredStableRowId
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(sponsoredStableRowId)
    }
}
