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
    @State private var relinkCardMethod: PaymentMethodRecord?
    @State private var relinkBankMethod: PaymentMethodRecord?
    @State private var pendingPayoutOnboardingReturn = false
    @StateObject private var payoutOnboarding = StripeConnectOnboardingCoordinator()
    @State private var showResetPayoutSetupConfirm = false
    @State private var payoutDetailsExpanded = false
    @State private var regionalChoicesExpanded = false
    @State private var cardPayoutHelpExpanded = false
    @State private var notesExpanded = false
    @State private var expandedMethodSection: MethodAccordionSection? = .cards

    private enum MethodAccordionSection: Hashable {
        case cards, mobileMoney, localBank, swift
    }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var deepLinkManager: DeepLinkManager

    private var totalMethods: Int {
        viewModel.cardMethods.count + viewModel.bankMethods.count + viewModel.mobileMoneyMethods.count
    }

    /// Parent-level alerts dismiss active sheets; suppress them while a payment-method sheet is open.
    private var isChildPaymentSheetPresented: Bool {
        showAddCardSheet
            || showAddBankSheet
            || showAddMobileMoneySheet
            || relinkCardMethod != nil
            || relinkBankMethod != nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                if WalletProductReleasePolicy.isTransactionOnlyRelease {
                    transactionOnlyReleaseCard
                }
                receiveMoneyCard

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

                methodsAccordion

                if viewModel.shouldShowPayoutSetupCard {
                    payoutSetupCard
                }

                supportInfoCard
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
        .confirmationDialog("Add Payment Method", isPresented: $showAddOptions, titleVisibility: .visible) {
            Button("Card") { showAddCardSheet = true }
            Button("Bank Account") { showAddBankSheet = true }
            Button("Mobile Money") { showAddMobileMoneySheet = true }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showAddCardSheet) {
            AddCardSheet(viewModel: viewModel, isPresented: $showAddCardSheet)
        }
        .sheet(isPresented: $showAddBankSheet) {
            AddBankSheet(viewModel: viewModel, isPresented: $showAddBankSheet)
        }
        .sheet(isPresented: $showAddMobileMoneySheet) {
            AddMobileMoneySheet(viewModel: viewModel, isPresented: $showAddMobileMoneySheet)
        }
        .sheet(item: $relinkCardMethod) { method in
            RelinkCardSheet(viewModel: viewModel, method: method)
        }
        .sheet(item: $relinkBankMethod) { method in
            RelinkBankSheet(viewModel: viewModel, method: method)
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
        .alert("Reset payout setup?", isPresented: $showResetPayoutSetupConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                Task {
                    await viewModel.resetPayoutSetup()
                }
            }
        } message: {
            Text("Clears saved seller payout links. Saved funding methods stay on file. Tap Continue Seller Setup only when you receive commerce earnings.")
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
                Text("Funding methods & receive routes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Fund transfers. Choose delivery.")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Cards fund Send Money and Stripe services. One verified mobile-money number can receive and, where collection is enabled, fund Send Money. Local banks receive (US banks can fund by ACH). SWIFT is payout-only.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    dashboardMetric(value: "\(totalMethods)", label: "Total")
                    dashboardMetric(value: "\(viewModel.cardMethods.count)", label: "Cards")
                    dashboardMetric(value: "\(viewModel.localBankMethods.count)", label: "Local bank")
                    dashboardMetric(value: "\(viewModel.swiftBankMethods.count)", label: "SWIFT")
                    dashboardMetric(value: "\(viewModel.mobileMoneyMethods.count)", label: "Mobile")
                }

                HStack(spacing: 10) {
                    quickAddPill(title: "Card", icon: "creditcard.fill") {
                        showAddCardSheet = true
                    }
                    quickAddPill(title: "Bank", icon: "building.columns.fill") {
                        showAddBankSheet = true
                    }
                    quickAddPill(title: "Mobile", icon: "iphone.gen3.radiowaves.left.and.right") {
                        showAddMobileMoneySheet = true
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
    private var payoutSetupCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Label("Stripe seller setup (optional)", systemImage: "briefcase.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.blue)
                Text("Use this only when you receive your own Marketplace, Garage Sale, or paid Event sale proceeds. Stripe completes the seller identity and payout setup for those earnings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("It is not needed to fund or receive Send Money, including App User, local-bank, SWIFT-bank, or mobile-money routes. Sponsored ads are a purchase, so they do not need seller setup.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
                            Task {
                                await viewModel.startPayoutSetup()
                                openPayoutOnboardingLinkIfAvailable()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isWorking || payoutOnboarding.isPresenting)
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

                        if viewModel.payoutStatus?.payoutsEnabled == true {
                            let readyCount = viewModel.payoutCount(for: .readyToWithdraw)
                            let linkCount = viewModel.payoutCount(for: .methodUnlinked)
                            let unsupportedCount = viewModel.payoutCount(for: .countryNotSupported)

                            if readyCount > 0 || linkCount > 0 || unsupportedCount > 0 {
                                HStack(spacing: 8) {
                                    if readyCount > 0 {
                                        payoutCountPill(
                                            title: "\(readyCount) Ready",
                                            kind: .readyToWithdraw
                                        )
                                    }
                                    if linkCount > 0 {
                                        payoutCountPill(
                                            title: "\(linkCount) Need Link",
                                            kind: .methodUnlinked
                                        )
                                    }
                                    if unsupportedCount > 0 {
                                        payoutCountPill(
                                            title: "\(unsupportedCount) Unsupported",
                                            kind: .countryNotSupported
                                        )
                                    }
                                }
                            }
                        }

                        if pendingPayoutOnboardingReturn {
                            Text("After setup in Safari, return here and tap Refresh.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if viewModel.canResetPayoutSetup {
                            Button("Reset setup", role: .destructive) {
                                showResetPayoutSetupConfirm = true
                            }
                            .buttonStyle(.bordered)
                            .disabled(viewModel.isWorking)

                            Text("Use this when switching between live and test setup. Saved payout links will be cleared so you can start fresh.")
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
    }

    @ViewBuilder
    private var receiveMoneyCard: some View {
        PaymentCardContainer(background: Color.green.opacity(0.06)) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Receive Send Money", systemImage: "arrow.down.circle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.green)
                Text(viewModel.receiveMoneySummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Add and verify a mobile-money or local-bank method once. A verified method is automatically reused as your App User receive route; Stripe seller setup is not required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    routeMetric(
                        value: "\(viewModel.bankMethods.filter { viewModel.isReceiveRouteReady($0) }.count)",
                        label: "Banks ready",
                        tint: .green
                    )
                    routeMetric(
                        value: "\(viewModel.mobileMoneyMethods.filter { viewModel.isReceiveRouteReady($0) }.count)",
                        label: "Mobile ready",
                        tint: .indigo
                    )
                    routeMetric(
                        value: "\(viewModel.cardMethods.count)",
                        label: "Cards (Stripe)",
                        tint: .blue
                    )
                }

                Button("Refresh routes") {
                    Task {
                        let result = await viewModel.syncAfriexPayoutRoute()
                        if result.success {
                            viewModel.statusMessage = result.message
                        } else {
                            viewModel.errorMessage = result.message
                        }
                    }
                }
                .buttonStyle(.bordered)
                .tint(.green)
                .disabled(viewModel.isWorking)
            }
        }
    }

    @ViewBuilder
    private var supportInfoCard: some View {
        PaymentCardContainer(background: Color.indigo.opacity(0.06)) {
            VStack(alignment: .leading, spacing: 4) {
                Label("How methods work", systemImage: "ellipsis.circle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.indigo)
                Text("Funding, delivery, and seller earnings use separate setup steps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                DisclosureGroup(isExpanded: $regionalChoicesExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        corridorChoiceRow(
                            title: "Funding methods",
                            icon: "building.columns.fill",
                            detail: "Charge-ready Stripe cards, verified US banks (ACH, debits USD), and verified mobile money can fund Send Money. A mobile-money number is added once and reused for funding where collection is enabled and for payout receiving where its route is active. Mobile money cannot fund bank or SWIFT delivery. SWIFT banks cannot fund—they are payout-only."
                        )

                        corridorChoiceRow(
                            title: "Mobile Money",
                            icon: "iphone.gen3.radiowaves.left.and.right",
                            detail: "Save and verify one number. It becomes the member's mobile-money receive route automatically, and is also available as a funding method only in approved collection corridors. Prefer a charge-ready Stripe card where collection is unavailable."
                        )

                        corridorChoiceRow(
                            title: "Bank Route",
                            icon: "building.columns.fill",
                            detail: "A local bank with a provider-confirmed account owner automatically becomes an App User receive route. US ACH can also fund transfers when verified. SWIFT is payout-only until the provider can confirm the account owner; it never funds Send Money."
                        )

                        corridorChoiceRow(
                            title: "Cards",
                            icon: "creditcard.fill",
                            detail: "Stripe charge funding for Send Money (including mobile money), plus checkout and Stripe withdrawals in supported countries. Cards do not receive Afriex Send Money payouts."
                        )

                        Text("Verified mobile-money and bank routes receive App User and direct Send Money transfers (local bank or SWIFT payout). They do not require Stripe seller setup. This app does not hold customer funds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                } label: {
                    infoDisclosureLabel("Funding and receive routes", systemImage: "arrow.left.arrow.right.circle")
                }

                if viewModel.shouldShowPayoutSetupCard {
                    DisclosureGroup(isExpanded: $cardPayoutHelpExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Stripe seller setup is optional and only applies when you receive commerce earnings from Marketplace, Garage Sale, or paid Events.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("It is not required to fund a transfer or receive an App User, local-bank, SWIFT-bank, or mobile-money transfer.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("If you plan to receive Stripe commerce earnings:")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("1. Finish seller identity and payout setup.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("2. Add a payout destination in the hosted seller setup.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("3. Look for Seller Payout Ready. Funding Ready only means the saved method can fund eligible transfers.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Sponsored ads are platform purchases, not seller earnings.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                    } label: {
                        infoDisclosureLabel("When seller setup is needed", systemImage: "info.circle.fill")
                    }
                }

                DisclosureGroup(isExpanded: $notesExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("This screen stores destinations and shows status updates. It does not hold customer funds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Country support and verification steps only appear when needed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                } label: {
                    infoDisclosureLabel("Notes & policies", systemImage: "shield.lefthalf.filled")
                }
            }
        }
    }

    @ViewBuilder
    private func methodsSection(
        title: String,
        subtitle: String,
        methods: [PaymentMethodRecord],
        icon: String,
        tint: Color
    ) -> some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if methods.isEmpty {
                    Text("No \(title.lowercased()) found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                } else {
                    ForEach(Array(methods.enumerated()), id: \.offset) { index, method in
                        methodRow(method, tint: tint)
                        if index < methods.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var methodsAccordion: some View {
        accordionSection(
            .cards,
            title: "Cards",
            railLabel: "Funding",
            subtitle: "Fund Send Money (preferred for mobile money) and Stripe services: Marketplace, Dating, and Ads. Cards do not receive Send Money.",
            methods: viewModel.cardMethods,
            icon: "creditcard.fill",
            tint: .blue
        )
        accordionSection(
            .mobileMoney,
            title: "Mobile Money",
            railLabel: "Funding + payout",
            subtitle: "Add and verify one number once. It receives supported transfers and can fund where collection is enabled. Mobile money cannot fund bank or SWIFT delivery.",
            methods: viewModel.mobileMoneyMethods,
            icon: "iphone.gen3.radiowaves.left.and.right",
            tint: .indigo
        )
        accordionSection(
            .localBank,
            title: "Local Bank",
            railLabel: "Receive + US ACH",
            subtitle: "Receive route for Send Money. Verified US banks can also fund transfers by ACH (USD).",
            methods: viewModel.localBankMethods,
            icon: "building.columns.fill",
            tint: .green
        )
        accordionSection(
            .swift,
            title: "SWIFT",
            railLabel: "Payout only",
            subtitle: "International bank payout route. SWIFT is payout-only and cannot fund Send Money.",
            methods: viewModel.swiftBankMethods,
            icon: "globe",
            tint: .teal
        )
    }

    @ViewBuilder
    private func accordionSection(
        _ section: MethodAccordionSection,
        title: String,
        railLabel: String,
        subtitle: String,
        methods: [PaymentMethodRecord],
        icon: String,
        tint: Color
    ) -> some View {
        let isExpanded = expandedMethodSection == section
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expandedMethodSection = isExpanded ? nil : section
                    }
                } label: {
                    HStack(spacing: 8) {
                        Label(title, systemImage: icon)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(tint)
                        Text(railLabel)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(tint.opacity(0.14))
                            .foregroundStyle(tint)
                            .clipShape(Capsule())
                        Spacer()
                        Text("\(methods.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), \(railLabel), \(methods.count) saved")
                .accessibilityHint(isExpanded ? "Collapse" : "Expand")

                if isExpanded {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if methods.isEmpty {
                        Text("No \(title.lowercased()) methods saved yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    } else {
                        ForEach(Array(methods.enumerated()), id: \.offset) { index, method in
                            methodRow(method, tint: tint)
                            if index < methods.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func methodRow(_ method: PaymentMethodRecord, tint: Color) -> some View {
        let payoutState = viewModel.shouldShowPayoutControls(for: method) ? viewModel.payoutDisplayState(for: method) : nil
        let payoutActionTitle = payoutState?.actionTitle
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
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let receiveRouteState {
                        receiveRoutePill(title: receiveRouteState.label, kind: receiveRouteState.kind)
                        Text(receiveRouteState.message)
                            .font(.caption)
                            .foregroundStyle(receiveRouteTextColor(for: receiveRouteState.kind))
                    }

                    if let payoutState {
                        payoutStatePill(title: payoutState.label, kind: payoutState.kind)
                        Text(payoutState.message)
                            .font(.caption)
                            .foregroundStyle(payoutStateTextColor(for: payoutState.kind))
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

                if let payoutActionTitle {
                    Button(payoutActionTitle) {
                        switch normalizedType(method) {
                        case "CARD":
                            relinkCardMethod = method
                        case "BANK":
                            relinkBankMethod = method
                        default:
                            break
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(payoutButtonTint(for: payoutState?.kind))
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                } else if normalizedType(method) == "CARD" && method.requiresRelinkForCharges == true {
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

                if normalizedType(method) == "MOBILE_MONEY" && viewModel.normalizedVerificationStatus(method) != "VERIFIED" {
                    Button("Verify Now") {
                        Task {
                            let result = await viewModel.requestMobileMoneyVerification(methodId: viewModel.methodId(method))
                            if result.success {
                                viewModel.statusMessage = result.message
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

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

    @ViewBuilder
    private func payoutCountPill(title: String, kind: StripePayoutDisplayKind) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(payoutPillBackground(for: kind))
            .foregroundStyle(payoutStateTextColor(for: kind))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func routeMetric(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.10))
        )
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

    private func payoutButtonTint(for kind: StripePayoutDisplayKind?) -> Color {
        switch kind {
        case .some(.countryNotSupported):
            return .red
        case .some(.incompleteAccount):
            return .orange
        case .some(.methodUnlinked):
            return .blue
        case .some(.readyToWithdraw):
            return .green
        case .some(.topUpOnly):
            return .cyan
        case .some(.statusUnavailable), .none:
            return .blue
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
                Text("Use Re-link Card on the affected method.")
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

    @ViewBuilder
    private func corridorChoiceRow(title: String, icon: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.indigo)
                .accessibilityHidden(true)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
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

    @State private var bankName = ""
    @State private var accountHolder = ""
    @State private var country = MobileMoneyCountryProfile.preferredBankPayoutCountry
    @State private var accountNumber = ""
    @State private var routingNumber = ""
    @State private var presenter: UIViewController?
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

                                TextField(usesUsRoutingNumber ? "Account Number" : "Account Number or IBAN", text: $accountNumber)
                                    .keyboardType(usesUsRoutingNumber ? .numberPad : .asciiCapable)
                                    .textInputAutocapitalization(usesUsRoutingNumber ? .never : .characters)
                                    .autocorrectionDisabled()

                                if usesUsRoutingNumber {
                                    TextField("Routing Number", text: $routingNumber)
                                        .keyboardType(.numberPad)
                                }
                            }
                        }

                        if usesUsRoutingNumber, StripePaymentsService.shared.isTestMode {
                            StripeTestBankHintCard()
                        }

                        if let sheetErrorMessage,
                           !sheetErrorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            PaymentSheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                        }

                        if usesUsRoutingNumber {
                            PaymentCardContainer(background: Color.green.opacity(0.08)) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Label("US Bank (Recommended)", systemImage: "link.circle.fill")
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(.green)

                                    Text("Use a secure bank connection to link a US bank.")
                                        .font(.footnote)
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
            return "US banks receive Send Money and, once ACH-verified, can fund transfers in USD. Stripe seller payout setup is separate and optional."
        }
        return "Local banks receive Send Money payouts where available. Bank funding is limited to verified US ACH banks. SWIFT banks are payout-only. This app does not hold funds."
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

private struct RelinkBankSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    let method: PaymentMethodRecord

    @Environment(\.dismiss) private var dismiss

    @State private var bankName: String
    @State private var accountHolder: String
    @State private var country: String
    @State private var accountNumber = ""
    @State private var routingNumber = ""
    @State private var sheetErrorMessage: String?

    init(viewModel: PaymentMethodsViewModel, method: PaymentMethodRecord) {
        self._viewModel = ObservedObject(wrappedValue: viewModel)
        self.method = method

        let resolvedCountry =
            CountryDirectory.canonicalGlobalCountry(from: method.country)
            ?? CountryDirectory.localizedCountryName(forRegionCode: method.country)
            ?? MobileMoneyCountryProfile.preferredBankPayoutCountry
        let afriexCountry: String = {
            if MobileMoneyCountryProfile.bankRecipientCountries.contains(resolvedCountry) {
                return resolvedCountry
            }
            return MobileMoneyCountryProfile.preferredBankPayoutCountry
        }()

        _bankName = State(initialValue: method.bankName ?? method.label ?? "")
        _accountHolder = State(initialValue: method.accountHolderName ?? method.holderName ?? "")
        _country = State(initialValue: afriexCountry)
        _routingNumber = State(initialValue: method.routingNumber?.filter(\.isNumber) ?? "")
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
                                Label("Bank Details", systemImage: "building.columns.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.blue)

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

                                TextField(usesUsRoutingNumber ? "Account Number" : "Account Number or IBAN", text: $accountNumber)
                                    .keyboardType(usesUsRoutingNumber ? .numberPad : .asciiCapable)
                                    .textInputAutocapitalization(usesUsRoutingNumber ? .never : .characters)
                                    .autocorrectionDisabled()

                                if usesUsRoutingNumber {
                                    TextField("Routing Number", text: $routingNumber)
                                        .keyboardType(.numberPad)
                                }
                            }
                        }

                        if usesUsRoutingNumber, StripePaymentsService.shared.isTestMode {
                            StripeTestBankHintCard()
                        }

                        if let sheetErrorMessage,
                           !sheetErrorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            PaymentSheetFeedbackBanner(message: sheetErrorMessage, isError: true)
                        }

                        PaymentCardContainer(background: Color.blue.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "link.circle.fill")
                                    .foregroundStyle(.blue)
                                    .accessibilityHidden(true)
                                Text("Re-enter the full bank details to refresh this saved bank.")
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
            .navigationTitle("Link Bank")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: country) { _, _ in
                if !usesUsRoutingNumber {
                    routingNumber = ""
                }
            }
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            sheetErrorMessage = nil
                            viewModel.errorMessage = nil
                            let result = await viewModel.relinkBankAccount(
                                methodId: viewModel.methodId(method),
                                bankName: bankName,
                                accountHolderName: accountHolder,
                                accountNumber: accountNumber,
                                routingNumber: routingNumber,
                                countryCode: selectedCountryCode,
                                currency: selectedCurrency
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                dismiss()
                            } else {
                                sheetErrorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Link Bank")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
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
}

private struct StripeTestBankHintCard: View {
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
                    Text("Use routing 110000000 and account 000123456789.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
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
