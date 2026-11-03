import FirebaseCore
import SafariServices
import SwiftUI

struct MarketplaceListingDetailView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MarketplaceViewModel
    let listing: MarketplaceItemRecord
    let onOpenGallery: (_ items: [GarageSaleMediaRecord], _ startIndex: Int, _ backTitle: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var photoIndex = 0
    @State private var showEditSheet = false
    @StateObject private var locationRequester = MarketplaceLocationRequester()
    @State private var confirmDelete = false
    @State private var confirmBuy = false
    @State private var checkoutLink: MarketplaceCheckoutLink?
    @State private var purchaseOutcome: MarketplacePurchaseOutcome?
    @State private var isConfirmingPayment = false

    /// Prefer the live copy so price or photo edits show up while the page is open.
    private var item: MarketplaceItemRecord {
        guard let id = listing.id, !id.isEmpty else { return listing }
        return viewModel.items.first { $0.id == id } ?? listing
    }

    private var isAvailable: Bool {
        guard let id = listing.id, !id.isEmpty else { return true }
        return viewModel.items.contains { $0.id == id }
    }

    private var sellerId: String {
        (item.sellerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isOwner: Bool {
        !sellerId.isEmpty && sellerId == user.uid
    }

    private var boughtByMe: Bool {
        purchaseOutcome == .purchased || (item.isSold && item.buyerId == user.uid)
    }

    private var media: [GarageSaleMediaRecord] {
        item.normalizedMarketplaceMedia
    }

    private var sellerSummary: MarketplaceSellerSummary? {
        viewModel.sellerSummaries[sellerId]
    }

    private var sellerName: String {
        let profileName = sellerSummary?.name ?? ""
        return profileName.isEmpty ? item.marketplaceSellerDisplayName : profileName
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                photoPager

                VStack(alignment: .leading, spacing: 18) {
                    statusBanner
                    headline
                    badges
                    descriptionSection
                    sellerCard
                    pickupSection
                }
                .padding(16)
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: MarketplaceShareSupport.listingMessage(for: item)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share listing")
                if !isOwner {
                    MarketplaceSaveButton(isSaved: viewModel.isSaved(item), onPhoto: false) {
                        Task { await viewModel.toggleSave(item) }
                    }
                }
            }
        }
        .modifier(MarketplaceStatusToast(viewModel: viewModel))
        .safeAreaInset(edge: .bottom) { bottomBar }
        .alert("Something went wrong", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .task(id: sellerId) {
            await viewModel.loadSellerSummary(for: sellerId)
        }
        .onAppear { viewModel.openListingPageCount += 1 }
        .onDisappear { viewModel.openListingPageCount = max(0, viewModel.openListingPageCount - 1) }
        .sheet(isPresented: $showEditSheet) {
            NavigationStack {
                MarketplaceSellFlowView(
                    user: user,
                    viewModel: viewModel,
                    editing: item,
                    onRequestLocation: {
                        locationRequester.requestLocation()
                        Task { await viewModel.refreshUserLocation(user: user) }
                    },
                    onClose: { showEditSheet = false }
                )
            }
            .interactiveDismissDisabled()
        }
        .confirmationDialog("Delete this listing?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete listing", role: .destructive) {
                guard let id = item.id, !id.isEmpty else { return }
                Task {
                    await viewModel.delete(itemId: id)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Buyers won't see it anymore. This can't be undone.")
        }
        .alert("Buy for \(item.marketplaceFormattedPrice)?", isPresented: $confirmBuy) {
            Button("Cancel", role: .cancel) {}
            Button("Continue to payment") {
                Task {
                    if let url = await viewModel.startCheckout(user: user, item: item) {
                        purchaseOutcome = nil
                        checkoutLink = MarketplaceCheckoutLink(url: url)
                    }
                }
            }
        } message: {
            Text(purchaseMessage)
        }
        .sheet(item: $checkoutLink, onDismiss: { Task { await confirmPayment() } }) { link in
            MarketplaceCheckoutSafariView(url: link.url)
                .ignoresSafeArea()
        }
    }

    private func confirmPayment() async {
        guard let id = item.id, !id.isEmpty else { return }
        isConfirmingPayment = true
        defer { isConfirmingPayment = false }
        let outcome = await viewModel.confirmPurchase(user: user, itemId: id)
        switch outcome {
        case .purchased:
            purchaseOutcome = .purchased
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .soldToSomeoneElse, .removed:
            purchaseOutcome = outcome
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .waiting:
            viewModel.statusMessage = "No payment confirmed yet. If you paid, it can take a minute to show up here."
        }
    }

    // MARK: - Status

    @ViewBuilder
    private var statusBanner: some View {
        if isConfirmingPayment {
            HStack(spacing: 10) {
                ProgressView()
                Text("Confirming your payment with Stripe…")
                    .font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if boughtByMe {
            banner(
                title: "You bought this",
                detail: "Message the seller to arrange pickup. Check the item when you meet.",
                icon: "checkmark.seal.fill",
                tint: .green
            )
        } else if purchaseOutcome == .soldToSomeoneElse {
            banner(
                title: "Someone else bought this first",
                detail: "If you were charged, your payment is refunded to your card automatically.",
                icon: "arrow.uturn.backward.circle.fill",
                tint: .orange
            )
        } else if purchaseOutcome == .removed {
            banner(
                title: "The seller removed this listing",
                detail: "If you were charged, your payment is refunded to your card automatically.",
                icon: "arrow.uturn.backward.circle.fill",
                tint: .orange
            )
        } else if item.isSold {
            banner(
                title: isOwner ? "Sold" : "This item has sold",
                detail: soldDetail,
                icon: "tag.fill",
                tint: .secondary
            )
        } else if !isAvailable {
            banner(
                title: "This item is no longer available",
                detail: nil,
                icon: "exclamationmark.circle.fill",
                tint: .orange
            )
        }
    }

    private var soldDetail: String? {
        guard let soldAt = item.soldAt?.dateValue() else { return nil }
        return "Sold \(soldAt.formatted(date: .abbreviated, time: .omitted))."
    }

    private func banner(title: String, detail: String?, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Photos

    @ViewBuilder
    private var photoPager: some View {
        if media.isEmpty {
            Color(.tertiarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Image(systemName: "shippingbox")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
        } else {
            TabView(selection: $photoIndex) {
                ForEach(Array(media.enumerated()), id: \.offset) { index, record in
                    Button {
                        onOpenGallery(media, index, item.title ?? "Listing")
                    } label: {
                        Color(.tertiarySystemFill)
                            .overlay { MarketplaceCoverImage(media: record) }
                            .clipped()
                    }
                    .buttonStyle(.plain)
                    .tag(index)
                    .accessibilityLabel("Photo \(index + 1) of \(media.count). Opens full screen.")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottom) {
                if media.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(0..<media.count, id: \.self) { index in
                            Circle()
                                .fill(index == photoIndex ? Color.white : Color.white.opacity(0.45))
                                .frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.35), in: Capsule(style: .continuous))
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    // MARK: - Details

    private var headline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.marketplaceFormattedPrice)
                .font(.title.weight(.bold))
            Text(item.title ?? "Untitled")
                .font(.title3.weight(.semibold))
            if let posted = item.marketplaceRelativePostedLabel {
                Text("Listed \(posted)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if isOwner, isAvailable, !item.isSold, let daysLeft = item.daysUntilExpiry {
                Label(MarketplaceExpiryText.label(daysLeft: daysLeft), systemImage: "hourglass")
                    .font(.footnote.weight(daysLeft <= 7 ? .semibold : .regular))
                    .foregroundStyle(daysLeft <= 7 ? Color.orange : Color.secondary)
                    .accessibilityHint(MarketplaceExpiryText.policy)
            }
        }
    }

    private var badges: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let condition = item.marketplaceCondition {
                    badge(condition.title, icon: "sparkles", tint: .green)
                }
                badge(item.category ?? "Other", icon: MarketplaceCategoryStyle.iconName(for: item.category), tint: .indigo)
                badge("Local pickup", icon: "figure.walk", tint: .orange)
            }
        }
    }

    private func badge(_ text: String, icon: String, tint: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12), in: Capsule(style: .continuous))
    }

    @ViewBuilder
    private var descriptionSection: some View {
        if let description = item.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Description")
                    .font(.headline)
                Text(description)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var sellerCard: some View {
        NavigationLink {
            MarketplaceSellerProfileView(
                user: user,
                sellerId: sellerId,
                sellerName: sellerName,
                viewModel: viewModel,
                onOpenGallery: onOpenGallery
            )
        } label: {
            HStack(spacing: 12) {
                ChatAvatarView(name: sellerName, urlString: sellerSummary?.photoUrl, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isOwner ? "\(sellerName) (you)" : sellerName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(sellerSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Seller \(sellerName). \(sellerSubtitle). Opens seller profile.")
    }

    private var sellerSubtitle: String {
        let count = viewModel.liveListingCount(for: sellerId)
        var parts = ["\(count) \(count == 1 ? "listing" : "listings")"]
        if let since = sellerSummary?.memberSince {
            parts.append("Member since \(since.formatted(.dateTime.year()))")
        }
        return parts.joined(separator: " · ")
    }

    private var pickupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pickup")
                .font(.headline)
            if let location = pickupLocationText {
                if let url = mapURL {
                    Link(destination: url) {
                        Label(location, systemImage: "mappin.and.ellipse")
                            .font(.subheadline.weight(.medium))
                    }
                } else {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.subheadline.weight(.medium))
                }
            }
            Label("Meet in a busy public place and check the item before you pay.", systemImage: "checkmark.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var pickupLocationText: String? {
        let location = (item.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let distance = viewModel.distanceText(for: item)
        let hasPlace = !location.isEmpty && location.caseInsensitiveCompare("Global") != .orderedSame
        switch (hasPlace, distance) {
        case (true, let distance?): return "\(location) · \(distance)"
        case (true, nil): return location
        case (false, let distance?): return distance
        default: return nil
        }
    }

    private var mapURL: URL? {
        if let lat = item.latitude, let lng = item.longitude, !(lat == 0 && lng == 0) {
            return URL(string: "http://maps.apple.com/?ll=\(lat),\(lng)")
        }
        let location = (item.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !location.isEmpty, location.caseInsensitiveCompare("Global") != .orderedSame else { return nil }
        let encoded = location.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? location
        return URL(string: "http://maps.apple.com/?q=\(encoded)")
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if isOwner {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.body.weight(.semibold))
                        .frame(width: 50, height: 50)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(viewModel.deletingItemIds.contains(item.id ?? "") || !isAvailable)
                .accessibilityLabel("Delete listing")

                Button {
                    showEditSheet = true
                } label: {
                    Text("Edit listing")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(ChatPalette.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(!isAvailable)
            } else if boughtByMe {
                let requestSent = viewModel.isInvitationSent(to: sellerId)
                Button {
                    Task { await viewModel.sendChatInvitation(user: user, item: item) }
                } label: {
                    Label(
                        requestSent ? "Chat request sent" : "Message the seller",
                        systemImage: requestSent ? "checkmark" : "bubble.left.and.bubble.right.fill"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .background(requestSent ? Color.gray.opacity(0.5) : ChatPalette.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(requestSent)
            } else {
                let requestSent = viewModel.isInvitationSent(to: sellerId)
                Button {
                    Task { await viewModel.sendChatInvitation(user: user, item: item) }
                } label: {
                    Label(requestSent ? "Request sent" : "Chat", systemImage: requestSent ? "checkmark" : "bubble.left.and.bubble.right")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(requestSent ? Color.secondary : ChatPalette.brand)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(requestSent || !isAvailable)

                let isBuying = viewModel.buyingItemIds.contains(item.id ?? "")
                Button {
                    confirmBuy = true
                } label: {
                    Group {
                        if isBuying {
                            ProgressView().tint(.white)
                        } else {
                            Text("Buy now")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .background(ChatPalette.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(isBuying || isConfirmingPayment || !isAvailable)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var purchaseMessage: String {
        "You'll pay securely with Stripe and the seller is paid directly. "
            + "If someone else buys it first, you're refunded automatically. Then arrange pickup in chat."
    }
}

private struct MarketplaceCheckoutLink: Identifiable {
    let id = UUID()
    let url: URL
}

private struct MarketplaceCheckoutSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        controller.preferredControlTintColor = UIColor(ChatPalette.brand)
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
