import SwiftUI
import FirebaseCore

struct BulletinBadge: View {
    let ad: AdvertisementRecord
    var onDark = false

    var body: some View {
        let filled = ad.isLostUrgent || ad.isResolved || ad.bulletinType == .found || ad.isFoundDocument
        Text(ad.bulletinBadgeTitle)
            .font(.caption2.weight(.heavy))
            .tracking(0.4)
            .foregroundStyle(onDark ? (ad.bulletinBoldGradient.last ?? ad.bulletinTint) : (filled ? Color.white : ad.bulletinTint))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(onDark ? Color.white : (filled ? ad.bulletinTint : ad.bulletinTint.opacity(0.14)))
            )
    }
}

/// Neighbouring cards alternate tones so each post reads as its own block.
enum BulletinCardTone {
    case bold
    case soft

    static func forPosition(_ index: Int) -> BulletinCardTone {
        index.isMultiple(of: 2) ? .bold : .soft
    }
}

struct BulletinAdCard: View {
    let ad: AdvertisementRecord
    var isOwner = false
    var tone: BulletinCardTone = .soft
    var onOpen: () -> Void = {}

    private var isBold: Bool { tone == .bold }
    private var primaryText: Color { isBold ? .white : (ad.isResolved ? .secondary : .primary) }
    private var secondaryText: Color { isBold ? .white.opacity(0.8) : .secondary }
    private var accent: Color { isBold ? .white : ad.bulletinTint }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: ad.bulletinType.iconName)
                        .font(.headline)
                        .foregroundStyle(accent)
                        .frame(width: 44, height: 44)
                        .background(
                            (isBold ? Color.white.opacity(0.18) : ad.bulletinTint.opacity(0.14)),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            BulletinBadge(ad: ad, onDark: isBold)
                            if isOwner {
                                Text("Yours")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer(minLength: 4)
                            if let posted = ad.sponsoredRelativePostedLabel {
                                Text(posted)
                                    .font(.caption)
                                    .foregroundStyle(secondaryText)
                            }
                        }
                        Text(ad.title ?? "Untitled")
                            .font(.headline)
                            .foregroundStyle(primaryText)
                            .strikethrough(ad.isResolved)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        if !ad.bulletinSnippet.isEmpty {
                            Text(ad.bulletinSnippet)
                                .font(.subheadline)
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                        }
                        if let place = ad.bulletinLocation {
                            Label(place, systemImage: "mappin.and.ellipse")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                        }
                        if let when = ad.bulletinWhenText {
                            Label(when, systemImage: ad.bulletinType == .ad ? "clock" : "calendar")
                                .font(.footnote)
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let photo = ad.bulletinPhotos.first {
                        MarketplaceCoverImage(media: photo)
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isBold ? Color.white.opacity(0.35) : Color.clear, lineWidth: 1)
                            )
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(isBold ? Color.white.opacity(0.2) : Color(.separator))
                .frame(height: 0.5)

            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(ad.bulletinContactMethods) { method in
                        Image(systemName: method.iconName)
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                            .accessibilityLabel(method.title)
                    }
                }
                Spacer(minLength: 0)
                if let label = ad.bulletinExpiryLabel {
                    let soon = (ad.bulletinDaysLeft ?? 99) <= 2
                    Text(label)
                        .font(.caption.weight(soon ? .bold : .semibold))
                        .foregroundStyle(soon ? (isBold ? Color.white : Color.orange) : secondaryText)
                        .padding(.horizontal, soon && isBold ? 8 : 0)
                        .padding(.vertical, soon && isBold ? 3 : 0)
                        .background(Capsule().fill(soon && isBold ? Color.white.opacity(0.25) : Color.clear))
                }
                ShareLink(item: ad.bulletinShareText) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(width: 32, height: 28)
                }
                .accessibilityLabel("Share")
            }
        }
        .padding(14)
        .background { cardBackground }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(borderColor, lineWidth: ad.isLostUrgent ? 1.5 : 1)
        }
        .shadow(color: isBold ? (ad.bulletinBoldGradient.last ?? ad.bulletinTint).opacity(0.3) : .clear, radius: 10, y: 5)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if isBold {
            shape.fill(
                LinearGradient(
                    colors: ad.bulletinBoldGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        } else {
            shape
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay(shape.fill(ad.bulletinTint.opacity(0.07)))
        }
    }

    private var borderColor: Color {
        if ad.isLostUrgent { return isBold ? Color.white.opacity(0.5) : Color.red.opacity(0.45) }
        return isBold ? Color.white.opacity(0.12) : ad.bulletinTint.opacity(0.22)
    }
}

