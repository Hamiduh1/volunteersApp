import SwiftUI
import PhotosUI
import FirebaseCore

struct GalleryUploadsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = GalleryUploadsViewModel()
    @State private var showUploadSheet = false
    @State private var showCommunityTerms = false
    @State private var openUploadAfterTerms = false
    @State private var viewerSelection: GalleryViewerSelection?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !viewModel.eventNames.isEmpty {
                    eventFilter
                }
                content
            }
            .padding(.vertical, 8)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Event Gallery")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $viewModel.searchText, prompt: "Search events or members")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: startUpload) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add photos")
            }
        }
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .sheet(isPresented: $showUploadSheet) {
            GalleryUploadSheet(user: user, viewModel: viewModel)
        }
        .sheet(isPresented: $showCommunityTerms, onDismiss: {
            guard openUploadAfterTerms else { return }
            openUploadAfterTerms = false
            showUploadSheet = CommunityTermsAcceptance.isAccepted(uid: user.uid)
        }) {
            CommunityTermsSheet {
                CommunityTermsAcceptance.accept(uid: user.uid)
            }
        }
        .fullScreenCover(item: $viewerSelection) { selection in
            GalleryPhotoViewer(
                user: user,
                viewModel: viewModel,
                uploads: selection.uploads,
                selectedID: selection.startID
            )
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil && viewerSelection == nil && !showUploadSheet },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .overlay(alignment: .bottom) {
            if let status = viewModel.statusMessage, viewerSelection == nil {
                GalleryToast(text: status)
                    .padding(.bottom, 16)
                    .task(id: status) {
                        try? await Task.sleep(for: .seconds(3))
                        if viewModel.statusMessage == status { viewModel.statusMessage = nil }
                    }
            }
        }
        .animation(.snappy, value: viewModel.statusMessage)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading && viewModel.uploads.isEmpty {
            ProgressView("Loading photos…")
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
        } else if viewModel.visibleUploads.isEmpty {
            ContentUnavailableView {
                Label("No photos yet", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("Share photos from events you've hosted or volunteered at.")
            } actions: {
                Button("Add photos", action: startUpload)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 40)
        } else if viewModel.filteredUploads.isEmpty {
            ContentUnavailableView.search(text: viewModel.searchText)
                .padding(.top, 40)
        } else {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(viewModel.filteredUploads) { upload in
                    Button {
                        viewerSelection = GalleryViewerSelection(
                            uploads: viewModel.filteredUploads,
                            startID: upload.id
                        )
                    } label: {
                        GalleryThumbnail(url: upload.imageUrl)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo from \(upload.displayEventName) by \(upload.displayUploaderName)")
                }
            }
        }
    }

    private var eventFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip("All", isSelected: viewModel.selectedEvent == nil) {
                    viewModel.selectedEvent = nil
                }
                ForEach(viewModel.eventNames, id: \.self) { name in
                    filterChip(name, isSelected: viewModel.selectedEvent == name) {
                        viewModel.selectedEvent = viewModel.selectedEvent == name ? nil : name
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func filterChip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(isSelected ? Color.white : .primary)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func startUpload() {
        if CommunityTermsAcceptance.isAccepted(uid: user.uid) {
            showUploadSheet = true
        } else {
            openUploadAfterTerms = true
            showCommunityTerms = true
        }
    }
}

private struct GalleryViewerSelection: Identifiable {
    let id = UUID()
    let uploads: [GalleryUploadRecord]
    let startID: String?
}

private struct GalleryThumbnail: View {
    let url: String?

    var body: some View {
        Color(.secondarySystemGroupedBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: url ?? "")) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .empty:
                        ProgressView()
                    default:
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }
}

private struct GalleryToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Full-screen viewer

