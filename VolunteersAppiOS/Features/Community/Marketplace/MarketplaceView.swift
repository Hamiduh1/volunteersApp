import Foundation
import Combine
import SwiftUI
import PhotosUI
import UIKit
import AVKit
import CoreLocation
import FirebaseCore

struct MarketplaceMediaGalleryContext: Identifiable {
    let id = UUID()
    let items: [GarageSaleMediaRecord]
    let startIndex: Int
    let backTitle: String
}

struct MarketplaceView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = MarketplaceViewModel()
    @StateObject private var locationRequester = MarketplaceLocationRequester()
    @State private var showSellFlow = false
    @State private var selectedListing: MarketplaceItemRecord?
    @State private var activeMediaGallery: MarketplaceMediaGalleryContext?
    @State private var hasStarted = false

    private var cleanQuery: String {
        viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var mySellerName: String {
        viewModel.items.first { ($0.sellerId ?? "") == user.uid }?.marketplaceSellerDisplayName
            ?? user.email?.components(separatedBy: "@").first?.capitalized
            ?? "My listings"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchRow
                    .padding(.horizontal, 16)

                MarketplaceCategoryChips(categories: viewModel.categories, selection: $viewModel.selectedCategory)

                if viewModel.needsLocationForNearestSort {
                    locationHint
                        .padding(.horizontal, 16)
                }

                if viewModel.hasActiveFilters, !viewModel.displayItems.isEmpty {
                    HStack {
                        Text("\(viewModel.displayItems.count) \(viewModel.displayItems.count == 1 ? "result" : "results")")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear filters") { viewModel.clearFilters() }
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 16)
                }

                feedContent
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
            }
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Marketplace")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .overlay(alignment: .bottom) { sellButton }
        .modifier(MarketplaceStatusToast(viewModel: viewModel, bottomPadding: 92))
        .navigationDestination(item: $selectedListing) { listing in
            MarketplaceListingDetailView(user: user, viewModel: viewModel, listing: listing, onOpenGallery: openGallery)
        }
        .sheet(isPresented: $showSellFlow) {
            NavigationStack {
                MarketplaceSellFlowView(
                    user: user,
                    viewModel: viewModel,
                    onRequestLocation: requestLocation,
                    onClose: { showSellFlow = false }
                )
            }
            .interactiveDismissDisabled()
        }
        .fullScreenCover(item: $activeMediaGallery) { context in
            MarketplaceFullscreenMediaGallery(
                items: context.items,
                startIndex: context.startIndex,
                backTitle: context.backTitle
            ) {
                activeMediaGallery = nil
            }
        }
        .task {
            guard !hasStarted else { return }
            hasStarted = true
            viewModel.startListening(user: user)
            locationRequester.requestLocation()
        }
        .refreshable { await viewModel.refresh(user: user) }
        .onReceive(locationRequester.$latestCoordinate) { coordinate in
            guard let coordinate else { return }
            viewModel.updateCurrentUserLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { viewModel.errorMessage != nil && viewModel.openListingPageCount == 0 && !viewModel.items.isEmpty },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    // MARK: - Header

    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search Marketplace", text: $viewModel.searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !cleanQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Menu {
                Picker("Sort", selection: $viewModel.sortOption) {
                    ForEach(MarketplaceSortOption.allCases) { option in
                        Label(option.title, systemImage: option.iconName).tag(option)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(viewModel.sortOption == .newest ? Color.primary : ChatPalette.brand)
                    .frame(width: 42, height: 42)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .accessibilityLabel("Sort: \(viewModel.sortOption.title)")
        }
    }

    private var locationHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "location.slash")
                .foregroundStyle(.orange)
            Text("Turn on location to sort by distance. Showing newest for now.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Enable", action: requestLocation)
                .font(.caption.weight(.bold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(10)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            NavigationLink {
                MarketplaceSavedView(user: user, viewModel: viewModel, onOpenGallery: openGallery)
            } label: {
                Image(systemName: viewModel.savedItemIds.isEmpty ? "heart" : "heart.fill")
            }
            .accessibilityLabel("Saved items")

            NavigationLink {
                MarketplaceSellerProfileView(
                    user: user,
                    sellerId: user.uid,
                    sellerName: mySellerName,
                    viewModel: viewModel,
                    onOpenGallery: openGallery
                )
            } label: {
                Image(systemName: "storefront")
            }
            .accessibilityLabel("My listings (\(viewModel.myListingCount) of \(MarketplaceViewModel.maxActivePostsPerSeller))")

            NavigationLink {
                AIAssistantView(context: .marketplace)
            } label: {
                Image(systemName: "sparkles")
            }
            .accessibilityLabel("AI Assistant")
        }
    }

    // MARK: - Feed

    @ViewBuilder
    private var feedContent: some View {
        if let error = viewModel.errorMessage, !error.isEmpty, viewModel.items.isEmpty, !viewModel.isLoading {
            ContentUnavailableView {
                Label("Couldn't load Marketplace", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") {
                    viewModel.errorMessage = nil
                    Task { await viewModel.refresh(user: user) }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if viewModel.isLoading && viewModel.displayItems.isEmpty {
            MarketplaceFeedSkeleton()
        } else if viewModel.displayItems.isEmpty {
            ContentUnavailableView {
                Label(
                    viewModel.hasActiveFilters ? "No matches" : "Nothing for sale yet",
                    systemImage: viewModel.hasActiveFilters ? "magnifyingglass" : "storefront"
                )
            } description: {
                Text(
                    viewModel.hasActiveFilters
                        ? "Try another category or search term."
                        : "Be the first to sell something to your community."
                )
            } actions: {
                if viewModel.hasActiveFilters {
                    Button("Clear filters") { viewModel.clearFilters() }
                        .buttonStyle(.bordered)
                }
            }
            .padding(.top, 24)
        } else {
            MarketplaceMasonryGrid(items: viewModel.displayItems) { item, _ in
                MarketplaceFeedCard(
                    item: item,
                    isSaved: viewModel.isSaved(item),
                    distanceText: viewModel.distanceText(for: item),
                    onOpen: { selectedListing = item },
                    onToggleSave: { Task { await viewModel.toggleSave(item) } }
                )
            }
        }
    }

    private var sellButton: some View {
        Button {
            if viewModel.canCreateMarketplacePost {
                showSellFlow = true
            } else {
                viewModel.statusMessage = viewModel.marketplacePostLimitMessage
            }
        } label: {
            Label("Sell", systemImage: "plus")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 30)
                .padding(.vertical, 15)
                .background(ChatPalette.brand, in: Capsule(style: .continuous))
                .shadow(color: ChatPalette.brand.opacity(0.35), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 16)
        .accessibilityLabel("Sell an item")
    }

    // MARK: - Helpers

    private func openGallery(_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) {
        activeMediaGallery = MarketplaceMediaGalleryContext(items: items, startIndex: startIndex, backTitle: backTitle)
    }

    private func requestLocation() {
        locationRequester.requestLocation()
        Task { await viewModel.refreshUserLocation(user: user) }
    }
}

private struct MarketplaceSavedView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void
    @State private var selectedListing: MarketplaceItemRecord?

    var body: some View {
        ScrollView {
            if viewModel.savedItems.isEmpty {
                ContentUnavailableView(
                    "No saved items",
                    systemImage: "heart",
                    description: Text("Tap the heart on anything you like to keep it here. Sold items drop off automatically.")
                )
                .padding(.top, 60)
            } else {
                MarketplaceMasonryGrid(items: viewModel.savedItems) { item, _ in
                    MarketplaceFeedCard(
                        item: item,
                        isSaved: true,
                        distanceText: viewModel.distanceText(for: item),
                        onOpen: { selectedListing = item },
                        onToggleSave: { Task { await viewModel.toggleSave(item) } }
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Saved")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedListing) { listing in
            MarketplaceListingDetailView(user: user, viewModel: viewModel, listing: listing, onOpenGallery: onOpenGallery)
        }
    }
}

struct MarketplaceFullscreenMediaGallery: View {
    let items: [GarageSaleMediaRecord]
    let startIndex: Int
    let backTitle: String
    let onClose: () -> Void

    @State private var selection: Int
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        items: [GarageSaleMediaRecord],
        startIndex: Int,
        backTitle: String,
        onClose: @escaping () -> Void
    ) {
        self.items = items
        self.startIndex = min(max(0, startIndex), max(0, items.count - 1))
        self.backTitle = backTitle
        self.onClose = onClose
        _selection = State(initialValue: min(max(0, startIndex), max(0, items.count - 1)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if reduceMotion {
                    reduceMotionPager
                } else {
                    TabView(selection: $selection) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            galleryPage(for: item)
                                .tag(idx)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.35), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                            Text(backTitle)
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Back to \(backTitle)")
                }
                ToolbarItem(placement: .principal) {
                    if items.count > 1 {
                        Text("\(selection + 1) / \(items.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selection >= 0, selection < items.count, let url = items[selection].marketplaceURL {
                        Button {
                            openURL(url)
                        } label: {
                            Image(systemName: "safari")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .accessibilityLabel("Open in browser")
                    }
                }
            }
        }
    }

    private var reduceMotionPager: some View {
        VStack(spacing: 0) {
            galleryPage(for: items[selection])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if items.count > 1 {
                HStack(spacing: 24) {
                    Button {
                        selection = (selection - 1 + items.count) % items.count
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(items.count <= 1)
                    .accessibilityLabel("Previous item")

                    Spacer()

                    Button {
                        selection = (selection + 1) % items.count
                    } label: {
                        Label("Next", systemImage: "chevron.right")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Next item")
                }
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.55))
            }
        }
    }

    @ViewBuilder
    private func galleryPage(for media: GarageSaleMediaRecord) -> some View {
        if media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
            MarketplaceZoomableRemoteImage(url: url, accessibilityLabel: media.marketplaceDisplayName)
        } else if media.marketplaceNormalizedType == "video", let url = media.marketplaceURL {
            MarketplaceFullscreenVideoPlayer(url: url, name: media.marketplaceDisplayName)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(media.marketplaceDisplayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct MarketplaceZoomableRemoteImage: View {
    let url: URL
    let accessibilityLabel: String

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(scale)
                    .animation(.easeOut(duration: 0.2), value: scale)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint("Pinch to zoom. Double tap to reset.")
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = lastScale * value
                                scale = min(4, max(1, next))
                            }
                            .onEnded { _ in
                                lastScale = min(4, max(1, scale))
                                scale = lastScale
                            }
                    )
                    .onTapGesture(count: 2) {
                        scale = 1
                        lastScale = 1
                    }
            case .empty:
                ProgressView()
                    .tint(.white)
            default:
                VStack(spacing: 12) {
                    Image(systemName: "photo")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Could not load image")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.95))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct MarketplaceFullscreenVideoPlayer: View {
    let url: URL
    let name: String

    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let player {
                    VideoPlayer(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }

            Text(name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.48), in: Capsule(style: .continuous))
                .padding(.bottom, 24)
        }
        .onAppear {
            player = AVPlayer(url: url)
            player?.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Video: \(name)")
    }
}

func makeMarketplaceImageAttachmentDraft(data: Data, fileName: String) -> CommunityAttachmentDraft {
    let normalizedData: Data
    if let image = UIImage(data: data),
       let jpeg = image.jpegData(compressionQuality: 0.82) {
        normalizedData = jpeg
    } else {
        normalizedData = data
    }
    return CommunityAttachmentDraft(
        type: .image,
        data: normalizedData,
        fileName: fileName,
        contentType: "image/jpeg"
    )
}

func cleanupTemporaryMediaDrafts(_ drafts: [CommunityAttachmentDraft]) {
    for draft in drafts {
        if let temp = draft.uploadSourceFileURL {
            try? FileManager.default.removeItem(at: temp)
        }
    }
}

final class MarketplaceLocationRequester: NSObject, ObservableObject, CLLocationManagerDelegate {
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
