import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import AVKit

private struct IdentifiableSavedAdMedia: Identifiable {
    let id: UUID
    var record: GarageSaleMediaRecord

    init(record: GarageSaleMediaRecord) {
        id = UUID()
        self.record = record
    }

    static func items(from ad: AdvertisementRecord?) -> [IdentifiableSavedAdMedia] {
        guard let ad else { return [] }
        let records: [GarageSaleMediaRecord]
        if let media = ad.media, !media.isEmpty {
            records = media
        } else {
            let urls = ad.mediaUrls ?? []
            records = urls.enumerated().map { idx, url in
                GarageSaleMediaRecord(url: url, type: "image", name: "Image \(idx + 1)")
            }
        }
        return records.map { IdentifiableSavedAdMedia(record: $0) }
    }
}

struct CreateAdvertisementView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let existingAd: AdvertisementRecord?
    let onClose: () -> Void

    @State private var title: String
    @State private var description: String
    @State private var targetUrl: String
    @State private var ownerPhone: String
    @State private var attachments: [CommunityAttachmentDraft] = []
    @State private var retainedSavedAdMedia: [IdentifiableSavedAdMedia]

    @State private var imageItems: [PhotosPickerItem] = []
    @State private var videoItems: [PhotosPickerItem] = []
    @State private var showDocImporter = false
    @State private var showAIAssistant = false
    @State private var showPublishConfirm = false
    @State private var checkoutLink: BulletinCheckoutLink?
    @State private var draftSaveTask: Task<Void, Never>?

    @Environment(\.openURL) private var openURL

    init(
        user: AppSessionUser,
        viewModel: SponsoredContentViewModel,
        existingAd: AdvertisementRecord? = nil,
        onClose: @escaping () -> Void
    ) {
        self.user = user
        self.viewModel = viewModel
        self.existingAd = existingAd
        self.onClose = onClose
        _title = State(initialValue: existingAd?.title ?? "")
        _description = State(initialValue: existingAd?.description ?? "")
        _targetUrl = State(initialValue: existingAd?.targetUrl ?? "")
        _ownerPhone = State(initialValue: existingAd?.ownerPhone ?? "")
        _retainedSavedAdMedia = State(initialValue: IdentifiableSavedAdMedia.items(from: existingAd))
    }

    private var ownerPhoneTrimmed: String {
        ownerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedTargetURLString: String {
        let t = targetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "" }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return t }
        return "https://\(t)"
    }

    private var parsedTargetURL: URL? {
        let s = normalizedTargetURLString
        guard !s.isEmpty, let u = URL(string: s), u.host != nil, !u.host!.isEmpty else { return nil }
        return u
    }

    private var targetUrlFieldWarning: String? {
        let raw = targetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, parsedTargetURL == nil else { return nil }
        return "Enter a valid link (for example https://example.com)."
    }

    private var ownerPhoneFieldWarning: String? {
        guard !ownerPhoneTrimmed.isEmpty else { return nil }
        return isPhoneDigitsValid(ownerPhone) ? nil : "Use at least 7 digits for a phone number, or leave blank."
    }

    private var isFormValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !targetUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && parsedTargetURL != nil
        && (ownerPhoneTrimmed.isEmpty || isPhoneDigitsValid(ownerPhone))
        && (!attachments.isEmpty || !retainedSavedAdMedia.isEmpty)
        && attachments.count + retainedSavedAdMedia.count <= 8
    }

    private var publishConfirmationMessage: String {
        var parts: [String] = []
        if existingAd == nil {
            parts.append("Your ad will be published with the details below.")
            if user.role.isStaff {
                parts.append("Staff accounts publish sponsored ads without the listing fee.")
            } else if let fees = viewModel.publicFees, fees.sponsoredAdListingFeeUsd > 0 {
                let f = NumberFormatter()
                f.numberStyle = .currency
                f.currencyCode = "USD"
                let s = f.string(from: NSNumber(value: fees.sponsoredAdListingFeeUsd)) ?? ""
                parts.append("Choose a saved card or, where available, a verified mobile money method for the \(s) listing fee.")
            } else {
                parts.append(adListingFeeFootnote)
            }
        } else {
            parts.append("Save changes to this ad? Uploading new media may take a moment.")
        }
        return parts.joined(separator: " ")
    }

    private var adListingFeeFootnote: String {
        if user.role.isStaff {
            return "Staff accounts are exempt from the sponsored-ad listing fee."
        }
        guard let fees = viewModel.publicFees else {
            return "Listing fee is set in Owner Fee Settings. Sync the Sponsored hub if this line stays empty."
        }
        let amt = fees.sponsoredAdListingFeeUsd
        if amt <= 0 {
            return "No listing fee is configured for ads right now (Owner Fee Settings shows zero)."
        }
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        let s = f.string(from: NSNumber(value: amt)) ?? String(format: "$%.2f", amt)
        return "Publishing collects \(s) by saved card, or by verified mobile money where your collection country is eligible."
    }

    @ViewBuilder
    private var createAdvertisementMainScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SponsoredComposerCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(existingAd == nil ? "Create Sponsored Ad" : "Edit Sponsored Ad")
                            .font(.headline.weight(.semibold))
                        Text("Upload your media and craft a clear message with a strong call to action.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                SponsoredComposerCard {
                    Label(adListingFeeFootnote, systemImage: "dollarsign.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SponsoredComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Visuals & Attachments")
                            .font(.headline.weight(.semibold))
                        mediaSection
                    }
                }

                SponsoredComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Ad Content")
                            .font(.headline.weight(.semibold))
                        contentSection
                    }
                }

                Button {
                    showPublishConfirm = true
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmittingAd {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: existingAd == nil ? "megaphone.fill" : "square.and.pencil")
                            Text(existingAd == nil ? "Publish Ad" : "Save Changes")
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
                .disabled(!isFormValid || viewModel.isSubmittingAd)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
    }

    private var createAdvertisementFormBackground: some View {
        LinearGradient(
            colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var createAdvertisementSubmittingOverlay: some View {
        if viewModel.isSubmittingAd {
            ZStack {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                VStack(spacing: 18) {
                    if let fraction = viewModel.uploadProgressFraction {
                        ProgressView(value: fraction, total: 1.0) {
                            Text("Uploading…")
                        }
                        .tint(.white)
                        .foregroundStyle(.white)
                    } else {
                        ProgressView {
                            Text(existingAd != nil ? "Saving…" : "Publishing…")
                        }
                        .tint(.white)
                        .foregroundStyle(.white)
                    }
                    Button("Cancel", role: .cancel) {
                        viewModel.cancelActiveUpload()
                    }
                    .buttonStyle(.bordered)
                }
                .padding(26)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(28)
            }
        }
    }

    private var createAdvertisementAISheet: some View {
        NavigationStack {
            AIAssistantView(context: .advertisingComposer)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showAIAssistant = false }
                    }
                }
        }
    }

    var body: some View {
        createAdvertisementMainScroll
        .scrollDismissesKeyboard(.interactively)
        .background(createAdvertisementFormBackground)
        .navigationTitle(existingAd == nil ? "New sponsored ad" : "Edit ad")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { onClose() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAIAssistant = true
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
        .sheet(isPresented: $showAIAssistant) {
            createAdvertisementAISheet
        }
        .sheet(item: $checkoutLink, onDismiss: {
            viewModel.statusMessage = "If you paid, your ad goes live after Stripe confirms payment. Check your listings before paying again."
            onClose()
        }) { link in
            MarketplaceCheckoutSafariView(url: link.url).ignoresSafeArea()
        }
        .confirmationDialog(
            existingAd == nil ? "Publish ad?" : "Save changes?",
            isPresented: $showPublishConfirm,
            titleVisibility: .visible
        ) {
            if existingAd != nil || user.role.isStaff || viewModel.publicFees?.sponsoredAdListingFeeUsd == 0 {
                Button(existingAd == nil ? "Publish" : "Save", role: .none) {
                    Task { await submitAdvertisement(fundingPreference: .stripeCard) }
                }
            } else {
                Button(SponsoredAdFundingPreference.stripeCard.buttonTitle, role: .none) {
                    Task { await submitAdvertisement(fundingPreference: .stripeCard) }
                }
                if viewModel.adFeeMobileMoneyOption?.isAvailable == true {
                    Button(SponsoredAdFundingPreference.afriexMobileMoney.buttonTitle, role: .none) {
                        Task { await submitAdvertisement(fundingPreference: .afriexMobileMoney) }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(publishConfirmationMessage)
        }
        .overlay {
            createAdvertisementSubmittingOverlay
        }
        .task {
            if viewModel.publicFees == nil {
                await viewModel.refresh(for: user)
            }
            if existingAd == nil {
                await viewModel.loadAdFeeMobileMoneyOption()
            }
        }
        .onAppear {
            restoreTextDraftIfNeeded()
        }
        .onChange(of: title) { _, _ in scheduleTextDraftSave() }
        .onChange(of: description) { _, _ in scheduleTextDraftSave() }
        .onChange(of: targetUrl) { _, _ in scheduleTextDraftSave() }
        .onChange(of: ownerPhone) { _, _ in scheduleTextDraftSave() }
        .onChange(of: imageItems) { _, items in
            let pickedItems = items
            imageItems = []
            Task {
                await appendPhotoAttachments(from: pickedItems, type: .image)
            }
        }
        .onChange(of: videoItems) { _, items in
            let pickedItems = items
            videoItems = []
            Task {
                await appendPhotoAttachments(from: pickedItems, type: .video)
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Add up to 8 photos, videos or documents. Multi-media ads are presented as collections in Sponsored.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !retainedSavedAdMedia.isEmpty {
                Text("Saved on this ad — tap remove to take it off the listing")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(retainedSavedAdMedia) { item in
                    existingMediaAttachmentCard(item.record) {
                        retainedSavedAdMedia.removeAll { $0.id == item.id }
                    }
                }
            }

            ForEach(attachments) { attachment in
                mediaAttachmentCard(attachment)
            }

            mediaAddButtons
        }
    }

    @ViewBuilder
    private func existingMediaAttachmentCard(_ media: GarageSaleMediaRecord, onRemoveFromListing: (() -> Void)? = nil) -> some View {
        let type = (media.type ?? "image").lowercased()
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Saved")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.blue.opacity(0.15)))
                    .foregroundStyle(.blue)

                Group {
                    if type == "image", let raw = media.url, let url = URL(string: raw) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            case .empty:
                                ProgressView()
                                    .frame(maxWidth: .infinity, minHeight: 160)
                            default:
                                fallbackExistingMediaCard(media: media)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { openURL(url) }
                    } else if type == "video", let raw = media.url, let url = URL(string: raw) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.black.opacity(0.55), Color.black.opacity(0.35)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            VStack(spacing: 10) {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 52))
                                    .foregroundStyle(.white)
                                Text(media.name ?? "Video")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.95))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .contentShape(Rectangle())
                        .onTapGesture { openURL(url) }
                    } else {
                        fallbackExistingMediaCard(media: media)
                    }
                }
            }

            if let onRemoveFromListing {
                Button {
                    onRemoveFromListing()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Color.red.opacity(0.85), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel("Remove from listing")
            }
        }
    }

    @ViewBuilder
    private func fallbackExistingMediaCard(media: GarageSaleMediaRecord) -> some View {
        let type = (media.type ?? "").lowercased()
        VStack(spacing: 12) {
            Image(systemName: type == "video" ? "video.fill" : "doc.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.secondary)
            Text((media.name ?? "").isEmpty ? "Attachment" : (media.name ?? "Attachment"))
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 12)
            if let raw = media.url, let url = URL(string: raw) {
                Text("Tap to open")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 140)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if let raw = media.url, let url = URL(string: raw) { openURL(url) }
        }
    }

    @ViewBuilder
    private var mediaAddButtons: some View {
        HStack(spacing: 10) {
            PhotosPicker(
                selection: $imageItems,
                maxSelectionCount: 8,
                matching: .images
            ) {
                mediaAddCard(icon: "photo.fill", title: "Images")
            }
            .buttonStyle(.plain)

            PhotosPicker(
                selection: $videoItems,
                maxSelectionCount: 8,
                matching: .videos
            ) {
                mediaAddCard(icon: "video.fill", title: "Videos")
            }
            .buttonStyle(.plain)

            Button {
                showDocImporter = true
            } label: {
                mediaAddCard(icon: "doc.fill", title: "Docs")
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func mediaAttachmentCard(_ attachment: CommunityAttachmentDraft) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if attachment.type == .image, let uiImage = UIImage(data: attachment.data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else if attachment.type == .video {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.indigo.opacity(0.75), Color.purple.opacity(0.55)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        VStack(spacing: 10) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(.white)
                            Text(attachment.fileName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)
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
                    .frame(minHeight: 140)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }

            Button {
                removeAttachment(attachment)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(Color.black.opacity(0.7), in: Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .padding(10)
            .accessibilityLabel("Remove attachment")
        }
    }

    @ViewBuilder
    private func mediaAddCard(icon: String, title: String) -> some View {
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

    @ViewBuilder
    private var contentSection: some View {
        VStack(spacing: 14) {
            formField("Ad Title", text: $title, icon: "text.bubble.fill")
            TextField("Detailed Description", text: $description, axis: .vertical)
                .lineLimit(4...6)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            formField("Target URL / Link", text: $targetUrl, icon: "link")
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
            if let warn = targetUrlFieldWarning {
                Text(warn)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !targetUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, parsedTargetURL != nil {
                Text("We’ll open \(normalizedTargetURLString) when viewers tap your ad.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            formField("Contact Phone Number", text: $ownerPhone, icon: "phone.fill")
                .keyboardType(.phonePad)
            if let warn = ownerPhoneFieldWarning {
                Text(warn)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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

    private func isPhoneDigitsValid(_ raw: String) -> Bool {
        let digits = raw.filter { $0.isNumber }
        return digits.count >= 7
    }

    private func scheduleTextDraftSave() {
        guard existingAd == nil else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            persistTextDraft()
        }
    }

    private func persistTextDraft() {
        guard existingAd == nil else { return }
        let draft = CreateAdvertisementFormDraft(
            title: title,
            description: description,
            targetUrl: targetUrl,
            ownerPhone: ownerPhone
        )
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: CreateAdvertisementDraftKeys.storageKey)
    }

    private func restoreTextDraftIfNeeded() {
        guard existingAd == nil else { return }
        guard let data = UserDefaults.standard.data(forKey: CreateAdvertisementDraftKeys.storageKey),
              let draft = try? JSONDecoder().decode(CreateAdvertisementFormDraft.self, from: data)
        else { return }
        title = draft.title
        description = draft.description
        targetUrl = draft.targetUrl
        ownerPhone = draft.ownerPhone
    }

    private func clearTextDraftIfNeeded() {
        guard existingAd == nil else { return }
        UserDefaults.standard.removeObject(forKey: CreateAdvertisementDraftKeys.storageKey)
    }

    private func submitAdvertisement(fundingPreference: SponsoredAdFundingPreference) async {
        let urlString = normalizedTargetURLString
        let phone = ownerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        if let adId = existingAd?.id, !adId.isEmpty {
            let success = await viewModel.updateAdvertisement(
                user: user,
                adId: adId,
                title: title,
                description: description,
                targetUrl: urlString,
                ownerPhone: phone,
                media: attachments,
                retainedExistingMedia: retainedSavedAdMedia.map(\.record)
            )
            if success { onClose() }
        } else {
            guard let result = await viewModel.createAdvertisement(
                user: user,
                title: title,
                description: description,
                targetUrl: urlString,
                ownerPhone: phone,
                media: attachments,
                fundingPreference: fundingPreference
            ) else { return }
            switch result {
            case .checkout(let url): checkoutLink = BulletinCheckoutLink(url: url)
            case .posted, .awaitingMobileMoney:
                clearTextDraftIfNeeded()
                onClose()
            }
        }
    }

    private func appendPhotoAttachments(from items: [PhotosPickerItem], type: CommunityAttachmentType) async {
        for item in items {
            if type == .video {
                if let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self) {
                    do {
                        let now = Int(Date().timeIntervalSince1970 * 1000)
                        let draft = try CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                            copyingFrom: movie.url,
                            logicalFileName: "ad_video_\(now).mp4"
                        )
                        attachments.append(draft)
                        continue
                    } catch {
                        viewModel.errorMessage = AppErrorMapper.message(from: error)
                        continue
                    }
                }
            }

            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                viewModel.errorMessage =
                    "Could not load this attachment. For video, pick a shorter clip; very large files may time out while uploading."
                continue
            }
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let name = "ad_\(type.rawValue)_\(now).\(type == .image ? "jpg" : "mp4")"
            if type == .image {
                attachments.append(makeImageAttachmentDraft(data: data, fileName: name))
            } else {
                attachments.append(
                    CommunityAttachmentDraft(
                        type: type,
                        data: data,
                        fileName: name,
                        contentType: "video/mp4"
                    )
                )
            }
        }
    }

    private func makeImageAttachmentDraft(data: Data, fileName: String) -> CommunityAttachmentDraft {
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

    private func removeAttachment(_ attachment: CommunityAttachmentDraft) {
        if let temp = attachment.uploadSourceFileURL {
            try? FileManager.default.removeItem(at: temp)
        }
        attachments.removeAll { $0.id == attachment.id }
        imageItems = []
        videoItems = []
    }
}

private enum CreateAdvertisementDraftKeys {
    static let storageKey = "sponsored.createAd.formDraft.v1"
}

private struct CreateAdvertisementFormDraft: Codable {
    var title: String
    var description: String
    var targetUrl: String
    var ownerPhone: String
}

private struct SponsoredComposerCard<Content: View>: View {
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
