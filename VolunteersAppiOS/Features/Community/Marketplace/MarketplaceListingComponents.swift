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
