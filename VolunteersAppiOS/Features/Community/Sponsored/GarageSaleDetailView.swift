import SwiftUI
import FirebaseCore

/// Garage listing page. It presents its own edit, checkout and report sheets so it works from the hub and from shop profiles.
struct GarageSaleDetailView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let listing: GarageSaleRecord

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(GarageSavedSales.storageKey) private var savedRaw = ""
    @State private var activeSheet: ActiveSheet?
    @State private var gallery: SponsoredFeedMediaViewerContext?
    @State private var pageIndex = 0
    @State private var confirmEnd = false
    @State private var confirmDelete = false
    @State private var actionError: String?

    private enum ActiveSheet: Identifiable {
        case edit
        case checkout
        case report(ContentReportTarget)

        var id: String {
            switch self {
            case .edit: return "edit"
            case .checkout: return "checkout"
            case .report(let target): return "report-\(target.id)"
            }
        }
    }

    /// Prefer the live copy so edits and "ended" show while the page is open.
    private var sale: GarageSaleRecord {
        guard let id = listing.id, !id.isEmpty else { return listing }
        return viewModel.garageSales.first { $0.id == id } ?? listing
    }

    private var ownerId: String { (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isOwner: Bool { !ownerId.isEmpty && ownerId == user.uid }
    private var timing: GarageSaleTiming { sale.timing() }
    private var shopIsOpen: Bool { viewModel.isGarageShopPubliclyOpen(ownerId: ownerId) }
    private var isSaved: Bool { GarageSavedSales.ids(from: savedRaw).contains(sale.sponsoredStableRowId) }
    private var invitationSent: Bool { viewModel.isInvitationSent(to: ownerId) }
    private var shopName: String { viewModel.garageShopDisplayName(ownerId: ownerId, fallback: sale.sponsoredGarageShopName) }
    private var canPay: Bool { !isOwner && sale.acceptsInAppCard && shopIsOpen && !timing.isEnded }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                photoPager
                header
                if !isOwner, !shopIsOpen { closedBanner }
                factsCard
                if !sale.garageCategories.isEmpty { categoriesCard }
                if let text = sale.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    Text(text)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                paymentsCard
                documentsList
                safetyNote
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(sale.garageType.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .confirmationDialog("End this sale now?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End sale", role: .destructive) {
                Task {
                    if !(await viewModel.endGarageSale(sale)) { takeError() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Buyers won't see it any more, and it's removed with its photos tomorrow.")
        }
        .confirmationDialog("Delete this sale?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await viewModel.deleteGarageSale(sale) { dismiss() } else { takeError() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It disappears right away and its photos are removed.")
        }
        .fullScreenCover(item: $gallery) { ctx in
            SponsoredFeedMediaGalleryView(
                items: ctx.items,
                startIndex: ctx.startIndex,
                backTitle: ctx.backTitle,
                onClose: { gallery = nil }
            )
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .edit:
                NavigationStack {
                    PostGarageSaleView(user: user, viewModel: viewModel, editing: sale) {
                        activeSheet = nil
                    }
                }
            case .checkout:
                NavigationStack {
                    GarageCheckoutSheet(user: user, viewModel: viewModel, sale: sale) {
                        activeSheet = nil
                    }
                }
            case .report(let target):
                ContentReportSheet(target: target, isAlreadyBlocked: false) { reason, details, alsoBlock in
                    do {
                        try await ContentSafetyActions.submitReport(target: target, reporter: user, reason: reason, details: details)
                        if alsoBlock {
                            try await ContentSafetyActions.block(
                                blocker: user,
                                blockedUid: target.reportedUid,
                                blockedName: target.reportedName,
                                profileImageUrl: nil
                            )
                        }
                        viewModel.statusMessage = "Thanks. Our team will review this sale."
                        return true
                    } catch {
                        actionError = AppErrorMapper.message(from: error)
                        return false
                    }
                }
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Done") { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                savedRaw = GarageSavedSales.toggling(sale.sponsoredStableRowId, in: savedRaw)
            } label: {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
            }
            .accessibilityLabel(isSaved ? "Remove from saved" : "Save sale")
            ShareLink(item: sale.garageShareText) {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("Share")
            if !isOwner, !ownerId.isEmpty {
                Menu {
                    Button(role: .destructive) {
                        activeSheet = .report(
                            ContentReportTarget(
                                kind: .garageSale,
                                reportedUid: ownerId,
                                reportedName: shopName,
                                contextLabel: "Garage sale: \(ContentReportTarget.preview(sale.title))",
                                contentPath: sale.id.map { "garage_sales/\($0)" }
                            )
                        )
                    } label: {
                        Label("Report sale", systemImage: "flag")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var photoPager: some View {
        let photos = sale.garagePhotos
        if photos.isEmpty {
            ZStack {
                LinearGradient(
                    colors: [sale.garageType.tint.opacity(0.85), sale.garageType.tint.opacity(0.45)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: sale.garageType.iconName)
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityHidden(true)
        } else {
            TabView(selection: $pageIndex) {
                ForEach(Array(photos.enumerated()), id: \.offset) { index, record in
                    Button {
                        gallery = SponsoredFeedMediaViewerContext(
                            items: photos,
                            startIndex: index,
                            backTitle: sale.title ?? "Garage sale"
                        )
                    } label: {
                        MarketplaceCoverImage(media: record)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .tag(index)
                    .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
            .frame(height: 280)
            .background(Color(.tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            GarageDateBlock(sale: sale, size: 60)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Label(sale.garageType.title, systemImage: sale.garageType.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(sale.garageType.tint)
                    GarageTimingBadge(timing: timing)
                }
                Text(sale.title ?? "Garage sale")
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(postedLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var postedLine: String {
        var parts = [isOwner ? "Your sale" : "By \(shopName)"]
        if let posted = sale.sponsoredRelativePostedLabel { parts.append("posted \(posted)") }
        return parts.joined(separator: " · ")
    }

    private var closedBanner: some View {
        Label(
            "The seller has paused their shop. You can still message them, but in-app payment is off for now.",
            systemImage: "door.left.hand.closed"
        )
        .font(.footnote)
        .foregroundStyle(.orange)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var factsCard: some View {
        VStack(spacing: 0) {
            if let schedule = sale.garageScheduleText {
                factRow(
                    label: sale.garageSaleDayCount > 1 ? "\(sale.garageSaleDayCount)-day sale" : "When",
                    value: schedule,
                    icon: "calendar"
                ) { EmptyView() }
            } else {
                factRow(label: "When", value: "Ask the seller for times", icon: "calendar") { EmptyView() }
            }
            let address = sale.sponsoredAddressLine
            if !address.isEmpty || sale.garageCoordinate != nil {
                Divider().padding(.leading, 48)
                factRow(label: "Where", value: address.isEmpty ? "Pinned on the map" : address, icon: "mappin.and.ellipse") {
                    if let url = sale.garageDirectionsURL {
                        Button("Directions") { openURL(url) }
                            .font(.footnote.weight(.semibold))
                    }
                }
            }
            if let notes = sale.garageNotes {
                Divider().padding(.leading, 48)
                factRow(label: "Good to know", value: notes, icon: "info.circle") { EmptyView() }
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func factRow<Trailing: View>(
        label: String,
        value: String,
        icon: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(sale.garageType.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }

    private var categoriesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What's for sale")
                .font(.subheadline.weight(.semibold))
            GarageChipFlow(spacing: 6) {
                ForEach(sale.garageCategories) { category in
                    Label(category.title, systemImage: category.iconName)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(sale.garageType.tint.opacity(0.12), in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var paymentsCard: some View {
        let options = sale.garagePaymentOptions
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pay with")
                    .font(.subheadline.weight(.semibold))
                GarageChipFlow(spacing: 6) {
                    ForEach(options) { option in
                        Label(option.title, systemImage: option.iconName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var documentsList: some View {
        let docs = sale.normalizedSponsoredMedia.filter { $0.marketplaceNormalizedType == "document" }
        if !docs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Attachments")
                    .font(.subheadline.weight(.semibold))
                ForEach(Array(docs.enumerated()), id: \.offset) { _, doc in
                    if let url = doc.marketplaceURL {
                        Link(destination: url) {
                            Label(doc.name ?? "Document", systemImage: "doc.fill")
                                .font(.subheadline)
                        }
                    }
                }
            }
        }
    }

    private var safetyNote: some View {
        Label(
            "Shop in daylight and check items before you pay. For mobile money or transfers, the seller should confirm the money arrived before handing anything over.",
            systemImage: "shield.lefthalf.filled"
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }

    // MARK: - Actions

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let actionError {
                Label(actionError, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isOwner {
                ownerBar
            } else if !timing.isEnded {
                buyerBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var ownerBar: some View {
        HStack(spacing: 10) {
            if timing.isEnded {
                Label("This sale has ended", systemImage: "flag.checkered")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            } else {
                Button {
                    activeSheet = .edit
                } label: {
                    Label("Edit sale", systemImage: "pencil")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(sale.garageType.tint)
            }
            Menu {
                if !timing.isEnded {
                    Button { confirmEnd = true } label: { Label("End sale now", systemImage: "flag.checkered") }
                }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("More actions")
        }
    }

    private var buyerBar: some View {
        HStack(spacing: 10) {
            Button {
                actionError = nil
                Task { await viewModel.sendGarageSaleChatInvitation(user: user, sale: sale) }
            } label: {
                Label(invitationSent ? "Requested" : "Chat", systemImage: invitationSent ? "checkmark" : "bubble.left.and.bubble.right.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(sale.garageType.tint)
            .disabled(invitationSent)

            if let url = sale.garageCallURL {
                Button {
                    openURL(url)
                } label: {
                    Label("Call", systemImage: "phone.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
            }

            if canPay {
                Button {
                    actionError = nil
                    activeSheet = .checkout
                } label: {
                    Label("Pay", systemImage: "creditcard.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    /// Errors show inline because the hub's alert can't present over this sheet.
    private func takeError() {
        actionError = viewModel.errorMessage ?? "Something went wrong. Try again."
        viewModel.errorMessage = nil
    }
}

/// Buyer enters what they owe the seller, then pays on Stripe's page.
struct GarageCheckoutSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let sale: GarageSaleRecord
    let onClose: () -> Void

    @State private var amountText = ""
    @State private var isStarting = false
    @State private var formError: String?
    @State private var checkoutLink: BulletinCheckoutLink?
    @FocusState private var amountFocused: Bool

    private var amount: Double? {
        let clean = amountText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(clean), value.isFinite, value >= 0.01, value <= 50_000 else { return nil }
        return (value * 100).rounded() / 100
    }

    private var feeRate: Double { max(0, viewModel.publicFees?.garageSalePlatformFeeRate ?? 0.02) }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    GarageDateBlock(sale: sale, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sale.title ?? "Garage sale").font(.headline)
                        Text(viewModel.garageShopDisplayName(ownerId: sale.ownerId ?? "", fallback: sale.sponsoredGarageShopName))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.title2.weight(.semibold))
                    .focused($amountFocused)
            } header: {
                Text("Amount (USD)")
            } footer: {
                Text("Enter the total you agreed with the seller for the items you're taking.")
            }

            if let amount {
                Section("Estimated breakdown") {
                    LabeledContent("You pay", value: amount.formatted(.currency(code: "USD")))
                    LabeledContent(
                        "Platform share (\(SponsoredHubFeeFormatting.percentLabel(feeRate)))",
                        value: (amount * feeRate).formatted(.currency(code: "USD"))
                    )
                    LabeledContent("Seller amount before Stripe fees", value: max(0, amount - amount * feeRate).formatted(.currency(code: "USD")))
                }
            }

            if let formError {
                Section {
                    Label(formError, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    Task { await start() }
                } label: {
                    HStack {
                        Spacer()
                        if isStarting {
                            ProgressView()
                        } else {
                            Label("Continue to secure checkout", systemImage: "lock.fill")
                                .font(.headline)
                        }
                        Spacer()
                    }
                }
                .disabled(amount == nil || isStarting)
            } footer: {
                Text("You'll pay by card on Stripe's page. The money goes to the seller's payout account, and your receipt appears in Wallet.")
            }
        }
        .navigationTitle("Pay seller")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel", action: onClose).disabled(isStarting)
            }
        }
        .onAppear { amountFocused = true }
        .sheet(item: $checkoutLink, onDismiss: {
            viewModel.statusMessage = "Check Wallet for your receipt after Stripe confirms the payment. If the outcome is unclear, contact support before paying again."
            onClose()
        }) { link in
            MarketplaceCheckoutSafariView(url: link.url)
                .ignoresSafeArea()
        }
    }

    private func start() async {
        guard let amount else { return }
        formError = nil
        isStarting = true
        defer { isStarting = false }
        if let url = await viewModel.startGarageSaleCheckout(buyer: user, sale: sale, amount: amount) {
            checkoutLink = BulletinCheckoutLink(url: url)
        } else {
            formError = viewModel.errorMessage ?? "Couldn't start checkout. Try again."
            viewModel.errorMessage = nil
        }
    }
}

/// Wraps chips onto as many lines as they need.
struct GarageChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews: subviews, width: proposal.width ?? .infinity)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
