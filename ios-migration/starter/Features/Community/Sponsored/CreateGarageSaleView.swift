import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct CreateGarageSaleView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let onClose: () -> Void

    @State private var title = ""
    @State private var description = ""
    @State private var contactName = ""
    @State private var contactPhone = ""
    @State private var contactEmail = ""
    @State private var address = ""
    @State private var city = ""
    @State private var state = ""
    @State private var postalCode = ""
    @State private var latitude = ""
    @State private var longitude = ""

    @State private var attachments: [CommunityAttachmentDraft] = []
    @State private var imageItems: [PhotosPickerItem] = []
    @State private var videoItems: [PhotosPickerItem] = []
    @State private var showDocImporter = false

    private var isFormValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !contactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Create Garage Sale")
                            .font(.headline.weight(.semibold))
                        Text("Share your sale inventory, contact details, and location so buyers can find you quickly.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Garage Sale Media")
                            .font(.headline.weight(.semibold))
                        mediaSection
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Garage Sale Details")
                            .font(.headline.weight(.semibold))
                        basicSection
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Contact Information")
                            .font(.headline.weight(.semibold))
                        contactSection
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Address & Map")
                            .font(.headline.weight(.semibold))
                        addressSection
                    }
                }

                Button {
                    Task {
                        let success = await viewModel.createGarageSale(
                            user: user,
                            title: title,
                            description: description,
                            contactName: contactName,
                            contactPhone: contactPhone,
                            contactEmail: contactEmail,
                            address: address,
                            city: city,
                            state: state,
                            postalCode: postalCode,
                            latitude: Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)),
                            longitude: Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)),
                            media: attachments
                        )
                        if success { onClose() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmittingGarageSale {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "storefront.fill")
                            Text("Publish Garage Sale")
                                .fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.blue, Color.cyan],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!isFormValid || viewModel.isSubmittingGarageSale)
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
        .navigationTitle("Create Garage Sale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { onClose() }
            }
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
        .onChange(of: imageItems) { _, items in
            Task {
                await appendPhotoAttachments(from: items, type: .image)
                imageItems = []
            }
        }
        .onChange(of: videoItems) { _, items in
            Task {
                await appendPhotoAttachments(from: items, type: .video)
                videoItems = []
            }
        }
        .fileImporter(
            isPresented: $showDocImporter,
            allowedContentTypes: [.pdf, .item],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                let granted = url.startAccessingSecurityScopedResource()
                defer {
                    if granted { url.stopAccessingSecurityScopedResource() }
                }

                do {
                    let data = try Data(contentsOf: url)
                    attachments.append(
                        CommunityAttachmentDraft(
                            type: .document,
                            data: data,
                            fileName: url.lastPathComponent,
                            contentType: "application/pdf"
                        )
                    )
                } catch {
                    viewModel.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    @ViewBuilder
    private var mediaSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(attachments) { attachment in
                    mediaAttachmentCard(attachment)
                }
                mediaAddButtons
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 170)
    }

    @ViewBuilder
    private var mediaAddButtons: some View {
        PhotosPicker(
            selection: $imageItems,
            maxSelectionCount: 10,
            matching: .images
        ) {
            mediaAddCard(icon: "photo.fill", title: "Add Photos")
        }
        .buttonStyle(.plain)

        PhotosPicker(
            selection: $videoItems,
            maxSelectionCount: 10,
            matching: .videos
        ) {
            mediaAddCard(icon: "video.fill", title: "Add Videos")
        }
        .buttonStyle(.plain)

        Button {
            showDocImporter = true
        } label: {
            mediaAddCard(icon: "doc.fill", title: "Add Docs")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func mediaAttachmentCard(_ attachment: CommunityAttachmentDraft) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if attachment.type == .image, let uiImage = UIImage(data: attachment.data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: attachment.type == .video ? "video.fill" : "doc.fill")
                            .font(.system(size: 30, weight: .semibold))
                        Text(attachment.fileName)
                            .font(.caption2)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .secondarySystemBackground))
                }
            }
            .frame(width: 160, height: 160)
            .clipShape(RoundedRectangle(cornerRadius: 16))

            Button {
                attachments.removeAll { $0.id == attachment.id }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(Color.black.opacity(0.7), in: Circle())
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private func mediaAddCard(icon: String, title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .semibold))
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)
        }
        .frame(width: 160, height: 160)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var basicSection: some View {
        VStack(spacing: 14) {
            formField("Sale Title", text: $title, icon: "text.bubble.fill")
            TextField("Description", text: $description, axis: .vertical)
                .lineLimit(4...6)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
        }
    }

    @ViewBuilder
    private var contactSection: some View {
        VStack(spacing: 14) {
            formField("Contact Name", text: $contactName, icon: "person.fill")
            formField("Phone", text: $contactPhone, icon: "phone.fill")
                .keyboardType(.phonePad)
            formField("Email", text: $contactEmail, icon: "envelope.fill")
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
        }
    }

    @ViewBuilder
    private var addressSection: some View {
        VStack(spacing: 14) {
            formField("Street Address", text: $address, icon: "mappin.and.ellipse")
            formField("City", text: $city, icon: "building.2.fill")
            formField("State", text: $state, icon: "flag.fill")
            formField("Postal Code", text: $postalCode, icon: "mail.stack.fill")
            formField("Latitude (optional)", text: $latitude, icon: "location")
                .keyboardType(.decimalPad)
            formField("Longitude (optional)", text: $longitude, icon: "location.north.line")
                .keyboardType(.decimalPad)
        }
    }

    private func formField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.blue)
            TextField(title, text: text)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func appendPhotoAttachments(from items: [PhotosPickerItem], type: CommunityAttachmentType) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let ext = type == .image ? "jpg" : "mp4"
            let contentType = type == .image ? "image/jpeg" : "video/mp4"
            let name = "garage_\(type.rawValue)_\(now).\(ext)"
            attachments.append(
                CommunityAttachmentDraft(
                    type: type,
                    data: data,
                    fileName: name,
                    contentType: contentType
                )
            )
        }
    }
}

private struct GarageComposerCard<Content: View>: View {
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
