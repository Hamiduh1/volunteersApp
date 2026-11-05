import SwiftUI
import PhotosUI
import MapKit
import UniformTypeIdentifiers
import FirebaseCore

struct PostGarageSaleView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let editing: GarageSaleRecord?
    let onClose: () -> Void

    static let mediaLimit = 8
    static let maxSaleDays = 7

    @State private var step = 1
    @State private var saleType: GarageSaleType?
    @State private var firstDay: Date
    @State private var lastDay: Date
    @State private var opensAt: Date
    @State private var closesAt: Date
    @State private var notes: String
    @State private var title: String
    @State private var details: String
    @State private var categories: Set<GarageCategory>
    @State private var retainedMedia: [GarageSaleMediaRecord]
    @State private var newMedia: [CommunityAttachmentDraft] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var shopName: String
    @State private var address: String
    @State private var city: String
    @State private var state: String
    @State private var postalCode: String
    @State private var latitude: Double?
    @State private var longitude: Double?
    @State private var contactName: String
    @State private var contactPhone: String
    @State private var contactEmail: String
    @State private var paymentOptions: Set<GaragePaymentOption>
    @State private var formError: String?
    @State private var isLocating = false
    @State private var showAIAssistant = false
    @State private var submitted = false
    @StateObject private var locationRequester = MarketplaceLocationRequester()
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case title, details, notes, shop, address, city, state, postal, name, phone, email }

    init(
        user: AppSessionUser,
        viewModel: SponsoredContentViewModel,
        editing: GarageSaleRecord? = nil,
        onClose: @escaping () -> Void
    ) {
        self.user = user
        self.viewModel = viewModel
        self.editing = editing
        self.onClose = onClose

        let calendar = Calendar.current
        let defaultDay = PostGarageSaleView.nextSaturday()
        let start = editing?.startsAt?.dateValue()
        let end = editing?.endsAt?.dateValue()
        _saleType = State(initialValue: editing.map { $0.garageType })
        _firstDay = State(initialValue: start.map { calendar.startOfDay(for: $0) } ?? defaultDay)
        _lastDay = State(initialValue: end.map { calendar.startOfDay(for: $0) } ?? defaultDay)
        _opensAt = State(initialValue: start ?? calendar.date(bySettingHour: 8, minute: 0, second: 0, of: defaultDay) ?? defaultDay)
        _closesAt = State(initialValue: end ?? calendar.date(bySettingHour: 14, minute: 0, second: 0, of: defaultDay) ?? defaultDay)
        _notes = State(initialValue: editing?.notes ?? "")
        _title = State(initialValue: editing?.title ?? "")
        _details = State(initialValue: editing?.description ?? "")
        _categories = State(initialValue: Set(editing?.garageCategories ?? []))
        _retainedMedia = State(initialValue: editing?.normalizedSponsoredMedia ?? [])
        _shopName = State(initialValue: editing?.shopName ?? "")
        _address = State(initialValue: editing?.address ?? "")
        _city = State(initialValue: editing?.city ?? "")
        _state = State(initialValue: editing?.state ?? "")
        _postalCode = State(initialValue: editing?.postalCode ?? "")
        _latitude = State(initialValue: editing?.garageCoordinate?.coordinate.latitude)
        _longitude = State(initialValue: editing?.garageCoordinate?.coordinate.longitude)
        _contactName = State(initialValue: editing?.contactName ?? "")
        _contactPhone = State(initialValue: editing?.contactPhone ?? "")
        _contactEmail = State(initialValue: editing?.contactEmail ?? "")
        let existingOptions = editing?.garagePaymentOptions ?? []
        _paymentOptions = State(initialValue: existingOptions.isEmpty ? [.cash, .inAppCard] : Set(existingOptions))
    }

    private var isEditing: Bool { editing != nil }
    private var selectedType: GarageSaleType { saleType ?? .garage }
    private var mediaCount: Int { retainedMedia.count + newMedia.count }

    private var startsAt: Date { Self.combine(day: firstDay, time: opensAt) }
    private var endsAt: Date { Self.combine(day: lastDay, time: closesAt) }

    private var draft: GarageSaleDraft {
        GarageSaleDraft(
            saleType: selectedType,
            title: title,
            description: details,
            shopName: shopName,
            contactName: contactName,
            contactPhone: contactPhone,
            contactEmail: contactEmail,
            address: address,
            city: city,
            state: state,
            postalCode: postalCode,
            latitude: latitude,
            longitude: longitude,
            startsAt: startsAt,
            endsAt: endsAt,
            categories: GarageCategory.allCases.filter { categories.contains($0) },
            paymentOptions: GaragePaymentOption.allCases.filter { paymentOptions.contains($0) },
            notes: notes
        )
    }

    private var previewRecord: GarageSaleRecord {
        let d = draft
        var record = editing ?? GarageSaleRecord()
        record.saleType = d.saleType.rawValue
        record.title = d.title.isEmpty ? "\(d.saleType.title) this weekend" : d.title
        record.description = d.description
        record.shopName = d.shopName
        record.contactName = d.contactName
        record.city = d.city
        record.state = d.state
        record.startsAt = Timestamp(date: d.startsAt)
        record.endsAt = Timestamp(date: d.endsAt)
        record.categories = d.categories.map(\.rawValue)
        record.paymentOptions = d.paymentOptions.map(\.rawValue)
        record.status = "ACTIVE"
        record.media = retainedMedia
        if editing == nil { record.timestamp = Timestamp(date: Date()) }
        return record
    }

    var body: some View {
        VStack(spacing: 0) {
            progressHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case 1: GarageWhenStep(
                        saleType: $saleType,
                        firstDay: $firstDay,
                        lastDay: $lastDay,
                        opensAt: $opensAt,
                        closesAt: $closesAt,
                        notes: $notes,
                        earliestDay: earliestDay,
                        onChange: { formError = nil }
                    )
                    case 2: detailsStep
                    case 3: whereStep
                    default: reviewStep
                    }
                }
                .padding(16)
                .animation(.snappy, value: step)
            }
            .scrollDismissesKeyboard(.interactively)
            bottomBar
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(isEditing ? "Edit sale" : "Post a sale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel", action: onClose)
                    .disabled(viewModel.isSubmittingGarageSale)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAIAssistant = true
                } label: {
                    Image(systemName: "sparkles")
                }
                .accessibilityLabel("AI Assistant")
            }
        }
        .interactiveDismissDisabled(viewModel.isSubmittingGarageSale)
        .overlay { uploadOverlay }
        .onChange(of: pickerItems) { _, items in
            let picked = items
            pickerItems = []
            Task { await addMedia(picked) }
        }
        .onChange(of: locationRequester.latestCoordinate?.latitude) { _, _ in
            guard isLocating, let coordinate = locationRequester.latestCoordinate else { return }
            Task { await fillAddress(from: coordinate) }
        }
        .sheet(isPresented: $showAIAssistant) {
            NavigationStack {
                AIAssistantView(context: .garageSaleComposer)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAIAssistant = false }
                        }
                    }
            }
        }
        .task {
            if viewModel.publicFees == nil { await viewModel.refresh(for: user) }
        }
        .onAppear {
            viewModel.clearGarageSaleFormError()
            if !isEditing {
                restoreDraft()
                seedFromPreviousSale()
            }
        }
        .onDisappear {
            if !isEditing, !submitted { saveDraft() }
        }
    }

    private var earliestDay: Date {
        let today = Calendar.current.startOfDay(for: Date())
        guard let start = editing?.startsAt?.dateValue() else { return today }
        return min(Calendar.current.startOfDay(for: start), today)
    }

    // MARK: - Header and footer

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(1...4, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? selectedType.tint : Color(.tertiarySystemFill))
                        .frame(height: 4)
                }
            }
            Text("Step \(step) of 4")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step) of 4")
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let message = formError ?? viewModel.garageSaleFormError {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                if step > 1 {
                    Button {
                        formError = nil
                        viewModel.clearGarageSaleFormError()
                        step -= 1
                    } label: {
                        Text("Back").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isSubmittingGarageSale)
                }
                Button {
                    advance()
                } label: {
                    Group {
                        if viewModel.isSubmittingGarageSale {
                            ProgressView().tint(.white)
                        } else {
                            Text(step < 4 ? "Next" : (isEditing ? "Save changes" : "Publish sale"))
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(selectedType.tint)
                .disabled(viewModel.isSubmittingGarageSale)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var uploadOverlay: some View {
        if viewModel.isSubmittingGarageSale, let fraction = viewModel.uploadProgressFraction {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 16) {
                    ProgressView(value: fraction, total: 1) {
                        Text("Uploading photos…")
                    }
                    Button("Cancel", role: .cancel) { viewModel.cancelActiveUpload() }
                        .buttonStyle(.bordered)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(32)
            }
        }
    }

    // MARK: - Step 2: details

    private var detailsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What are you selling?")
                .font(.title2.weight(.bold))

            field("Title") {
                TextField("Moving sale – furniture, kids' things, tools", text: $title)
                    .focused($focusedField, equals: .title)
            }
            field("Description") {
                TextField("Highlights, big items, prices or \"everything half price after noon\"", text: $details, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($focusedField, equals: .details)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Categories")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(categories.count)/\(GarageCategory.selectionLimit)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                GarageChipFlow(spacing: 8) {
                    ForEach(GarageCategory.allCases) { category in
                        let isOn = categories.contains(category)
                        Button {
                            if isOn {
                                categories.remove(category)
                            } else if categories.count < GarageCategory.selectionLimit {
                                categories.insert(category)
                            }
                        } label: {
                            Label(category.title, systemImage: category.iconName)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .foregroundStyle(isOn ? Color.white : Color.primary)
                                .background(isOn ? selectedType.tint : Color(.secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                hint("Buyers filter by these, so pick what you have the most of.")
            }

            mediaSection
        }
    }

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Photos and videos")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(mediaCount)/\(Self.mediaLimit)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(retainedMedia.enumerated()), id: \.offset) { index, record in
                        mediaTile {
                            MarketplaceCoverImage(media: record)
                        } onRemove: {
                            retainedMedia.remove(at: index)
                        }
                    }
                    ForEach(newMedia) { item in
                        mediaTile {
                            if item.type == .image, let image = UIImage(data: item.data) {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                ZStack {
                                    Color(.tertiarySystemFill)
                                    Image(systemName: item.type == .video ? "play.fill" : "doc.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } onRemove: {
                            if let temp = item.uploadSourceFileURL { try? FileManager.default.removeItem(at: temp) }
                            newMedia.removeAll { $0.id == item.id }
                        }
                    }
                    if mediaCount < Self.mediaLimit {
                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: Self.mediaLimit - mediaCount,
                            matching: .any(of: [.images, .videos])
                        ) {
                            VStack(spacing: 6) {
                                Image(systemName: "camera.fill")
                                Text("Add").font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(selectedType.tint)
                            .frame(width: 84, height: 84)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .accessibilityLabel("Add photos or videos")
                    }
                }
            }
            hint("Show your best items first. Keep house numbers, car plates and people's faces out of shot.")
        }
    }

    private func mediaTile<Content: View>(
        @ViewBuilder content: () -> Content,
        onRemove: @escaping () -> Void
    ) -> some View {
        content()
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.title3)
                }
                .padding(4)
                .accessibilityLabel("Remove")
            }
    }

    // MARK: - Step 3: where and contact

    private var whereStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where, and how to reach you")
                .font(.title2.weight(.bold))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        formError = nil
                        isLocating = true
                        if let coordinate = locationRequester.latestCoordinate {
                            Task { await fillAddress(from: coordinate) }
                        } else {
                            locationRequester.requestLocation()
                        }
                    } label: {
                        HStack {
                            if isLocating {
                                ProgressView()
                            } else {
                                Image(systemName: latitude == nil ? "location.fill" : "checkmark.circle.fill")
                            }
                            Text(latitude == nil ? "Use my current location" : "Pinned to your location")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        .padding(12)
                        .background(selectedType.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(selectedType.tint)
                    if latitude != nil {
                        Button("Clear") {
                            latitude = nil
                            longitude = nil
                        }
                        .font(.footnote.weight(.semibold))
                    }
                }

                TextField("Street address", text: $address)
                    .textContentType(.streetAddressLine1)
                    .focused($focusedField, equals: .address)
                    .fieldStyle()
                HStack(spacing: 8) {
                    TextField("City", text: $city)
                        .textContentType(.addressCity)
                        .focused($focusedField, equals: .city)
                        .fieldStyle()
                    TextField("State / region", text: $state)
                        .textContentType(.addressState)
                        .focused($focusedField, equals: .state)
                        .fieldStyle()
                }
                TextField("Postal code (optional)", text: $postalCode)
                    .textContentType(.postalCode)
                    .focused($focusedField, equals: .postal)
                    .fieldStyle()
                hint("Signed-in members can see the address. Pinning your location lets buyers get directions and see how far away you are.")
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Contact")
                    .font(.subheadline.weight(.semibold))
                TextField("Your name", text: $contactName)
                    .textContentType(.name)
                    .focused($focusedField, equals: .name)
                    .fieldStyle()
                TextField("Shop name (optional)", text: $shopName)
                    .focused($focusedField, equals: .shop)
                    .fieldStyle()
                TextField("Phone (optional)", text: $contactPhone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .focused($focusedField, equals: .phone)
                    .fieldStyle()
                TextField("Email (optional)", text: $contactEmail)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .email)
                    .fieldStyle()
                hint("Buyers can always message you in the app. A phone number adds a Call button.")
            }

            Text("How buyers can pay")
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(GaragePaymentOption.allCases) { option in
                    Toggle(isOn: Binding(
                        get: { paymentOptions.contains(option) },
                        set: { on in
                            if on { paymentOptions.insert(option) } else { paymentOptions.remove(option) }
                            formError = nil
                        }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                if option == .inAppCard {
                                    Text("Adds a Pay button. Needs a payout account.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: option.iconName).foregroundStyle(selectedType.tint)
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    if option != GaragePaymentOption.allCases.last { Divider().padding(.leading, 52) }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: - Step 4: review

    private var reviewStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isEditing ? "Check your changes" : "Ready to go?")
                .font(.title2.weight(.bold))

            Text("Preview")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            SponsoredGarageCompactCard(sale: previewRecord, badge: nil)
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 10) {
                Label("Removed automatically the day after it ends. You can end it early or edit it anytime.", systemImage: "hourglass")
                if paymentOptions.contains(.inAppCard) {
                    Label(checkoutFeeLine, systemImage: "percent")
                }
                Label("Posting is free.", systemImage: "checkmark.seal")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if paymentOptions.contains(.inAppCard), !isEditing {
                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "creditcard.and.123")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Set up your payout account")
                                .font(.subheadline.weight(.semibold))
                            Text("Needed before buyers can pay you in the app.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var checkoutFeeLine: String {
        if user.role.isStaff { return "In-app card payments: you keep the full amount." }
        guard let rate = viewModel.publicFees?.garageSalePlatformFeeRate else {
            return "In-app card payments carry a small platform share."
        }
        return "In-app card payments carry a \(SponsoredHubFeeFormatting.percentLabel(rate)) platform share."
    }

    // MARK: - Building blocks

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.semibold))
            content()
                .fieldStyle()
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Flow

    private func advance() {
        viewModel.clearGarageSaleFormError()
        formError = validate(step: step)
        guard formError == nil else { return }
        focusedField = nil
        if step < 4 {
            step += 1
        } else {
            Task { await submit() }
        }
    }

    private func validate(step: Int) -> String? {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch step {
        case 1:
            guard saleType != nil else { return "Choose the kind of sale." }
            if lastDay < firstDay { return "The last day can't be before the first day." }
            if Self.dayCount(from: firstDay, to: lastDay) > Self.maxSaleDays {
                return "Sales can run for up to \(Self.maxSaleDays) days."
            }
            if Self.minutes(of: closesAt) <= Self.minutes(of: opensAt) { return "Closing time must be after opening time." }
            if endsAt <= Date() { return "Pick a time that hasn't passed yet." }
            if notes.count > 300 { return "Keep the note under 300 characters." }
        case 2:
            if trim(title).isEmpty { return "Add a title." }
            if title.count > 120 { return "Keep the title under 120 characters." }
            if trim(details).isEmpty { return "Add a short description." }
            if details.count > 2000 { return "Keep the description under 2,000 characters." }
        case 3:
            if trim(address).isEmpty && trim(city).isEmpty && latitude == nil {
                return "Add an address or use your location so buyers can find you."
            }
            if trim(contactName).isEmpty { return "Add your name." }
            let digits = contactPhone.filter(\.isNumber).count
            if !trim(contactPhone).isEmpty, digits < 7 || digits > 15 { return "Check the phone number, or leave it blank." }
            let email = trim(contactEmail)
            if !email.isEmpty, !(email.contains("@") && email.split(separator: "@").last?.contains(".") == true) {
                return "Check the email, or leave it blank."
            }
            if paymentOptions.isEmpty { return "Choose at least one way to pay." }
        default:
            break
        }
        return nil
    }

    private func submit() async {
        let ok: Bool
        if let editing {
            ok = await viewModel.updateGarageSale(
                user: user,
                sale: editing,
                draft: draft,
                retainedMedia: retainedMedia,
                newMedia: newMedia
            )
        } else {
            ok = await viewModel.createGarageSale(user: user, draft: draft, media: newMedia)
        }
        if ok {
            submitted = true
            if !isEditing { UserDefaults.standard.removeObject(forKey: GarageSaleFormDraft.storageKey) }
            onClose()
        }
    }

    private func addMedia(_ items: [PhotosPickerItem]) async {
        for item in items.prefix(Self.mediaLimit - mediaCount) {
            let now = Int(Date().timeIntervalSince1970 * 1000)
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                guard let movie = try? await item.loadTransferable(type: PhotosPickerMovie.self) else {
                    formError = "Couldn't load that video. Try a shorter clip."
                    continue
                }
                do {
                    newMedia.append(try CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                        copyingFrom: movie.url,
                        logicalFileName: "garage_video_\(now).mp4"
                    ))
                } catch {
                    formError = AppErrorMapper.message(from: error)
                }
                continue
            }
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                formError = "Couldn't load that photo. Try another one."
                continue
            }
            let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.82) ?? data
            newMedia.append(CommunityAttachmentDraft(
                type: .image,
                data: jpeg,
                fileName: "garage_image_\(now)_\(newMedia.count).jpg",
                contentType: "image/jpeg"
            ))
        }
    }

    private func fillAddress(from coordinate: CLLocationCoordinate2D) async {
        defer { isLocating = false }
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)),
              let item = try? await request.mapItems.first else { return }
        if let line = item.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true),
           let street = line.split(separator: ",").first.map({ String($0).trimmingCharacters(in: .whitespaces) }),
           !street.isEmpty {
            address = street
        }
        if let cityName = item.addressRepresentations?.cityName { city = cityName }
        if let context = item.addressRepresentations?.cityWithContext,
           let region = context.split(separator: ",").dropFirst().first {
            state = region.trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: - Drafts

    private func saveDraft() {
        let draft = GarageSaleFormDraft(
            saleType: saleType?.rawValue,
            firstDay: firstDay,
            lastDay: lastDay,
            opensAt: opensAt,
            closesAt: closesAt,
            notes: notes,
            title: title,
            details: details,
            categories: categories.map(\.rawValue),
            shopName: shopName,
            address: address,
            city: city,
            state: state,
            postalCode: postalCode,
            contactName: contactName,
            contactPhone: contactPhone,
            contactEmail: contactEmail,
            paymentOptions: paymentOptions.map(\.rawValue)
        )
        if let data = try? JSONEncoder().encode(draft) {
            UserDefaults.standard.set(data, forKey: GarageSaleFormDraft.storageKey)
        }
    }

    private func restoreDraft() {
        guard let data = UserDefaults.standard.data(forKey: GarageSaleFormDraft.storageKey),
              let draft = try? JSONDecoder().decode(GarageSaleFormDraft.self, from: data) else { return }
        saleType = draft.saleType.flatMap(GarageSaleType.init(rawValue:))
        // Old dates would fail validation, so only keep them if the sale is still ahead.
        if Self.combine(day: draft.lastDay, time: draft.closesAt) > Date() {
            firstDay = draft.firstDay
            lastDay = draft.lastDay
            opensAt = draft.opensAt
            closesAt = draft.closesAt
        }
        notes = draft.notes
        title = draft.title
        details = draft.details
        categories = Set(draft.categories.compactMap(GarageCategory.init(rawValue:)))
        shopName = draft.shopName
        address = draft.address
        city = draft.city
        state = draft.state
        postalCode = draft.postalCode
        contactName = draft.contactName
        contactPhone = draft.contactPhone
        contactEmail = draft.contactEmail
        let options = Set(draft.paymentOptions.compactMap(GaragePaymentOption.init(rawValue:)))
        if !options.isEmpty { paymentOptions = options }
    }

    private func seedFromPreviousSale() {
        guard let previous = viewModel.garageSales
            .filter({ ($0.ownerId ?? "") == user.uid })
            .max(by: { ($0.timestamp?.seconds ?? 0) < ($1.timestamp?.seconds ?? 0) }) else { return }
        let isBlank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if isBlank(shopName) { shopName = viewModel.garageShopDisplayName(ownerId: user.uid, fallback: previous.shopName ?? "") }
        if isBlank(contactName) { contactName = previous.contactName ?? "" }
        if isBlank(contactPhone) { contactPhone = previous.contactPhone ?? "" }
        if isBlank(contactEmail) { contactEmail = previous.contactEmail ?? "" }
        if isBlank(address) { address = previous.address ?? "" }
        if isBlank(city) { city = previous.city ?? "" }
        if isBlank(state) { state = previous.state ?? "" }
        if isBlank(postalCode) { postalCode = previous.postalCode ?? "" }
    }

    // MARK: - Dates

    static func nextSaturday(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today)
        let offset = (7 - weekday) % 7
        return calendar.date(byAdding: .day, value: offset, to: today) ?? today
    }

    static func combine(day: Date, time: Date, calendar: Calendar = .current) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day) ?? day
    }

    static func minutes(of time: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func dayCount(from first: Date, to last: Date, calendar: Calendar = .current) -> Int {
        (calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)).day ?? 0) + 1
    }
}

