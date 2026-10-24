import SwiftUI
import PhotosUI

struct BlindDateProfileEditorView: View {
    @Bindable var viewModel: DateHubViewModel
    @Binding var mediaItems: [PhotosPickerItem]
    let previewImages: [UIImage]
    let onSave: () -> Void

    var body: some View {
        Section("Blind Date Profile") {
            DateHubSharedViews.loopContentCard(tint: .purple) {
                Text("Shared Dating Profile")
                    .font(.subheadline.weight(.semibold))
                Text("Name, bio, gender, and preferences are shared with your Dating Loop profile. Blind Date adds a larger photo and video collection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .indigo) {
                Text("Preferences")
                    .font(.subheadline.weight(.semibold))
                Picker("Your Gender", selection: $viewModel.profileGender) {
                    ForEach(DatingGender.allCases) { gender in
                        Text(gender.title).tag(gender)
                    }
                }
                Picker("Looking For", selection: $viewModel.profileLookingFor) {
                    ForEach(DatingLookingFor.allCases) { lookingFor in
                        Text(lookingFor.title).tag(lookingFor)
                    }
                }
                Text("These preferences apply to both Dating Loop and Blind Date browse.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .orange) {
                Text("Blind Date Collection")
                    .font(.subheadline.weight(.semibold))
                Text("Add up to \(DateHubViewModel.blindDateMaxMediaCount) photos or videos. The first \(DateHubViewModel.datingLoopMaxPhotoCount) photos also sync to Dating Loop.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                PhotosPicker(
                    selection: $mediaItems,
                    maxSelectionCount: DateHubViewModel.blindDateMaxMediaCount,
                    matching: .any(of: [.images, .videos])
                ) {
                    Label("Select photos or videos", systemImage: "photo.on.rectangle.angled")
                }
                .buttonStyle(.bordered)

                if !viewModel.existingBlindMediaUrls.isEmpty {
                    editableMediaGrid
                }

                if !previewImages.isEmpty {
                    localImagePreview
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .purple) {
                if let progress = viewModel.blindProfileSaveUploadProgress, progress.total > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Uploading media \(progress.completed)/\(progress.total)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    }
                }

                Button(viewModel.isLoading ? "Saving..." : "Save Profile") {
                    onSave()
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .disabled(
                    viewModel.isLoading
                    || viewModel.profileBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (viewModel.existingBlindMediaUrls.isEmpty && previewImages.isEmpty)
                )
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var editableMediaGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Current collection")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text("\(viewModel.existingBlindMediaUrls.count) saved item\(viewModel.existingBlindMediaUrls.count == 1 ? "" : "s"). Use arrows to reorder.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            ForEach(Array(viewModel.existingBlindMediaUrls.enumerated()), id: \.offset) { index, url in
                HStack(spacing: 10) {
                    mediaThumb(for: url)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text(mediaLabel(for: url, index: index))
                        .font(.caption.weight(.semibold))

                    Spacer(minLength: 0)

                    if index > 0 {
                        Button {
                            viewModel.moveExistingBlindMedia(from: IndexSet(integer: index), to: index - 1)
                        } label: {
                            Image(systemName: "arrow.up.circle")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Move item \(index + 1) up")
                    }

                    if index < viewModel.existingBlindMediaUrls.count - 1 {
                        Button {
                            viewModel.moveExistingBlindMedia(from: IndexSet(integer: index), to: index + 2)
                        } label: {
                            Image(systemName: "arrow.down.circle")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Move item \(index + 1) down")
                    }

                    Button(role: .destructive) {
                        viewModel.removeExistingBlindMedia(at: index)
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove item \(index + 1)")
                }
            }
        }
    }

    @ViewBuilder
    private func mediaThumb(for url: String) -> some View {
        if DateHubViewModel.isVideoMediaURL(url) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.purple.opacity(0.18))
                Image(systemName: "play.rectangle.fill")
                    .font(.title3)
                    .foregroundStyle(.purple)
            }
        } else {
            DateHubCachedRemoteImage(
                urlString: url,
                contentMode: .fill,
                accessibilityLabel: "Profile media"
            )
        }
    }

    @ViewBuilder
    private var localImagePreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("New additions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.purple)
            Text("\(previewImages.count) selected item\(previewImages.count == 1 ? "" : "s") waiting to be saved")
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

    private func mediaLabel(for url: String, index: Int) -> String {
        DateHubViewModel.isVideoMediaURL(url) ? "Video \(index + 1)" : "Photo \(index + 1)"
    }
}
