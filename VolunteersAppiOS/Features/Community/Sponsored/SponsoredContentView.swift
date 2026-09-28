import SwiftUI
import AVKit
import FirebaseCore

private enum SponsoredHubBrowseTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case ads = "Ads"
    case garage = "Garage"

    var id: String { rawValue }
}

struct SponsoredContentView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = SponsoredContentViewModel()
    @State private var showCreateAd = false
    @State private var showCreateGarageSale = false
    @State private var editingAd: AdvertisementRecord?
    @State private var pendingDeleteAd: AdvertisementRecord?
    @State private var selectedBrowseAd: AdvertisementRecord?
    @State private var selectedBrowseGarageSale: GarageSaleRecord?
    @State private var paymentTargetSale: GarageSaleRecord?
    @AppStorage("sponsored.adsFeedLayout") private var adsFeedLayoutRaw = SponsoredFeedLayout.shops.rawValue
    @AppStorage("sponsored.garageFeedLayout") private var garageFeedLayoutRaw = SponsoredFeedLayout.shops.rawValue
    @State private var payAmountText = ""
    @State private var isSubmittingGaragePayment = false
    @State private var adsSearchQuery = ""
    @State private var garageSearchQuery = ""
    @State private var feedMediaViewer: SponsoredFeedMediaViewerContext?
    @State private var showAIAssistant = false
    @State private var hubTab: SponsoredHubBrowseTab = .overview
    @State private var showFeesEducation = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var adsFeedLayout: SponsoredFeedLayout {
        SponsoredFeedLayout(rawValue: adsFeedLayoutRaw) ?? .shops
    }

    private var garageFeedLayout: SponsoredFeedLayout {
        SponsoredFeedLayout(rawValue: garageFeedLayoutRaw) ?? .shops
    }

    private let discoverGridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    private var myAdCount: Int {
        viewModel.advertisements.filter { ($0.ownerId ?? "") == user.uid }.count
    }

    private var visibleAdCount: Int {
        viewModel.visibleAdvertisements(for: user.uid).count
    }

    private var pendingAdCount: Int {
        viewModel.pendingAdvertisements(for: user.uid).count
    }

    private var myGarageCount: Int {
        viewModel.garageSales.filter { ($0.ownerId ?? "") == user.uid }.count
    }

    private var visibleGarageCount: Int {
        viewModel.visibleGarageSales(for: user.uid).count
    }

    private func beginGarageSalePayment(for sale: GarageSaleRecord) {
        guard viewModel.prepareGarageSalePayment(buyer: user, sale: sale) else { return }
        paymentTargetSale = sale
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Browse sponsored content", selection: $hubTab) {
                    ForEach(SponsoredHubBrowseTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Browse sponsored content")

                hubRefreshRow

                if viewModel.feeSettingsUnavailable {
                    feeSettingsWarningBanner
                }

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                switch hubTab {
                case .overview:
                    heroCard
                        .accessibilityElement(children: .combine)

                    NavigationLink {
                        sponsoredAdsScreen
                    } label: {
                        loopNavigatorCard(
                            title: "Ads",
                            subtitle: "Launch and manage sponsored campaigns.",
                            countText: "\(visibleAdCount)",
                            icon: "megaphone.fill",
                            gradient: [Color(red: 0.06, green: 0.28, blue: 0.44), Color(red: 0.11, green: 0.45, blue: 0.67)]
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        garageSalesScreen
                    } label: {
                        loopNavigatorCard(
                            title: "Garage Sale",
                            subtitle: "Post local sales, chat with buyers, and manage payments.",
                            countText: "\(visibleGarageCount)",
                            icon: "storefront.fill",
                            gradient: [Color(red: 0.12, green: 0.30, blue: 0.24), Color(red: 0.17, green: 0.48, blue: 0.39)]
                        )
                    }
                    .buttonStyle(.plain)

                case .ads:
                    adsBrowseBody

                case .garage:
                    garageBrowseBody
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 96)
        }
        .background(
            LinearGradient(
                colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.45)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Sponsored")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 10) {
                    if hubTab == .ads {
                        Button {
                            showCreateAd = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.blue))
                        }
                        .accessibilityLabel("Create ad")
                    } else if hubTab == .garage {
                        Button {
                            showCreateGarageSale = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.green))
                        }
                        .accessibilityLabel("Create garage sale")
                    }
                    Button {
                        showAIAssistant = true
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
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
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 12) {
                Button {
                    showCreateAd = true
                } label: {
                    Label("New ad", systemImage: "megaphone.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .foregroundStyle(.white)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan.opacity(0.9)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                }
                .buttonStyle(.plain)
                .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 4)

                Button {
                    showCreateGarageSale = true
                } label: {
                    Label("Garage sale", systemImage: "storefront.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .foregroundStyle(.white)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.green, Color.mint.opacity(0.85)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                }
                .buttonStyle(.plain)
                .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showCreateAd) {
            NavigationStack {
                CreateAdvertisementView(user: user, viewModel: viewModel) {
                    showCreateAd = false
                }
            }
        }
        .sheet(isPresented: $showCreateGarageSale) {
            NavigationStack {
                CreateGarageSaleView(user: user, viewModel: viewModel) {
                    showCreateGarageSale = false
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { editingAd != nil },
            set: { if !$0 { editingAd = nil } }
        )) {
            if let ad = editingAd {
                NavigationStack {
                    CreateAdvertisementView(user: user, viewModel: viewModel, existingAd: ad) {
                        editingAd = nil
                    }
                }
            }
        }
        .confirmationDialog("Delete Advertisement", isPresented: Binding(
            get: { pendingDeleteAd != nil },
            set: { if !$0 { pendingDeleteAd = nil } }
        ), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let adId = pendingDeleteAd?.id, !adId.isEmpty else {
                    pendingDeleteAd = nil
                    return
                }
                Task {
                    await viewModel.deleteAdvertisement(adId: adId, user: user)
                    pendingDeleteAd = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingDeleteAd = nil }
        }
        .sheet(isPresented: Binding(
            get: { paymentTargetSale != nil },
            set: { if !$0 {
                paymentTargetSale = nil
                payAmountText = ""
                isSubmittingGaragePayment = false
            } }
        )) {
            if let sale = paymentTargetSale {
                NavigationStack {
                    GarageSalePaymentSheet(
                        saleTitle: sale.title ?? "Garage Sale",
                        platformFeeRate: viewModel.publicFees?.garageSalePlatformFeeRate ?? 0.02,
                        amountText: $payAmountText,
                        hasVerifiedMobileMoneyFundingMethod: viewModel.hasVerifiedMobileMoneyGarageSaleFundingMethod,
                        isSubmitting: isSubmittingGaragePayment,
                        onCancel: {
                            paymentTargetSale = nil
                            payAmountText = ""
                            isSubmittingGaragePayment = false
                        },
                        onPayNow: { fundingPreference in
                            let trimmed = payAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard let amount = Double(trimmed),
                                  amount.isFinite,
                                  amount > 0,
                                  amount <= 50_000,
                                  let saleId = sale.id,
                                  !saleId.isEmpty
                            else { return }
                            Task {
                                isSubmittingGaragePayment = true
                                defer { isSubmittingGaragePayment = false }
                                let ok = await viewModel.submitGarageSalePayment(
                                    buyer: user,
                                    sellerId: sale.ownerId ?? "",
                                    garageSaleId: saleId,
                                    amount: amount,
                                    fundingPreference: fundingPreference
                                )
                                if ok {
                                    paymentTargetSale = nil
                                    payAmountText = ""
                                }
                            }
                        }
                    )
                }
            }
        }
        .task {
            viewModel.startObservers(for: user)
            await viewModel.refresh(for: user)
        }
        .onDisappear { viewModel.stopObservers() }
        .refreshable { await viewModel.refresh(for: user) }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .fullScreenCover(item: $feedMediaViewer) { ctx in
            SponsoredFeedMediaGalleryView(
                items: ctx.items,
                startIndex: ctx.startIndex,
                backTitle: ctx.backTitle,
                onClose: { feedMediaViewer = nil }
            )
        }
        .sheet(isPresented: $showAIAssistant) {
            NavigationStack {
                AIAssistantView(context: .sponsored)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Done") { showAIAssistant = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showFeesEducation) {
            NavigationStack {
                SponsoredFeesEducationView(publicFees: viewModel.publicFees, feeLoadFailed: viewModel.feeSettingsUnavailable)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showFeesEducation = false }
                        }
                    }
            }
        }
        .sheet(item: $selectedBrowseAd) { ad in
            NavigationStack {
                SponsoredAdDetailSheet(
                    user: user,
                    viewModel: viewModel,
                    ad: ad,
                    onEdit: {
                        selectedBrowseAd = nil
                        editingAd = ad
                    },
                    onDelete: {
                        pendingDeleteAd = ad
                        selectedBrowseAd = nil
                    }
                )
            }
        }
        .sheet(item: $selectedBrowseGarageSale) { sale in
            NavigationStack {
                SponsoredGarageDetailSheet(
                    user: user,
                    viewModel: viewModel,
                    sale: sale,
                    onPay: {
                        beginGarageSalePayment(for: sale)
                        selectedBrowseGarageSale = nil
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var hubRefreshRow: some View {
        HStack(alignment: .center, spacing: 12) {
            if let updated = viewModel.lastRefreshedAt {
                Label {
                    Text("Updated \(updated.formatted(.relative(presentation: .named)))")
                } icon: {
                    Image(systemName: "arrow.clockwise")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            } else {
                Text("Pull to refresh")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Button("How fees work") {
                showFeesEducation = true
            }
            .font(.caption.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var feeSettingsWarningBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text("Fee settings could not be loaded. Listing and checkout fees still follow the server; try refresh.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        )
        .accessibilityAddTraits(.isStaticText)
    }

    @ViewBuilder
    private var adsBrowseBody: some View {
        VStack(spacing: 14) {
            loopScreenHeader(
                title: "Ads",
                subtitle: "Create and manage sponsored campaigns.",
                icon: "megaphone.fill",
                gradient: [Color(red: 0.06, green: 0.28, blue: 0.44), Color(red: 0.11, green: 0.45, blue: 0.67)],
                feeFootnote: adLoopFeeFootnote
            )
            SponsoredSearchBar(
                placeholder: "Search ads…",
                text: $adsSearchQuery
            )
            sponsoredAdsSection
            NavigationLink {
                sponsoredAdsScreen
            } label: {
                Text("Open full Ads screen")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var garageBrowseBody: some View {
        VStack(spacing: 14) {
            loopScreenHeader(
                title: "Garage Sale",
                subtitle: "Share listings, connect with buyers, and collect sales.",
                icon: "storefront.fill",
                gradient: [Color(red: 0.12, green: 0.30, blue: 0.24), Color(red: 0.17, green: 0.48, blue: 0.39)],
                feeFootnote: garageLoopFeeFootnote
            )
            SponsoredSearchBar(
                placeholder: "Search garage sales…",
                text: $garageSearchQuery
            )
            garageSalesSection
            NavigationLink {
                garageSalesScreen
            } label: {
                Text("Open full Garage screen")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 14) {
                Text("Sponsored hub")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Campaigns & neighborhood sales")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Open Ads for promotions or Garage Sale for local listings. Listing and checkout fees come from Owner Fee Settings in the admin dashboard; if those values are missing, the server falls back to configured defaults.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                Text(dynamicFeeSummaryLine)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    heroMetricPill(title: "Ads", value: "\(visibleAdCount)", icon: "megaphone.fill")
                    heroMetricPill(title: "Garage", value: "\(visibleGarageCount)", icon: "storefront.fill")
                    heroMetricPill(title: "Status", value: viewModel.isLoading ? "Syncing" : "Ready", icon: "checkmark.seal.fill")
                }

                if myAdCount > 0 || myGarageCount > 0 {
                    HStack(spacing: 8) {
                        if myAdCount > 0 {
                            NavigationLink {
                                SponsoredAdvertiserProfileView(
                                    user: user,
                                    ownerId: user.uid,
                                    advertiserName: viewModel.advertisements.first { ($0.ownerId ?? "") == user.uid }?.sponsoredAdvertiserDisplayName ?? "My Campaigns",
                                    viewModel: viewModel,
                                    onOpenGallery: { items, startIndex, backTitle in
                                        feedMediaViewer = SponsoredFeedMediaViewerContext(
                                            items: items,
                                            startIndex: startIndex,
                                            backTitle: backTitle
                                        )
                                    },
                                    onEditAd: { editingAd = $0 },
                                    onDeleteAd: { pendingDeleteAd = $0 }
                                )
                            } label: {
                                Label("My ads (\(myAdCount))", systemImage: "megaphone.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if myGarageCount > 0 {
                            NavigationLink {
                                SponsoredGarageShopProfileView(
                                    user: user,
                                    ownerId: user.uid,
                                    shopName: viewModel.garageShopDisplayName(
                                        ownerId: user.uid,
                                        fallback: viewModel.garageSales.first { ($0.ownerId ?? "") == user.uid }?.sponsoredGarageShopName ?? "My Garage"
                                    ),
                                    viewModel: viewModel,
                                    onOpenGallery: { items, startIndex, backTitle in
                                        feedMediaViewer = SponsoredFeedMediaViewerContext(
                                            items: items,
                                            startIndex: startIndex,
                                            backTitle: backTitle
                                        )
                                    },
                                    onPay: { beginGarageSalePayment(for: $0) }
                                )
                            } label: {
                                Label("My garage (\(myGarageCount))", systemImage: "storefront.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(18)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private func loopNavigatorCard(
        title: String,
        subtitle: String,
        countText: String,
        icon: String,
        gradient: [Color]
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: gradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.18)))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2)
                    }

                    Spacer(minLength: 0)

                    Text(countText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }

                HStack(spacing: 6) {
                    Text("Open Loop")
                        .font(.caption.weight(.semibold))
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(.white.opacity(0.95))
            }
            .padding(16)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 6)
    }

    @ViewBuilder
    private var sponsoredAdsScreen: some View {
        ScrollView {
            VStack(spacing: 14) {
                loopScreenHeader(
                    title: "Ads",
                    subtitle: "Create and manage sponsored campaigns.",
                    icon: "megaphone.fill",
                    gradient: [Color(red: 0.06, green: 0.28, blue: 0.44), Color(red: 0.11, green: 0.45, blue: 0.67)],
                    feeFootnote: adLoopFeeFootnote
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                SponsoredSearchBar(
                    placeholder: "Search ads…",
                    text: $adsSearchQuery
                )

                sponsoredAdsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.45)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Ads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateAd = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.blue))
                }
                .accessibilityLabel("Create Ad")
            }
        }
    }

    @ViewBuilder
    private var garageSalesScreen: some View {
        ScrollView {
            VStack(spacing: 14) {
                loopScreenHeader(
                    title: "Garage Sale",
                    subtitle: "Share listings, connect with buyers, and collect sales.",
                    icon: "storefront.fill",
                    gradient: [Color(red: 0.12, green: 0.30, blue: 0.24), Color(red: 0.17, green: 0.48, blue: 0.39)],
                    feeFootnote: garageLoopFeeFootnote
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                SponsoredSearchBar(
                    placeholder: "Search garage sales…",
                    text: $garageSearchQuery
                )

                garageSalesSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.45)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Garage Sale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateGarageSale = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.green))
                }
                .accessibilityLabel("Create Garage Sale")
            }
        }
    }

    @ViewBuilder
    private func loopScreenHeader(
        title: String,
        subtitle: String,
        icon: String,
        gradient: [Color],
        feeFootnote: String? = nil
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: gradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )

            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white.opacity(0.18)))

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(2)
                    if let feeFootnote, !feeFootnote.isEmpty {
                        Text(feeFootnote)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func heroMetricPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var sponsoredAdsSection: some View {
        let query = adsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visibleAds = viewModel.visibleAdvertisements(for: user.uid)
        let pendingAds = viewModel.pendingAdvertisements(for: user.uid)
        let filteredAds: [AdvertisementRecord] = {
            guard !query.isEmpty else { return visibleAds }
            return visibleAds.filter { ad in
                let fields = [
                    ad.title ?? "",
                    ad.description ?? "",
                    ad.sponsor ?? "",
                    ad.targetUrl ?? ""
                ]
                return fields.joined(separator: " ").lowercased().contains(query)
            }
        }()
        let collections = SponsoredHubSupport.adCollections(from: filteredAds)
        let discoverTiles = SponsoredHubSupport.adMediaTiles(for: filteredAds)

        SponsoredCard {
            VStack(alignment: .leading, spacing: 12) {
                if !pendingAds.isEmpty {
                    pendingAdsSection(pendingAds)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(adsFeedLayout.sectionHeaderTitle(forGarage: false))
                        .font(.headline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(adsFeedLayout == .shops ? "\(collections.count)" : "\(discoverTiles.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                if !filteredAds.isEmpty {
                    Text(
                        adsFeedLayout == .shops
                            ? "\(filteredAds.count) campaigns • \(collections.count) advertisers. Tap an advertiser for the full gallery."
                            : "Browse every photo and video across sponsored ads. Tap a tile for details."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Picker("Ads browse", selection: $adsFeedLayoutRaw) {
                    ForEach(SponsoredFeedLayout.allCases) { layout in
                        Text(layout.collectionTabTitle(forGarage: false)).tag(layout.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                if viewModel.isLoading && filteredAds.isEmpty {
                    if adsFeedLayout == .discover {
                        SponsoredDiscoverSkeletonGrid()
                    } else {
                        SponsoredSkeletonListView()
                    }
                } else if filteredAds.isEmpty {
                    SponsoredEmptyStateView(
                        title: query.isEmpty ? "No ads available yet" : "No results",
                        subtitle: query.isEmpty
                            ? "Create a sponsored ad to promote your campaign."
                            : "Try a different search term.",
                        actionTitle: "Create Ad"
                    ) {
                        showCreateAd = true
                    }
                } else if adsFeedLayout == .discover {
                    adsDiscoverContent(tiles: discoverTiles)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(collections) { collection in
                            adCollectionCard(collection)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pendingAdsSection(_ pendingAds: [AdvertisementRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark")
                    .foregroundStyle(.orange)
                Text("Pending ads (\(pendingAds.count))")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }

            Text("These campaigns are waiting on listing fee collection or activation. They are visible only to you until payment completes.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(pendingAds) { ad in
                Button {
                    selectedBrowseAd = ad
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ad.title ?? "Ad")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text(ad.sponsoredPendingStatusLabel)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.orange.opacity(0.10))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func adsDiscoverContent(tiles: [SponsoredAdMediaTile]) -> some View {
        if tiles.isEmpty {
            Text("No photos or videos match your search.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            LazyVGrid(columns: discoverGridColumns, spacing: 6) {
                ForEach(tiles) { tile in
                    Button {
                        selectedBrowseAd = tile.ad
                    } label: {
                        SponsoredAdDiscoverGridTile(tile: tile)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func adCollectionCard(_ collection: SponsoredAdCollection) -> some View {
        let previewTiles = Array(SponsoredHubSupport.adMediaTiles(for: collection.items).prefix(6))
        let remainingCount = max(0, collection.mediaCount - previewTiles.count)

        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                SponsoredAdvertiserProfileView(
                    user: user,
                    ownerId: collection.ownerId,
                    advertiserName: collection.title,
                    viewModel: viewModel,
                    onOpenGallery: { items, startIndex, backTitle in
                        feedMediaViewer = SponsoredFeedMediaViewerContext(
                            items: items,
                            startIndex: startIndex,
                            backTitle: backTitle
                        )
                    },
                    onEditAd: { editingAd = $0 },
                    onDeleteAd: { pendingDeleteAd = $0 }
                )
            } label: {
                adCollectionHeader(collection)
            }
            .buttonStyle(.plain)

            if !previewTiles.isEmpty {
                LazyVGrid(columns: discoverGridColumns, spacing: 6) {
                    ForEach(Array(previewTiles.enumerated()), id: \.element.id) { index, tile in
                        Button {
                            feedMediaViewer = SponsoredFeedMediaViewerContext(
                                items: tile.listingMedia,
                                startIndex: tile.mediaIndex,
                                backTitle: collection.title
                            )
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                MarketplaceProfileGridTile(media: tile.media, price: nil)
                                if index == previewTiles.count - 1, remainingCount > 0 {
                                    Text("+\(remainingCount)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let featured = collection.items.first {
                Button {
                    selectedBrowseAd = featured
                } label: {
                    SponsoredAdCompactCard(ad: featured, badge: "Featured")
                }
                .buttonStyle(.plain)
            }

            if collection.items.count > 1 {
                NavigationLink {
                    SponsoredAdvertiserProfileView(
                        user: user,
                        ownerId: collection.ownerId,
                        advertiserName: collection.title,
                        viewModel: viewModel,
                        onOpenGallery: { items, startIndex, backTitle in
                            feedMediaViewer = SponsoredFeedMediaViewerContext(
                                items: items,
                                startIndex: startIndex,
                                backTitle: backTitle
                            )
                        },
                        onEditAd: { editingAd = $0 },
                        onDeleteAd: { pendingDeleteAd = $0 }
                    )
                } label: {
                    HStack(spacing: 8) {
                        Text("View all \(collection.items.count) campaigns")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.blue.opacity(0.10))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.48))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func adCollectionHeader(_ collection: SponsoredAdCollection) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.85), Color.cyan.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(collection.title.marketplaceInitials)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(collection.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(collection.items.count) campaigns • \(collection.mediaCount) photos and videos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if !collection.ownerId.isEmpty, collection.ownerId == user.uid {
                Text("Your ads")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule(style: .continuous).fill(Color.blue.opacity(0.12)))
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var garageSalesSection: some View {
        let query = garageSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseSales = viewModel.visibleGarageSales(for: user.uid)
        let filteredSales: [GarageSaleRecord] = {
            guard !query.isEmpty else { return baseSales }
            return baseSales.filter { sale in
                let fields = [
                    sale.title ?? "",
                    sale.description ?? "",
                    sale.contactName ?? "",
                    sale.contactPhone ?? "",
                    sale.contactEmail ?? "",
                    sale.address ?? "",
                    sale.city ?? "",
                    sale.state ?? "",
                    sale.postalCode ?? ""
                ]
                return fields.joined(separator: " ").lowercased().contains(query)
            }
        }()
        let collections = SponsoredHubSupport.garageCollections(
            from: filteredSales,
            shopProfiles: viewModel.garageShopProfilesByOwnerId,
            viewerId: user.uid
        )
        let discoverTiles = SponsoredHubSupport.garageMediaTiles(for: filteredSales)

        SponsoredCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(garageFeedLayout.sectionHeaderTitle(forGarage: true))
                        .font(.headline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(garageFeedLayout == .shops ? "\(collections.count)" : "\(discoverTiles.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                if !filteredSales.isEmpty {
                    Text(
                        garageFeedLayout == .shops
                            ? "\(filteredSales.count) listings • \(collections.count) shops. Tap a seller for the full gallery."
                            : "Browse every photo and video across garage sales. Tap a tile for listing details."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Picker("Garage browse", selection: $garageFeedLayoutRaw) {
                    ForEach(SponsoredFeedLayout.allCases) { layout in
                        Text(layout.collectionTabTitle(forGarage: true)).tag(layout.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                if viewModel.isLoading && filteredSales.isEmpty {
                    if garageFeedLayout == .discover {
                        SponsoredDiscoverSkeletonGrid()
                    } else {
                        SponsoredSkeletonListView()
                    }
                } else if filteredSales.isEmpty {
                    SponsoredEmptyStateView(
                        title: query.isEmpty ? "No garage sales yet" : "No results",
                        subtitle: query.isEmpty
                            ? "Create a listing so buyers can contact you and pay for total sales."
                            : "Try a different search term.",
                        actionTitle: "Create Garage Sale"
                    ) {
                        showCreateGarageSale = true
                    }
                } else if garageFeedLayout == .discover {
                    garageDiscoverContent(tiles: discoverTiles)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(collections) { collection in
                            garageCollectionCard(collection)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func garageDiscoverContent(tiles: [SponsoredGarageMediaTile]) -> some View {
        if tiles.isEmpty {
            Text("No photos or videos match your search.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            LazyVGrid(columns: discoverGridColumns, spacing: 6) {
                ForEach(tiles) { tile in
                    Button {
                        selectedBrowseGarageSale = tile.sale
                    } label: {
                        SponsoredGarageDiscoverGridTile(tile: tile)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func garageCollectionCard(_ collection: SponsoredGarageCollection) -> some View {
        let previewTiles = Array(SponsoredHubSupport.garageMediaTiles(for: collection.items).prefix(6))
        let remainingCount = max(0, collection.mediaCount - previewTiles.count)

        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                SponsoredGarageShopProfileView(
                    user: user,
                    ownerId: collection.ownerId,
                    shopName: collection.title,
                    viewModel: viewModel,
                    onOpenGallery: { items, startIndex, backTitle in
                        feedMediaViewer = SponsoredFeedMediaViewerContext(
                            items: items,
                            startIndex: startIndex,
                            backTitle: backTitle
                        )
                    },
                    onPay: { beginGarageSalePayment(for: $0) }
                )
            } label: {
                garageCollectionHeader(collection)
            }
            .buttonStyle(.plain)

            if !previewTiles.isEmpty {
                LazyVGrid(columns: discoverGridColumns, spacing: 6) {
                    ForEach(Array(previewTiles.enumerated()), id: \.element.id) { index, tile in
                        Button {
                            feedMediaViewer = SponsoredFeedMediaViewerContext(
                                items: tile.listingMedia,
                                startIndex: tile.mediaIndex,
                                backTitle: collection.title
                            )
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                MarketplaceProfileGridTile(media: tile.media, price: nil)
                                if index == previewTiles.count - 1, remainingCount > 0 {
                                    Text("+\(remainingCount)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let featured = collection.items.first {
                Button {
                    selectedBrowseGarageSale = featured
                } label: {
                    SponsoredGarageCompactCard(sale: featured, badge: "Featured")
                }
                .buttonStyle(.plain)
            }

            if collection.items.count > 1 {
                NavigationLink {
                    SponsoredGarageShopProfileView(
                        user: user,
                        ownerId: collection.ownerId,
                        shopName: collection.title,
                        viewModel: viewModel,
                        onOpenGallery: { items, startIndex, backTitle in
                            feedMediaViewer = SponsoredFeedMediaViewerContext(
                                items: items,
                                startIndex: startIndex,
                                backTitle: backTitle
                            )
                        },
                        onPay: { beginGarageSalePayment(for: $0) }
                    )
                } label: {
                    HStack(spacing: 8) {
                        Text("View all \(collection.items.count) listings")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    .foregroundStyle(.green)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.green.opacity(0.10))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.48))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func garageCollectionHeader(_ collection: SponsoredGarageCollection) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.green.opacity(0.85), Color.teal.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(collection.title.marketplaceInitials)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(collection.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(collection.items.count) listings • \(collection.mediaCount) photos and videos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if !collection.ownerId.isEmpty, collection.ownerId == user.uid {
                Text(viewModel.isGarageShopPubliclyOpen(ownerId: collection.ownerId) ? "Your shop" : "Closed")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(viewModel.isGarageShopPubliclyOpen(ownerId: collection.ownerId) ? .green : .orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                (viewModel.isGarageShopPubliclyOpen(ownerId: collection.ownerId) ? Color.green : Color.orange)
                                    .opacity(0.12)
                            )
                    )
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
    }

    private var dynamicFeeSummaryLine: String {
        guard let fees = viewModel.publicFees else {
            return "Fee details will appear after syncing with the server."
        }
        let ad = SponsoredHubFeeFormatting.usd(fees.sponsoredAdListingFeeUsd)
        let pct = SponsoredHubFeeFormatting.percentLabel(fees.garageSalePlatformFeeRate)
        return "Current snapshot: ad listing \(ad) when published (if greater than zero). Garage checkout platform share \(pct) of the amount a buyer pays through the active checkout lane."
    }

    private var adLoopFeeFootnote: String {
        guard let fees = viewModel.publicFees else {
            return "Listing fee is set in Owner Fee Settings and applied when you publish if the amount is greater than zero."
        }
        let ad = SponsoredHubFeeFormatting.usd(fees.sponsoredAdListingFeeUsd)
        return "Listing fee shown here is \(ad) when greater than zero (Owner Fee Settings). Staff roles may be exempt."
    }

    private var garageLoopFeeFootnote: String {
        guard let fees = viewModel.publicFees else {
            return "Checkout uses the platform share from Owner Fee Settings; the seller receives the remainder after fees."
        }
        let pct = SponsoredHubFeeFormatting.percentLabel(fees.garageSalePlatformFeeRate)
        return "Checkout uses a platform share of \(pct) on the payment amount (Owner Fee Settings). Seller receives the net. Staff sellers may be exempt."
    }
}

private struct SponsoredFeesEducationView: View {
    let publicFees: SponsoredHubPublicFees?
    let feeLoadFailed: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if feeLoadFailed {
                    Label(
                        "Live fee settings could not be loaded. Listing or checkout fees may still apply when you publish or when a buyer pays.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                sectionTitle("Sponsored ads")
                Text(
                    "Publishing a sponsored ad may collect the listing fee from a verified mobile money funding source. The amount is defined in Owner Fee Settings. If the fee is zero, no listing charge applies."
                )
                .font(.body)
                .foregroundStyle(.primary)

                if let fees = publicFees {
                    let ad = SponsoredHubFeeFormatting.usd(fees.sponsoredAdListingFeeUsd)
                    Text("Current snapshot: listing fee \(ad) when greater than zero.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                sectionTitle("Garage sales")
                Text(
                    "When buyers pay through the app, a platform share of the payment can be retained; the seller receives the remainder. The share is configured in Owner Fee Settings."
                )
                .font(.body)

                if let fees = publicFees {
                    let pct = SponsoredHubFeeFormatting.percentLabel(fees.garageSalePlatformFeeRate)
                    Text("Current snapshot: checkout platform share \(pct) of the paid amount.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                sectionTitle("Staff exemptions")
                Text("Eligible staff accounts are exempt from sponsored-ad listing fees, and eligible staff sellers keep the full garage-sale checkout amount. Final charges are still confirmed at publish or checkout time.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .navigationTitle("Fees explained")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.headline.weight(.semibold))
    }
}

private struct SponsoredFeedMediaViewerContext: Identifiable {
    let id = UUID()
    let items: [GarageSaleMediaRecord]
    let startIndex: Int
    let backTitle: String
}

private struct SponsoredFeedMediaGalleryView: View {
    let items: [GarageSaleMediaRecord]
    let startIndex: Int
    let backTitle: String
    let onClose: () -> Void

    @State private var selection: Int
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        items: [GarageSaleMediaRecord],
        startIndex: Int,
        backTitle: String,
        onClose: @escaping () -> Void
    ) {
        self.items = items
        self.startIndex = min(max(0, startIndex), max(0, items.count - 1))
        self.backTitle = backTitle
        self.onClose = onClose
        _selection = State(initialValue: min(max(0, startIndex), max(0, items.count - 1)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if reduceMotion {
                    reduceMotionPager
                } else {
                    TabView(selection: $selection) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            galleryPage(for: item)
                                .tag(idx)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
                    .transaction { txn in
                        if reduceMotion {
                            txn.disablesAnimations = true
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.35), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onClose()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                            Text(backTitle)
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Back to \(backTitle)")
                }
                ToolbarItem(placement: .principal) {
                    if items.count > 1 {
                        Text("\(selection + 1) / \(items.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selection >= 0, selection < items.count, let url = items[selection].flatURL {
                        Menu {
                            Button {
                                openURL(url)
                            } label: {
                                Label("Open in browser", systemImage: "safari")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
        }
    }

    private var reduceMotionPager: some View {
        VStack(spacing: 0) {
            galleryPage(for: items[selection])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if items.count > 1 {
                HStack(spacing: 24) {
                    Button {
                        selection = (selection - 1 + items.count) % items.count
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(items.count <= 1)
                    .accessibilityLabel("Previous item")

                    Spacer()

                    Button {
                        selection = (selection + 1) % items.count
                    } label: {
                        Label("Next", systemImage: "chevron.right")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Next item")
                }
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.55))
            }
        }
    }

    @ViewBuilder
    private func galleryPage(for media: GarageSaleMediaRecord) -> some View {
        let type = (media.type ?? "image").lowercased()
        if type == "image", let raw = media.url, let url = URL(string: raw) {
            GalleryZoomableRemoteImage(url: url, accessibilityLabel: media.name ?? "Image")
        } else if type == "video", let raw = media.url, let url = URL(string: raw) {
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "http" || scheme == "https" {
                GalleryInlineVideoPlayer(url: url, name: media.name ?? "Video") {
                    openURL(url)
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(.white)
                    Text(media.name ?? "Video")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button {
                        openURL(url)
                    } label: {
                        Label("Play in browser", systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            galleryFallback(type: type, name: media.name ?? "Attachment")
                .onTapGesture {
                    if let raw = media.url, let url = URL(string: raw) {
                        openURL(url)
                    }
                }
        }
    }

    @ViewBuilder
    private func galleryFallback(type: String, name: String) -> some View {
        let icon = type == "video" ? "video.fill" : "doc.fill"
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text(name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.95))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GalleryZoomableRemoteImage: View {
    let url: URL
    let accessibilityLabel: String

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(scale)
                    .animation(.easeOut(duration: 0.2), value: scale)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint("Pinch to zoom. Double tap to reset.")
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = lastScale * value
                                scale = min(4, max(1, next))
                            }
                            .onEnded { _ in
                                lastScale = scale
                                if lastScale < 1 {
                                    lastScale = 1
                                    scale = 1
                                }
                                if lastScale > 4 {
                                    lastScale = 4
                                    scale = 4
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        scale = 1
                        lastScale = 1
                    }
            case .empty:
                ProgressView()
                    .tint(.white)
            default:
                galleryImageFallback()
            }
        }
    }

    @ViewBuilder
    private func galleryImageFallback() -> some View {
        VStack(spacing: 12) {
            Image(systemName: "photo")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text("Could not load image")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.95))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GalleryInlineVideoPlayer: View {
    let url: URL
    let name: String
    let openInBrowser: () -> Void

    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let player {
                    VideoPlayer(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }

            VStack(spacing: 10) {
                Text(name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                Button(action: openInBrowser) {
                    Label("Open in browser", systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
            }
            .padding(.bottom, 20)
        }
        .onAppear {
            player = AVPlayer(url: url)
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Video: \(name)")
    }
}

private extension GarageSaleMediaRecord {
    /// First usable URL on this attachment, if any.
    var flatURL: URL? {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return URL(string: raw)
    }
}

private enum SponsoredHubFeeFormatting {
    static func usd(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        return f.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }

    static func percentLabel(_ rate: Double) -> String {
        let pct = rate * 100
        if abs(pct * 10 - floor(pct * 10)) < 0.001 {
            return String(format: "%.0f%%", pct)
        }
        return String(format: "%.1f%%", pct)
    }
}

private struct SponsoredCard<Content: View>: View {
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

private struct SponsoredSearchBar: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct SponsoredEmptyStateView: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)

            Text(title)
                .font(.headline.weight(.semibold))

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .tint(.blue)
        }
        .frame(maxWidth: .infinity, minHeight: 170)
        .padding(.vertical, 6)
    }
}

private struct SponsoredSkeletonListView: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
                skeletonCard
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .aspectRatio(16 / 9, contentMode: .fit)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .frame(width: 220, height: 14)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .frame(width: 160, height: 12)

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 90, height: 24)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 120, height: 24)
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 14, style: .continuous)))
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(18))
            .offset(x: isAnimating ? width * 1.2 : -width * 1.2)
            .animation(.linear(duration: 1.15).repeatForever(autoreverses: false), value: isAnimating)
        }
        .allowsHitTesting(false)
        .blendMode(.plusLighter)
    }
}

private struct GarageSalePaymentSheet: View {
    let saleTitle: String
    let platformFeeRate: Double
    @Binding var amountText: String
    let hasVerifiedMobileMoneyFundingMethod: Bool
    let isSubmitting: Bool
    let onCancel: () -> Void
    let onPayNow: (GarageSaleCheckoutFundingPreference) -> Void
    @State private var fundingPreference: GarageSaleCheckoutFundingPreference = .stripeCard

    /// Parsed amount for display and Pay; rejects non-finite, non-positive, or absurdly large values.
    private var validatedAmount: Double? {
        let t = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let v = Double(t), v.isFinite, v > 0, v <= 50_000 else { return nil }
        return v
    }

    private var platformFee: Double { (validatedAmount ?? 0) * max(0, platformFeeRate) }
    private var sellerNet: Double { max(0, (validatedAmount ?? 0) - platformFee) }

    private var platformFeePercentLabel: String {
        SponsoredHubFeeFormatting.percentLabel(platformFeeRate)
    }

    var body: some View {
        Form {
            Section("Garage Sale") {
                Text(saleTitle)
                    .font(.headline)
            }

            Section("Payment Amount") {
                TextField("Total sales amount", text: $amountText)
                    .keyboardType(.decimalPad)
                if !amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, validatedAmount == nil {
                    Text("Enter a positive number up to $50,000 (use a dot for decimals).")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Pay With") {
                if hasVerifiedMobileMoneyFundingMethod {
                    Picker("Payment method", selection: $fundingPreference) {
                        Text("Saved card").tag(GarageSaleCheckoutFundingPreference.stripeCard)
                        Text("Mobile money").tag(GarageSaleCheckoutFundingPreference.afriexMobileMoney)
                    }
                    .pickerStyle(.segmented)
                    Text(fundingPreference == .stripeCard
                        ? "Card acceptance is confirmed securely at checkout."
                        : "Approve the collection prompt on your phone to complete payment.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Saved card")
                    Text("Add and verify mobile money in Wallet to use it where your collection country is eligible.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if validatedAmount != nil {
                Section("Breakdown") {
                    HStack {
                        Text("Platform fee (\(platformFeePercentLabel))")
                        Spacer()
                        Text(currency(platformFee))
                    }
                    HStack {
                        Text("Seller net")
                        Spacer()
                        Text(currency(sellerNet))
                    }
                    Text("The same rate is applied on the server when payment completes. Staff sellers may be exempt.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Pay Garage Sale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { onCancel() }
                    .disabled(isSubmitting)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: { onPayNow(fundingPreference) }) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Text(fundingPreference.buttonTitle)
                    }
                }
                .disabled(validatedAmount == nil || isSubmitting)
            }
        }
    }

    private func currency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }
}
