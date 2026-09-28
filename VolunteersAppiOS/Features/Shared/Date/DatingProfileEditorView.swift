import SwiftUI
import PhotosUI

struct DatingProfileEditorView: View {
    @Bindable var viewModel: DateHubViewModel
    @Binding var photoItems: [PhotosPickerItem]
    let previewImages: [UIImage]
    let onSave: () -> Void
    let onRequireAge: () -> Void
    let onDeleteConfirm: () -> Void

    var body: some View {
        Section("Dating Profile") {
            DateHubSharedViews.loopContentCard(tint: .pink) {
                DatingProfileCompletenessRing(completeness: viewModel.datingProfileCompleteness)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .pink) {
                Text("Profile Basics")
                    .font(.subheadline.weight(.semibold))
                TextField("Name", text: $viewModel.profileName)
                    .textFieldStyle(.roundedBorder)
                TextField("Bio", text: $viewModel.profileBio, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                TextField("Phone", text: $viewModel.profilePhone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.roundedBorder)
                CountrySelectionField(
                    title: "Country",
                    selection: $viewModel.profileCountry,
                    options: CountryDirectory.globalCountries,
                    searchPrompt: "Search all countries"
                )
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .indigo) {
                Text("Preferences")
                    .font(.subheadline.weight(.semibold))
                Picker("Gender", selection: $viewModel.profileGender) {
                    ForEach(DatingGender.allCases) { gender in
                        Text(gender.title).tag(gender)
                    }
                }
                Picker("Looking For", selection: $viewModel.profileLookingFor) {
                    ForEach(DatingLookingFor.allCases) { lookingFor in
                        Text(lookingFor.title).tag(lookingFor)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .orange) {
                Text("Your Collection")
                    .font(.subheadline.weight(.semibold))
                Text("Shape your Dating Loop gallery with up to 6 photos. Your profile reads like a personal collection when people browse.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                PhotosPicker(
                    selection: $photoItems,
                    maxSelectionCount: 6,
                    matching: .images
                ) {
                    Label("Select profile photos", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.bordered)

                if !viewModel.existingDatingImageUrls.isEmpty {
                    editablePhotoGrid
                }

                if !previewImages.isEmpty {
                    localImagePreview
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .pink) {
                if let progress = viewModel.profileSaveUploadProgress, progress.total > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Uploading photos \(progress.completed)/\(progress.total)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    }
                }

                Button(viewModel.isLoading ? "Saving..." : (viewModel.hasDatingProfile ? "Update Dating Profile" : "Create Dating Profile")) {
                    switch viewModel.gateDatingLoopFlow() {
                    case .proceed:
                        onSave()
                    case .requireAge:
                        onRequireAge()
                    case .requirePreferences:
                        break
                    case .accessDenied:
                        viewModel.errorMessage = viewModel.datingAccessDeniedMessage
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)

                if viewModel.hasDatingProfile {
                    Button("Delete Dating Profile", role: .destructive, action: onDeleteConfirm)
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isLoading)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var editablePhotoGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Current collection")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text("\(viewModel.existingDatingImageUrls.count) live photo\(viewModel.existingDatingImageUrls.count == 1 ? "" : "s"). Use arrows to reorder.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            ForEach(Array(viewModel.existingDatingImageUrls.enumerated()), id: \.offset) { index, url in
                HStack(spacing: 10) {
                    DateHubCachedRemoteImage(
                        urlString: url,
                        contentMode: .fill,
                        accessibilityLabel: "Profile photo \(index + 1)"
                    )
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text("Photo \(index + 1)")
                        .font(.caption.weight(.semibold))

                    Spacer(minLength: 0)

                    if index > 0 {
                        Button {
                            viewModel.moveExistingDatingPhoto(from: IndexSet(integer: index), to: index - 1)
                        } label: {
                            Image(systemName: "arrow.up.circle")
                        }
                        .buttonStyle(.borderless)
                    }

                    if index < viewModel.existingDatingImageUrls.count - 1 {
                        Button {
                            viewModel.moveExistingDatingPhoto(from: IndexSet(integer: index), to: index + 2)
                        } label: {
                            Image(systemName: "arrow.down.circle")
                        }
                        .buttonStyle(.borderless)
                    }

                    Button(role: .destructive) {
                        viewModel.removeExistingDatingPhoto(at: index)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    @ViewBuilder
    private var localImagePreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("New additions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.pink)
            Text("\(previewImages.count) selected photo\(previewImages.count == 1 ? "" : "s") waiting to be saved")
                .font(.caption2)
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(previewImages.enumerated()), id: \.offset) { _, image in
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }
}
