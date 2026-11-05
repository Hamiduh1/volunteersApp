import SwiftUI

struct SponsoredAdCompactCard: View {
    let ad: AdvertisementRecord
    let badge: String?

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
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
                    if let posted = ad.sponsoredRelativePostedLabel {
                        Text(posted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(ad.title ?? "Ad")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text("Sponsored by \(ad.sponsoredAdvertiserDisplayName)")
                    .font(.caption2)
                    .foregroundStyle(.indigo)
                    .lineLimit(1)

                Label("Campaign", systemImage: "megaphone.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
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
    private var thumbnail: some View {
        if let first = ad.normalizedSponsoredMedia.first,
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
        } else if ad.normalizedSponsoredMedia.contains(where: { $0.marketplaceNormalizedType == "video" }) {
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
            Image(systemName: "megaphone.fill")
                .foregroundStyle(.secondary)
        }
    }
}

struct SponsoredGarageCompactCard: View {
    let sale: GarageSaleRecord
    let badge: String?
    var distanceText: String? = nil
    var isSaved = false

    var body: some View {
        let timing = sale.timing()
        HStack(alignment: .top, spacing: 12) {
            GarageDateBlock(sale: sale)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(sale.garageType.tint))
                    }
                    GarageTimingBadge(timing: timing)
                    if timing == .undated, let posted = sale.sponsoredRelativePostedLabel {
                        Text(posted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if isSaved {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                            .foregroundStyle(sale.garageType.tint)
                            .accessibilityLabel("Saved")
                    }
                }

                Text(sale.title ?? "Garage sale")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(timing.isEnded ? .secondary : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Label(sale.garageType.title, systemImage: sale.garageType.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(sale.garageType.tint)

                if !sale.garageCategories.isEmpty {
                    Text(sale.garageCategories.prefix(3).map(\.title).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if sale.garageAreaLine != nil || distanceText != nil {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.and.ellipse")
                        Text([sale.garageAreaLine, distanceText].compactMap { $0 }.joined(separator: " · "))
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            thumbnail
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(timing.isLive ? Color.green.opacity(0.45) : Color.clear, lineWidth: 1.5)
        )
        .opacity(timing.isEnded ? 0.7 : 1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let cover = sale.garagePhotos.first {
            MarketplaceCoverImage(media: cover)
        } else {
            ZStack {
                sale.garageType.tint.opacity(0.14)
                Image(systemName: sale.garageType.iconName)
                    .foregroundStyle(sale.garageType.tint)
            }
        }
    }
}

/// Fixed-size sale box for 2-column grids: every tile has the same cover, line count and height.
struct GarageSaleTile: View {
    let sale: GarageSaleRecord
    var distanceText: String? = nil
    var isSaved = false

    static let coverHeight: CGFloat = 112
    static let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        let timing = sale.timing()
        VStack(alignment: .leading, spacing: 0) {
            cover
                .frame(maxWidth: .infinity)
                .frame(height: Self.coverHeight)
                .clipped()
                .overlay(alignment: .topLeading) { dateChip(timing: timing) }
                .overlay(alignment: .topTrailing) {
                    if isSaved {
                        Image(systemName: "bookmark.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(Color.black.opacity(0.45), in: Circle())
                            .padding(6)
                            .accessibilityLabel("Saved")
                    }
                }

            VStack(alignment: .leading, spacing: 5) {
                statusLine(timing: timing)
                Text(sale.title ?? "Garage sale")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(timing.isEnded ? .secondary : .primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text(detailLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(timing.isLive ? Color.green.opacity(0.55) : Color(.separator).opacity(0.4), lineWidth: timing.isLive ? 1.5 : 0.5)
        )
        .opacity(timing.isEnded ? 0.65 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var detailLine: String {
        [sale.garageType.title, sale.garageAreaLine, distanceText].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var cover: some View {
        if let photo = sale.garagePhotos.first {
            MarketplaceCoverImage(media: photo)
        } else {
            ZStack {
                LinearGradient(
                    colors: [sale.garageType.tint.opacity(0.75), sale.garageType.tint.opacity(0.4)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: sale.garageType.iconName)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }

    @ViewBuilder
    private func dateChip(timing: GarageSaleTiming) -> some View {
        if let date = sale.garageCalendarDate() {
            VStack(spacing: 0) {
                Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(timing.isEnded ? Color.secondary : sale.garageType.tint)
                Text(date.formatted(.dateTime.day()))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .frame(width: 38, height: 38)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(8)
        }
    }

    /// Always one line, so tiles without dates line up with the rest.
    @ViewBuilder
    private func statusLine(timing: GarageSaleTiming) -> some View {
        if let label = timing.shortLabel {
            HStack(spacing: 4) {
                if timing.isLive { Circle().fill(Color.green).frame(width: 6, height: 6) }
                Text(label)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(timing.isLive ? Color.green : timing.tint)
            .lineLimit(1)
        } else {
            Text(sale.sponsoredRelativePostedLabel.map { "Posted \($0)" } ?? "Garage sale")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

struct SponsoredAdDiscoverGridTile: View {
    let tile: SponsoredAdMediaTile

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
                Text(tile.ad.title ?? "Ad")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                Text(tile.ad.sponsoredAdvertiserDisplayName)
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

struct SponsoredGarageDiscoverGridTile: View {
    let tile: SponsoredGarageMediaTile

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            MarketplaceProfileGridTile(media: tile.media, price: nil)

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            if let label = tile.sale.timing().shortLabel {
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(tile.sale.timing().isLive ? Color.green : Color.black.opacity(0.55), in: Capsule())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(tile.sale.title ?? "Garage Sale")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                Text(tile.sale.sponsoredSellerDisplayName)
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

struct SponsoredDiscoverSkeletonGrid: View {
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

struct SponsoredAdDetailSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let ad: AdvertisementRecord
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var isOwner: Bool {
        (ad.ownerId ?? "") == user.uid
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                mediaSection
                VStack(alignment: .leading, spacing: 8) {
                    Text(ad.title ?? "Ad")
                        .font(.title2.weight(.bold))
                    Text("Sponsored by \(ad.sponsoredAdvertiserDisplayName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let description = ad.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                actionsSection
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
        .navigationTitle(ad.title ?? "Ad")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private var mediaSection: some View {
        let media = ad.normalizedSponsoredMedia
        if media.isEmpty {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
                .frame(height: 160)
                .overlay {
                    Image(systemName: "megaphone.fill")
                        .foregroundStyle(.secondary)
                }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(media.enumerated()), id: \.offset) { _, item in
                        MarketplaceProfileGridTile(media: item, price: nil)
                            .frame(width: 140, height: 140)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        if isOwner {
            HStack(spacing: 10) {
                Button("Edit Ad", action: onEdit)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                Button("Delete", role: .destructive, action: onDelete)
                    .buttonStyle(.bordered)
            }
        } else {
            VStack(spacing: 10) {
                if let target = ad.targetUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !target.isEmpty,
                   let url = URL(string: target) {
                    Link(destination: url) {
                        Label("Learn More", systemImage: "safari.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    Task { await viewModel.sendAdChatInvitation(user: user, ad: ad) }
                } label: {
                    Label(
                        viewModel.isInvitationSent(to: ad.ownerId ?? "") ? "Sent" : "Chat",
                        systemImage: viewModel.isInvitationSent(to: ad.ownerId ?? "") ? "checkmark.circle.fill" : "paperplane.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isInvitationSent(to: ad.ownerId ?? ""))

                if let phone = ad.ownerPhone?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !phone.isEmpty,
                   let url = URL(string: "tel://\(phone.filter { "0123456789+".contains($0) })") {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Call", systemImage: "phone.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }
}
