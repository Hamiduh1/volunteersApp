import AuthenticationServices
import Combine
import SwiftUI
import UIKit

struct PaymentMethodsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = PaymentMethodsViewModel()

    @State private var showAddOptions = false
    @State private var showAddCardSheet = false
    @State private var showAddBankSheet = false
    @State private var showAddMobileMoneySheet = false
    @State private var addBankInitialCountry: String?
    @State private var showAddReceiveBankSheet = false
    @State private var relinkCardMethod: PaymentMethodRecord?
    @State private var verifyMobileMoneyMethod: PaymentMethodRecord?
    @State private var pendingPayoutOnboardingReturn = false
    @StateObject private var payoutOnboarding = StripeConnectOnboardingCoordinator()
    @State private var showCommerceServicePicker = false
    @State private var methodPendingRemoval: PaymentMethodRecord?
    @State private var payoutDetailsExpanded = false
    @State private var expandedActivity: PaymentActivity? = .funding

    /// One section per job, so funding, receiving, and business earnings never mix.
    private enum PaymentActivity: Hashable {
        case funding, receive, businessPayouts
    }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var deepLinkManager: DeepLinkManager

    private var fundingMethodCount: Int {
        viewModel.readyFundingMethodCount
    }

    private var receiveRouteCount: Int {
        viewModel.readyReceiveRouteCount
    }

    private var businessPayoutsShortStatus: String {
        guard viewModel.shouldShowPayoutSetupCard else { return "—" }
        if viewModel.payoutStatus?.payoutsEnabled == true { return "Active" }
        if viewModel.payoutStatus?.hasAccount == true { return "Setup" }
        return "Off"
    }

    /// Parent-level alerts dismiss active sheets; suppress them while a payment-method sheet is open.
    private var isChildPaymentSheetPresented: Bool {
        showAddCardSheet
            || showAddBankSheet
            || showAddMobileMoneySheet
            || relinkCardMethod != nil
            || verifyMobileMoneyMethod != nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                if WalletProductReleasePolicy.isTransactionOnlyRelease {
                    transactionOnlyReleaseCard
                }

                if let message = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !message.isEmpty {
                    paymentBanner(tone: .success, message: message)
                }
                if let message = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !message.isEmpty {
                    paymentBanner(tone: .error, message: message)
                }

                if hasCardRelinkRequirement {
                    relinkWarningCard
                }

                fundingSection
                receiveSection
                businessPayoutsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.42)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Methods")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddOptions = true
                } label: {
                    Image(systemName: "plus")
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
                .accessibilityLabel("Add Payment Method")
            }
        }
        .onAppear {
            viewModel.adoptLoggedInUser(user)
        }
        .task {
            await viewModel.refresh(user: user)
            handlePendingDeepLinkIfNeeded()
        }
        .refreshable { await viewModel.refresh(user: user) }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, pendingPayoutOnboardingReturn else { return }
            guard !ActiveCallCoordinator.shared.isCallFlowActive else { return }
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard pendingPayoutOnboardingReturn,
                      deepLinkManager.pendingRequest == nil,
                      !ActiveCallCoordinator.shared.isCallFlowActive else { return }
                pendingPayoutOnboardingReturn = false
                await viewModel.handleStripeConnectRedirect(user: user, outcome: .returned)
            }
        }
        .onReceive(deepLinkManager.$pendingRequest) { _ in
            handlePendingDeepLinkIfNeeded()
        }
        .confirmationDialog("What do you want to set up?", isPresented: $showAddOptions, titleVisibility: .visible) {
            Button("Funding: card") { openAddCard() }
            Button("Funding: US bank (ACH)") { openAddBank(country: "United States", section: .funding) }
            Button("Funding or receiving: mobile money") { openAddMobileMoney(section: .funding) }
            Button("Receiving: bank or SWIFT") { openAddBank(country: nil, section: .receive) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showAddCardSheet) {
            AddCardSheet(viewModel: viewModel, isPresented: $showAddCardSheet)
        }
        .sheet(isPresented: $showAddBankSheet) {
            AddBankSheet(viewModel: viewModel, isPresented: $showAddBankSheet, initialCountry: addBankInitialCountry)
        }
        .sheet(isPresented: $showAddReceiveBankSheet) {
            AddReceiveBankSheet(
                viewModel: viewModel,
                isPresented: $showAddReceiveBankSheet,
                initialCountry: addBankInitialCountry
            )
        }
        .sheet(isPresented: $showAddMobileMoneySheet) {
            AddMobileMoneySheet(viewModel: viewModel, isPresented: $showAddMobileMoneySheet)
        }
        .sheet(item: $relinkCardMethod) { method in
            RelinkCardSheet(viewModel: viewModel, method: method)
        }
        .confirmationDialog(
            "Remove this payment method?",
            isPresented: Binding(
                get: { methodPendingRemoval != nil },
                set: { if !$0 { methodPendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: methodPendingRemoval
        ) { method in
            Button("Remove", role: .destructive) {
                Task {
                    let result = await viewModel.deletePaymentMethod(methodId: viewModel.methodId(method))
                    if result.success {
                        viewModel.statusMessage = result.message
                    } else {
                        viewModel.errorMessage = result.message
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { method in
            Text("\(viewModel.displayName(method)) will no longer be available for transfers or payouts. You can add it again later.")
        }
        .sheet(item: $verifyMobileMoneyMethod) { method in
            VerifyMobileMoneyMethodSheet(viewModel: viewModel, method: method)
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil && !isChildPaymentSheetPresented },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .alert("Status", isPresented: Binding(
            get: { viewModel.statusMessage != nil && !isChildPaymentSheetPresented },
            set: { if !$0 { viewModel.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.statusMessage ?? "")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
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
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("Payment methods")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Choose what you want to do")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Each job has its own section: paying for transfers, receiving from app members, and business earnings.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    dashboardMetric(value: "\(fundingMethodCount)", label: "Funding")
                    dashboardMetric(value: "\(receiveRouteCount)", label: "Receiving")
                    dashboardMetric(value: businessPayoutsShortStatus, label: "Business")
                }

                HStack(spacing: 10) {
                    quickAddPill(title: "Fund", icon: "creditcard.fill") {
                        expand(.funding)
                    }
                    quickAddPill(title: "Receive", icon: "arrow.down.circle.fill") {
                        expand(.receive)
                    }
                    quickAddPill(title: "Business", icon: "briefcase.fill") {
                        expand(.businessPayouts)
                    }
                }
            }
            .padding(18)

            if let payout = viewModel.payoutStatus, payout.payoutsEnabled {
                Label("Seller payouts active", systemImage: "checkmark.seal.fill")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(12)
            }
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var transactionOnlyReleaseCard: some View {
        PaymentCardContainer(background: Color.orange.opacity(0.08)) {
            VStack(alignment: .leading, spacing: 8) {
                Label(WalletProductReleasePolicy.storedBalanceUnavailableTitle, systemImage: "info.circle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(WalletProductReleasePolicy.directTransferSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(WalletProductReleasePolicy.storedBalanceUnavailableMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var payoutSetupContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            payoutStatePill(
                title: viewModel.payoutOverviewState.label,
                kind: viewModel.payoutOverviewState.kind
            )

            if let summary = viewModel.payoutSetupSummaryMessage {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(payoutStateTextColor(for: viewModel.payoutOverviewState.kind))
            }

            HStack(spacing: 10) {
                if let primaryActionTitle = viewModel.payoutSetupPrimaryActionTitle {
                    Button(primaryActionTitle) {
                        showCommerceServicePicker = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isWorking || payoutOnboarding.isPresenting)
                    .confirmationDialog(
                        "Which earnings is this for?",
                        isPresented: $showCommerceServicePicker,
                        titleVisibility: .visible
                    ) {
                        ForEach(StripeConnectCommerceService.allCases) { service in
                            Button(service.label) {
                                Task {
                                    await viewModel.startPayoutSetup(commerceService: service)
                                    openPayoutOnboardingLinkIfAvailable()
                                }
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Seller payouts are enabled per in-app service. Run setup again to add another service.")
                    }
                }

                Button("Refresh") {
                    Task {
                        await viewModel.refreshPayoutStatus(user: user)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isWorking || payoutOnboarding.isPresenting)
            }

            if viewModel.isWorking {
                ProgressView()
                    .controlSize(.small)
            }

            DisclosureGroup(isExpanded: $payoutDetailsExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    if let payout = viewModel.payoutStatus {
                        statusRow("Has account", payout.hasAccount)
                        statusRow("Details submitted", payout.detailsSubmitted)
                        statusRow("Payouts enabled", payout.payoutsEnabled)
                        statusRow("Charges enabled", payout.chargesEnabled)
                        if !payout.currentlyDue.isEmpty {
                            Text("Still needed: \(payout.currentlyDue.prefix(4).map(prettyStripeRequirement).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    } else if viewModel.isLoading {
                        ProgressView("Loading status...")
                    } else {
                        Text("Settlement status unavailable.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if pendingPayoutOnboardingReturn {
                        Text("After finishing setup, return here and tap Refresh.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            } label: {
                infoDisclosureLabel("Setup details", systemImage: "list.bullet.rectangle")
            }
        }
    }

    // MARK: Activity sections

    @ViewBuilder
    private var fundingSection: some View {
        activitySection(
            .funding,
            number: 1,
            title: "Remittance transfer funding",
            summary: fundingMethodCount == 0 ? "Nothing set up yet" : "\(fundingMethodCount) ready to pay for Send Money",
            subtitle: "How you pay for Send Money. Cards are preferred for mobile money delivery. Verified US banks (ACH) and mobile money in live deposit countries can also pay. SWIFT never funds, and nothing is kept in an app balance.",
            icon: "creditcard.fill",
            tint: .blue
        ) {
            HStack(spacing: 8) {
                sectionAddButton("Add card", icon: "creditcard.fill", tint: .blue) { openAddCard() }
                sectionAddButton("Link US bank", icon: "building.columns.fill", tint: .blue) {
                    openAddBank(country: "United States", section: .funding)
                }
            }
            sectionAddButton("Add mobile money", icon: "iphone.gen3.radiowaves.left.and.right", tint: .blue) {
                openAddMobileMoney(section: .funding)
            }

            if viewModel.cardMethods.isEmpty
                && viewModel.fundingBankMethods.isEmpty
                && viewModel.fundingMobileMoneyMethods.isEmpty
                && viewModel.pendingMobileMoneyMethods.isEmpty {
                emptySectionText("No funding methods yet. Add a card, a verified US bank, or mobile money in a supported country.")
            }

            methodGroup(
                "Cards",
                subtitle: "Pay for Send Money and in-app purchases. Cards never receive money.",
                methods: viewModel.cardMethods,
                tint: .blue
            )
            methodGroup(
                "US banks (ACH)",
                subtitle: "US banks linked through secure bank login. Local and SWIFT receive routes never fund.",
                methods: viewModel.fundingBankMethods,
                tint: .green
            )
            methodGroup(
                "Mobile money",
                subtitle: "Verified numbers in live deposit countries. The same number can also receive.",
                methods: viewModel.fundingMobileMoneyMethods,
                tint: .indigo
            )
            methodGroup(
                "Mobile money setup in progress",
                subtitle: "These numbers still need phone verification or payment provider activation before they can pay or receive.",
                methods: viewModel.pendingMobileMoneyMethods,
                tint: .orange
            )
        }
    }

    @ViewBuilder
    private var receiveSection: some View {
        activitySection(
            .receive,
            number: 2,
            title: "App User receive routes",
            summary: receiveRouteCount == 0 ? "No verified route yet" : "\(receiveRouteCount) verified",
            subtitle: "Where money from other app members arrives: a local bank, a SWIFT bank, or mobile money verified with the payment provider. Stripe Connect is not needed.",
            icon: "arrow.down.circle.fill",
            tint: .green
        ) {
            HStack(spacing: 8) {
                sectionAddButton("Add bank or SWIFT", icon: "building.columns.fill", tint: .green) {
                    openAddBank(country: nil, section: .receive)
                }
                sectionAddButton("Add mobile money", icon: "iphone.gen3.radiowaves.left.and.right", tint: .green) {
                    openAddMobileMoney(section: .receive)
                }
            }

            if viewModel.receiveBankMethods.isEmpty && viewModel.receiveMobileMoneyMethods.isEmpty {
                emptySectionText("No receive routes yet. Add a local bank, a SWIFT bank, or a verified mobile money number.")
            }

            methodGroup(
                "Bank and SWIFT routes",
                subtitle: "Local banks receive in local currency and SWIFT banks receive USD. These routes never pay for a transfer.",
                methods: viewModel.receiveBankMethods,
                tint: .green
            )
            methodGroup(
                "Mobile money routes",
                subtitle: "Verified numbers that receive money from other app members.",
                methods: viewModel.receiveMobileMoneyMethods,
                tint: .indigo
            )

            Button {
                Task {
                    let result = await viewModel.syncAfriexPayoutRoute()
                    if result.success {
                        viewModel.statusMessage = result.message
                    } else {
                        viewModel.errorMessage = result.message
                    }
                }
            } label: {
                Label("Refresh receive routes", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.green)
            .disabled(viewModel.isWorking)
        }
    }

    @ViewBuilder
    private var businessPayoutsSection: some View {
        activitySection(
            .businessPayouts,
            number: 3,
            title: "Stripe business payouts",
            summary: viewModel.shouldShowPayoutSetupCard ? viewModel.payoutOverviewState.label : "Not available for this account",
            subtitle: "Only for receiving your own earnings from Marketplace, Garage Sales, paid events, and other in-app sales. It is never used for Send Money, and buying something or paying for an ad does not need it.",
            icon: "briefcase.fill",
            tint: .purple
        ) {
            if viewModel.shouldShowPayoutSetupCard {
                payoutSetupContent
            } else {
                emptySectionText("Business payout setup is not available for this account right now. Send Money does not use Stripe Connect.")
            }
        }
    }

    @ViewBuilder
    private func activitySection<Content: View>(
        _ activity: PaymentActivity,
        number: Int,
        title: String,
        summary: String,
        subtitle: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isExpanded = expandedActivity == activity
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expandedActivity = isExpanded ? nil : activity
                    }
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(tint.opacity(0.15))
                                .frame(width: 38, height: 38)
                            Image(systemName: icon)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(tint)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(number). \(title)")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Text(summary)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(tint)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), \(summary)")
                .accessibilityHint(isExpanded ? "Collapse" : "Expand")

                if isExpanded {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    content()
                }
            }
        }
    }

    @ViewBuilder
    private func methodGroup(
        _ title: String,
        subtitle: String,
        methods: [PaymentMethodRecord],
        tint: Color
    ) -> some View {
        if !methods.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tint)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(methods.enumerated()), id: \.offset) { index, method in
                    methodRow(method, tint: tint)
                    if index < methods.count - 1 {
                        Divider()
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.06))
            )
        }
    }

    @ViewBuilder
    private func sectionAddButton(
        _ title: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(tint)
    }

    private func emptySectionText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func expand(_ activity: PaymentActivity) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedActivity = activity
        }
    }

    private func openAddCard() {
        expandedActivity = .funding
        showAddCardSheet = true
    }

    private func openAddBank(country: String?, section: PaymentActivity) {
        expandedActivity = section
        addBankInitialCountry = country ?? (section == .receive ? defaultReceiveBankCountry : nil)
        if section == .receive {
            showAddReceiveBankSheet = true
        } else {
            showAddBankSheet = true
        }
    }

    /// Receive routes start on the member's own country when it has a bank route.
    private var defaultReceiveBankCountry: String? {
        let options = AddReceiveBankSheet.localCountries
        let profileRaw = viewModel.profileCountry?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let profileRegion = profileRaw.count == 2
            ? profileRaw.uppercased()
            : CountryDirectory.regionCode(forCountryName: profileRaw)
        if let profileRegion,
           let match = options.first(where: { CountryDirectory.regionCode(forCountryName: $0) == profileRegion }) {
            return match
        }
        return options.first
    }

    private func openAddMobileMoney(section: PaymentActivity) {
        expandedActivity = section
        showAddMobileMoneySheet = true
    }

    @ViewBuilder
    private func methodRow(_ method: PaymentMethodRecord, tint: Color) -> some View {
        let receiveRouteState = viewModel.receiveRouteDisplayState(for: method)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(viewModel.displayName(method))
                            .font(.subheadline.weight(.semibold))
                        if viewModel.isDefault(method) {
                            Text("Default")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.15))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                        }
                    }
                    Text(viewModel.subtitle(method))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let status = method.status, !status.isEmpty {
                        Text(status.replacingOccurrences(of: "_", with: " ").localizedCapitalized)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let receiveRouteState {
                        receiveRoutePill(title: receiveRouteState.label, kind: receiveRouteState.kind)
                        Text(receiveRouteState.message)
                            .font(.caption)
                            .foregroundStyle(receiveRouteTextColor(for: receiveRouteState.kind))
                    }

                    if let setupStatus = viewModel.setupStatusMessage(method) {
                        Text(setupStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if !viewModel.isDefault(method) {
                    Button("Set Default") {
                        Task {
                            let result = await viewModel.setDefault(methodId: viewModel.methodId(method))
                            if result.success {
                                viewModel.statusMessage = result.message
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(tint)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                if normalizedType(method) == "CARD" && method.requiresRelinkForCharges == true {
                    Button("Refresh Charge Link") {
                        relinkCardMethod = method
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                if let receiveRouteState,
                   receiveRouteState.kind != .ready,
                   ["BANK", "MOBILE_MONEY"].contains(normalizedType(method)) {
                    Button("Sync Route") {
                        Task {
                            let result = await viewModel.syncAfriexPayoutRoute(methodId: viewModel.methodId(method))
                            if result.success {
                                viewModel.statusMessage = result.message
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(tint)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                if viewModel.canRequestMobileMoneyVerification(method) {
                    Button("Verify Now") {
                        verifyMobileMoneyMethod = method
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                Button("Remove", role: .destructive) {
                    methodPendingRemoval = method
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
            }

            if normalizedType(method) == "MOBILE_MONEY",
               let verificationError = method.lastVerificationError,
               !verificationError.isEmpty,
               viewModel.normalizedVerificationStatus(method) == "FAILED" {
                Text(verificationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func infoDisclosureLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
    }

    @ViewBuilder
    private func statusRow(_ title: String, _ value: Bool) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
            Spacer()
            Label(value ? "Yes" : "No", systemImage: value ? "checkmark.circle.fill" : "xmark.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(value ? .green : .secondary)
        }
    }

    private func normalizedType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func prettyStripeRequirement(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCapitalized
    }

    @ViewBuilder
    private func payoutStatePill(title: String, kind: StripePayoutDisplayKind) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(payoutPillBackground(for: kind))
            .foregroundStyle(payoutStateTextColor(for: kind))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func receiveRoutePill(title: String, kind: ReceiveRouteDisplayKind) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(receiveRouteBackground(for: kind))
            .foregroundStyle(receiveRouteTextColor(for: kind))
            .clipShape(Capsule())
    }

    private func payoutPillBackground(for kind: StripePayoutDisplayKind) -> Color {
        switch kind {
        case .countryNotSupported:
            return Color.red.opacity(0.12)
        case .incompleteAccount:
            return Color.orange.opacity(0.12)
        case .methodUnlinked:
            return Color.blue.opacity(0.12)
        case .readyToWithdraw:
            return Color.green.opacity(0.14)
        case .topUpOnly:
            return Color.cyan.opacity(0.14)
        case .statusUnavailable:
            return Color.gray.opacity(0.12)
        }
    }

    private func receiveRouteBackground(for kind: ReceiveRouteDisplayKind) -> Color {
        switch kind {
        case .ready:
            return Color.green.opacity(0.14)
        case .verify:
            return Color.orange.opacity(0.12)
        case .saved:
            return Color.indigo.opacity(0.12)
        }
    }

    private func payoutStateTextColor(for kind: StripePayoutDisplayKind) -> Color {
        switch kind {
        case .countryNotSupported:
            return .red
        case .incompleteAccount:
            return .orange
        case .methodUnlinked:
            return .blue
        case .readyToWithdraw:
            return .green
        case .topUpOnly:
            return .cyan
        case .statusUnavailable:
            return .secondary
        }
    }

    private func receiveRouteTextColor(for kind: ReceiveRouteDisplayKind) -> Color {
        switch kind {
        case .ready:
            return .green
        case .verify:
            return .orange
        case .saved:
            return .indigo
        }
    }

    private func openPayoutOnboardingLinkIfAvailable() {
        guard !viewModel.onboardingUrl.isEmpty else { return }
        guard let url = URL(string: viewModel.onboardingUrl) else {
            viewModel.errorMessage = "Onboarding URL was not returned."
            return
        }
        viewModel.statusMessage = nil
        pendingPayoutOnboardingReturn = true
        let started = payoutOnboarding.start(url: url) { result in
            pendingPayoutOnboardingReturn = false
            switch result {
            case .success(let callbackURL):
                if deepLinkManager.handleStripeConnectOnboarding(url: callbackURL) {
                    handlePendingDeepLinkIfNeeded()
                } else {
                    Task {
                        await viewModel.handleStripeConnectRedirect(user: user, outcome: .returned)
                    }
                }
            case .failure:
                // A user may close onboarding after saving progress. Refresh the authoritative
                // Stripe state rather than treating the browser dismissal as a failed payout.
                Task {
                    await viewModel.handleStripeConnectRedirect(user: user, outcome: .returned)
                }
            }
        }

        // Keep an external-browser fallback for devices where the secure session cannot start.
        if !started {
            openURL(url)
        }
    }

    private func handlePendingDeepLinkIfNeeded() {
        guard !ActiveCallCoordinator.shared.isCallFlowActive else { return }
        guard let request = deepLinkManager.pendingRequest else { return }
        switch request.destination {
        case .stripeConnectOnboarding(let outcome):
            deepLinkManager.consume(requestId: request.id)
            pendingPayoutOnboardingReturn = false
            Task {
                await viewModel.handleStripeConnectRedirect(user: user, outcome: outcome)
            }
        default:
            break
        }
    }

    private var hasCardRelinkRequirement: Bool {
        viewModel.cardMethods.contains { $0.requiresRelinkForCharges == true }
    }

    @ViewBuilder
    private var relinkWarningCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Label("Action required", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.red)
                    Text("One or more cards require re-linking before instant charges can be used.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                Text("Tap Refresh Charge Link on the affected card.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func dashboardMetric(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.86))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func quickAddPill(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private enum PaymentBannerTone {
        case success
        case error

        var icon: String {
            switch self {
            case .success: return "checkmark.seal.fill"
            case .error: return "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .success: return .mint
            case .error: return .orange
            }
        }

        var background: Color {
            switch self {
            case .success: return Color.mint.opacity(0.10)
            case .error: return Color.orange.opacity(0.10)
            }
        }
    }

    @ViewBuilder
    private func paymentBanner(tone: PaymentBannerTone, message: String) -> some View {
        PaymentCardContainer(background: tone.background) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: tone.icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tone.tint)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private final class StripeConnectOnboardingCoordinator: NSObject, ObservableObject,
    ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var isPresenting = false

    private var session: ASWebAuthenticationSession?
    private var completion: ((Result<URL, Error>) -> Void)?

    @discardableResult
    func start(
        url: URL,
        completion: @escaping (Result<URL, Error>) -> Void
    ) -> Bool {
        cancel()
        self.completion = completion

        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: "volunteersapp"
        ) { [weak self] callbackURL, error in
            Task { @MainActor in
                guard let self else { return }
                let completion = self.completion
                self.completion = nil
                self.session = nil
                self.isPresenting = false

                guard let completion else { return }
                if let callbackURL {
                    completion(.success(callbackURL))
                } else {
                    completion(.failure(error ?? NSError(
                        domain: "StripeConnectOnboarding",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Payout setup did not return a callback URL."]
                    )))
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false

        self.session = session
        let started = session.start()
        if started {
            isPresenting = true
        } else {
            self.session = nil
            self.completion = nil
        }
        return started
    }

    func cancel() {
        let activeSession = session
        session = nil
        completion = nil
        isPresenting = false
        activeSession?.cancel()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let activeScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        return activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
            ?? UIWindow()
    }
}

private struct PaymentCardContainer<Content: View>: View {
    @ViewBuilder var content: Content
    var background: Color = Color(.secondarySystemBackground)

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(background)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .opacity(0.55)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 8)
    }
}

private struct PaymentSheetFeedbackBanner: View {
    let message: String
    let isError: Bool

    var body: some View {
        PaymentCardContainer(background: isError ? Color.orange.opacity(0.10) : Color.mint.opacity(0.10)) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.seal.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isError ? .orange : .mint)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AddCardSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var number = ""
    @State private var expiry = ""
    @State private var cvc = ""
    @State private var sheetErrorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Card Details", systemImage: "creditcard.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.blue)

                                TextField("Cardholder Name", text: $name)
                                    .textContentType(.name)

                                TextField("Card Number", text: $number)
                                    .keyboardType(.numberPad)
                                    .textContentType(.creditCardNumber)

                                HStack(spacing: 10) {
                                    TextField("Expiry (MM/YY)", text: $expiry)
                                        .keyboardType(.numbersAndPunctuation)
                                    TextField("CVC", text: $cvc)
                                        .keyboardType(.numberPad)
                                        .textContentType(.creditCardSecurityCode)
                                }
                            }
                        }

                        if let sheetErrorMessage,
                           !sheetErrorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            PaymentSheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                        }

                        PaymentCardContainer(background: Color.blue.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
                Text("Cards are securely tokenized before saving.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                            }
                        }

                        if StripePaymentsService.shared.isTestMode {
                            StripeTestCardHintCard()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("Add Card")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            sheetErrorMessage = nil
                            viewModel.errorMessage = nil
                            let result = await viewModel.addCard(name: name, number: number, expiry: expiry, cvc: cvc)
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                sheetErrorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Save Card")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(viewModel.isWorking)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .onChange(of: name) { _, _ in clearSheetError() }
            .onChange(of: number) { _, _ in clearSheetError() }
            .onChange(of: expiry) { _, _ in clearSheetError() }
            .onChange(of: cvc) { _, _ in clearSheetError() }
        }
    }

    private func clearSheetError() {
        if sheetErrorMessage != nil {
            sheetErrorMessage = nil
        }
    }
}

private struct AddBankSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool
    var initialCountry: String? = nil

    @State private var bankName = ""
    @State private var accountHolder = ""
    @State private var country = MobileMoneyCountryProfile.preferredBankPayoutCountry
    @State private var didApplyInitialCountry = false
    @State private var accountNumber = ""
    @State private var routingNumber = ""
    @State private var presenter: UIViewController?
    @State private var sheetErrorMessage: String?

    var body: some View {
        sheetContent
            .onAppear {
                guard !didApplyInitialCountry else { return }
                didApplyInitialCountry = true
                if let initialCountry, !initialCountry.isEmpty {
                    country = initialCountry
                }
            }
    }

    private var sheetContent: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Bank Details", systemImage: "building.columns.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.green)

                                TextField("Bank Name", text: $bankName)
                                TextField("Account Holder", text: $accountHolder)
                                    .textContentType(.name)

                                CountrySelectionField(
                                    title: "Country",
                                    selection: $country,
                                    options: MobileMoneyCountryProfile.bankRecipientCountries,
                                    searchPrompt: "Search supported countries"
                                )

                                HStack {
                                    Text("Currency")
                                    Spacer()
                                    Text(selectedCurrency)
                                        .foregroundStyle(.secondary)
                                }

                                if !usesUsRoutingNumber {
                                    TextField("Account Number or IBAN", text: $accountNumber)
                                        .keyboardType(.asciiCapable)
                                        .textInputAutocapitalization(.characters)
                                        .autocorrectionDisabled()
                                }
                            }
                        }

                        if let sheetErrorMessage,
                           !sheetErrorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            PaymentSheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                        }

                        if usesUsRoutingNumber {
                            PaymentCardContainer(background: Color.green.opacity(0.08)) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Label("Link a US Bank", systemImage: "link.circle.fill")
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(.green)

                                    Text("Sign in to your bank through Stripe's secure connection. US banks are verified this way before they can fund transfers.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)

                                    Text("By linking this account, you authorize SoftSolutions to debit it through Stripe for transfers you confirm in the app, under the ACH rules. You can remove the bank at any time.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    Button {
                                        guard let presenter else {
                                            sheetErrorMessage = "Unable to start bank linking. Try again."
                                            return
                                        }
                                        Task {
                                            sheetErrorMessage = nil
                                            viewModel.errorMessage = nil
                                            let result = await viewModel.addUsBankAccountViaFinancialConnections(
                                                label: bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "US Bank Account" : bankName,
                                                accountHolderName: accountHolder,
                                                email: nil,
                                                presenter: presenter
                                            )
                                            if result.success {
                                                viewModel.statusMessage = result.message
                                                isPresented = false
                                            } else {
                                                sheetErrorMessage = result.message
                                            }
                                        }
                                    } label: {
                                        Text(viewModel.isWorking ? "Linking..." : "Link via Financial Connections")
                                            .font(.headline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.green)
                                    .disabled(viewModel.isWorking)
                                }
                            }
                        }

                        PaymentCardContainer(background: Color.green.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityHidden(true)
                                Text(bankHelperText)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("Add Bank")
            .navigationBarTitleDisplayMode(.inline)
            .background(PresenterCaptureViewController(presenter: $presenter).frame(width: 0, height: 0))
            .onChange(of: country) { _, _ in
                if !usesUsRoutingNumber {
                    routingNumber = ""
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !usesUsRoutingNumber {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            sheetErrorMessage = nil
                            viewModel.errorMessage = nil
                            let result = await viewModel.addBankAccount(
                                bankName: bankName,
                                accountHolderName: accountHolder,
                                accountNumber: accountNumber,
                                routingNumber: routingNumber,
                                countryCode: selectedCountryCode,
                                currency: selectedCurrency
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                sheetErrorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Save Bank")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(viewModel.isWorking)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .onChange(of: bankName) { _, _ in clearSheetError() }
            .onChange(of: accountHolder) { _, _ in clearSheetError() }
            .onChange(of: country) { _, _ in clearSheetError() }
            .onChange(of: accountNumber) { _, _ in clearSheetError() }
            .onChange(of: routingNumber) { _, _ in clearSheetError() }
        }
    }

    private func clearSheetError() {
        if sheetErrorMessage != nil {
            sheetErrorMessage = nil
        }
    }

    private var selectedCountryCode: String {
        CountryDirectory.regionCode(forCountryName: country) ?? ""
    }

    private var selectedCurrency: String {
        CountryDirectory.currencyCode(forCountryName: country) ?? "USD"
    }

    private var usesUsRoutingNumber: Bool {
        selectedCountryCode == "US"
    }

    private var bankHelperText: String {
        if usesUsRoutingNumber {
            return "Linked US banks fund Send Money in USD through ACH. Stripe seller payout setup is separate and optional."
        }
        return "Local banks receive Send Money payouts where available. Bank funding is limited to verified US ACH banks. SWIFT banks are payout-only. This app does not hold funds."
    }
}

/// The member's own local or SWIFT bank for receiving transfers from other app members.
private struct AddReceiveBankSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool
    var initialCountry: String? = nil

    private enum Rail: String, CaseIterable, Identifiable {
        case local = "Local bank"
        case swift = "SWIFT"
        var id: String { rawValue }
    }

    @State private var rail: Rail = .local
    @State private var country = ""
    @State private var accountHolder = ""
    @State private var accountNumber = ""
    @State private var institutionCode = ""
    @State private var routingNumber = ""
    @State private var swiftCode = ""
    @State private var recipientEmail = ""
    @State private var recipientAddress = ""
    @State private var bankAddress = ""
    @State private var correspondentBankName = ""
    @State private var correspondentBankAccountNumber = ""
    @State private var confirmsOwnership = false
    @State private var institutions: [AfriexInstitutionRecord] = []
    @State private var isLoadingInstitutions = false
    @State private var institutionsMessage: String?
    @State private var sheetErrorMessage: String?

    private let institutionRepository = AfriexLiveModeRepository()

    /// Afriex local-bank countries plus the United States, which uses an ABA routing number.
    static var localCountries: [String] {
        let listed = Set(MobileMoneyCountryProfile.bankInstitutionListCountries)
        let configured = MobileMoneyCountryProfile.bankPayoutCountries.filter { listed.contains($0) }
        let base = configured.isEmpty ? Array(listed) : configured
        return Array(Set(base).union(["United States"]))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static var swiftCountries: [String] {
        MobileMoneyCountryProfile.swiftPayoutCountries
            .filter { CountryDirectory.regionCode(forCountryName: $0)?.uppercased() != "US" }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var countryOptions: [String] {
        rail == .local ? Self.localCountries : Self.swiftCountries
    }

    private var countryCode: String {
        CountryDirectory.regionCode(forCountryName: country)?.uppercased() ?? ""
    }

    private var isUnitedStates: Bool { countryCode == "US" }

    private var sortedInstitutions: [AfriexInstitutionRecord] {
        institutions
            .filter { !($0.institutionCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted {
                ($0.institutionName ?? "").localizedStandardCompare($1.institutionName ?? "") == .orderedAscending
            }
    }

    private var resolvedInstitutionCode: String {
        switch rail {
        case .swift:
            return swiftCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        case .local:
            return isUnitedStates ? routingNumber.filter(\.isNumber) : institutionCode
        }
    }

    private var canSave: Bool {
        guard confirmsOwnership,
              !country.isEmpty,
              !accountHolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !accountNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !resolvedInstitutionCode.isEmpty else { return false }
        guard rail == .swift else { return true }
        return [recipientEmail, recipientAddress, bankAddress, correspondentBankName, correspondentBankAccountNumber]
            .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    Picker("Route", selection: $rail) {
                        ForEach(Rail.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    PaymentCardContainer {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Your bank", systemImage: "building.columns.fill")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.green)

                            CountrySelectionField(
                                title: "Country",
                                selection: $country,
                                options: countryOptions,
                                searchPrompt: "Search supported countries"
                            )

                            if rail == .local {
                                localBankFields
                            } else {
                                TextField("SWIFT/BIC code", text: $swiftCode)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                            }

                            TextField(rail == .swift ? "Account number or IBAN" : "Account number", text: $accountNumber)
                                .keyboardType(isUnitedStates ? .numberPad : .asciiCapable)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()

                            TextField("Account holder name", text: $accountHolder)
                                .textContentType(.name)
                            Text("Enter your name exactly as your bank shows it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if rail == .swift {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("International wire details", systemImage: "globe")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.green)
                                TextField("Your email", text: $recipientEmail)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                TextField("Your address (street, city, country)", text: $recipientAddress, axis: .vertical)
                                TextField("Bank's official address", text: $bankAddress, axis: .vertical)
                                TextField("Correspondent bank name", text: $correspondentBankName)
                                TextField("Correspondent bank account number", text: $correspondentBankAccountNumber)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                Text("Your bank lists its USD correspondent (intermediary) bank in its wire instructions. SWIFT transfers arrive in USD.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    PaymentCardContainer(background: Color.green.opacity(0.06)) {
                        Toggle(isOn: $confirmsOwnership) {
                            Text("This account is in my name, and I want other app members to be able to send money to it.")
                                .font(.footnote)
                        }
                        .tint(.green)
                    }

                    if let institutionsMessage {
                        PaymentSheetFeedbackBanner(message: institutionsMessage, isError: true)
                    }
                    if let sheetErrorMessage {
                        PaymentSheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Add Receive Bank")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await save() }
                } label: {
                    Text(viewModel.isWorking ? "Saving..." : "Save Receive Route")
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(viewModel.isWorking || !canSave)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .onAppear {
                guard country.isEmpty else { return }
                let options = Self.localCountries
                country = initialCountry.flatMap { candidate in options.first { $0 == candidate } }
                    ?? options.first ?? ""
            }
            .onChange(of: rail) { _, _ in
                sheetErrorMessage = nil
                if !countryOptions.contains(country) {
                    country = countryOptions.first ?? ""
                }
            }
            .task(id: "\(rail.rawValue):\(countryCode)") {
                await loadInstitutions()
            }
        }
    }

    @ViewBuilder
    private var localBankFields: some View {
        if isUnitedStates {
            TextField("Routing number (9 digits)", text: $routingNumber)
                .keyboardType(.numberPad)
        } else if isLoadingInstitutions {
            ProgressView("Loading banks...")
        } else {
            Picker("Bank", selection: $institutionCode) {
                Text("Choose your bank").tag("")
                ForEach(sortedInstitutions) { institution in
                    Text(institution.institutionName ?? institution.institutionCode ?? "")
                        .tag(institution.institutionCode ?? "")
                }
            }
            .pickerStyle(.menu)
        }
    }

    private func loadInstitutions() async {
        institutionCode = ""
        institutionsMessage = nil
        guard rail == .local, !isUnitedStates, !countryCode.isEmpty else {
            institutions = []
            return
        }
        isLoadingInstitutions = true
        defer { isLoadingInstitutions = false }
        do {
            institutions = try await institutionRepository.getInstitutions(
                channel: "BANK_ACCOUNT",
                countryCode: countryCode
            )
            if sortedInstitutions.isEmpty {
                institutionsMessage = "No supported banks were returned for \(country). Try SWIFT instead."
            }
        } catch {
            institutions = []
            institutionsMessage = AppErrorMapper.message(from: error)
        }
    }

    private func save() async {
        sheetErrorMessage = nil
        let trimmed: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let result = await viewModel.addReceiveBankRoute(
            isSwift: rail == .swift,
            countryCode: countryCode,
            accountHolderName: accountHolder,
            accountNumber: accountNumber,
            institutionCode: resolvedInstitutionCode,
            swiftDetails: rail == .swift ? [
                "recipientEmail": trimmed(recipientEmail),
                "recipientAddress": trimmed(recipientAddress),
                "bankAddress": trimmed(bankAddress),
                "correspondentBankName": trimmed(correspondentBankName),
                "correspondentBankAccountNumber": trimmed(correspondentBankAccountNumber)
            ] : [:]
        )
        if result.success {
            viewModel.statusMessage = result.message
            isPresented = false
        } else {
            sheetErrorMessage = result.message
        }
    }
}

private struct RelinkCardSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    let method: PaymentMethodRecord

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var number = ""
    @State private var expiry: String
    @State private var cvc = ""
    @State private var sheetErrorMessage: String?

    init(viewModel: PaymentMethodsViewModel, method: PaymentMethodRecord) {
        self._viewModel = ObservedObject(wrappedValue: viewModel)
        self.method = method
        _name = State(initialValue: method.cardHolderName ?? method.holderName ?? "")
        _expiry = State(initialValue: method.expiryDate ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Card Details", systemImage: "creditcard.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.orange)

                                TextField("Cardholder Name", text: $name)
                                TextField("Card Number", text: $number)
                                    .keyboardType(.numberPad)
                                HStack(spacing: 10) {
                                    TextField("Expiry (MM/YY)", text: $expiry)
                                        .keyboardType(.numbersAndPunctuation)
                                    TextField("CVC", text: $cvc)
                                        .keyboardType(.numberPad)
                                }
                            }
                        }

                        if let sheetErrorMessage,
                           !sheetErrorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            PaymentSheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                        }

                        PaymentCardContainer(background: Color.orange.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                                Text("Enter the full card details again to refresh this saved card.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("Re-link Card")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            sheetErrorMessage = nil
                            viewModel.errorMessage = nil
                            let result = await viewModel.relinkCard(
                                methodId: viewModel.methodId(method),
                                name: name,
                                number: number,
                                expiry: expiry,
                                cvc: cvc
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                dismiss()
                            } else {
                                sheetErrorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Save")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: name) { _, _ in clearSheetError() }
            .onChange(of: number) { _, _ in clearSheetError() }
            .onChange(of: expiry) { _, _ in clearSheetError() }
            .onChange(of: cvc) { _, _ in clearSheetError() }
        }
    }

    private func clearSheetError() {
        if sheetErrorMessage != nil {
            sheetErrorMessage = nil
        }
    }
}

private struct StripeTestCardHintCard: View {
    var body: some View {
        PaymentCardContainer(background: Color.orange.opacity(0.08)) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "flask.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Stripe test mode")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Use card 4242 4242 4242 4242, expiry MM/YY such as 12/34, and any 3-digit CVC.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct PresenterCaptureViewController: UIViewControllerRepresentable {
    @Binding var presenter: UIViewController?

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isHidden = true
        DispatchQueue.main.async {
            presenter = controller
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        DispatchQueue.main.async {
            presenter = uiViewController
        }
    }
}

/// Re-verifies a saved mobile money method. The server only accepts the request
/// after a fresh OTP for the same number.
private struct VerifyMobileMoneyMethodSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    let method: PaymentMethodRecord

    @Environment(\.dismiss) private var dismiss

    @State private var code = ""
    @State private var codeSent = false
    @State private var isBusy = false
    @State private var feedback: String?
    @State private var feedbackIsError = false

    private var dialCode: String {
        let saved = (method.dialCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !saved.isEmpty {
            return saved.hasPrefix("+") ? saved : "+\(saved)"
        }
        let country = (method.country ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return MobileMoneyCountryProfile.profile(for: country)?.dialCode ?? ""
    }

    private var nationalPhone: String {
        var digits = (method.phoneNumber ?? method.accountNumber ?? "").filter(\.isNumber)
        let dialDigits = dialCode.filter(\.isNumber)
        if !dialDigits.isEmpty, digits.hasPrefix(dialDigits), digits.count - dialDigits.count >= 7 {
            digits = String(digits.dropFirst(dialDigits.count))
        }
        return MobileMoneyCountryProfile.normalizedNationalPhone(digits, dialCode: dialCode)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Number", value: "\(dialCode) \(nationalPhone)")
                    Text("We'll text a 6-digit code to this number to confirm you own it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button(codeSent ? "Resend code" : "Send code") {
                        Task { await sendCode() }
                    }
                    .disabled(isBusy || nationalPhone.isEmpty || dialCode.isEmpty)

                    TextField("6-digit code", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .onChange(of: code) { _, newValue in
                            code = String(newValue.filter(\.isNumber).prefix(6))
                        }
                        .disabled(!codeSent || isBusy)
                }

                if let feedback {
                    Section {
                        PaymentSheetFeedbackBanner(message: feedback, isError: feedbackIsError)
                    }
                }

                Section {
                    Button {
                        Task { await verify() }
                    } label: {
                        if isBusy {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("Verify").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || !codeSent || code.count != 6)
                }
            }
            .navigationTitle("Verify mobile money")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func sendCode() async {
        isBusy = true
        defer { isBusy = false }
        let result = await viewModel.requestMobileMoneyPhoneOtp(phone: nationalPhone, dialCode: dialCode)
        if result.success && result.alreadyVerified {
            await submitVerification()
            return
        }
        codeSent = result.success || codeSent
        feedback = result.message
        feedbackIsError = !result.success
    }

    @MainActor
    private func verify() async {
        isBusy = true
        defer { isBusy = false }
        let otp = await viewModel.verifyMobileMoneyPhoneOtp(phone: nationalPhone, dialCode: dialCode, code: code)
        guard otp.success else {
            feedback = otp.message
            feedbackIsError = true
            return
        }
        await submitVerification()
    }

    @MainActor
    private func submitVerification() async {
        let result = await viewModel.requestMobileMoneyVerification(methodId: viewModel.methodId(method))
        if result.success {
            viewModel.statusMessage = result.message
            dismiss()
        } else {
            feedback = result.message
            feedbackIsError = true
        }
    }
}

private struct AddMobileMoneySheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var phone = ""
    @State private var registeredName = ""
    @State private var country = MobileMoneyCountryProfile.preferredLiveCorridorCountry
    @State private var network =
        MobileMoneyCountryProfile.profile(for: MobileMoneyCountryProfile.preferredLiveCorridorCountry)?.networks.first ?? "MTN"
    @State private var dialCode =
        MobileMoneyCountryProfile.profile(for: MobileMoneyCountryProfile.preferredLiveCorridorCountry)?.dialCode ?? "+256"
    @State private var currency =
        MobileMoneyCountryProfile.profile(for: MobileMoneyCountryProfile.preferredLiveCorridorCountry)?.currency ?? "UGX"
    @State private var otpCode = ""
    @State private var isSendingOtp = false
    @State private var isVerifyingOtp = false
    @State private var isSaving = false
    @State private var otpSentForPhone: String?
    @State private var otpVerifiedForPhone: String?
    @State private var sheetStatusMessage: String?
    @State private var sheetErrorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Account Details", systemImage: "iphone.gen3.radiowaves.left.and.right")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.indigo)

                                TextField("Registered Name", text: $registeredName)

                                CountrySelectionField(
                                    title: "Country",
                                    selection: $country,
                                    options: availableCountries,
                                    searchPrompt: "Search African countries",
                                    badgeProvider: { option in
                                        let isPayoutSupported = isLiveMobileMoneyPayoutCountry(option)
                                        let isDepositSupported = MobileMoneyCountryProfile.supportsMobileMoneyDeposit(in: option)
                                        return CountryOptionBadge(
                                            title: isPayoutSupported ? (isDepositSupported ? "Funding + payout" : "Payout only") : "Coming soon",
                                            tone: isPayoutSupported ? (isDepositSupported ? .supported : .info) : .notSupported
                                        )
                                    }
                                )
                                .onChange(of: country) { _, _ in
                                    syncCountryDerivedFields(resetNetworkWhenNeeded: true)
                                    resetMobileMoneyOtpState()
                                }

                                if !isCountrySupported {
                                    Text("Mobile money linking is coming soon for this country.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else if !isMobileMoneyDepositSupported {
                                    Text("This route can receive payouts, but mobile money funding is coming soon. Use a charge-ready card or a verified US bank (ACH) to fund Send Money.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Picker("Network", selection: $network) {
                                    ForEach(availableNetworks, id: \.self) { item in
                                        Text(item).tag(item)
                                    }
                                }
                                .disabled(!isCountrySupported)

                                HStack {
                                    Text("Dial Code")
                                    Spacer()
                                    Text(normalizedDialCode)
                                        .foregroundStyle(.secondary)
                                }

                                HStack {
                                    Text("Currency")
                                    Spacer()
                                    Text(currency)
                                        .foregroundStyle(.secondary)
                                }

                                TextField("Phone Number", text: $phone)
                                    .keyboardType(.phonePad)
                                    .onChange(of: phone) { _, newValue in
                                        let digits = newValue.filter(\.isNumber)
                                        phone = normalizeNationalDigits(digits)
                                        resetMobileMoneyOtpState()
                                    }
                            }
                        }

                        PaymentCardContainer(background: Color.indigo.opacity(0.06)) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Security Verification", systemImage: "lock.shield.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.indigo)

                                Text("Verify this phone with OTP before saving this method.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)

                                if let sheetStatusMessage, !sheetStatusMessage.isEmpty {
                                    mobileMoneySheetFeedbackBanner(message: sheetStatusMessage, isError: false)
                                }
                                if let sheetErrorMessage, !sheetErrorMessage.isEmpty {
                                    mobileMoneySheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                                }

                                HStack(spacing: 8) {
                                    Button {
                                        guard isCountrySupported else {
                                            setSheetFeedback(
                                                countryAvailabilityMessage,
                                                isError: true
                                            )
                                            return
                                        }
                                        guard let validationError = phoneValidationError else {
                                            Task {
                                                if isSendingOtp { return }
                                                isSendingOtp = true
                                                defer { isSendingOtp = false }
                                                let result = await viewModel.requestMobileMoneyPhoneOtp(
                                                    phone: sanitizedPhone,
                                                    dialCode: normalizedDialCode
                                                )
                                                if result.success {
                                                    otpSentForPhone = fullPhone
                                                    otpVerifiedForPhone = result.alreadyVerified ? fullPhone : nil
                                                    setSheetFeedback(result.message, isError: false)
                                                } else {
                                                    setSheetFeedback(result.message, isError: true)
                                                }
                                            }
                                            return
                                        }
                                        setSheetFeedback(validationError, isError: true)
                                    } label: {
                                        if isSendingOtp {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text(isOtpSentForCurrentPhone ? "Resend OTP" : "Send OTP")
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isBusy || !isCountrySupported)

                                    Button {
                                        guard isCountrySupported else {
                                            setSheetFeedback(
                                                countryAvailabilityMessage,
                                                isError: true
                                            )
                                            return
                                        }
                                        guard let validationError = phoneValidationError else {
                                            Task {
                                                if isVerifyingOtp { return }
                                                isVerifyingOtp = true
                                                defer { isVerifyingOtp = false }
                                                let result = await viewModel.verifyMobileMoneyPhoneOtp(
                                                    phone: sanitizedPhone,
                                                    dialCode: normalizedDialCode,
                                                    code: otpCode
                                                )
                                                if result.success {
                                                    otpSentForPhone = fullPhone
                                                    otpVerifiedForPhone = fullPhone
                                                    setSheetFeedback(result.message, isError: false)
                                                } else {
                                                    setSheetFeedback(result.message, isError: true)
                                                }
                                            }
                                            return
                                        }
                                        setSheetFeedback(validationError, isError: true)
                                    } label: {
                                        if isVerifyingOtp {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text(isOtpVerifiedForCurrentPhone ? "Verified" : "Verify OTP")
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.indigo)
                                    .disabled(isBusy || !isCountrySupported || !isOtpSentForCurrentPhone || isOtpVerifiedForCurrentPhone || otpCode.filter(\.isNumber).count != 6)
                                }

                                TextField("OTP Code", text: $otpCode)
                                    .keyboardType(.numberPad)
                                    .onChange(of: otpCode) { _, newValue in
                                        otpCode = String(newValue.filter(\.isNumber).prefix(6))
                                    }
                                    .disabled(!isCountrySupported || !isOtpSentForCurrentPhone || isOtpVerifiedForCurrentPhone || isBusy)

                                Text(otpHelperText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 120)
                }
            }
            .navigationTitle("Add Mobile Money")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        if let validationError = formValidationError {
                            setSheetFeedback(validationError, isError: true)
                            return
                        }
                        guard isCountrySupported else {
                            setSheetFeedback(
                                countryAvailabilityMessage,
                                isError: true
                            )
                            return
                        }
                        guard isOtpVerifiedForCurrentPhone else {
                            setSheetFeedback("Verify phone with OTP before saving.", isError: true)
                            return
                        }

                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            let result = await viewModel.addMobileMoneyAccount(
                                phone: sanitizedPhone,
                                network: network,
                                registeredName: registeredName,
                                country: country,
                                dialCode: normalizedDialCode,
                                currency: currency
                            )
                            if result.success {
                                isPresented = false
                                viewModel.statusMessage = result.message
                            } else {
                                setSheetFeedback(result.message, isError: true)
                            }
                        }
                    } label: {
                        Text(isSaving ? "Saving..." : "Save Mobile Money")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .disabled(isBusy || !isCountrySupported || !isOtpVerifiedForCurrentPhone)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        if !isBusy {
                            isPresented = false
                        }
                    }
                }
            }
            .onAppear {
                if availableCountries.contains(country) == false {
                    country = availableCountries.first(where: { $0 == "Uganda" }) ??
                        availableCountries.first ??
                        MobileMoneyCountryProfile.preferredLiveCorridorCountry
                }
                syncCountryDerivedFields(resetNetworkWhenNeeded: true)
            }
        }
    }

    private var normalizedDialCode: String {
        let digits = dialCode.filter(\.isNumber)
        return digits.isEmpty ? "+" : "+\(digits)"
    }

    /// National digits aligned with Firebase OTP / save (includes trunk-zero stripping).
    private var sanitizedPhone: String {
        viewModel.normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
    }

    /// Stable key for OTP sent / verified UI state (matches server E.164 construction).
    private var fullPhone: String {
        viewModel.canonicalMobileMoneyOtpKey(phone: phone, dialCode: dialCode)
    }

    private var isOtpSentForCurrentPhone: Bool {
        otpSentForPhone == fullPhone
    }

    private var isOtpVerifiedForCurrentPhone: Bool {
        otpVerifiedForPhone == fullPhone
    }

    private var isBusy: Bool {
        viewModel.isWorking || isSendingOtp || isVerifyingOtp || isSaving
    }

    private var availableCountries: [String] {
        Array(Set(liveMobileMoneyPayoutCountries + MobileMoneyCountryProfile.allAfricanCountries))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var liveMobileMoneyPayoutCountries: [String] {
        viewModel.liveMobileMoneyCountries.isEmpty ?
            MobileMoneyCountryProfile.africanCountries :
            viewModel.liveMobileMoneyCountries
    }

    private var selectedCountryProfile: MobileMoneyCountryProfile {
        MobileMoneyCountryProfile
            .profile(for: country)
            ?? MobileMoneyCountryProfile.profile(for: availableCountries.first ?? "Uganda")
            ?? MobileMoneyCountryProfile.africanDefaults[0]
    }

    private var isCountrySupported: Bool {
        isLiveMobileMoneyPayoutCountry(country)
    }

    private var isMobileMoneyDepositSupported: Bool {
        MobileMoneyCountryProfile.supportsMobileMoneyDeposit(in: country)
    }

    private var countryAvailabilityMessage: String {
        "Mobile money linking is coming soon for \(country)."
    }

    private func isLiveMobileMoneyPayoutCountry(_ country: String) -> Bool {
        let region = CountryDirectory.regionCode(forCountryName: country)?.uppercased()
        return liveMobileMoneyPayoutCountries.contains { candidate in
            candidate.caseInsensitiveCompare(country) == .orderedSame
                || (region != nil && CountryDirectory.regionCode(forCountryName: candidate)?.uppercased() == region)
        }
    }

    private var availableNetworks: [String] {
        selectedCountryProfile.networks
    }

    private var phoneValidationError: String? {
        if sanitizedPhone.isEmpty { return "Phone number is required." }
        if sanitizedPhone.count < 8 { return "Phone number is too short." }
        if sanitizedPhone.count > 15 { return "Phone number is too long." }
        return nil
    }

    private var formValidationError: String? {
        if let phoneValidationError {
            return phoneValidationError
        }
        if network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Network is required."
        }
        if registeredName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Registered name is required."
        }
        return nil
    }

    private var otpHelperText: String {
        if isOtpVerifiedForCurrentPhone {
            return "Phone number verified. You can now save this method."
        }
        if isOtpSentForCurrentPhone {
            return "Enter the 6-digit code sent to this phone."
        }
        return "Tap Send OTP first."
    }

    private func syncCountryDerivedFields(resetNetworkWhenNeeded: Bool) {
        guard let profile = MobileMoneyCountryProfile.profile(for: country) else {
            // Unsupported corridors can still be searchable. Keep safe placeholders.
            dialCode = dialCode.isEmpty ? "+" : dialCode
            currency = currency.isEmpty ? "USD" : currency
            network = "Mobile Money"
            return
        }

        dialCode = profile.dialCode
        currency = profile.currency

        if resetNetworkWhenNeeded || !profile.networks.contains(network) {
            network = profile.networks.first ?? "Mobile Money"
        }
    }

    private func resetMobileMoneyOtpState() {
        otpSentForPhone = nil
        otpVerifiedForPhone = nil
        otpCode = ""
        sheetStatusMessage = nil
        sheetErrorMessage = nil
    }

    private func setSheetFeedback(_ message: String, isError: Bool) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            sheetStatusMessage = nil
            sheetErrorMessage = nil
            return
        }
        if isError {
            sheetErrorMessage = trimmed
            sheetStatusMessage = nil
        } else {
            sheetStatusMessage = trimmed
            sheetErrorMessage = nil
        }
    }

    @ViewBuilder
    private func mobileMoneySheetFeedbackBanner(message: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .orange : .mint)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isError ? Color.orange.opacity(0.12) : Color.mint.opacity(0.12))
        )
        .accessibilityElement(children: .combine)
    }

    /// If user pastes an E.164 number (including country code), strip the dial digits
    /// so we only store the national portion alongside the selected dialCode.
    private func normalizeNationalDigits(_ digitsOnly: String) -> String {
        let dialDigits = normalizedDialCode.filter(\.isNumber)
        guard !dialDigits.isEmpty else { return digitsOnly }
        if digitsOnly.hasPrefix(dialDigits) {
            let remainder = String(digitsOnly.dropFirst(dialDigits.count))
            return remainder
        }
        return digitsOnly
    }
}
