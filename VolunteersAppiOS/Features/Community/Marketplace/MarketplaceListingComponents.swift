import SwiftUI

struct MarketplaceProfileGridTile: View {
    let media: GarageSaleMediaRecord
    let price: Double?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            tileContent
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let price {
                Text(MarketplaceCurrency.format(price))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.55), in: Capsule(style: .continuous))
                    .padding(6)
            }

            if media.marketplaceNormalizedType == "video" {
                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(6)
            }
        }
    }

    @ViewBuilder
    private var tileContent: some View {
        if media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .empty:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .tertiarySystemFill))
                default:
                    tileFallback(icon: "photo.fill")
                }
            }
        } else if media.marketplaceNormalizedType == "video" {
            ZStack {
                LinearGradient(
                    colors: [Color.indigo.opacity(0.82), Color.cyan.opacity(0.62)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "video.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
        } else {
            tileFallback(icon: "doc.fill")
        }
    }

    @ViewBuilder
    private func tileFallback(icon: String) -> some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            Image(systemName: icon)
                .foregroundStyle(.secondary)
        }
    }
}

struct MarketplaceCompactListingCard: View {
    let item: MarketplaceItemRecord
    let distanceText: String?
    let badge: String?

    var body: some View {
        HStack(spacing: 12) {
            listingThumbnail
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.blue))
                    }
                    if let posted = item.marketplaceRelativePostedLabel {
                        Text(posted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(item.title ?? "Untitled")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text(item.marketplaceFormattedPrice)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.blue)

                HStack(spacing: 6) {
                    Label(item.category ?? "Other", systemImage: MarketplaceCategoryStyle.iconName(for: item.category))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.indigo)
                        .lineLimit(1)
                    if let distanceText {
                        Text("• \(distanceText)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var listingThumbnail: some View {
        if let first = item.normalizedMarketplaceMedia.first,
           first.marketplaceNormalizedType == "image",
           let url = first.marketplaceURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    thumbnailFallback
                }
            }
        } else if item.normalizedMarketplaceMedia.contains(where: { $0.marketplaceNormalizedType == "video" }) {
            ZStack {
                LinearGradient(
                    colors: [Color.indigo.opacity(0.8), Color.cyan.opacity(0.6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "play.fill")
                    .foregroundStyle(.white)
            }
        } else {
            thumbnailFallback
        }
    }

    private var thumbnailFallback: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            Image(systemName: "shippingbox.fill")
                .foregroundStyle(.secondary)
        }
    }
}

struct MarketplaceSellerListingSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let listing: MarketplaceItemRecord
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onBuy: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var isOwner: Bool {
        (listing.sellerId ?? "") == user.uid
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                mediaPreview
                listingDetails
                metaSection
                actionSection
            }
            .padding(16)
        }
        .background(
            LinearGradient(
                colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.4)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle(listing.title ?? "Listing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ShareLink(item: MarketplaceShareSupport.listingMessage(for: listing)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share listing")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private var mediaPreview: some View {
        let media = listing.normalizedMarketplaceMedia
        if media.isEmpty {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
                .frame(height: 180)
                .overlay {
                    Image(systemName: "storefront")
                        .foregroundStyle(.secondary)
                }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(media.enumerated()), id: \.offset) { index, item in
                        Button {
                            onOpenGallery(media, index, listing.title ?? "Listing")
                        } label: {
                            MarketplaceProfileGridTile(media: item, price: nil)
                                .frame(width: 140, height: 140)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var listingDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(listing.marketplaceFormattedPrice)
                .font(.title2.weight(.bold))

            if let description = listing.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var metaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let location = listing.locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
                let distance = viewModel.distanceText(for: listing)
                Label(
                    distance.map { "\(location) • \($0)" } ?? location,
                    systemImage: "mappin.and.ellipse"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Label(listing.category ?? "Other", systemImage: MarketplaceCategoryStyle.iconName(for: listing.category))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                if let posted = listing.marketplaceRelativePostedLabel {
                    Label(posted, systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let mapURL = marketplaceMapURL(for: listing) {
                Link(destination: mapURL) {
                    Label("Open in Maps", systemImage: "map.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        if isOwner {
            HStack(spacing: 10) {
                Button("Edit Listing", action: onEdit)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                Button("Delete", role: .destructive, action: onDelete)
                    .buttonStyle(.bordered)
            }
        } else {
            VStack(spacing: 10) {
                Button("Buy Now", action: onBuy)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)

                Button {
                    Task { await viewModel.sendChatInvitation(user: user, item: listing) }
                } label: {
                    Label(
                        viewModel.isInvitationSent(to: listing.sellerId ?? "") ? "Sent" : "Chat Seller",
                        systemImage: viewModel.isInvitationSent(to: listing.sellerId ?? "")
                            ? "checkmark.circle.fill"
                            : "paperplane.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isInvitationSent(to: listing.sellerId ?? ""))

                if let phone = listing.sellerPhone?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !phone.isEmpty,
                   let url = URL(string: "tel://\(phone.filter { "0123456789+".contains($0) })") {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Call Seller", systemImage: "phone.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func marketplaceMapURL(for item: MarketplaceItemRecord) -> URL? {
        if let lat = item.latitude, let lng = item.longitude, !(lat == 0 && lng == 0) {
            return URL(string: "http://maps.apple.com/?ll=\(lat),\(lng)")
        }
        let location = (item.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !location.isEmpty else { return nil }
        let encoded = location.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? location
        return URL(string: "http://maps.apple.com/?q=\(encoded)")
    }
}

struct MarketplaceDiscoverGridTile: View {
    let tile: MarketplaceProfileMediaTile

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            MarketplaceProfileGridTile(media: tile.media, price: nil)

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(tile.listing.marketplaceFormattedPrice)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                Text(tile.listing.title ?? "Untitled")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                Text(tile.listing.marketplaceSellerDisplayName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}

struct MarketplaceDiscoverSkeletonGrid: View {
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
    @State private var isAnimating = false

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(0..<9, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 10, style: .continuous)))
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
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