struct BulletinBoardList: View {
    let ads: [AdvertisementRecord]
    let viewerId: String
    let isLoading: Bool
    let onOpen: (AdvertisementRecord) -> Void
    let onPost: () -> Void

    @State private var filter: BulletinAdType?

    private struct BoardSection: Identifiable {
        let id: String
        let title: String
        let items: [AdvertisementRecord]
    }

    private var filtered: [AdvertisementRecord] {
        guard let filter else { return ads }
        return ads.filter { $0.bulletinType == filter }
    }

    private var sections: [BoardSection] {
        let calendar = Calendar.current
        let now = Date()
        var urgent: [AdvertisementRecord] = []
        var today: [AdvertisementRecord] = []
        var week: [AdvertisementRecord] = []
        var earlier: [AdvertisementRecord] = []
        var resolved: [AdvertisementRecord] = []
        let sorted = filtered.sorted {
            ($0.timestamp?.dateValue() ?? .distantPast) > ($1.timestamp?.dateValue() ?? .distantPast)
        }
        for ad in sorted {
            let posted = ad.timestamp?.dateValue() ?? now
            if ad.isResolved {
                resolved.append(ad)
            } else if ad.isLostUrgent, now.timeIntervalSince(posted) < 72 * 3600 {
                urgent.append(ad)
            } else if calendar.isDateInToday(posted) {
                today.append(ad)
            } else if now.timeIntervalSince(posted) < 7 * 86_400 {
                week.append(ad)
            } else {
                earlier.append(ad)
            }
        }
        return [
            BoardSection(id: "urgent", title: "Urgent · lost recently", items: urgent),
            BoardSection(id: "today", title: "Today", items: today),
            BoardSection(id: "week", title: "This week", items: week),
            BoardSection(id: "earlier", title: "Earlier", items: earlier),
            BoardSection(id: "resolved", title: "Resolved", items: resolved)
        ].filter { !$0.items.isEmpty }
    }

    /// Position across all sections, so tones keep alternating over section breaks.
    private var cardPositions: [String: Int] {
        var positions: [String: Int] = [:]
        for (index, ad) in sections.flatMap(\.items).enumerated() {
            positions[ad.sponsoredStableRowId] = index
        }
        return positions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            filterChips

            if isLoading && ads.isEmpty {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                        .frame(height: 120)
                        .redacted(reason: .placeholder)
                }
            } else if sections.isEmpty {
                ContentUnavailableView {
                    Label(filter.map { "No \($0.title.lowercased()) posts" } ?? "The board is empty",
                          systemImage: filter?.iconName ?? "list.bullet.rectangle")
                } description: {
                    Text("Lost something, found something or have news for your area? Post it here for free.")
                } actions: {
                    Button("Post an ad", action: onPost)
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 12)
            } else {
                let positions = cardPositions
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(section.id == "urgent" ? Color.red : Color.secondary)
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.items, id: \.sponsoredStableRowId) { ad in
                            BulletinAdCard(
                                ad: ad,
                                isOwner: ad.ownerId == viewerId,
                                tone: .forPosition(positions[ad.sponsoredStableRowId] ?? 0)
                            ) { onOpen(ad) }
                        }
                    }
                }
            }
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", icon: nil, tint: .primary, count: ads.count, selected: filter == nil) { filter = nil }
                ForEach(BulletinAdType.allCases) { type in
                    chip(
                        title: type.title,
                        icon: type.iconName,
                        tint: type.tint,
                        count: ads.filter { $0.bulletinType == type }.count,
                        selected: filter == type
                    ) { filter = filter == type ? nil : type }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(
        title: String,
        icon: String?,
        tint: Color,
        count: Int,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.caption)
                }
                Text(title)
                if count > 0 {
                    Text("\(count)").opacity(selected ? 0.85 : 0.6)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? (icon == nil ? Color(.systemBackground) : Color.white) : tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(selected ? (icon == nil ? Color.primary : tint) : Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
