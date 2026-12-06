import PhotosUI
import SwiftUI
import UIKit

private let sellFlowMediaLimit = 10

private struct SellMediaItem: Identifiable {
    let id = UUID()
    var original: Data?
    var cleaned: Data?
    var showsCleaned = false
    var video: CommunityAttachmentDraft?
    var preview: UIImage?
    var remote: GarageSaleMediaRecord?

    var isVideo: Bool { video != nil || remote?.marketplaceNormalizedType == "video" }

    var imageData: Data? {
        showsCleaned ? (cleaned ?? original) : original
    }
}

struct MarketplaceSellFlowView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let editing: MarketplaceItemRecord?
    let onRequestLocation: () -> Void
    let onClose: () -> Void

    @State private var media: [SellMediaItem] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var videoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showVideoPicker = false
    @State private var showCamera = false

    @State private var title = ""
    @State private var suggestedTitle: String?
    @State private var isAnalyzing = false
    @State private var analyzedMediaId: UUID?

    @State private var category: String?
    @State private var categoryWasDetected = false
    @State private var condition: MarketplaceCondition?
    @State private var price = ""
    @State private var description = ""
    @State private var isDraftingDescription = false

    @State private var locationName = ""
    @State private var showDistance = true
    @State private var phone = ""
    @State private var shareSellerPhone = false

    @State private var isCleaningCover = false
    @State private var cleanError: String?

    @FocusState private var focusedField: Field?

    private enum Field { case title, price, description, location, phone }

    init(
        user: AppSessionUser,
        viewModel: MarketplaceViewModel,
        editing: MarketplaceItemRecord? = nil,
        onRequestLocation: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.user = user
        self.viewModel = viewModel
        self.editing = editing
        self.onRequestLocation = onRequestLocation
        self.onClose = onClose
        guard let editing else { return }
        _media = State(initialValue: editing.normalizedMarketplaceMedia.map { SellMediaItem(remote: $0) })
        _title = State(initialValue: editing.title ?? "")
        let existingCategory = (editing.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        _category = State(initialValue: existingCategory.isEmpty ? nil : existingCategory)
        _condition = State(initialValue: editing.marketplaceCondition)
        if let price = editing.price, price > 0 {
            _price = State(initialValue: price == price.rounded() ? String(Int(price)) : String(format: "%.2f", price))
        }
        _description = State(initialValue: editing.description ?? "")
        let existingLocation = (editing.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        _locationName = State(initialValue: existingLocation == "Global" ? "" : existingLocation)
        _showDistance = State(initialValue: Self.savedCoordinates(of: editing) != nil)
        let existingPhone = (editing.sellerPhone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        _phone = State(initialValue: existingPhone)
        _shareSellerPhone = State(initialValue: !existingPhone.isEmpty)
    }

    private var isEditing: Bool { editing != nil }

    private var mediaLimit: Int {
        max(sellFlowMediaLimit, editing?.normalizedMarketplaceMedia.count ?? 0)
    }

    private var isSaving: Bool {
        if let id = editing?.id { return viewModel.updatingItemIds.contains(id) }
        return viewModel.isPosting
    }

    private var sellCategories: [String] {
        var options = viewModel.categories.filter { $0 != "All" }
        if let category, !options.contains(category) {
            options.append(category)
        }
        return options
    }

    private static func savedCoordinates(of item: MarketplaceItemRecord) -> (Double, Double)? {
        guard let lat = item.latitude, let lng = item.longitude, lat != 0 || lng != 0 else { return nil }
        return (lat, lng)
    }

    private var priceValue: Double {
        Double(price.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private var missingRequirements: [String] {
        var missing: [String] = []
        if !media.contains(where: { !$0.isVideo }) { missing.append("a photo") }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("a title") }
        if category == nil { missing.append("a category") }
        if condition == nil { missing.append("the condition") }
        if priceValue <= 0 { missing.append("a price") }
        if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("a description") }
        return missing
    }

    private var canPost: Bool {
        missingRequirements.isEmpty
            && (isEditing || viewModel.canCreateMarketplacePost)
            && !isSaving
            && !isCleaningCover
    }

    var body: some View {
        pickers
            .onChange(of: photoItems) { _, items in
                Task { await loadPhotos(items) }
            }
            .onChange(of: videoItems) { _, items in
                Task { await loadVideos(items) }
            }
            .onChange(of: media.first?.id) { _, _ in
                Task { await analyzeCoverIfNeeded() }
            }
            .onAppear {
                viewModel.clearListingFormError()
                if !isEditing, viewModel.currentUserLocation == nil { onRequestLocation() }
            }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                banners
                photosSection
                titleSection
                categorySection
                conditionSection
                priceSection
                descriptionSection
                pickupSection
                moreOptionsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(isEditing ? "Edit listing" : "Sell an item")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { close() }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .safeAreaInset(edge: .bottom) { postBar }
    }

    private var pickers: some View {
        form
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $photoItems,
            maxSelectionCount: max(1, mediaLimit - media.count),
            matching: .images
        )
        .photosPicker(
            isPresented: $showVideoPicker,
            selection: $videoItems,
            maxSelectionCount: max(1, mediaLimit - media.count),
            matching: .videos
        )
        .fullScreenCover(isPresented: $showCamera) {
            MarketplaceCameraPicker { image in
                showCamera = false
                if let image, let data = image.jpegData(compressionQuality: 0.85) {
                    appendImage(data)
                }
            }
            .ignoresSafeArea()
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var banners: some View {
        if !isEditing, !viewModel.canCreateMarketplacePost {
            Label(viewModel.marketplacePostLimitMessage, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        if let error = viewModel.listingFormError, !error.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                if error.localizedCaseInsensitiveContains("payment methods") {
                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        Label("Set up payouts", systemImage: "creditcard")
                            .font(.footnote.weight(.semibold))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var photosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Photos", trailing: media.isEmpty ? nil : "\(media.count)/\(mediaLimit)")

            if media.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(ChatPalette.brand)
                    Text("Start with a photo")
                        .font(.headline)
                    Text("Clear, well-lit photos sell faster. Add a few angles and any wear.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                showCamera = true
                            } label: {
                                Label("Take photo", systemImage: "camera")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button {
                            showPhotoPicker = true
                        } label: {
                            Label("Library", systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                            mediaTile(item, isCover: index == 0)
                        }
                        if media.count < mediaLimit {
                            addMediaMenu
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let cover = media.first, !cover.isVideo, cover.original != nil {
                    cleanBackgroundRow(cover)
                }

                Text("The first photo is your cover. Press and hold a photo to make it the cover.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func mediaTile(_ item: SellMediaItem, isCover: Bool) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let preview = item.preview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                } else if let remote = item.remote, !item.isVideo {
                    MarketplaceCoverImage(media: remote)
                } else {
                    ZStack {
                        Color(.tertiarySystemFill)
                        Image(systemName: item.isVideo ? "video.fill" : "photo")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if isCover {
                    Text("Cover")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.6), in: Capsule(style: .continuous))
                        .padding(5)
                }
            }

            Button {
                remove(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(.black.opacity(0.6), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(4)
            .accessibilityLabel("Remove photo")
        }
        .contextMenu {
            if !isCover {
                Button {
                    makeCover(item)
                } label: {
                    Label("Make cover", systemImage: "star")
                }
            }
            Button(role: .destructive) {
                remove(item)
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    private var addMediaMenu: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    showCamera = true
                } label: {
                    Label("Take photo", systemImage: "camera")
                }
            }
            Button {
                showPhotoPicker = true
            } label: {
                Label("Choose photos", systemImage: "photo.on.rectangle")
            }
            Button {
                showVideoPicker = true
            } label: {
                Label("Add a video", systemImage: "video")
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                Text("Add")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(ChatPalette.brand)
            .frame(width: 96, height: 96)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(ChatPalette.brand.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            )
        }
        .accessibilityLabel("Add photos or video")
    }

    private func cleanBackgroundRow(_ cover: SellMediaItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { cover.showsCleaned },
                set: { newValue in Task { await setCoverCleaned(newValue) } }
            )) {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(ChatPalette.brand)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Clean background")
                            .font(.subheadline.weight(.medium))
                        Text("Cover photo only. Your other photos stay as taken.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if isCleaningCover {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isCleaningCover)
            if let cleanError {
                Text(cleanError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Title")
            TextField("What are you selling?", text: $title)
                .font(.body)
                .textInputAutocapitalization(.words)
                .focused($focusedField, equals: .title)
                .submitLabel(.next)
                .onChange(of: title) { _, newValue in
                    if newValue.count > 80 { title = String(newValue.prefix(80)) }
                }
                .fieldBackground()

            if isAnalyzing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Looking at your photo…")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if let suggestedTitle, !suggestedTitle.isEmpty {
                if title == suggestedTitle {
                    Label("Suggested from your photo. Edit it if it's not quite right.", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        title = suggestedTitle
                    } label: {
                        Label("Use “\(suggestedTitle)”", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(ChatPalette.brand.opacity(0.12), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ChatPalette.brand)
                }
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Category")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sellCategories, id: \.self) { option in
                        selectableChip(option, isSelected: category == option) {
                            category = option
                            categoryWasDetected = false
                        }
                    }
                }
            }
            if categoryWasDetected, let category {
                Label("Detected \(category) from your photo", systemImage: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var conditionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Condition")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(MarketplaceCondition.allCases) { option in
                    let isSelected = condition == option
                    Button {
                        condition = option
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(option.title)
                                .font(.subheadline.weight(.semibold))
                            Text(option.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? ChatPalette.brand.opacity(0.12) : Color(.secondarySystemGroupedBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isSelected ? ChatPalette.brand : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var priceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Price")
            HStack(spacing: 4) {
                Text("$")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("0", text: $price)
                    .font(.title2.weight(.semibold))
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .price)
            }
            .fieldBackground()

            if let category, let range = viewModel.similarPriceRange(category: category, condition: condition) {
                let subject = [condition?.title.lowercased(), category.lowercased()].compactMap { $0 }.joined(separator: " ")
                Label(
                    "Similar \(subject) listings ask \(MarketplaceCurrency.format(range.lowerBound))–\(MarketplaceCurrency.format(range.upperBound))",
                    systemImage: "chart.bar"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if priceValue > 50_000 {
                Text("The maximum price is $50,000.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionHeader("Description")
                Spacer()
                if MarketplaceListingAssistant.canWrite {
                    Button {
                        Task { await draftDescription() }
                    } label: {
                        if isDraftingDescription {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Write it for me", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ChatPalette.brand)
                    .disabled(isDraftingDescription || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            TextField("Brand, size, age, any wear or flaws…", text: $description, axis: .vertical)
                .lineLimit(3...8)
                .focused($focusedField, equals: .description)
                .fieldBackground()
        }
    }

    private var pickupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Pickup")
            HStack(spacing: 10) {
                Image(systemName: "figure.walk")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Local pickup")
                        .font(.subheadline.weight(.medium))
                    Text("Shipping is coming later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fieldBackground()

            TextField("Neighborhood or city", text: $locationName)
                .textInputAutocapitalization(.words)
                .focused($focusedField, equals: .location)
                .fieldBackground()

            if hasSavedCoordinates || viewModel.currentUserLocation != nil {
                Toggle(isOn: $showDistance) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show distance to buyers")
                            .font(.subheadline)
                        Text(hasSavedCoordinates
                             ? "Keeps this listing's pickup area, rounded to about 1 km."
                             : "Uses your approximate location, rounded to about 1 km.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 2)
            } else {
                Button {
                    onRequestLocation()
                } label: {
                    Label("Use my location to show distance", systemImage: "location")
                        .font(.footnote.weight(.semibold))
                }
            }
        }
    }

    private var hasSavedCoordinates: Bool {
        editing.flatMap(Self.savedCoordinates(of:)) != nil
    }

    private var moreOptionsSection: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Show my phone on this listing", isOn: $shareSellerPhone)
                    .font(.subheadline)
                if shareSellerPhone {
                    TextField("Phone number", text: $phone)
                        .keyboardType(.phonePad)
                        .focused($focusedField, equals: .phone)
                        .fieldBackground()
                }
                Text("Chat invitations work without a phone. A published number is visible to every signed-in member.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        } label: {
            Text("More options")
                .font(.subheadline.weight(.semibold))
        }
        .tint(.primary)
    }

    private var postBar: some View {
        VStack(spacing: 6) {
            if !missingRequirements.isEmpty, !media.isEmpty {
                Text("Add \(missingRequirements.formatted(.list(type: .and))) to \(isEditing ? "save" : "post").")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !isEditing {
                Text("You can post without a payment method. To accept in-app card payments, finish Seller earnings before a buyer pays. Listings stay up for \(MarketplaceItemRecord.maxListingAgeDays) days.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await submit() }
            } label: {
                Group {
                    if isSaving {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text(isEditing ? "Saving…" : "Posting…")
                        }
                    } else {
                        Text(isEditing ? "Save changes" : "Post listing")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(.white)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(canPost ? ChatPalette.brand : Color.gray.opacity(0.4))
                )
            }
            .buttonStyle(.plain)
            .disabled(!canPost || priceValue > 50_000)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - Building blocks

    private func sectionHeader(_ text: String, trailing: String? = nil) -> some View {
        HStack {
            Text(text)
                .font(.headline)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func selectableChip(_ text: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? ChatPalette.brand : Color(.secondarySystemGroupedBackground))
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Actions

    private func appendImage(_ data: Data) {
        guard media.count < mediaLimit else { return }
        let normalized = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
        media.append(SellMediaItem(original: normalized, preview: UIImage(data: normalized)))
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items.prefix(max(0, mediaLimit - media.count)) {
            if let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty {
                appendImage(data)
            }
        }
        photoItems = []
    }

    private func loadVideos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items.prefix(max(0, mediaLimit - media.count)) {
            guard let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self) else {
                viewModel.listingFormError = "Could not load this video. Try a shorter clip."
                continue
            }
            do {
                let now = Int(Date().timeIntervalSince1970 * 1000)
                let draft = try CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                    copyingFrom: movie.url,
                    logicalFileName: "marketplace_video_\(now).mp4"
                )
                media.append(SellMediaItem(video: draft))
            } catch {
                viewModel.listingFormError = AppErrorMapper.message(from: error)
            }
        }
        videoItems = []
    }

    private func remove(_ item: SellMediaItem) {
        if let video = item.video {
            cleanupTemporaryMediaDrafts([video])
        }
        media.removeAll { $0.id == item.id }
        cleanError = nil
    }

    private func makeCover(_ item: SellMediaItem) {
        guard let index = media.firstIndex(where: { $0.id == item.id }) else { return }
        withAnimation(.snappy) {
            let moved = media.remove(at: index)
            media.insert(moved, at: 0)
        }
        cleanError = nil
    }

    private func setCoverCleaned(_ enabled: Bool) async {
        guard !media.isEmpty, !media[0].isVideo else { return }
        cleanError = nil
        if !enabled {
            media[0].showsCleaned = false
            media[0].preview = media[0].original.flatMap(UIImage.init(data:))
            return
        }
        if media[0].cleaned == nil {
            guard let original = media[0].original else { return }
            let coverId = media[0].id
            isCleaningCover = true
            defer { isCleaningCover = false }
            do {
                let cleaned = try await MarketplaceListingAssistant.cleanBackground(imageData: original)
                guard let index = media.firstIndex(where: { $0.id == coverId }) else { return }
                media[index].cleaned = cleaned
            } catch {
                cleanError = (error as? LocalizedError)?.errorDescription
                    ?? "Background clean-up isn't available on this device."
                return
            }
        }
        guard !media.isEmpty, let cleaned = media[0].cleaned else { return }
        media[0].showsCleaned = true
        media[0].preview = UIImage(data: cleaned)
    }

    private func analyzeCoverIfNeeded() async {
        guard let cover = media.first, !cover.isVideo, let data = cover.original, analyzedMediaId != cover.id else { return }
        analyzedMediaId = cover.id
        isAnalyzing = true
        defer { isAnalyzing = false }
        let insight = await MarketplaceListingAssistant.analyze(imageData: data, condition: condition)
        guard media.first?.id == cover.id else { return }
        suggestedTitle = insight.suggestedTitle
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty, let suggestion = insight.suggestedTitle {
            title = suggestion
        }
        if (category == nil || categoryWasDetected), let detected = insight.category {
            category = detected
            categoryWasDetected = true
        }
    }

    private func draftDescription() async {
        isDraftingDescription = true
        defer { isDraftingDescription = false }
        if let draft = await MarketplaceListingAssistant.draftDescription(
            title: title,
            category: category ?? "Other",
            condition: condition
        ) {
            description = draft
        }
    }

    private func submit() async {
        guard canPost, let category else { return }
        focusedField = nil
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let entries: [MarketplaceMediaEditEntry] = media.enumerated().compactMap { index, item in
            if let remote = item.remote { return .existing(remote) }
            if let video = item.video { return .new(video) }
            guard let data = item.imageData else { return nil }
            return .new(makeMarketplaceImageAttachmentDraft(data: data, fileName: "marketplace_image_\(stamp)_\(index).jpg"))
        }
        var latitude = 0.0
        var longitude = 0.0
        if showDistance, let location = editing.flatMap(Self.savedCoordinates(of:)) ?? viewModel.currentUserLocation {
            latitude = (location.0 * 100).rounded() / 100
            longitude = (location.1 * 100).rounded() / 100
        }
        if let editing {
            let saved = await viewModel.update(
                user: user,
                itemId: editing.id ?? "",
                title: title,
                description: description,
                category: category,
                price: priceValue,
                sellerPhone: phone,
                shareSellerPhone: shareSellerPhone,
                locationName: locationName,
                latitude: latitude,
                longitude: longitude,
                media: entries,
                condition: condition
            )
            if saved {
                cleanupTemporaryMediaDrafts(media.compactMap(\.video))
                onClose()
            }
            return
        }
        let drafts: [CommunityAttachmentDraft] = entries.compactMap { entry in
            if case .new(let draft) = entry { return draft }
            return nil
        }
        let posted = await viewModel.post(
            user: user,
            title: title,
            description: description,
            category: category,
            price: priceValue,
            sellerPhone: phone,
            shareSellerPhone: shareSellerPhone,
            locationName: locationName,
            latitude: latitude,
            longitude: longitude,
            media: drafts,
            condition: condition
        )
        if posted {
            cleanupTemporaryMediaDrafts(media.compactMap(\.video))
            onClose()
        }
    }

    private func close() {
        cleanupTemporaryMediaDrafts(media.compactMap(\.video))
        onClose()
    }
}

private extension View {
    func fieldBackground() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct MarketplaceCameraPicker: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void

        init(onFinish: @escaping (UIImage?) -> Void) {
            self.onFinish = onFinish
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}
