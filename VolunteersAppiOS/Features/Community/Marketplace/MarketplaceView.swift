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

private struct MarketplaceRetainedMediaItem: Identifiable {
    let id: String
    let record: GarageSaleMediaRecord

    init(record: GarageSaleMediaRecord, index: Int) {
        let url = (record.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (record.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = [url, name, String(index)].joined(separator: "|")
        self.record = record
    }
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
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

private let marketplaceMediaSelectionLimit = 20

struct MarketplaceEditSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let item: MarketplaceItemRecord
    let onClose: () -> Void

    @State private var title: String
    @State private var description: String
    @State private var category: String
    @State private var condition: MarketplaceCondition?
    @State private var price: String
    @State private var sellerPhone: String
    @State private var locationName: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var imageItems: [PhotosPickerItem] = []
    @State private var videoItems: [PhotosPickerItem] = []
    @State private var newMediaDrafts: [CommunityAttachmentDraft] = []
    @State private var retainedExistingMedia: [MarketplaceRetainedMediaItem]

    init(user: AppSessionUser, viewModel: MarketplaceViewModel, item: MarketplaceItemRecord, onClose: @escaping () -> Void) {
        self.user = user
        self.viewModel = viewModel
        self.item = item
        self.onClose = onClose
        _title = State(initialValue: item.title ?? "")
        _description = State(initialValue: item.description ?? "")
        _category = State(initialValue: (item.category ?? "Other").isEmpty ? "Other" : (item.category ?? "Other"))
        _condition = State(initialValue: item.marketplaceCondition)
        _price = State(initialValue: String(format: "%.2f", item.price ?? 0))
        _sellerPhone = State(initialValue: item.sellerPhone ?? "")
        _locationName = State(initialValue: item.locationName ?? "")
        _latitude = State(initialValue: item.latitude.map { String($0) } ?? "")
        _longitude = State(initialValue: item.longitude.map { String($0) } ?? "")
        _retainedExistingMedia = State(
            initialValue: item.normalizedMarketplaceMedia.enumerated().map { idx, media in
                MarketplaceRetainedMediaItem(record: media, index: idx)
            }
        )
    }

    private var totalMediaCount: Int {
        retainedExistingMedia.count + newMediaDrafts.count
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (Double(price.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        && totalMediaCount > 0
        && !viewModel.updatingItemIds.contains(item.id ?? "")
    }

    var body: some View {
        ScrollView { editSheetContent }
        .background(sheetBackground)
        .navigationTitle("Edit Listing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { editToolbarContent }
        .onChange(of: imageItems) { _, items in
            Task { await appendMedia(from: items, type: .image) }
        }
        .onChange(of: videoItems) { _, items in
            Task { await appendMedia(from: items, type: .video) }
        }
        .onAppear {
            viewModel.clearListingFormError()
        }
    }

    @ViewBuilder
    private var editSheetContent: some View {
        VStack(spacing: 16) {
            editErrorBanner
            editIntroCard
            editDetailsCard
            editLocationCard
            savedCollectionCard
            addNewMediaCard
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private var editErrorBanner: some View {
        if let err = viewModel.listingFormError, !err.isEmpty {
            Text(err)
                .font(.subheadline)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.red.opacity(0.08))
                )
        }
    }

    private var editIntroCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Edit your listing")
                    .font(.headline.weight(.semibold))
                Text("Refresh your gallery, pricing, and details so the whole seller collection stays sharp.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var editDetailsCard: some View {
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

                Picker("Condition", selection: $condition) {
                    Text("Not set").tag(MarketplaceCondition?.none)
                    ForEach(MarketplaceCondition.allCases) { option in
                        Text(option.title).tag(Optional(option))
                    }
                }
                .pickerStyle(.menu)

                inputField("Price (USD)", text: $price, icon: "dollarsign.circle.fill")
                    .keyboardType(.decimalPad)
                inputField("Seller Phone", text: $sellerPhone, icon: "phone.fill")
                    .keyboardType(.phonePad)
            }
        }
    }

    private var editLocationCard: some View {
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
    }

    private var savedCollectionCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Saved Collection")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(retainedExistingMedia.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                if retainedExistingMedia.isEmpty {
                    Text("No saved media yet. Keep at least one photo or video on the listing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(retainedExistingMedia) { media in
                            MarketplaceRemoteMediaCard(media: media.record) {
                                retainedExistingMedia.removeAll { $0.id == media.id }
                            }
                        }
                    }
                }
            }
        }
    }

    private var addNewMediaCard: some View {
        MarketplaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Add New Media")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(totalMediaCount)/\(marketplaceMediaSelectionLimit)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text("Mix photos and videos to keep this sale looking like a modern collection instead of a single flat post.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    PhotosPicker(
                        selection: $imageItems,
                        maxSelectionCount: marketplaceMediaSelectionLimit,
                        matching: .images
                    ) {
                        MarketplaceMediaAddCard(icon: "photo.fill", title: "Photos")
                    }
                    .buttonStyle(.plain)

                    PhotosPicker(
                        selection: $videoItems,
                        maxSelectionCount: marketplaceMediaSelectionLimit,
                        matching: .videos
                    ) {
                        MarketplaceMediaAddCard(icon: "video.fill", title: "Videos")
                    }
                    .buttonStyle(.plain)
                }

                if newMediaDrafts.isEmpty {
                    Text("No new media selected yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(newMediaDrafts) { draft in
                            MarketplaceDraftMediaCard(attachment: draft) {
                                removeAttachment(draft)
                            }
                        }
                    }
                }
            }
        }
    }

    private var sheetBackground: some View {
        LinearGradient(
            colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ToolbarContentBuilder
    private var editToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Close") { onClose() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            marketplaceAssistantToolbarLink
            Button(viewModel.updatingItemIds.contains(item.id ?? "") ? "Saving..." : "Save") {
                submitListingUpdate()
            }
            .disabled(!canSave)
        }
    }

    private var marketplaceAssistantToolbarLink: some View {
        NavigationLink {
            AIAssistantView(context: .marketplaceComposer)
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
    }

    private func submitListingUpdate() {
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
                retainedExistingMedia: retainedExistingMedia.map(\.record),
                newMedia: newMediaDrafts,
                condition: condition
            )
            if success { onClose() }
        }
    }

    private func appendMedia(from items: [PhotosPickerItem], type: CommunityAttachmentType) async {
        guard !items.isEmpty else { return }
        let remainingSlots = max(0, marketplaceMediaSelectionLimit - totalMediaCount)
        guard remainingSlots > 0 else {
            viewModel.listingFormError = "You can attach up to \(marketplaceMediaSelectionLimit) photos or videos."
            return
        }

        viewModel.clearListingFormError()
        var drafts = newMediaDrafts
        for item in items.prefix(remainingSlots) {
            if type == .video, let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self) {
                do {
                    let now = Int(Date().timeIntervalSince1970 * 1000)
                    let draft = try CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                        copyingFrom: movie.url,
                        logicalFileName: "marketplace_video_\(now).mp4"
                    )
                    drafts.append(draft)
                    continue
                } catch {
                    viewModel.listingFormError = AppErrorMapper.message(from: error)
                    continue
                }
            }

            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                viewModel.listingFormError =
                    "Could not load this attachment. For video, try a shorter clip if the picker keeps timing out."
                continue
            }

            let now = Int(Date().timeIntervalSince1970 * 1000)
            let name = "marketplace_\(type.rawValue)_\(now).\(type == .image ? "jpg" : "mp4")"
            if type == .image {
                drafts.append(makeMarketplaceImageAttachmentDraft(data: data, fileName: name))
            } else {
                drafts.append(
                    CommunityAttachmentDraft(
                        type: .video,
                        data: data,
                        fileName: name,
                        contentType: "video/mp4"
                    )
                )
            }
        }
        newMediaDrafts = drafts
        imageItems = []
        videoItems = []
    }

    private func removeAttachment(_ attachment: CommunityAttachmentDraft) {
        cleanupTemporaryMediaDrafts([attachment])
        newMediaDrafts.removeAll { $0.id == attachment.id }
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

private struct MarketplaceMediaAddCard: View {
    let icon: String
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 88)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct MarketplaceDraftMediaCard: View {
    let attachment: CommunityAttachmentDraft
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if attachment.type == .image, let uiImage = UIImage(data: attachment.data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .aspectRatio(4 / 5, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if attachment.type == .video {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.indigo.opacity(0.78), Color.cyan.opacity(0.55)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        VStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(.white)
                            Text(attachment.fileName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                        }
                    }
                    .aspectRatio(4 / 5, contentMode: .fit)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(attachment.fileName)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                            .padding(.horizontal, 12)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 180)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.black.opacity(0.68), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .accessibilityLabel("Remove attachment")
        }
    }
}

private struct MarketplaceRemoteMediaCard: View {
    let media: GarageSaleMediaRecord
    let onRemove: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if media.marketplaceNormalizedType == "image", let url = media.marketplaceURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .empty:
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 180)
                        default:
                            marketplaceRemoteFallback
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(4 / 5, contentMode: .fit)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { openURL(url) }
                } else if media.marketplaceNormalizedType == "video", let url = media.marketplaceURL {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.09, green: 0.17, blue: 0.31), Color(red: 0.15, green: 0.54, blue: 0.63)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        VStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(.white)
                            Text(media.marketplaceDisplayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                        }
                    }
                    .aspectRatio(4 / 5, contentMode: .fit)
                    .contentShape(Rectangle())
                    .onTapGesture { openURL(url) }
                } else {
                    marketplaceRemoteFallback
                }
            }

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.red.opacity(0.88), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .accessibilityLabel("Remove from listing")
        }
    }

    private var marketplaceRemoteFallback: some View {
        VStack(spacing: 12) {
            Image(systemName: media.marketplaceNormalizedType == "video" ? "video.fill" : "photo.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(media.marketplaceDisplayName)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 180)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
