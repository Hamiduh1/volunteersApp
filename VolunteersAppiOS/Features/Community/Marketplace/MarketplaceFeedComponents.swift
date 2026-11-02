import SwiftUI

/// Two-column masonry: each card goes into the shorter column. Photo heights vary by a stable
/// per-listing ratio so the layout doesn't jump while images load.
struct MarketplaceMasonryGrid<Card: View>: View {
    let items: [MarketplaceItemRecord]
    var spacing: CGFloat = 10
    @ViewBuilder let card: (MarketplaceItemRecord, CGFloat) -> Card

    private var columns: [[MarketplaceItemRecord]] {
        var left: [MarketplaceItemRecord] = []
        var right: [MarketplaceItemRecord] = []
        var leftHeight: CGFloat = 0
        var rightHeight: CGFloat = 0
        for item in items {
            let height = MarketplaceFeedCard.photoAspect(for: item) + 0.35
            if leftHeight <= rightHeight {
                left.append(item)
                leftHeight += height
            } else {
                right.append(item)
                rightHeight += height
            }
        }
        return [left, right]
    }

    var body: some View {
        let split = columns
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<2, id: \.self) { index in
                LazyVStack(spacing: spacing) {
                    ForEach(split[index], id: \.marketplaceStableRowId) { item in
                        card(item, MarketplaceFeedCard.photoAspect(for: item))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
    }
}

struct MarketplaceFeedCard: View {
    let item: MarketplaceItemRecord
    let isSaved: Bool
    let distanceText: String?
    let onOpen: () -> Void
    let onToggleSave: () -> Void

    private static let aspectChoices: [CGFloat] = [1.0, 1.3, 1.15, 0.85, 1.4]

    /// Height-to-width ratio for the photo, stable across launches for the same listing.
    static func photoAspect(for item: MarketplaceItemRecord) -> CGFloat {
        let seed = item.marketplaceStableRowId.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return aspectChoices[seed % aspectChoices.count]
    }

    private var metaLine: String {
        var parts: [String] = []
        if let condition = item.marketplaceCondition { parts.append(condition.title) }
        if let distanceText {
            parts.append(distanceText)
        } else if let location = item.locationName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !location.isEmpty, location.caseInsensitiveCompare("Global") != .orderedSame {
            parts.append(location)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) { cardContent }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "\(item.title ?? "Listing"), \(item.marketplaceFormattedPrice)\(metaLine.isEmpty ? "" : ", \(metaLine)")"
                )

            MarketplaceSaveButton(isSaved: isSaved, action: onToggleSave)
                .padding(6)
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            photo
                .overlay(alignment: .bottomLeading) {
                    Text(item.marketplaceFormattedPrice)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.62), in: Capsule(style: .continuous))
                        .padding(8)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title ?? "Untitled")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !metaLine.isEmpty {
                    Text(metaLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }

    private var photo: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(1 / Self.photoAspect(for: item), contentMode: .fit)
            .overlay {
                MarketplaceCoverImage(media: item.marketplaceCoverMedia)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct MarketplaceSaveButton: View {
    let isSaved: Bool
    var onPhoto = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isSaved ? "heart.fill" : "heart")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSaved ? Color.pink : (onPhoto ? Color.white : Color.primary))
                .frame(width: 32, height: 32)
                .background(onPhoto ? AnyShapeStyle(.black.opacity(0.32)) : AnyShapeStyle(.clear), in: Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSaved)
        .accessibilityLabel(isSaved ? "Remove from saved" : "Save")
    }
}

struct MarketplaceCoverImage: View {
    let media: GarageSaleMediaRecord?

    var body: some View {
        if let media, media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
            AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    placeholder(icon: "photo")
                default:
                    Color.clear
                }
            }
        } else if media?.marketplaceNormalizedType == "video" {
            ZStack {
                LinearGradient(
                    colors: [Color.indigo.opacity(0.8), Color.cyan.opacity(0.6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "play.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
            }
        } else {
            placeholder(icon: "shippingbox")
        }
    }

    private func placeholder(icon: String) -> some View {
        Image(systemName: icon)
            .font(.title3)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MarketplaceCategoryChips: View {
    let categories: [String]
    @Binding var selection: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.self) { category in
                    let isSelected = category == selection
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selection = category }
                    } label: {
                        Text(category)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.primary : Color(.secondarySystemGroupedBackground))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct MarketplaceStatusToast: ViewModifier {
    @ObservedObject var viewModel: MarketplaceViewModel
    var bottomPadding: CGFloat = 16
    @State private var dismissTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message = viewModel.statusMessage, !message.isEmpty {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(3)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule(style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                        .padding(.horizontal, 24)
                        .padding(.bottom, bottomPadding)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { viewModel.statusMessage = nil }
                }
            }
            .animation(.snappy(duration: 0.25), value: viewModel.statusMessage)
            .onChange(of: viewModel.statusMessage) { _, message in
                dismissTask?.cancel()
                guard let message, !message.isEmpty else { return }
                dismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled, viewModel.statusMessage == message else { return }
                    viewModel.statusMessage = nil
                }
            }
            .onDisappear { dismissTask?.cancel() }
    }
}

struct MarketplaceFeedSkeleton: View {
    @State private var isPulsing = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(0..<2, id: \.self) { column in
                VStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(.tertiarySystemFill))
                                .aspectRatio((column + row).isMultiple(of: 2) ? 0.8 : 1.0, contentMode: .fit)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color(.tertiarySystemFill))
                                .frame(height: 10)
                                .padding(.trailing, 30)
                        }
                    }
                }
            }
        }
        .opacity(isPulsing ? 0.5 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: isPulsing)
        .onAppear { isPulsing = true }
        .accessibilityHidden(true)
    }
}
