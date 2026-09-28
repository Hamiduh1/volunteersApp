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

    private var locationLabel: String? {
        let parts = [sale.city, sale.state]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private var mediaCountLabel: String {
        let count = sale.normalizedSponsoredMedia.count
        return "\(count) \(count == 1 ? "item" : "items")"
    }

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
                            .background(Capsule().fill(Color.green))
                    }
                    if let posted = sale.sponsoredRelativePostedLabel {
                        Text(posted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(sale.title ?? "Garage Sale")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text(sale.sponsoredSellerDisplayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Label("Garage sale", systemImage: "storefront.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                    Label(mediaCountLabel, systemImage: "square.grid.2x2.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.teal)
                }

                if let locationLabel {
                    Label(locationLabel, systemImage: "mappin.and.ellipse")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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
    private var thumbnail: some View {
        if let first = sale.normalizedSponsoredMedia.first,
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
        } else if sale.normalizedSponsoredMedia.contains(where: { $0.marketplaceNormalizedType == "video" }) {
            ZStack {
                LinearGradient(
                    colors: [Color.green.opacity(0.75), Color.teal.opacity(0.6)],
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
            Image(systemName: "storefront.fill")
                .foregroundStyle(.secondary)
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

struct SponsoredGarageDetailSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let sale: GarageSaleRecord
    let onPay: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var isOwner: Bool {
        let sellerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !sellerId.isEmpty && sellerId == user.uid
    }

    private var shopIsOpen: Bool {
        let sellerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return viewModel.isGarageShopPubliclyOpen(ownerId: sellerId)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                mediaSection
                VStack(alignment: .leading, spacing: 8) {
                    Text(sale.title ?? "Garage Sale")
                        .font(.title2.weight(.bold))
                    Text("Listed by \(sale.sponsoredSellerDisplayName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let description = sale.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                contactSection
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
        .navigationTitle(sale.title ?? "Garage Sale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private var mediaSection: some View {
        let media = sale.normalizedSponsoredMedia
        if media.isEmpty {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
                .frame(height: 160)
                .overlay {
                    Image(systemName: "storefront.fill")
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
    private var contactSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Pickup & contact", systemImage: "person.crop.circle.badge.checkmark")
                .font(.subheadline.weight(.semibold))
            if !sale.sponsoredAddressLine.isEmpty {
                Label(sale.sponsoredAddressLine, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let email = sale.contactEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                Label(email, systemImage: "envelope.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let mapURL = sale.sponsoredMapURL {
                Link(destination: mapURL) {
                    Label("Open in Maps", systemImage: "map.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.green)
                Text("Contact the seller first, then confirm payment from this listing when you are ready.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.green.opacity(0.08))
            )

            Button {
                Task { await viewModel.sendGarageSaleChatInvitation(user: user, sale: sale) }
            } label: {
                Label(
                    viewModel.isInvitationSent(to: sale.ownerId ?? "") ? "Sent" : "Chat Seller",
                    systemImage: viewModel.isInvitationSent(to: sale.ownerId ?? "") ? "checkmark.circle.fill" : "paperplane.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isInvitationSent(to: sale.ownerId ?? ""))

            if let phone = sale.contactPhone?.trimmingCharacters(in: .whitespacesAndNewlines),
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

            if isOwner {
                Text("Buyers pay from their account using Pay on your listing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !shopIsOpen {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Shop closed", systemImage: "door.left.hand.closed")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Checkout is paused while this seller has their garage shop closed. You can still chat or call to coordinate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
            } else {
                Button("Pay Total Sales", action: onPay)
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}
