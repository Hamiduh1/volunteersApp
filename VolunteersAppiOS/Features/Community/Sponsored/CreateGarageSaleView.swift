import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import AVKit

struct CreateGarageSaleView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let onClose: () -> Void

    @State private var shopName = ""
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
    @State private var showAIAssistant = false
    @State private var showPublishConfirm = false
    @State private var draftSaveTask: Task<Void, Never>?

    private var shopNameTrimmed: String {
        shopName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var contactPhoneTrimmed: String {
        contactPhone.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var contactEmailTrimmed: String {
        contactEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var latitudeTrimmed: String {
        latitude.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var longitudeTrimmed: String {
        longitude.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedLatitudeValue: Double? {
        guard !latitudeTrimmed.isEmpty else { return nil }
        return Double(latitudeTrimmed)
    }

    private var parsedLongitudeValue: Double? {
        guard !longitudeTrimmed.isEmpty else { return nil }
        return Double(longitudeTrimmed)
    }

    private var latitudeFieldWarning: String? {
        guard !latitudeTrimmed.isEmpty, parsedLatitudeValue == nil else { return nil }
        return "Latitude must be a number (for example 37.3)."
    }

    private var longitudeFieldWarning: String? {
        guard !longitudeTrimmed.isEmpty, parsedLongitudeValue == nil else { return nil }
        return "Longitude must be a number (for example -122.0)."
    }

    private var contactPhoneWarning: String? {
        guard !contactPhoneTrimmed.isEmpty else { return nil }
        return isPhoneDigitsValid(contactPhone) ? nil : "Use at least 7 digits, or leave phone blank."
    }

    private var contactEmailWarning: String? {
        guard !contactEmailTrimmed.isEmpty else { return nil }
        return isReasonableEmail(contactEmailTrimmed) ? nil : "Enter a valid email or leave blank."
    }

    private var isFormValid: Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !contactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        if !contactPhoneTrimmed.isEmpty, !isPhoneDigitsValid(contactPhone) { return false }
        if !contactEmailTrimmed.isEmpty, !isReasonableEmail(contactEmailTrimmed) { return false }
        if !latitudeTrimmed.isEmpty, parsedLatitudeValue == nil { return false }
        if !longitudeTrimmed.isEmpty, parsedLongitudeValue == nil { return false }
        return true
    }

    private var locationSummary: String {
        let parts = [city, state, postalCode]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Add a pickup area" : parts.joined(separator: ", ")
    }

    private var hasLocationSummary: Bool {
        locationSummary != "Add a pickup area"
    }

    private var hasContactRoute: Bool {
        !contactPhoneTrimmed.isEmpty || !contactEmailTrimmed.isEmpty
    }

    private var locationStatusLabel: String {
        hasLocationSummary ? locationSummary : "Add pickup area"
    }

    private var contactStatusLabel: String {
        if hasContactRoute {
            if !contactPhoneTrimmed.isEmpty, !contactEmailTrimmed.isEmpty {
                return "Phone + email ready"
            }
            return !contactPhoneTrimmed.isEmpty ? "Phone ready" : "Email ready"
        }
        return "Add contact route"
    }

    private var mediaStatusLabel: String {
        attachments.isEmpty ? "Add media" : "\(attachments.count) media added"
    }

    private var shopIdentityLabel: String {
        shopNameTrimmed.isEmpty ? "Uses seller name" : shopNameTrimmed
    }

    private var publishGarageConfirmationMessage: String {
        var parts = ["Your shop listing will go live in the Sponsored hub and your shop will open immediately after publish."]
        parts.append("You can publish before setting up Payment Methods, but sellers must finish a payout destination before buyers can complete in-app checkout.")
        if user.role.isStaff {
            parts.append("Eligible staff sellers keep the full checkout amount with no garage-sale platform share.")
        } else if let fees = viewModel.publicFees {
            let pct = garagePercentLabel(fees.garageSalePlatformFeeRate)
            parts.append("When buyers pay through the app, about \(pct) may be retained as a platform share (see Owner Fee Settings).")
        } else {
            parts.append(garageCheckoutFeeFootnote)
        }
        return parts.joined(separator: " ")
    }

    private var garageCheckoutFeeFootnote: String {
        if user.role.isStaff {
            return "Eligible staff sellers are exempt from the garage-sale platform share and receive the full checkout amount."
        }
        guard let fees = viewModel.publicFees else {
            return "When buyers pay through the app, the platform share comes from Owner Fee Settings. Open the Sponsored hub to refresh if this stays generic."
        }
        let pct = garagePercentLabel(fees.garageSalePlatformFeeRate)
        return "Checkout uses a platform share of \(pct) of the amount entered (Owner Fee Settings). The seller receives the net after fees."
    }

    private func garagePercentLabel(_ rate: Double) -> String {
        let p = rate * 100
        if abs(p * 10 - floor(p * 10)) < 0.001 { return String(format: "%.0f%%", p) }
        return String(format: "%.1f%%", p)
    }

    @ViewBuilder
    private var createGarageSaleMainScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                garageSaleFormErrorBanner

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Create Shop Listing")
                            .font(.title3.weight(.bold))
                        Text("Build a real garage shop listing with a shop identity, a fuller gallery, and pickup details. Payment Methods can be finished later, but they must be ready before in-app checkout starts.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            garageStatusPill(title: "Shop", value: shopIdentityLabel, tint: .orange)
                            garageStatusPill(title: "Media", value: mediaStatusLabel, tint: .green)
                            garageStatusPill(title: "Contact", value: contactStatusLabel, tint: .teal)
                            garageStatusPill(title: "Area", value: locationStatusLabel, tint: .mint)
                        }

                        NavigationLink {
                            PaymentMethodsView(user: user)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "creditcard.and.123")
                                    .font(.callout.weight(.semibold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Set up seller payout destination")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Optional before publish. Required before buyers can pay in the app.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.right.circle.fill")
                                    .foregroundStyle(.green)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.green.opacity(0.10))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Checkout snapshot", systemImage: "percent")
                            .font(.subheadline.weight(.semibold))
                        Text(garageCheckoutFeeFootnote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Shop Gallery")
                            .font(.headline.weight(.semibold))
                        mediaSection
                    }
                }

                GarageComposerCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Listing Details")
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
                    showPublishConfirm = true
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmittingGarageSale {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "storefront.fill")
                            Text("Review & Publish Listing")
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
                                    colors: [Color.green, Color.teal.opacity(0.9)],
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
            .padding(.bottom, 28)
        }
    }

    private var createGarageSaleFormBackground: some View {
        LinearGradient(
            colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.35)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var createGarageSaleSubmittingOverlay: some View {
        if viewModel.isSubmittingGarageSale {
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
                            Text("Publishing…")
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

    private var createGarageSaleAISheet: some View {
        NavigationStack {
            AIAssistantView(context: .garageSaleComposer)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showAIAssistant = false }
                    }
                }
        }
    }

    @ViewBuilder
    private var garageSaleAIToolbarButton: some View {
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

    private var createGarageSaleRootWithNav: some View {
        createGarageSaleMainScroll
            .scrollDismissesKeyboard(.interactively)
            .background(createGarageSaleFormBackground)
            .navigationTitle("New shop listing")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { onClose() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    garageSaleAIToolbarButton
                }
            }
    }

    @ViewBuilder
    private func garageSaleSheetsAndOverlayLayer<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $showAIAssistant) {
                createGarageSaleAISheet
            }
            .confirmationDialog(
                "Publish shop listing?",
                isPresented: $showPublishConfirm,
                titleVisibility: .visible
            ) {
                Button("Publish", role: .none) {
                    Task { await submitGarageSale() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(publishGarageConfirmationMessage)
            }
            .overlay {
                createGarageSaleSubmittingOverlay
            }
    }

    @ViewBuilder
    private func garageSaleLifecycleLayer<Content: View>(_ content: Content) -> some View {
        content
            .task {
                if viewModel.publicFees == nil {
                    await viewModel.refresh(for: user)
                }
                seedGarageShopNameIfNeeded()
            }
            .onAppear {
                viewModel.clearGarageSaleFormError()
                restoreGarageTextDraftIfNeeded()
                seedGarageShopNameIfNeeded()
            }
    }

    @ViewBuilder
    private func garageSaleDraftFieldObservers<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: shopName) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: title) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: description) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: contactName) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: contactPhone) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: contactEmail) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: address) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: city) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: state) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: postalCode) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: latitude) { _, _ in scheduleGarageTextDraftSave() }
            .onChange(of: longitude) { _, _ in scheduleGarageTextDraftSave() }
    }

    @ViewBuilder
    private func garageSaleMediaAndImporterLayer<Content: View>(_ content: Content) -> some View {
        content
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
                        viewModel.garageSaleFormError = AppErrorMapper.message(from: error)
                    }
                }
            }
    }

    var body: some View {
        garageSaleMediaAndImporterLayer(
            garageSaleDraftFieldObservers(
                garageSaleLifecycleLayer(
                    garageSaleSheetsAndOverlayLayer(
                        createGarageSaleRootWithNav
                    )
                )
            )
        )
    }

    @ViewBuilder
    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add as many photos or videos as you need. Larger galleries may take longer to upload, and everything appears together in your shop.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(attachments) { attachment in
                mediaAttachmentCard(attachment)
            }
            mediaAddButtons
        }
    }

    @ViewBuilder
    private var garageSaleFormErrorBanner: some View {
        if let error = viewModel.garageSaleFormError?.trimmingCharacters(in: .whitespacesAndNewlines),
           !error.isEmpty {
            Text(error)
                .font(.subheadline)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.red.opacity(0.08))
                )
        }
    }

    @ViewBuilder
    private var mediaAddButtons: some View {
        HStack(spacing: 10) {
            PhotosPicker(
                selection: $imageItems,
                maxSelectionCount: nil,
                matching: .images
            ) {
                mediaAddCard(icon: "photo.fill", title: "Photos")
            }
            .buttonStyle(.plain)

            PhotosPicker(
                selection: $videoItems,
                maxSelectionCount: nil,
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
                                    colors: [Color.green.opacity(0.75), Color.teal.opacity(0.55)],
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
    private var basicSection: some View {
        VStack(spacing: 14) {
            formField("Shop Name (optional)", text: $shopName, icon: "building.2.crop.circle")
            formField("Listing Title", text: $title, icon: "text.bubble.fill")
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
            if let warn = contactPhoneWarning {
                Text(warn)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            formField("Email", text: $contactEmail, icon: "envelope.fill")
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
            if let warn = contactEmailWarning {
                Text(warn)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var addressSection: some View {
        VStack(spacing: 14) {
            formField("Street Address", text: $address, icon: "mappin.and.ellipse")
            formField("City", text: $city, icon: "building.2.fill")
            formField("State", text: $state, icon: "flag.fill")
            formField("Postal Code", text: $postalCode, icon: "mail.stack.fill")
            Text("Share the pickup area customers should use when they plan their visit.")
                .font(.caption)
                .foregroundStyle(.secondary)
            formField("Latitude (optional)", text: $latitude, icon: "location")
                .keyboardType(.decimalPad)
            if let warn = latitudeFieldWarning {
                Text(warn)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            formField("Longitude (optional)", text: $longitude, icon: "location.north.line")
                .keyboardType(.decimalPad)
            if let warn = longitudeFieldWarning {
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

    @ViewBuilder
    private func garageStatusPill(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }

    private func isPhoneDigitsValid(_ raw: String) -> Bool {
        let digits = raw.filter { $0.isNumber }
        return digits.count >= 7
    }

    private func isReasonableEmail(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("@") else { return false }
        let parts = t.split(separator: "@")
        guard parts.count == 2, let domain = parts.last, domain.contains(".") else { return false }
        return t.count >= 5
    }

    private func scheduleGarageTextDraftSave() {
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            persistGarageTextDraft()
        }
    }

    private func persistGarageTextDraft() {
        let draft = CreateGarageSaleFormDraft(
            shopName: shopName,
            title: title,
            description: description,
            contactName: contactName,
            contactPhone: contactPhone,
            contactEmail: contactEmail,
            address: address,
            city: city,
            state: state,
            postalCode: postalCode,
            latitude: latitude,
            longitude: longitude
        )
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: CreateGarageSaleDraftKeys.storageKey)
    }

    private func restoreGarageTextDraftIfNeeded() {
        guard let data = UserDefaults.standard.data(forKey: CreateGarageSaleDraftKeys.storageKey),
              let draft = try? JSONDecoder().decode(CreateGarageSaleFormDraft.self, from: data)
        else { return }
        shopName = draft.shopName
        title = draft.title
        description = draft.description
        contactName = draft.contactName
        contactPhone = draft.contactPhone
        contactEmail = draft.contactEmail
        address = draft.address
        city = draft.city
        state = draft.state
        postalCode = draft.postalCode
        latitude = draft.latitude
        longitude = draft.longitude
    }

    private func seedGarageShopNameIfNeeded() {
        guard shopNameTrimmed.isEmpty else { return }
        guard let existing = viewModel.garageSales.first(where: { ($0.ownerId ?? "") == user.uid }) else { return }
        shopName = existing.sponsoredGarageShopName
    }

    private func clearGarageTextDraft() {
        UserDefaults.standard.removeObject(forKey: CreateGarageSaleDraftKeys.storageKey)
    }

    private func submitGarageSale() async {
        let success = await viewModel.createGarageSale(
            user: user,
            shopName: shopName,
            title: title,
            description: description,
            contactName: contactName,
            contactPhone: contactPhone,
            contactEmail: contactEmail,
            address: address,
            city: city,
            state: state,
            postalCode: postalCode,
            latitude: parsedLatitudeValue,
            longitude: parsedLongitudeValue,
            media: attachments
        )
        if success {
            viewModel.clearGarageSaleFormError()
            clearGarageTextDraft()
            onClose()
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
                            logicalFileName: "garage_video_\(now).mp4"
                        )
                        attachments.append(draft)
                        continue
                    } catch {
                        viewModel.garageSaleFormError = AppErrorMapper.message(from: error)
                        continue
                    }
                }
            }

            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                viewModel.garageSaleFormError =
                    "Could not load this attachment. For video, pick a shorter clip; very large files may time out while uploading."
                continue
            }
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let name = "garage_\(type.rawValue)_\(now).\(type == .image ? "jpg" : "mp4")"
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

private enum CreateGarageSaleDraftKeys {
    static let storageKey = "sponsored.createGarage.formDraft.v2"
}

private struct CreateGarageSaleFormDraft: Codable {
    var shopName: String
    var title: String
    var description: String
    var contactName: String
    var contactPhone: String
    var contactEmail: String
    var address: String
    var city: String
    var state: String
    var postalCode: String
    var latitude: String
    var longitude: String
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
