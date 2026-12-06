import SwiftUI
import PhotosUI
import CoreLocation
import FirebaseCore
import FirebaseFirestore

struct PostBulletinAdView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let editing: AdvertisementRecord?
    let onClose: () -> Void

    private static let photoLimit = 4

    @State private var step: Int
    @State private var type: BulletinAdType?
    @State private var documentState: BulletinDocumentState?
    @State private var title: String
    @State private var details: String
    @State private var locationName: String
    @State private var includeDate: Bool
    @State private var happenedAt: Date
    @State private var timeNote: String
    @State private var targetUrl: String
    @State private var contactMethods: Set<BulletinContactMethod>
    @State private var phone: String
    @State private var duration: BulletinDuration = .month
    @State private var retainedPhotos: [GarageSaleMediaRecord]
    @State private var newPhotos: [CommunityAttachmentDraft] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var formError: String?
    @State private var checkoutLink: BulletinCheckoutLink?
    @State private var payWithMobileMoney = false
    @State private var isLocating = false
    @StateObject private var locationRequester = MarketplaceLocationRequester()
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case title, details, place, time, link, phone }

    init(
        user: AppSessionUser,
        viewModel: SponsoredContentViewModel,
        editing: AdvertisementRecord? = nil,
        onClose: @escaping () -> Void
    ) {
        self.user = user
        self.viewModel = viewModel
        self.editing = editing
        self.onClose = onClose
        _step = State(initialValue: editing == nil ? 1 : 2)
        _type = State(initialValue: editing?.bulletinType)
        _documentState = State(initialValue: editing?.bulletinDocumentState)
        _title = State(initialValue: editing?.title ?? "")
        _details = State(initialValue: editing?.description ?? "")
        _locationName = State(initialValue: editing?.locationName ?? "")
        _includeDate = State(initialValue: editing == nil || editing?.happenedAt != nil)
        _happenedAt = State(initialValue: editing?.happenedAt?.dateValue() ?? Date())
        _timeNote = State(initialValue: editing?.timeNote ?? "")
        _targetUrl = State(initialValue: editing?.targetUrl ?? "")
        _contactMethods = State(initialValue: Set(editing?.bulletinContactMethods ?? [.chat]))
        _phone = State(initialValue: editing?.ownerPhone ?? "")
        _retainedPhotos = State(initialValue: editing?.bulletinPhotos ?? [])
    }

    private var isEditing: Bool { editing != nil }
    private var firstStep: Int { isEditing ? 2 : 1 }
    private var stepCount: Int { isEditing ? 3 : 4 }
    private var stepNumber: Int { step - firstStep + 1 }
    private var selectedType: BulletinAdType { type ?? .lost }
    private var isFoundDocument: Bool { selectedType == .document && documentState == .found }
    private var photoCount: Int { retainedPhotos.count + newPhotos.count }

    private var draft: BulletinAdDraft {
        BulletinAdDraft(
            type: selectedType,
            documentState: selectedType == .document ? documentState : nil,
            title: title,
            description: details,
            locationName: locationName,
            happenedAt: selectedType.usesDate && includeDate ? happenedAt : nil,
            timeNote: timeNote,
            contactMethods: isFoundDocument ? [.chat] : BulletinContactMethod.allCases.filter { contactMethods.contains($0) },
            phone: phone,
            targetUrl: targetUrl,
            duration: duration
        )
    }

    private var previewRecord: AdvertisementRecord {
        let d = draft
        var record = editing ?? AdvertisementRecord()
        record.adType = d.type.rawValue
        record.documentState = d.documentState?.rawValue
        record.title = d.title.isEmpty ? d.type.titlePlaceholder : d.title
        record.description = d.description
        record.locationName = d.locationName.isEmpty ? d.type.wherePlaceholder : d.locationName
        record.happenedAt = d.happenedAt.map { Timestamp(date: $0) }
        record.timeNote = d.timeNote
        record.contactMethods = d.contactMethods.map(\.rawValue)
        record.ownerPhone = d.phone
        record.status = "ACTIVE"
        if editing == nil {
            record.timestamp = Timestamp(date: Date())
            record.expiresAt = Timestamp(date: Date().addingTimeInterval(TimeInterval(d.duration.rawValue) * 86_400))
            record.media = nil
            record.mediaUrls = nil
        }
        return record
    }

    var body: some View {
        VStack(spacing: 0) {
            progressHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case 1: typeStep
                    case 2: detailsStep
                    case 3: contactStep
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
        .navigationTitle(isEditing ? "Edit ad" : "Post an ad")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel", action: onClose)
            }
        }
        .interactiveDismissDisabled(viewModel.isSubmittingAd)
        .onChange(of: photoItems) { _, items in
            let picked = items
            photoItems = []
            Task { await addPhotos(picked) }
        }
        .sheet(item: $checkoutLink, onDismiss: {
            viewModel.statusMessage = "Your ad goes live after Stripe confirms payment. If the outcome is unclear, check your listings or contact support before paying again."
            onClose()
        }) { link in
            MarketplaceCheckoutSafariView(url: link.url)
                .ignoresSafeArea()
        }
        .task {
            if viewModel.publicFees == nil { await viewModel.refresh(for: user) }
        }
        .task(id: step) {
            guard step == 4, paysListingFee, viewModel.adFeeMobileMoneyOption == nil else { return }
            await viewModel.loadAdFeeMobileMoneyOption()
        }
        .onChange(of: locationRequester.latestCoordinate?.latitude) { _, _ in
            guard isLocating, let coordinate = locationRequester.latestCoordinate else { return }
            Task { await fillPlace(from: coordinate) }
        }
    }

    // MARK: - Header and footer

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(1...stepCount, id: \.self) { index in
                    Capsule()
                        .fill(index <= stepNumber ? selectedType.tint : Color(.tertiarySystemFill))
                        .frame(height: 4)
                }
            }
            Text("Step \(stepNumber) of \(stepCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(stepNumber) of \(stepCount)")
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let formError {
                Label(formError, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                if step > firstStep {
                    Button {
                        formError = nil
                        step -= 1
                    } label: {
                        Text("Back").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isSubmittingAd)
                }
                Button {
                    advance()
                } label: {
                    Group {
                        if viewModel.isSubmittingAd {
                            ProgressView().tint(.white)
                        } else {
                            Text(primaryTitle)
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(selectedType.tint)
                .disabled(viewModel.isSubmittingAd)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private var primaryTitle: String {
        guard step == 4 else { return "Next" }
        if isEditing { return "Save changes" }
        guard paysListingFee else { return "Post ad" }
        return usesMobileMoney ? "Pay with mobile money" : "Continue to payment"
    }

    private var listingFeeUsd: Double? {
        guard let fee = viewModel.publicFees?.sponsoredAdListingFeeUsd, fee > 0 else { return nil }
        return fee
    }

    private var paysListingFee: Bool {
        !isEditing && !selectedType.isFree && !user.role.isStaff && listingFeeUsd != nil
    }

    private var mobileMoneyMethodId: String? {
        viewModel.adFeeMobileMoneyOption?.methodId
    }

    private var usesMobileMoney: Bool {
        payWithMobileMoney && mobileMoneyMethodId != nil
    }

    // MARK: - Step 1: type

    private var typeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What are you posting?")
                .font(.title2.weight(.bold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(BulletinAdType.allCases) { option in
                    Button {
                        type = option
                        formError = nil
                        if option != .document { documentState = nil }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: option.iconName)
                                    .font(.headline)
                                    .foregroundStyle(option.tint)
                                    .frame(width: 36, height: 36)
                                    .background(option.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Spacer()
                                Text(option.isFree ? "Free" : "Paid")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(option.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(option.pickerSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(type == option ? option.tint : Color.clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(type == option ? .isSelected : [])
                }
            }

            if type == .document {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Did you lose it or find it?")
                        .font(.headline)
                    Picker("Document", selection: $documentState) {
                        Text("Choose").tag(BulletinDocumentState?.none)
                        ForEach(BulletinDocumentState.allCases) { state in
                            Text(state.title).tag(BulletinDocumentState?.some(state))
                        }
                    }
                    .pickerStyle(.segmented)
                    if documentState == .found {
                        Label(
                            "To protect the owner, found documents are posted without photos and people reach you through in-app chat only.",
                            systemImage: "lock.shield"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Step 2: details

    private var detailsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isEditing ? "Update the details" : "Tell people what happened")
                .font(.title2.weight(.bold))

            field("Title") {
                TextField(isFoundDocument ? "Ghana Card – Ama K." : selectedType.titlePlaceholder, text: $title)
                    .focused($focusedField, equals: .title)
                    .submitLabel(.next)
            }
            if isFoundDocument {
                hint("Use the first name and last initial only. Never post ID numbers.")
            }

            field("Description") {
                TextField(selectedType.descriptionPlaceholder, text: $details, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($focusedField, equals: .details)
            }

            field(selectedType.whereLabel(documentState: documentState)) {
                HStack(spacing: 8) {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(selectedType.tint)
                    TextField(selectedType.wherePlaceholder, text: $locationName)
                        .focused($focusedField, equals: .place)
                        .textContentType(.fullStreetAddress)
                    Button {
                        isLocating = true
                        if let coordinate = locationRequester.latestCoordinate {
                            Task { await fillPlace(from: coordinate) }
                        } else {
                            locationRequester.requestLocation()
                        }
                    } label: {
                        if isLocating {
                            ProgressView()
                        } else {
                            Image(systemName: "location.fill")
                        }
                    }
                    .foregroundStyle(selectedType.tint)
                    .accessibilityLabel("Use my current location")
                }
            }
            if selectedType == .found || isFoundDocument {
                hint("A nearby landmark is enough. You don't have to share your exact address.")
            }

            if selectedType.usesDate {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $includeDate) {
                        Text(selectedType.whenLabel).font(.subheadline.weight(.semibold))
                    }
                    if includeDate {
                        DatePicker(
                            "Date",
                            selection: $happenedAt,
                            in: dateRange,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                    }
                    TextField(selectedType == .notice ? "8 am – 12 noon" : "Around 4 pm", text: $timeNote)
                        .focused($focusedField, equals: .time)
                        .fieldStyle()
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                field("Hours") {
                    TextField("Mon–Sat, 9 am – 6 pm", text: $timeNote)
                        .focused($focusedField, equals: .time)
                }
                field("Website (optional)") {
                    TextField("https://example.com", text: $targetUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .link)
                }
            }

            photoSection
        }
    }

    private var dateRange: ClosedRange<Date> {
        let lastYear = Date().addingTimeInterval(-365 * 86_400)
        let nextYear = Date().addingTimeInterval(365 * 86_400)
        return selectedType == .notice ? lastYear...nextYear : lastYear...Date()
    }

    @ViewBuilder
    private var photoSection: some View {
        if isFoundDocument {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Photos (optional)")
                    .font(.subheadline.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(retainedPhotos.enumerated()), id: \.offset) { index, record in
                            photoTile {
                                MarketplaceCoverImage(media: record)
                            } onRemove: {
                                retainedPhotos.remove(at: index)
                            }
                        }
                        ForEach(newPhotos) { item in
                            photoTile {
                                if let image = UIImage(data: item.data) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    Color(.tertiarySystemFill)
                                }
                            } onRemove: {
                                newPhotos.removeAll { $0.id == item.id }
                            }
                        }
                        if photoCount < Self.photoLimit {
                            PhotosPicker(
                                selection: $photoItems,
                                maxSelectionCount: Self.photoLimit - photoCount,
                                matching: .images
                            ) {
                                VStack(spacing: 6) {
                                    Image(systemName: "camera.fill")
                                    Text("Add").font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(selectedType.tint)
                                .frame(width: 84, height: 84)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .accessibilityLabel("Add photos")
                        }
                    }
                }
                if selectedType == .document {
                    hint("Cover or blur any ID numbers before you add a photo.")
                }
            }
        }
    }

    private func photoTile<Content: View>(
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
                .accessibilityLabel("Remove photo")
            }
    }

    // MARK: - Step 3: contact

    private var contactStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How can people reach you?")
                .font(.title2.weight(.bold))
            VStack(spacing: 0) {
                ForEach(BulletinContactMethod.allCases) { method in
                    let locked = isFoundDocument && method != .chat
                    Toggle(isOn: Binding(
                        get: { isFoundDocument ? method == .chat : contactMethods.contains(method) },
                        set: { on in
                            if on { contactMethods.insert(method) } else { contactMethods.remove(method) }
                            formError = nil
                        }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(method.title)
                                if method == .chat {
                                    Text("Your number stays private")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: method.iconName).foregroundStyle(selectedType.tint)
                        }
                    }
                    .disabled(locked || (isFoundDocument && method == .chat))
                    .padding(14)
                    if method != BulletinContactMethod.allCases.last { Divider().padding(.leading, 52) }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if isFoundDocument {
                hint("Found documents use in-app chat only, so scammers can't call you pretending to be the owner.")
            } else if contactMethods.contains(.call) || contactMethods.contains(.whatsapp) {
                field("Phone number") {
                    TextField("+233 24 123 4567", text: $phone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .focused($focusedField, equals: .phone)
                }
                hint("Include your country code so WhatsApp works. It's shown only on this ad.")
            }
        }
    }

    // MARK: - Step 4: review

    private var reviewStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isEditing ? "Check your changes" : "How long should it stay up?")
                .font(.title2.weight(.bold))

            if isEditing {
                if let label = editing?.bulletinExpiryLabel {
                    Label("\(label). Editing doesn't change when it comes down.", systemImage: "hourglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Picker("Remove automatically after", selection: $duration) {
                    ForEach(BulletinDuration.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                hint(selectedType == .notice && includeDate
                    ? "Removed automatically after \(duration.title), or the day after the event if that's sooner."
                    : "Removed automatically after \(duration.title). You can mark it resolved sooner.")
            }

            Text("Preview")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            BulletinAdCard(ad: previewRecord, isOwner: false, tone: .bold)
                .allowsHitTesting(false)

            if !isEditing {
                HStack {
                    Text("Posting fee")
                    Spacer()
                    Text(feeText).fontWeight(.semibold)
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if paysListingFee {
                    paymentChoice
                }
            }
        }
    }

    private var feeText: String {
        guard paysListingFee, let fee = listingFeeUsd else { return "Free" }
        return fee.formatted(.currency(code: "USD"))
    }

    private var paymentChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pay with")
                .font(.subheadline.weight(.semibold))
            VStack(spacing: 0) {
                paymentRow(
                    title: "Card",
                    subtitle: "Secure Stripe checkout",
                    systemImage: "creditcard.fill",
                    isSelected: !usesMobileMoney,
                    isEnabled: true
                ) {
                    payWithMobileMoney = false
                }
                Divider().padding(.leading, 52)
                paymentRow(
                    title: "Mobile money",
                    subtitle: mobileMoneySubtitle,
                    systemImage: "iphone.gen3",
                    isSelected: usesMobileMoney,
                    isEnabled: mobileMoneyMethodId != nil
                ) {
                    payWithMobileMoney = true
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if usesMobileMoney {
                hint("You'll get a prompt on your phone to approve the payment. Your ad goes live once it's confirmed.")
            }
        }
    }

    private var mobileMoneySubtitle: String {
        guard let option = viewModel.adFeeMobileMoneyOption else { return "Checking your mobile money…" }
        guard option.isAvailable else { return option.label }
        return [option.label, option.localEstimate].compactMap { $0 }.joined(separator: " · ")
    }

    private func paymentRow(
        title: String,
        subtitle: String,
        systemImage: String,
        isSelected: Bool,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isEnabled ? Color.accentColor : .secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isEnabled ? .primary : .secondary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.tertiaryLabel))
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
            guard type != nil else { return "Choose what you're posting." }
            if type == .document, documentState == nil { return "Say whether you lost or found the document." }
        case 2:
            if trim(title).isEmpty { return "Add a title." }
            if title.count > 120 { return "Keep the title under 120 characters." }
            if trim(details).isEmpty { return "Add a short description." }
            if details.count > 2000 { return "Keep the description under 2,000 characters." }
            if trim(locationName).isEmpty { return "Add where it happened." }
            if locationName.count > 200 { return "Keep the place under 200 characters." }
            if timeNote.count > 60 { return "Keep the time note under 60 characters." }
            let link = trim(targetUrl)
            if selectedType == .ad, !link.isEmpty {
                guard link.lowercased().hasPrefix("https://"), URL(string: link)?.host != nil else {
                    return "Website links must start with https://."
                }
            }
        case 3:
            let methods = draft.contactMethods
            if methods.isEmpty { return "Pick at least one way to be reached." }
            if methods.contains(where: { $0 != .chat }) {
                let digits = phone.filter(\.isNumber).count
                if digits < 7 || digits > 15 { return "Add a valid phone number for calls or WhatsApp." }
            }
        default:
            break
        }
        return nil
    }

    private func submit() async {
        if let editing {
            let ok = await viewModel.updateBulletinAd(
                user: user,
                ad: editing,
                draft: draft,
                retainedPhotos: isFoundDocument ? [] : retainedPhotos,
                newPhotos: isFoundDocument ? [] : newPhotos
            )
            if ok { onClose() } else { takeError() }
            return
        }
        let payment: BulletinAdPayment = usesMobileMoney
            ? .mobileMoney(methodId: mobileMoneyMethodId ?? "")
            : .card
        let result = await viewModel.postBulletinAd(
            user: user,
            draft: draft,
            photos: isFoundDocument ? [] : newPhotos,
            payment: payment
        )
        switch result {
        case .posted?, .awaitingMobileMoney?:
            onClose()
        case .checkout(let url)?:
            checkoutLink = BulletinCheckoutLink(url: url)
        case nil:
            takeError()
        }
    }

    private func fillPlace(from coordinate: CLLocationCoordinate2D) async {
        defer { isLocating = false }
        guard let name = await SponsoredPlaceLookup.placeName(for: coordinate) else {
            formError = "Couldn't find a place name here. Type it in instead."
            return
        }
        locationName = String(name.prefix(200))
        formError = nil
    }

    /// Errors show inline because the hub's alert can't present over this sheet.
    private func takeError() {
        formError = viewModel.errorMessage ?? "Something went wrong. Try again."
        viewModel.errorMessage = nil
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        for item in items.prefix(Self.photoLimit - photoCount) {
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                formError = "Couldn't load that photo. Try another one."
                continue
            }
            let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.8) ?? data
            let now = Int(Date().timeIntervalSince1970 * 1000)
            newPhotos.append(
                CommunityAttachmentDraft(
                    type: .image,
                    data: jpeg,
                    fileName: "board_\(now)_\(newPhotos.count).jpg",
                    contentType: "image/jpeg"
                )
            )
        }
    }
}

struct BulletinCheckoutLink: Identifiable {
    let id = UUID()
    let url: URL
}

private extension View {
    func fieldStyle() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