/// Step 1, split out to keep the parent view quick to type-check.
private struct GarageWhenStep: View {
    @Binding var saleType: GarageSaleType?
    @Binding var firstDay: Date
    @Binding var lastDay: Date
    @Binding var opensAt: Date
    @Binding var closesAt: Date
    @Binding var notes: String
    let earliestDay: Date
    let onChange: () -> Void

    private var latestDay: Date {
        Calendar.current.date(byAdding: .day, value: 60, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    private var lastDayRange: ClosedRange<Date> {
        let upper = Calendar.current.date(byAdding: .day, value: PostGarageSaleView.maxSaleDays - 1, to: firstDay) ?? firstDay
        return firstDay...max(firstDay, upper)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What kind of sale?")
                .font(.title2.weight(.bold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(GarageSaleType.allCases) { option in
                    typeTile(option)
                }
            }

            Text("When is it?")
                .font(.title3.weight(.bold))
                .padding(.top, 6)
            VStack(spacing: 0) {
                DatePicker("First day", selection: $firstDay, in: earliestDay...max(earliestDay, latestDay), displayedComponents: .date)
                    .padding(12)
                Divider().padding(.leading, 12)
                DatePicker("Last day", selection: $lastDay, in: lastDayRange, displayedComponents: .date)
                    .padding(12)
                Divider().padding(.leading, 12)
                DatePicker("Opens", selection: $opensAt, displayedComponents: .hourAndMinute)
                    .padding(12)
                Divider().padding(.leading, 12)
                DatePicker("Closes", selection: $closesAt, displayedComponents: .hourAndMinute)
                    .padding(12)
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onChange(of: firstDay) { _, newValue in
                if lastDay < newValue || !lastDayRange.contains(lastDay) { lastDay = newValue }
                onChange()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Good to know (optional)")
                    .font(.subheadline.weight(.semibold))
                TextField("Rain date Sun 15th · No early birds · Parking on the street", text: $notes, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func typeTile(_ option: GarageSaleType) -> some View {
        Button {
            saleType = option
            onChange()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: option.iconName)
                    .font(.headline)
                    .foregroundStyle(option.tint)
                    .frame(width: 34, height: 34)
                    .background(option.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(option.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(option.pickerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(saleType == option ? option.tint : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(saleType == option ? .isSelected : [])
    }
}

private struct GarageSaleFormDraft: Codable {
    static let storageKey = "sponsored.garage.postDraft.v3"

    var saleType: String?
    var firstDay: Date
    var lastDay: Date
    var opensAt: Date
    var closesAt: Date
    var notes: String
    var title: String
    var details: String
    var categories: [String]
    var shopName: String
    var address: String
    var city: String
    var state: String
    var postalCode: String
    var contactName: String
    var contactPhone: String
    var contactEmail: String
    var paymentOptions: [String]
}

private extension View {
    func fieldStyle() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
