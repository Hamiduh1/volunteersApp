import SwiftUI
import FirebaseCore

struct BulletinBadge: View {
    let ad: AdvertisementRecord

    var body: some View {
        let filled = ad.isLostUrgent || ad.isResolved || ad.bulletinType == .found || ad.isFoundDocument
        Text(ad.bulletinBadgeTitle)
            .font(.caption2.weight(.heavy))
            .tracking(0.4)
            .foregroundStyle(filled ? Color.white : ad.bulletinTint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(filled ? ad.bulletinTint : ad.bulletinTint.opacity(0.14))
            )
    }
}

struct BulletinAdCard: View {
    let ad: AdvertisementRecord
    var isOwner = false
    var onOpen: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: ad.bulletinType.iconName)
                        .font(.headline)
                        .foregroundStyle(ad.bulletinTint)
                        .frame(width: 44, height: 44)
                        .background(ad.bulletinTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            BulletinBadge(ad: ad)
                            if isOwner {
                                Text("Yours")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if let posted = ad.sponsoredRelativePostedLabel {
                                Text(posted)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(ad.title ?? "Untitled")
                            .font(.headline)
                            .foregroundStyle(ad.isResolved ? .secondary : .primary)
                            .strikethrough(ad.isResolved)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        if !ad.bulletinSnippet.isEmpty {
                            Text(ad.bulletinSnippet)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let place = ad.bulletinLocation {
                            Label(place, systemImage: "mappin.and.ellipse")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        if let when = ad.bulletinWhenText {
                            Label(when, systemImage: ad.bulletinType == .ad ? "clock" : "calendar")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let photo = ad.bulletinPhotos.first {
                        MarketplaceCoverImage(media: photo)
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()

            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(ad.bulletinContactMethods) { method in
                        Image(systemName: method.iconName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(method.title)
                    }
                }
                Spacer(minLength: 0)
                if let label = ad.bulletinExpiryLabel {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle((ad.bulletinDaysLeft ?? 99) <= 2 ? Color.orange : Color.secondary)
                }
                ShareLink(item: ad.bulletinShareText) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 32, height: 28)
                }
                .accessibilityLabel("Share")
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            if ad.isLostUrgent {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.red.opacity(0.35), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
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
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(section.id == "urgent" ? Color.red : Color.secondary)
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.items, id: \.sponsoredStableRowId) { ad in
                            BulletinAdCard(ad: ad, isOwner: ad.ownerId == viewerId) { onOpen(ad) }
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
