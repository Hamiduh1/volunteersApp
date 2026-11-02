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
