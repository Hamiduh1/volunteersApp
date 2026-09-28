import Foundation
import Combine
import SwiftUI
import PhotosUI
import UIKit
import CoreLocation
import FirebaseCore

struct MarketplaceView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = MarketplaceViewModel()
    @StateObject private var locationRequester = MarketplaceLocationRequester()
    @State private var showCreateSheet = false
    @State private var editingItem: MarketplaceItemRecord?
    @State private var pendingDeleteItem: MarketplaceItemRecord?
    @State private var pendingBuyItem: MarketplaceItemRecord?
    @State private var expandedItemIds: Set<String> = []
    @State private var hasRequestedLocation = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                listingsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 82)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Marketplace")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AIAssistantView()
                } label: {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                .accessibilityLabel("AI Assistant")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                showCreateSheet = true
            } label: {
                Label("Create Listing", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .background(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.blue, Color.cyan],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
            }
            .padding(.trailing, 16)
            .padding(.bottom, 20)
        }
        .sheet(isPresented: $showCreateSheet) {
            NavigationStack {
                MarketplaceCreateSheet(user: user, viewModel: viewModel) {
                    showCreateSheet = false
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { editingItem != nil },
            set: { if !$0 { editingItem = nil } }
        )) {
            if let item = editingItem {
                NavigationStack {
                    MarketplaceEditSheet(user: user, viewModel: viewModel, item: item) {
                        editingItem = nil
                    }
                }
            }
        }
        .confirmationDialog("Delete Item", isPresented: Binding(
            get: { pendingDeleteItem != nil },
            set: { if !$0 { pendingDeleteItem = nil } }
        ), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let itemId = pendingDeleteItem?.id, !itemId.isEmpty else {
                    pendingDeleteItem = nil
                    return
                }
                Task {
                    await viewModel.delete(itemId: itemId)
                    pendingDeleteItem = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingDeleteItem = nil }
        }
        .alert("Confirm Purchase", isPresented: Binding(
            get: { pendingBuyItem != nil },
            set: { if !$0 { pendingBuyItem = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingBuyItem = nil }
            Button("Confirm") {
                guard let item = pendingBuyItem else { return }
                Task {
                    await viewModel.buy(user: user, item: item)
                    pendingBuyItem = nil
                }
            }
        } message: {
            if let item = pendingBuyItem {
                let price = item.price ?? 0
                let fee = price * 0.02
                let sellerNet = max(0, price - fee)
                Text("""
                You're about to buy "\(item.title ?? "this item")".
                Item price: \(currency(price))
                Platform fee (2%): \(currency(fee))
                Seller receives: \(currency(sellerNet))
                """)
            } else {
                Text("You're about to buy this item.")
            }
        }
        .task {
            await viewModel.refresh(user: user)
            if !hasRequestedLocation {
                hasRequestedLocation = true
                locationRequester.requestLocation()
            }
        }
        .refreshable { await viewModel.refresh(user: user) }
        .onReceive(locationRequester.$latestCoordinate) { coordinate in
            guard let coordinate else { return }
            viewModel.updateCurrentUserLocation(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 14) {
                Text("Marketplace Exchange")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Buy and sell with your community")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Find trusted listings, connect with sellers, and close deals quickly.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    metricPill(
                        title: "Total",
                        value: "\(viewModel.items.count)",
                        icon: "shippingbox.fill"
                    )
                    metricPill(
                        title: "Visible",
                        value: "\(viewModel.filteredItems.count)",
                        icon: "line.3.horizontal.decrease.circle.fill"
                    )
                    metricPill(
                        title: "Categories",
                        value: "\(max(viewModel.categories.count - 1, 0))",
                        icon: "square.grid.2x2.fill"
                    )
                }
            }
            .padding(18)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var listingsCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Market Picks")
                        .font(.headline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text("\(viewModel.filteredItems.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                MarketplaceFilterBar(
                    categories: viewModel.categories,
                    selectedCategory: $viewModel.selectedCategory,
                    searchQuery: $viewModel.searchQuery
                )

                if viewModel.isLoading && viewModel.filteredItems.isEmpty {
                    MarketplaceSkeletonListView()
                } else if viewModel.filteredItems.isEmpty {
                    MarketplaceEmptyStateView(
                        title: "No listings yet",
                        subtitle: "Be the first to post an item your community can buy.",
                        actionTitle: "Create Listing"
                    ) {
                        showCreateSheet = true
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(viewModel.filteredItems) { item in
                            listingCard(item)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func metricPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    private func listingCard(_ item: MarketplaceItemRecord) -> AnyView {
        let itemId = item.id ?? "item-\(item.title ?? "untitled")-\(item.timestamp?.seconds ?? 0)"
        let isExpanded = expandedItemIds.contains(itemId)
        let isOwner = (item.sellerId ?? "") == user.uid
        let isBuying = viewModel.buyingItemIds.contains(item.id ?? "")
        let isDeleting = viewModel.deletingItemIds.contains(item.id ?? "")
        let mapLink = mapURL(for: item)
        let postedAt = item.timestamp?.dateValue().formatted(date: .abbreviated, time: .shortened)
        let categoryLabel = (item.category ?? "Other").trimmingCharacters(in: .whitespacesAndNewlines)

        return AnyView(VStack(alignment: .leading, spacing: 12) {
            mediaPager(item: item)
            listingCardHeader(item: item, isExpanded: isExpanded, mapLink: mapLink, itemId: itemId)
            listingMetaRow(categoryLabel: categoryLabel, postedAt: postedAt)
            listingDescription(item: item, isExpanded: isExpanded)
            Divider()
            listingActionRow(item: item, isOwner: isOwner, isBuying: isBuying, mapLink: mapLink)

            if isDeleting {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 6))
    }

    @ViewBuilder
    private func listingCardHeader(
        item: MarketplaceItemRecord,
        isExpanded: Bool,
        mapLink: URL?,
        itemId: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title ?? "Untitled")
                    .font(.title3.weight(.bold))
                    .lineLimit(2)

                Label("Sold by \(item.sellerName ?? "Seller")", systemImage: "person.crop.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                if let location = item.locationName, !location.isEmpty {
                    let distance = viewModel.distanceText(for: item)
                    let locationLabel = distance.map { "\(location) • \($0)" } ?? location
                    Label(locationLabel, systemImage: "mappin.and.ellipse")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                Text(currency(item.price ?? 0))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    Button {
                        if let mapLink { openURL(mapLink) }
                    } label: {
                        Image(systemName: "location.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(mapLink == nil ? .secondary : .blue)
                            .opacity(mapLink == nil ? 0.4 : 1.0)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.blue.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .disabled(mapLink == nil)
                    .accessibilityLabel("Locate seller")

                    Button {
                        toggleExpanded(itemId: itemId)
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.blue.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func listingMetaRow(categoryLabel: String, postedAt: String?) -> some View {
        HStack(spacing: 8) {
            infoChip(categoryLabel.isEmpty ? "Other" : categoryLabel, icon: "tag.fill", tint: .indigo)
            if let postedAt {
                infoChip(postedAt, icon: "clock.fill", tint: .teal)
            }
        }
    }

    @ViewBuilder
    private func listingActionRow(
        item: MarketplaceItemRecord,
        isOwner: Bool,
        isBuying: Bool,
        mapLink: URL?
    ) -> some View {
        if !isOwner {
            let priceText = currency(item.price ?? 0)
            let callURL = item.sellerPhone.flatMap(telURL(from:))

            VStack(alignment: .leading, spacing: 10) {
                Text("Actions")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Button {
                    pendingBuyItem = item
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "cart.fill")
                            .font(.callout.weight(.semibold))
                        Text(isBuying ? "Processing..." : "Buy Now")
                            .font(.subheadline.weight(.bold))
                        Spacer(minLength: 8)
                        Text(priceText)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.2))
                            )
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(isBuying)
                .frame(maxWidth: .infinity)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    Button {
                        Task { await viewModel.sendChatInvitation(user: user, item: item) }
                    } label: {
                        Label("Chat Seller", systemImage: "paperplane.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)

                    if let callURL {
                        Button {
                            openURL(callURL)
                        } label: {
                            Label("Call", systemImage: "phone.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                    }

                    if let mapLink {
                        Button {
                            openURL(mapLink)
                        } label: {
                            Label("Locate", systemImage: "location.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Owner Actions")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("Edit Listing") { editingItem = item }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .frame(maxWidth: .infinity)

                    Button("Delete", role: .destructive) { pendingDeleteItem = item }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private func listingDescription(item: MarketplaceItemRecord, isExpanded: Bool) -> some View {
        if isExpanded, let description = item.description, !description.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Description")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func infoChip(_ text: String, icon: String, tint: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
            )
    }

    @ViewBuilder
    private func mediaPager(item: MarketplaceItemRecord) -> some View {
        let images = item.imageUrls ?? []
        if images.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(uiColor: .tertiarySystemFill))
                Image(systemName: "storefront")
                    .foregroundStyle(.secondary)
            }
            .frame(height: 180)
        } else {
            ZStack(alignment: .bottomLeading) {
                TabView {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, urlText in
                        if let url = URL(string: urlText) {
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .clipped()
                                case .empty:
                                    ZStack {
                                        Color.black.opacity(0.06)
                                        ProgressView()
                                    }
                                default:
                                    ZStack {
                                        Color.black.opacity(0.05)
                                        Image(systemName: "photo")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        } else {
                            ZStack {
                                Color.black.opacity(0.05)
                                Image(systemName: "photo")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.25)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                if images.count > 1 {
                    Label("\(images.count) photos", systemImage: "photo.on.rectangle.angled")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        )
                        .padding(10)
                }
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func toggleExpanded(itemId: String) {
        if expandedItemIds.contains(itemId) {
            expandedItemIds.remove(itemId)
        } else {
            expandedItemIds.insert(itemId)
        }
    }

    private func telURL(from raw: String) -> URL? {
        let digits = raw.filter { "0123456789+".contains($0) }
        guard !digits.isEmpty else { return nil }
        return URL(string: "tel://\(digits)")
    }

    private func mapURL(for item: MarketplaceItemRecord) -> URL? {
        if let lat = item.latitude, let lng = item.longitude, !(lat == 0 && lng == 0) {
            return URL(string: "http://maps.apple.com/?ll=\(lat),\(lng)")
        }
        let location = (item.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !location.isEmpty else { return nil }
        let encoded = location.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? location
        return URL(string: "http://maps.apple.com/?q=\(encoded)")
    }

    private func currency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }
}

private struct MarketplaceCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 6)
    }
}

private struct MarketplaceFilterBar: View {
    let categories: [String]
    @Binding var selectedCategory: String
    @Binding var searchQuery: String

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search listings…", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { option in
                        let isActive = option == selectedCategory
                        Button {
                            selectedCategory = option
                        } label: {
                            Text(option)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isActive ? Color.black : Color.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isActive ? Color.white : Color.white.opacity(0.10))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(Color.white.opacity(isActive ? 0.0 : 0.14), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct MarketplaceEmptyStateView: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "storefront.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)

            Text(title)
                .font(.headline.weight(.semibold))

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .tint(.blue)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .padding(.vertical, 6)
    }
}

private struct MarketplaceSkeletonListView: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
                skeletonCard
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .frame(height: 210)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .frame(width: 220, height: 14)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .frame(width: 160, height: 12)

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 90, height: 24)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 120, height: 24)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 16, style: .continuous)))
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

private struct MarketplaceCreateSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let onClose: () -> Void

    @State private var title = ""
    @State private var description = ""
    @State private var category = "Other"
    @State private var price = ""
    @State private var sellerPhone = ""
    @State private var locationName = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var imageItems: [PhotosPickerItem] = []
    @State private var imageDrafts: [CommunityAttachmentDraft] = []

    private var canPost: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        && !imageDrafts.isEmpty
        && !viewModel.isPosting
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Create a new listing")
                            .font(.headline.weight(.semibold))
                        Text("Add clean photos, clear pricing, and location details so buyers can contact you quickly.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Item Details")
                            .font(.headline.weight(.semibold))

                        inputField("Title", text: $title, icon: "tag.fill")
                        TextField("Description", text: $description, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.ultraThinMaterial)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                            )

                        Picker("Category", selection: $category) {
                            ForEach(viewModel.categories.filter { $0 != "All" }, id: \.self) { option in
                                Text(option).tag(option)
                            }
                        }
                        .pickerStyle(.menu)

                        inputField("Price (USD)", text: $price, icon: "dollarsign.circle.fill")
                            .keyboardType(.decimalPad)
                        inputField("Seller Phone", text: $sellerPhone, icon: "phone.fill")
                            .keyboardType(.phonePad)
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Location")
                            .font(.headline.weight(.semibold))
                        inputField("Location Name", text: $locationName, icon: "mappin.and.ellipse")
                        inputField("Latitude (optional)", text: $latitude, icon: "location")
                            .keyboardType(.decimalPad)
                        inputField("Longitude (optional)", text: $longitude, icon: "location.north.line")
                            .keyboardType(.decimalPad)
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Images")
                                .font(.headline.weight(.semibold))
                            Spacer()
                            Text("\(imageDrafts.count)/10")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        PhotosPicker(selection: $imageItems, maxSelectionCount: 10, matching: .images) {
                            Label("Select Images", systemImage: "photo.on.rectangle.angled")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(.ultraThinMaterial)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)

                        if imageDrafts.isEmpty {
                            Text("At least one image is required.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(imageDrafts) { draft in
                                    HStack(spacing: 10) {
                                        if let image = UIImage(data: draft.data) {
                                            Image(uiImage: image)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 52, height: 52)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        } else {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(Color(.tertiarySystemFill))
                                                .frame(width: 52, height: 52)
                                                .overlay(Image(systemName: "photo"))
                                        }
                                        Text(draft.fileName)
                                            .font(.caption)
                                            .lineLimit(1)
                                        Spacer()
                                        Button(role: .destructive) {
                                            imageDrafts.removeAll { $0.id == draft.id }
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Create Listing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { onClose() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink {
                    AIAssistantView()
                } label: {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                Button(viewModel.isPosting ? "Posting..." : "Post") {
                    Task {
                        let success = await viewModel.post(
                            user: user,
                            title: title,
                            description: description,
                            category: category,
                            price: Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                            sellerPhone: sellerPhone,
                            locationName: locationName,
                            latitude: Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                            longitude: Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                            images: imageDrafts
                        )
                        if success { onClose() }
                    }
                }
                .disabled(!canPost)
            }
        }
        .onChange(of: imageItems) { _, items in
            Task {
                var drafts = imageDrafts
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    let fileName = "marketplace_\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
                    drafts.append(
                        CommunityAttachmentDraft(
                            type: .image,
                            data: data,
                            fileName: fileName,
                            contentType: "image/jpeg"
                        )
                    )
                }
                imageDrafts = Array(drafts.prefix(10))
                imageItems = []
            }
        }
    }

    private func inputField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.blue)
            TextField(title, text: text)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct MarketplaceEditSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let item: MarketplaceItemRecord
    let onClose: () -> Void

    @State private var title: String
    @State private var description: String
    @State private var category: String
    @State private var price: String
    @State private var sellerPhone: String
    @State private var locationName: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var imageItems: [PhotosPickerItem] = []
    @State private var newImageDrafts: [CommunityAttachmentDraft] = []
    @State private var existingImageUrls: [String]

    init(user: AppSessionUser, viewModel: MarketplaceViewModel, item: MarketplaceItemRecord, onClose: @escaping () -> Void) {
        self.user = user
        self.viewModel = viewModel
        self.item = item
        self.onClose = onClose
        _title = State(initialValue: item.title ?? "")
        _description = State(initialValue: item.description ?? "")
        _category = State(initialValue: (item.category ?? "Other").isEmpty ? "Other" : (item.category ?? "Other"))
        _price = State(initialValue: String(format: "%.2f", item.price ?? 0))
        _sellerPhone = State(initialValue: item.sellerPhone ?? "")
        _locationName = State(initialValue: item.locationName ?? "")
        _latitude = State(initialValue: item.latitude.map { String($0) } ?? "")
        _longitude = State(initialValue: item.longitude.map { String($0) } ?? "")
        _existingImageUrls = State(initialValue: item.imageUrls ?? [])
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        && (!existingImageUrls.isEmpty || !newImageDrafts.isEmpty)
        && !viewModel.updatingItemIds.contains(item.id ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Edit your listing")
                            .font(.headline.weight(.semibold))
                        Text("Keep your photos and pricing up to date so buyers can trust what they see.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Item Details")
                            .font(.headline.weight(.semibold))
                        inputField("Title", text: $title, icon: "tag.fill")
                        TextField("Description", text: $description, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.ultraThinMaterial)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                            )

                        Picker("Category", selection: $category) {
                            ForEach(viewModel.categories.filter { $0 != "All" }, id: \.self) { option in
                                Text(option).tag(option)
                            }
                        }
                        .pickerStyle(.menu)

                        inputField("Price (USD)", text: $price, icon: "dollarsign.circle.fill")
                            .keyboardType(.decimalPad)
                        inputField("Seller Phone", text: $sellerPhone, icon: "phone.fill")
                            .keyboardType(.phonePad)
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Location")
                            .font(.headline.weight(.semibold))
                        inputField("Location Name", text: $locationName, icon: "mappin.and.ellipse")
                        inputField("Latitude (optional)", text: $latitude, icon: "location")
                            .keyboardType(.decimalPad)
                        inputField("Longitude (optional)", text: $longitude, icon: "location.north.line")
                            .keyboardType(.decimalPad)
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Existing Images")
                                .font(.headline.weight(.semibold))
                            Spacer()
                            Text("\(existingImageUrls.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        if existingImageUrls.isEmpty {
                            Text("No existing images.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(Array(existingImageUrls.enumerated()), id: \.offset) { _, urlText in
                                    HStack(spacing: 10) {
                                        AsyncImage(url: URL(string: urlText)) { phase in
                                            switch phase {
                                            case .success(let image):
                                                image.resizable().scaledToFill()
                                            default:
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(Color(.tertiarySystemFill))
                                                    Image(systemName: "photo")
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                        .frame(width: 52, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                        Text(urlText)
                                            .font(.caption)
                                            .lineLimit(1)
                                        Spacer()
                                        Button(role: .destructive) {
                                            existingImageUrls.removeAll { $0 == urlText }
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }

                MarketplaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("New Images")
                                .font(.headline.weight(.semibold))
                            Spacer()
                            Text("\(newImageDrafts.count)/10")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        PhotosPicker(selection: $imageItems, maxSelectionCount: 10, matching: .images) {
                            Label("Add More Images", systemImage: "photo.on.rectangle.angled")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.blue.opacity(0.12))
                                )
                        }
                        .buttonStyle(.plain)

                        if newImageDrafts.isEmpty {
                            Text("No new images selected yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(newImageDrafts) { draft in
                                    HStack(spacing: 10) {
                                        if let image = UIImage(data: draft.data) {
                                            Image(uiImage: image)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 52, height: 52)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        } else {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(Color(.tertiarySystemFill))
                                                .frame(width: 52, height: 52)
                                                .overlay(Image(systemName: "photo"))
                                        }
                                        Text(draft.fileName)
                                            .font(.caption)
                                            .lineLimit(1)
                                        Spacer()
                                        Button(role: .destructive) {
                                            newImageDrafts.removeAll { $0.id == draft.id }
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Edit Listing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { onClose() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink {
                    AIAssistantView()
                } label: {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                Button(viewModel.updatingItemIds.contains(item.id ?? "") ? "Saving..." : "Save") {
                    Task {
                        let success = await viewModel.update(
                            user: user,
                            itemId: item.id ?? "",
                            title: title,
                            description: description,
                            category: category,
                            price: Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                            sellerPhone: sellerPhone,
                            locationName: locationName,
                            latitude: Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                            longitude: Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                            existingImageUrls: existingImageUrls,
                            newImages: newImageDrafts
                        )
                        if success { onClose() }
                    }
                }
                .disabled(!canSave)
            }
        }
        .onChange(of: imageItems) { _, items in
            Task {
                var drafts = newImageDrafts
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    let fileName = "marketplace_\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
                    drafts.append(
                        CommunityAttachmentDraft(
                            type: .image,
                            data: data,
                            fileName: fileName,
                            contentType: "image/jpeg"
                        )
                    )
                }
                newImageDrafts = Array(drafts.prefix(10))
                imageItems = []
            }
        }
    }

    private func inputField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.blue)
            TextField(title, text: text)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

private final class MarketplaceLocationRequester: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var latestCoordinate: CLLocationCoordinate2D?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestLocation() {
        guard CLLocationManager.locationServicesEnabled() else { return }

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            return
        @unknown default:
            return
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        latestCoordinate = locations.last?.coordinate
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep marketplace usable even when location fails or is blocked.
        print("Marketplace location request failed: \(error.localizedDescription)")
    }
}