private struct GalleryPhotoViewer: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: GalleryUploadsViewModel
    @State var uploads: [GalleryUploadRecord]
    @State var selectedID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var reportTarget: GalleryUploadRecord?
    @State private var confirmDelete: GalleryUploadRecord?
    @State private var confirmBlock: GalleryUploadRecord?

    private var current: GalleryUploadRecord? {
        uploads.first { $0.id == selectedID } ?? uploads.first
    }

    private var canModerate: Bool {
        user.role == .owner || user.role == .admin
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $selectedID) {
                ForEach(uploads) { upload in
                    AsyncImage(url: URL(string: upload.imageUrl ?? "")) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit()
                        case .empty:
                            ProgressView().tint(.white)
                        default:
                            Image(systemName: "photo")
                                .font(.largeTitle)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tag(upload.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { caption }
        .sheet(item: $reportTarget) { upload in
            if let target = upload.reportTarget {
                ContentReportSheet(
                    target: target,
                    isAlreadyBlocked: viewModel.blockedUserIds.contains(target.reportedUid)
                ) { reason, details, alsoBlock in
                    let ok = await viewModel.report(
                        upload,
                        reporter: user,
                        reason: reason,
                        details: details,
                        alsoBlock: alsoBlock
                    )
                    if ok && alsoBlock { removeFromViewer(uploaderId: target.reportedUid) }
                    return ok
                }
            }
        }
        .confirmationDialog(
            "Delete this photo?",
            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
            titleVisibility: .visible,
            presenting: confirmDelete
        ) { upload in
            Button("Delete photo", role: .destructive) {
                Task {
                    if await viewModel.delete(upload, user: user) {
                        removeFromViewer(id: upload.id)
                    }
                }
            }
        } message: { _ in
            Text("It's removed from the gallery for everyone.")
        }
        .confirmationDialog(
            "Block this member?",
            isPresented: Binding(get: { confirmBlock != nil }, set: { if !$0 { confirmBlock = nil } }),
            titleVisibility: .visible,
            presenting: confirmBlock
        ) { upload in
            Button("Block \(upload.displayUploaderName)", role: .destructive) {
                Task {
                    await viewModel.block(uploaderOf: upload, blocker: user)
                    if let uid = upload.uploaderId, viewModel.blockedUserIds.contains(uid) {
                        removeFromViewer(uploaderId: uid)
                    }
                }
            }
        } message: { upload in
            Text("You won't see photos, posts or live streams from \(upload.displayUploaderName).")
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil && reportTarget == nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Close")

            Spacer()

            if let upload = current {
                Menu {
                    if let url = URL(string: upload.imageUrl ?? "") {
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                    if upload.uploaderId == user.uid || canModerate {
                        Button(role: .destructive) {
                            confirmDelete = upload
                        } label: {
                            Label("Delete photo", systemImage: "trash")
                        }
                    }
                    if upload.uploaderId != user.uid {
                        Button {
                            reportTarget = upload
                        } label: {
                            Label("Report photo", systemImage: "flag")
                        }
                        Button(role: .destructive) {
                            confirmBlock = upload
                        } label: {
                            Label("Block \(upload.displayUploaderName)", systemImage: "hand.raised")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Photo options")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var caption: some View {
        if let upload = current {
            VStack(alignment: .leading, spacing: 4) {
                Text(upload.displayEventName)
                    .font(.headline)
                HStack(spacing: 4) {
                    Text(upload.uploaderId == user.uid ? "You" : upload.displayUploaderName)
                    if let date = upload.timestamp?.dateValue() {
                        Text("·")
                        Text(date.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                if uploads.count > 1, let index = uploads.firstIndex(where: { $0.id == upload.id }) {
                    Text("\(index + 1) of \(uploads.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func removeFromViewer(id: String? = nil, uploaderId: String? = nil) {
        let currentIndex = uploads.firstIndex { $0.id == selectedID } ?? 0
        uploads.removeAll { upload in
            (id != nil && upload.id == id) || (uploaderId != nil && upload.uploaderId == uploaderId)
        }
        guard !uploads.isEmpty else {
            dismiss()
            return
        }
        selectedID = uploads[min(currentIndex, uploads.count - 1)].id
    }
}

// MARK: - Upload sheet

private struct GalleryUploadSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: GalleryUploadsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var eventName = ""
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var photos: [GalleryPickedPhoto] = []
    @State private var isLoadingPhotos = false
    @State private var formError: String?
    @FocusState private var nameFocused: Bool

    private var trimmedName: String {
        eventName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var suggestions: [String] {
        let names = viewModel.eventNames
        guard !trimmedName.isEmpty else { return Array(names.prefix(6)) }
        return names
            .filter { $0.localizedCaseInsensitiveContains(trimmedName) && $0.caseInsensitiveCompare(trimmedName) != .orderedSame }
            .prefix(6)
            .map { $0 }
    }

    private var canUpload: Bool {
        !trimmedName.isEmpty && !photos.isEmpty && !viewModel.isUploading && !isLoadingPhotos
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Beach Cleanup, June 2026", text: $eventName)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onChange(of: eventName) { _, value in
                            if value.count > GalleryRepository.maxEventNameLength {
                                eventName = String(value.prefix(GalleryRepository.maxEventNameLength))
                            }
                        }
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(suggestions, id: \.self) { name in
                                    Button(name) {
                                        eventName = name
                                        nameFocused = false
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.footnote)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Event")
                } footer: {
                    Text("Use the same name as other photos from this event so they're grouped together.")
                }

                Section {
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: GalleryUploadsViewModel.maxPhotosPerUpload,
                        selectionBehavior: .ordered,
                        matching: .images
                    ) {
                        Label(photos.isEmpty ? "Choose photos" : "Change photos", systemImage: "photo.on.rectangle.angled")
                    }
                    if isLoadingPhotos {
                        ProgressView()
                    } else if !photos.isEmpty {
                        photoStrip
                    }
                } header: {
                    Text("Photos (up to \(GalleryUploadsViewModel.maxPhotosPerUpload))")
                } footer: {
                    Text("Every signed-in member can see gallery photos. Only share photos you took or have permission to share, and ask people before posting close-ups of them.")
                }

                if let message = formError ?? viewModel.errorMessage {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle("Add Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(viewModel.isUploading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Upload", action: upload)
                        .fontWeight(.semibold)
                        .disabled(!canUpload)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if viewModel.isUploading {
                    VStack(spacing: 8) {
                        ProgressView(
                            value: Double(viewModel.uploadedCount),
                            total: Double(max(viewModel.uploadTotal, 1))
                        )
                        Text("Uploading \(min(viewModel.uploadedCount + 1, viewModel.uploadTotal)) of \(viewModel.uploadTotal)…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(.bar)
                }
            }
            .interactiveDismissDisabled(viewModel.isUploading)
            .onChange(of: pickerItems) { _, items in
                Task { await loadPhotos(items) }
            }
            .onAppear {
                viewModel.errorMessage = nil
                eventName = viewModel.selectedEvent ?? ""
            }
        }
    }

    private var photoStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(photos) { photo in
                    Image(uiImage: photo.preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Button {
                                remove(photo)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                            }
                            .padding(4)
                            .accessibilityLabel("Remove photo")
                        }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        var loaded: [GalleryPickedPhoto] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else { continue }
            loaded.append(GalleryPickedPhoto(itemID: item.itemIdentifier, data: data, preview: image))
        }
        photos = loaded
        formError = loaded.count < items.count ? "Some photos couldn't be loaded. Try choosing them again." : nil
    }

    private func remove(_ photo: GalleryPickedPhoto) {
        photos.removeAll { $0.id == photo.id }
        if let itemID = photo.itemID {
            pickerItems.removeAll { $0.itemIdentifier == itemID }
        }
    }

    private func upload() {
        guard canUpload else { return }
        formError = nil
        nameFocused = false
        let datas = photos.map(\.data)
        Task {
            if await viewModel.upload(user: user, eventName: trimmedName, photos: datas) {
                dismiss()
            }
        }
    }
}

private struct GalleryPickedPhoto: Identifiable {
    let id = UUID()
    let itemID: String?
    let data: Data
    let preview: UIImage
}
