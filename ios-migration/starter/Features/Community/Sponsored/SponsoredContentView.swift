import SwiftUI
import FirebaseCore

struct SponsoredContentView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = SponsoredContentViewModel()
    @State private var showCreateAd = false
    @State private var showCreateGarageSale = false
    @State private var editingAd: AdvertisementRecord?
    @State private var pendingDeleteAd: AdvertisementRecord?
    @State private var expandedAdIds: Set<String> = []
    @State private var expandedGarageIds: Set<String> = []
    @State private var paymentTargetSale: GarageSaleRecord?
    @State private var payAmountText = ""
    @State private var adsSearchQuery = ""
    @State private var garageSearchQuery = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                NavigationLink {
                    sponsoredAdsScreen
                } label: {
                    loopNavigatorCard(
                        title: "Ads",
                        subtitle: "Launch and manage sponsored campaigns.",
                        countText: "\(viewModel.advertisements.count)",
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
                        countText: "\(viewModel.garageSales.count)",
                        icon: "storefront.fill",
                        gradient: [Color(red: 0.12, green: 0.30, blue: 0.24), Color(red: 0.17, green: 0.48, blue: 0.39)]
                    )
                }
                .buttonStyle(.plain)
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
        .navigationTitle("Sponsored Hub")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
                    await viewModel.deleteAdvertisement(adId: adId)
                    pendingDeleteAd = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingDeleteAd = nil }
        }
        .sheet(isPresented: Binding(
            get: { paymentTargetSale != nil },
            set: { if !$0 { paymentTargetSale = nil; payAmountText = "" } }
        )) {
            if let sale = paymentTargetSale {
                NavigationStack {
                    GarageSalePaymentSheet(
                        saleTitle: sale.title ?? "Garage Sale",
                        amountText: $payAmountText,
                        onCancel: {
                            paymentTargetSale = nil
                            payAmountText = ""
                        },
                        onPayNow: {
                            let amount = Double(payAmountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                            guard amount > 0, let saleId = sale.id, !saleId.isEmpty else { return }
                            Task {
                                await viewModel.submitGarageSalePayment(
                                    buyer: user,
                                    sellerId: sale.ownerId ?? "",
                                    garageSaleId: saleId,
                                    amount: amount
                                )
                                paymentTargetSale = nil
                                payAmountText = ""
                            }
                        }
                    )
                }
            }
        }
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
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
                Text("Sponsored Loop")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Promote campaigns and local sales")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Choose a dedicated loop below: Ads for brand promotions or Garage Sale for community listings.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    heroMetricPill(title: "Ads", value: "\(viewModel.advertisements.count)", icon: "megaphone.fill")
                    heroMetricPill(title: "Garage", value: "\(viewModel.garageSales.count)", icon: "storefront.fill")
                    heroMetricPill(title: "Status", value: viewModel.isLoading ? "Syncing" : "Ready", icon: "checkmark.seal.fill")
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
                    gradient: [Color(red: 0.06, green: 0.28, blue: 0.44), Color(red: 0.11, green: 0.45, blue: 0.67)]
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
                    gradient: [Color(red: 0.12, green: 0.30, blue: 0.24), Color(red: 0.17, green: 0.48, blue: 0.39)]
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
        gradient: [Color]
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
        let filteredAds: [AdvertisementRecord] = {
            guard !query.isEmpty else { return viewModel.advertisements }
            return viewModel.advertisements.filter { ad in
                let fields = [
                    ad.title ?? "",
                    ad.description ?? "",
                    ad.sponsor ?? "",
                    ad.targetUrl ?? ""
                ]
                return fields.joined(separator: " ").lowercased().contains(query)
            }
        }()

        SponsoredCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Sponsored Ads")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(filteredAds.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.10))
                        )
                }

                if viewModel.isLoading && filteredAds.isEmpty {
                    SponsoredSkeletonListView()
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
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredAds) { ad in
                            adCard(ad)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func adCard(_ ad: AdvertisementRecord) -> some View {
        let adId = ad.id ?? "ad-\(ad.title ?? "untitled")-\(ad.timestamp?.seconds ?? 0)"
        let isOwner = (ad.ownerId ?? "") == user.uid
        let isExpanded = expandedAdIds.contains(adId)
        let publishedAt = ad.timestamp?.dateValue().formatted(date: .abbreviated, time: .shortened)

        VStack(alignment: .leading, spacing: 12) {
            adMediaPager(ad)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ad.title ?? "Ad")
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    Text("Sponsored by \(ad.sponsor ?? "Volunteer App Partner")")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isOwner {
                    Menu {
                        Button("Edit") { editingAd = ad }
                        Button("Delete", role: .destructive) { pendingDeleteAd = ad }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.blue.opacity(0.12)))
                    }
                }
                Button {
                    toggleExpanded(id: adId, ads: true)
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.blue.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                adMetaChip(
                    text: "Ad",
                    icon: "megaphone.fill",
                    tint: .indigo
                )
                if let publishedAt {
                    adMetaChip(
                        text: publishedAt,
                        icon: "clock.fill",
                        tint: .teal
                    )
                }
            }

            if isExpanded {
                Text(ad.description ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    if let target = ad.targetUrl, let url = URL(string: target) {
                        Button("Learn More") { openURL(url) }
                            .buttonStyle(.borderedProminent)
                            .tint(.blue)
                    }
                    if !isOwner {
                        Button("Chat") {
                            Task { await viewModel.sendAdChatInvitation(user: user, ad: ad) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)

                        if let phone = ad.ownerPhone, let tel = telURL(from: phone) {
                            Button("Call") { openURL(tel) }
                                .buttonStyle(.bordered)
                                .tint(.teal)
                        }
                    }
                }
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
    }

    @ViewBuilder
    private func adMetaChip(text: String, icon: String, tint: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
            )
    }

    @ViewBuilder
    private func adMediaPager(_ ad: AdvertisementRecord) -> some View {
        let media = normalizedAdMedia(ad)
        if media.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(uiColor: .tertiarySystemFill))
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
            .frame(height: 180)
        } else {
            ZStack(alignment: .bottomLeading) {
                TabView {
                    ForEach(Array(media.enumerated()), id: \.offset) { _, item in
                        mediaPreview(item)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.20)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                if media.count > 1 {
                    Label("\(media.count) items", systemImage: "photo.on.rectangle.angled")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        )
                        .padding(10)
                }
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder
    private var garageSalesSection: some View {
        let query = garageSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredSales: [GarageSaleRecord] = {
            guard !query.isEmpty else { return viewModel.garageSales }
            return viewModel.garageSales.filter { sale in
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

        SponsoredCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Garage Sales")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(filteredSales.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.10))
                        )
                }

                if viewModel.isLoading && filteredSales.isEmpty {
                    SponsoredSkeletonListView()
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
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredSales) { sale in
                            garageSaleCard(sale)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func garageSaleCard(_ sale: GarageSaleRecord) -> some View {
        let saleId = sale.id ?? "sale-\(sale.title ?? "untitled")-\(sale.timestamp?.seconds ?? 0)"
        let isExpanded = expandedGarageIds.contains(saleId)
        let hasMap = mapURL(for: sale) != nil
        let postedAt = sale.timestamp?.dateValue().formatted(date: .abbreviated, time: .shortened)

        VStack(alignment: .leading, spacing: 12) {
            garageMediaPager(sale)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sale.title ?? "Garage Sale")
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    Text("Listed by \(sale.contactName ?? "Community Seller")")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    toggleExpanded(id: saleId, ads: false)
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.blue.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                adMetaChip(
                    text: "Garage",
                    icon: "storefront.fill",
                    tint: .indigo
                )
                if hasMap {
                    adMetaChip(
                        text: "Map Ready",
                        icon: "location.fill",
                        tint: .teal
                    )
                }
                if let postedAt {
                    adMetaChip(
                        text: postedAt,
                        icon: "clock.fill",
                        tint: .blue
                    )
                }
            }

            if isExpanded {
                Text(sale.description ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Contact")
                        .font(.subheadline.weight(.semibold))
                    Text(sale.contactName ?? "Contact not listed")
                    if let phone = sale.contactPhone, !phone.isEmpty {
                        Text("Phone: \(phone)")
                    }
                    if let email = sale.contactEmail, !email.isEmpty {
                        Text("Email: \(email)")
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Address")
                        .font(.subheadline.weight(.semibold))
                    Text(addressLine(for: sale).isEmpty ? "Address not listed" : addressLine(for: sale))
                }

                HStack(spacing: 8) {
                    Button("Chat") {
                        Task { await viewModel.sendGarageSaleChatInvitation(user: user, sale: sale) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)

                    if let phone = sale.contactPhone, let tel = telURL(from: phone) {
                        Button("Call") { openURL(tel) }
                            .buttonStyle(.bordered)
                            .tint(.teal)
                    }
                    if let email = sale.contactEmail, let emailURL = emailURL(from: email) {
                        Button("Email") { openURL(emailURL) }
                            .buttonStyle(.bordered)
                            .tint(.teal)
                    }
                    if let mapURL = mapURL(for: sale) {
                        Button("Map") { openURL(mapURL) }
                            .buttonStyle(.bordered)
                            .tint(.teal)
                    }
                }

                Button("Pay Total Sales") {
                    paymentTargetSale = sale
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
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
    }

    @ViewBuilder
    private func garageMediaPager(_ sale: GarageSaleRecord) -> some View {
        let media = sale.media ?? []
        if media.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(uiColor: .tertiarySystemFill))
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
            .frame(height: 180)
        } else {
            ZStack(alignment: .bottomLeading) {
                TabView {
                    ForEach(Array(media.enumerated()), id: \.offset) { _, item in
                        mediaPreview(item)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.20)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                if media.count > 1 {
                    Label("\(media.count) items", systemImage: "photo.on.rectangle.angled")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        )
                        .padding(10)
                }
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder
    private func mediaPreview(_ media: GarageSaleMediaRecord) -> some View {
        let type = (media.type ?? "image").lowercased()
        if type == "image", let raw = media.url, let url = URL(string: raw) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .empty:
                    ProgressView()
                default:
                    fallbackMediaPreview(type: type, name: media.name ?? "Attachment")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            fallbackMediaPreview(type: type, name: media.name ?? "Attachment")
                .onTapGesture {
                    if let raw = media.url, let url = URL(string: raw) {
                        openURL(url)
                    }
                }
        }
    }

    @ViewBuilder
    private func fallbackMediaPreview(type: String, name: String) -> some View {
        let icon = type == "video" ? "video.fill" : "doc.fill"
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .semibold))
            Text(name)
                .font(.caption)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .tertiarySystemFill))
    }

    private func normalizedAdMedia(_ ad: AdvertisementRecord) -> [GarageSaleMediaRecord] {
        if let media = ad.media, !media.isEmpty {
            return media
        }
        return (ad.mediaUrls ?? []).map {
            GarageSaleMediaRecord(url: $0, type: "image", name: "Image")
        }
    }

    private func toggleExpanded(id: String, ads: Bool) {
        if ads {
            if expandedAdIds.contains(id) {
                expandedAdIds.remove(id)
            } else {
                expandedAdIds.insert(id)
            }
            return
        }

        if expandedGarageIds.contains(id) {
            expandedGarageIds.remove(id)
        } else {
            expandedGarageIds.insert(id)
        }
    }

    private func telURL(from raw: String) -> URL? {
        let digits = raw.filter { "0123456789+".contains($0) }
        guard !digits.isEmpty else { return nil }
        return URL(string: "tel://\(digits)")
    }

    private func emailURL(from raw: String) -> URL? {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty else { return nil }
        return URL(string: "mailto:\(email)")
    }

    private func addressLine(for sale: GarageSaleRecord) -> String {
        [sale.address, sale.city, sale.state, sale.postalCode]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    private func mapURL(for sale: GarageSaleRecord) -> URL? {
        if let lat = sale.latitude, let lng = sale.longitude {
            return URL(string: "http://maps.apple.com/?ll=\(lat),\(lng)")
        }
        let address = addressLine(for: sale)
        guard !address.isEmpty else { return nil }
        let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? address
        return URL(string: "http://maps.apple.com/?q=\(encoded)")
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
                .frame(height: 210)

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
    @Binding var amountText: String
    let onCancel: () -> Void
    let onPayNow: () -> Void

    private var amount: Double {
        Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private var platformFee: Double { amount * 0.02 }
    private var sellerNet: Double { max(0, amount - platformFee) }

    var body: some View {
        Form {
            Section("Garage Sale") {
                Text(saleTitle)
                    .font(.headline)
            }

            Section("Payment Amount") {
                TextField("Total sales amount", text: $amountText)
                    .keyboardType(.decimalPad)
            }

            if amount > 0 {
                Section("Breakdown") {
                    HStack {
                        Text("Platform fee (2%)")
                        Spacer()
                        Text(currency(platformFee))
                    }
                    HStack {
                        Text("Seller net")
                        Spacer()
                        Text(currency(sellerNet))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Pay Garage Sale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { onCancel() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Pay Now") { onPayNow() }
                    .disabled(amount <= 0)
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
