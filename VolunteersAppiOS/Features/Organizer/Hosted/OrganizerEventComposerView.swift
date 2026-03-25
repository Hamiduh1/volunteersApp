import SwiftUI
import PhotosUI
import UIKit

struct OrganizerEventComposerView: View {
    let user: AppSessionUser
    let existingEvent: EventRecord?
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: OrganizerEventComposerViewModel
    @State private var bannerPhotoItems: [PhotosPickerItem] = []

    init(
        user: AppSessionUser,
        existingEvent: EventRecord? = nil,
        onSaved: @escaping () -> Void
    ) {
        self.user = user
        self.existingEvent = existingEvent
        self.onSaved = onSaved
        _viewModel = StateObject(
            wrappedValue: OrganizerEventComposerViewModel(existingEvent: existingEvent)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if let status = viewModel.statusMessage, !status.isEmpty {
                    Section {
                        Text(status)
                            .font(.subheadline)
                            .foregroundStyle(.green)
                    }
                }

                Section("Event Details") {
                    TextField("Title", text: $viewModel.title)
                    TextField("Description", text: $viewModel.description, axis: .vertical)
                        .lineLimit(3...6)
                    TextField("Category", text: $viewModel.category)
                    DatePicker("Date & Time", selection: $viewModel.eventDate, displayedComponents: [.date, .hourAndMinute])
                }

                Section("Location") {
                    TextField("Location Name", text: $viewModel.locationName)
                    TextField("Address", text: $viewModel.locationAddress)
                }

                Section("Requirements & Contact") {
                    TextField("Volunteer Requirements (optional)", text: $viewModel.requirements, axis: .vertical)
                        .lineLimit(2...5)
                    TextField("Contact Info (optional)", text: $viewModel.contactInfo)
                }

                Section("Capacity & Payment") {
                    TextField("Volunteer Limit", text: $viewModel.volunteerLimitText)
                        .keyboardType(.numberPad)
                    TextField("Payment per Volunteer (USD)", text: $viewModel.paymentText)
                        .keyboardType(.decimalPad)
                }

                Section("Event Banners (\(viewModel.totalBannerCount)/6)") {
                    if viewModel.existingBannerUrls.isEmpty && viewModel.pendingBannerImageData.isEmpty {
                        Text("No event banners selected.")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(Array(viewModel.existingBannerUrls.enumerated()), id: \.offset) { index, urlText in
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: urlText)) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    Color.gray.opacity(0.2)
                                }
                            }
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                            Text("Saved banner \(index + 1)")
                                .font(.subheadline)
                            Spacer()
                            Button(role: .destructive) {
                                viewModel.removeExistingBanner(at: index)
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }

                    ForEach(Array(viewModel.pendingBannerImageData.enumerated()), id: \.offset) { index, data in
                        HStack(spacing: 12) {
                            if let image = UIImage(data: data) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 56, height: 56)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            } else {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(Color.gray.opacity(0.2))
                                    .frame(width: 56, height: 56)
                            }

                            Text("New banner \(index + 1)")
                                .font(.subheadline)
                            Spacer()
                            Button(role: .destructive) {
                                viewModel.removePendingBanner(at: index)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                        }
                    }

                    if viewModel.remainingBannerSlots > 0 {
                        PhotosPicker(
                            selection: $bannerPhotoItems,
                            maxSelectionCount: viewModel.remainingBannerSlots,
                            matching: .images,
                            preferredItemEncoding: .automatic
                        ) {
                            Label("Add Event Banners", systemImage: "photo.on.rectangle")
                        }
                    } else {
                        Text("Maximum 6 banners selected.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        Task {
                            let created = await viewModel.create(uid: user.uid)
                            if created {
                                onSaved()
                                dismiss()
                            }
                        }
                    } label: {
                        if viewModel.isSubmitting {
                            ProgressView()
                        } else {
                            Text(viewModel.isEditMode ? "Save Changes" : "Create Event")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isSubmitting)
                }
            }
            .navigationTitle(viewModel.isEditMode ? "Edit Event" : "New Event")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "Unknown error")
            }
            .onChange(of: bannerPhotoItems) { _, items in
                Task {
                    var loadedImages: [Data] = []
                    for item in items {
                        guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                        if let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.85) {
                            loadedImages.append(jpeg)
                        } else {
                            loadedImages.append(data)
                        }
                    }
                    viewModel.appendPendingBanners(loadedImages)
                    bannerPhotoItems = []
                }
            }
        }
    }
}
