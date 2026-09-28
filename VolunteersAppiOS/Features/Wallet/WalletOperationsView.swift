import SwiftUI

enum AgentWorkspaceDestination: String, CaseIterable, Identifiable {
    case workspace
    case customerCollection
    case cashDesk
    case earnings
    case deposit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workspace: return "Agent Workspace"
        case .customerCollection: return "Customer Collection"
        case .cashDesk: return "Cash Desk"
        case .earnings: return "Agent Earnings"
        case .deposit: return "Agent Deposit"
        }
    }

    var icon: String {
        switch self {
        case .workspace: return "square.grid.2x2.fill"
        case .customerCollection: return "person.text.rectangle.fill"
        case .cashDesk: return "qrcode.viewfinder"
        case .earnings: return "banknote.fill"
        case .deposit: return "arrow.down.circle.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .workspace:
            return "Open the right desk for collection, cash pickup, earnings, or deposits."
        case .customerCollection:
            return "Match a customer, send approval, then confirm cash handover."
        case .cashDesk:
            return "Redeem a customer pickup code and complete the desk payout."
        case .earnings:
            return "Review mirrored agent earnings and cash them out."
        case .deposit:
            return "Send a desk deposit to a member’s saved destination."
        }
    }
}

struct WalletOperationsView: View {
    let user: AppSessionUser
    private let screenMode: WalletOperationsTab
    private let agentDestination: AgentWorkspaceDestination
    private let hasAgentPortalAccess: Bool
    @StateObject private var viewModel: WalletOperationsViewModel
    @State private var showMobileMethodDropdown = false
    @State private var mobileMethodSearchQuery = ""
    @State private var showAgentRecipientSheet = false

    init(
        user: AppSessionUser,
        initialTab: WalletOperationsTab = .mobileMoney,
        initialMobileMoneyFlow: MobileMoneyFlowType? = nil,
        initialAgentDestination: AgentWorkspaceDestination = .workspace,
        allowAgentPortalAccess: Bool? = nil
    ) {
        self.user = user
        self.screenMode = initialTab
        self.agentDestination = initialAgentDestination
        let resolvedAgentPortalAccess = allowAgentPortalAccess ?? user.role.canAccessAgentPortal
        self.hasAgentPortalAccess = resolvedAgentPortalAccess
        _viewModel = StateObject(
            wrappedValue: WalletOperationsViewModel(
                initialTab: initialTab,
                initialMobileMoneyFlow: initialMobileMoneyFlow,
                canLoadAgentPortalData: resolvedAgentPortalAccess
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if WalletProductReleasePolicy.isTransactionOnlyRelease {
                    transactionOnlyReleaseContent
                } else {
                    balanceCard

                    if screenMode == .mobileMoney {
                        mobileMoneyOverviewCard

                        if let message = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !message.isEmpty {
                            WalletOpsBanner(tone: .success, message: message)
                        }
                        if let message = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !message.isEmpty {
                            WalletOpsBanner(tone: .error, message: message)
                        }

                        mobileMoneyActionCard
                        mobileMoneyMethodCard
                        mobileMoneySubmitCard
                        mobileMoneyLinksCard
                    } else if hasAgentPortalAccess {
                        if let message = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !message.isEmpty {
                            WalletOpsBanner(tone: .success, message: message)
                        }
                        if let message = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !message.isEmpty {
                            WalletOpsBanner(tone: .error, message: message)
                        }

                        agentWorkspaceContent
                    } else {
                        agentAccessRestrictedCard
                    }

                    if viewModel.isLoading || viewModel.isWorking {
                        actionCard
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(screenMode == .mobileMoney ? "Mobile Money" : agentDestination.title)
        .task {
            guard !WalletProductReleasePolicy.isTransactionOnlyRelease else { return }
            await viewModel.refresh(user: user)
        }
        .refreshable {
            guard !WalletProductReleasePolicy.isTransactionOnlyRelease else { return }
            await viewModel.refresh(user: user)
        }
        .onAppear {
            guard !WalletProductReleasePolicy.isTransactionOnlyRelease else { return }
            Task { await viewModel.refresh(user: user) }
            if screenMode == .mobileMoney {
                viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .walletFinancialStateDidChange)) { notification in
            guard !WalletProductReleasePolicy.isTransactionOnlyRelease else { return }
            guard let updatedUid = notification.userInfo?["uid"] as? String,
                  updatedUid == user.uid else { return }
            Task { await viewModel.refresh(user: user) }
        }
        .onChange(of: viewModel.mobileAmountText) { _, _ in
            if screenMode == .mobileMoney {
                viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
            }
        }
        .onChange(of: viewModel.selectedMobileMethodId) { _, _ in
            if screenMode == .mobileMoney {
                viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
            }
        }
        .onChange(of: viewModel.mobileMoneyFlow) { _, _ in
            if screenMode == .mobileMoney {
                viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
            }
        }
        .onChange(of: viewModel.customerPortalCountry) { _, _ in
            guard screenMode == .agent else { return }
            viewModel.syncCustomerPortalCountryProfile()
            viewModel.normalizeCustomerPortalPhoneInput()
            viewModel.resetCustomerPortalLookupAndSession()
        }
        .onChange(of: viewModel.customerPortalNetwork) { oldValue, newValue in
            guard screenMode == .agent else { return }
            if oldValue != newValue {
                viewModel.resetCustomerPortalLookupAndSession()
            }
        }
        .onChange(of: viewModel.customerPortalPhone) { oldValue, _ in
            guard screenMode == .agent else { return }
            let oldDigits = oldValue.filter(\.isNumber)
            viewModel.normalizeCustomerPortalPhoneInput()
            if oldDigits != viewModel.customerPortalPhone {
                viewModel.resetCustomerPortalLookupAndSession()
            }
        }
        .onChange(of: viewModel.customerPortalOtpCode) { _, _ in
            guard screenMode == .agent else { return }
            viewModel.normalizeCustomerPortalOtpInput()
        }
        .onChange(of: viewModel.customerPortalAmountText) { _, _ in
            guard screenMode == .agent else { return }
            viewModel.scheduleCustomerPortalCollectionQuoteIfNeeded()
        }
        .onChange(of: viewModel.agentCustomerPortalFlow) { _, newValue in
            guard screenMode == .agent else { return }
            if newValue != .withdrawal {
                viewModel.customerPortalOtpCode = ""
            }
            viewModel.scheduleCustomerPortalCollectionQuoteIfNeeded()
        }
        .sheet(isPresented: $showAgentRecipientSheet) {
            AgentCashInRecipientSheet(
                users: viewModel.agentRecipients,
                selectedRecipientId: $viewModel.selectedAgentCashInRecipientId,
                onSelect: { recipient in
                    viewModel.selectAgentCashInRecipient(recipient)
                }
            )
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.clearError() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var transactionOnlyReleaseContent: some View {
        WalletOpsCard(background: Color.orange.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 8) {
                Label(transactionOnlyReleaseTitle, systemImage: "clock.badge.exclamationmark.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(transactionOnlyReleaseSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink {
                    WalletTransactView(user: user)
                } label: {
                    Label("Send directly", systemImage: "arrow.left.arrow.right.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }

                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    Label("Manage routes", systemImage: "creditcard.fill")
                        .font(.subheadline.weight(.semibold))
                }

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    Label("View transfer activity", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var transactionOnlyReleaseTitle: String {
        screenMode == .mobileMoney ? "Mobile money cash services coming soon" : "Agent cash services coming soon"
    }

    private var transactionOnlyReleaseSummary: String {
        screenMode == .mobileMoney ?
            "Direct send is live. This app does not hold funds—use Send Money to collect and pay out." :
            WalletProductReleasePolicy.agentServicesUnavailableMessage
    }

    @ViewBuilder
    private var balanceCard: some View {
        WalletOpsCard(background: .blue.opacity(0.92)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(viewModel.isProviderHostedWalletMode ? "Live balance" : "Wallet setup")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                Text(balanceText)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                if let pendingDebitCents = viewModel.summary.pendingDebitCents,
                   pendingDebitCents > 0 {
                    Text("Pending hold: \(portalCurrencyText(Double(pendingDebitCents) / 100.0, currency: viewModel.summary.currency))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyOverviewCard: some View {
        WalletOpsCard(background: Color.blue.opacity(0.10)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Mobile money")
                    .font(.headline)
                Text(
                    viewModel.isProviderHostedWalletMode ?
                        "Cash in and cash out update after the payment rail confirms them." :
                        "Finish wallet setup to unlock live cash in and cash out."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyActionCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose action")
                    .font(.headline)

                Picker("Action", selection: $viewModel.mobileMoneyFlow) {
                    ForEach(MobileMoneyFlowType.allCases) { flow in
                        Text(flow.title).tag(flow)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 10) {
                    Image(systemName: "dollarsign.circle.fill")
                        .foregroundStyle(.blue)
                    TextField(
                        viewModel.mobileMoneyFlow == .cashIn ? "Cash in amount (USD)" : "Cash out amount (USD)",
                        text: $viewModel.mobileAmountText
                    )
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                Text(
                    viewModel.isProviderHostedWalletMode ?
                        "Enter the USD amount. Final status appears after confirmation." :
                        "Finish wallet setup to activate live cash in and cash out."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if viewModel.isMobileMoneyFundingQuoteLoading {
                    Text("Fetching FX estimate…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let quote = viewModel.mobileMoneyFundingQuote {
                    Text(mobileMoneyFxLabel(flow: viewModel.mobileMoneyFlow, quote: quote))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func mobileMoneyFxLabel(flow: MobileMoneyFlowType, quote: WalletQuoteRecord) -> String {
        let amt = String(format: "%.2f", quote.recipientAmount)
        switch flow {
        case .cashIn:
            return "Estimated collection (approve on phone): \(quote.targetCurrency) \(amt)"
        case .cashOut:
            return "Estimated payout: \(quote.targetCurrency) \(amt)"
        }
    }

    @ViewBuilder
    private var mobileMoneyMethodCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Method")
                    .font(.headline)

                if viewModel.mobileMoneyMethods.isEmpty {
                    Text("No verified mobile money methods found yet. Add one in Payment Methods.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showMobileMethodDropdown.toggle()
                            if !showMobileMethodDropdown {
                                mobileMethodSearchQuery = ""
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "creditcard")
                                .foregroundStyle(.blue)
                            Text(selectedMobileMethodLabel)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: showMobileMethodDropdown ? "chevron.up" : "chevron.down")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)

                    if showMobileMethodDropdown {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search mobile method", text: $mobileMethodSearchQuery)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )

                        if filteredMobileMethods.isEmpty {
                            Text("No matching methods found.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(filteredMobileMethods) { method in
                                        let methodId = viewModel.methodIdentifier(method)
                                        Button {
                                            viewModel.selectedMobileMethodId = methodId
                                            mobileMethodSearchQuery = ""
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                showMobileMethodDropdown = false
                                            }
                                        } label: {
                                            HStack {
                                                Text(mobileMethodLabel(method))
                                                    .font(.subheadline)
                                                    .foregroundStyle(.primary)
                                                    .multilineTextAlignment(.leading)
                                                Spacer()
                                                if methodId == viewModel.selectedMobileMethodId {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(.green)
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 10)
                                            .background(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(Color(.secondarySystemGroupedBackground))
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .frame(maxHeight: 210)
                        }
                    }
                }

                if let selected = viewModel.selectedMobileMethod {
                    Text("Network: \((selected.network ?? selected.brand ?? "Mobile Money"))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Phone: \(selected.phoneNumber ?? "Not set")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var mobileMoneySubmitCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Review")
                    .font(.headline)

                Text(
                    viewModel.mobileMoneyFlow == .cashIn
                        ? "Send the request, approve it on the phone, and wait for confirmation."
                        : "Review the payout details before sending the request."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)

                Button(viewModel.mobileMoneyFlow == .cashIn ? "Continue cash in" : "Continue cash out") {
                    Task { await viewModel.submitMobileMoney() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canSubmitMobileMoney)
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyLinksCard: some View {
        WalletOpsCard {
            HStack(spacing: 10) {
                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    Label("Methods", systemImage: "creditcard.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var agentWorkspaceContent: some View {
        switch agentDestination {
        case .workspace:
            agentOverviewCard
            agentWorkspaceHubCard
        case .customerCollection:
            agentSectionHeaderCard(
                title: "Customer collection",
                subtitle: "Use the customer’s phone number to send approval, wait for confirmation, then release cash.",
                icon: "person.text.rectangle.fill"
            )
            customerPortalCard
        case .cashDesk:
            agentSectionHeaderCard(
                title: "Cash desk",
                subtitle: "Customers can bring a pickup code from their wallet. Complete the desk payout only after checking the code.",
                icon: "qrcode.viewfinder"
            )
            cashDeskCard
        case .earnings:
            agentSectionHeaderCard(
                title: "Agent earnings",
                subtitle: "Track mirrored desk earnings and cash them out to your saved destination.",
                icon: "banknote.fill"
            )
            agentEarningsCard
        case .deposit:
            agentSectionHeaderCard(
                title: "Agent deposit",
                subtitle: "Send a desk deposit to a member using their saved bank or mobile money route.",
                icon: "arrow.down.circle.fill"
            )
            agentDepositCard
        }
    }

    @ViewBuilder
    private var agentOverviewCard: some View {
        WalletOpsCard(background: Color.orange.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Agent workspace")
                            .font(.headline)
                        Text(
                            viewModel.isProviderHostedWalletMode ?
                                "Open the right desk for customer collection, cash pickup, agent earnings, or deposits." :
                                "Finish wallet setup to unlock customer collection, cash desk, earnings, and deposit tools."
                        )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    agentEarningsBadge
                }

                HStack(spacing: 10) {
                    agentStepPill(number: "1", title: "Match", subtitle: "Confirm phone")
                    agentStepPill(number: "2", title: "Approve", subtitle: "Wait on phone")
                    agentStepPill(number: "3", title: "Release", subtitle: "Confirm cash")
                }

                Text("Customer cash movement stays provider-led. Agent earnings only appear here after the provider confirms the completed cash service.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Desk deposits and manual pickup reserves are limited by your live float.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var agentWorkspaceHubCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose a desk")
                    .font(.headline)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    agentWorkspaceTile(
                        destination: .customerCollection,
                        accent: .orange
                    )
                    agentWorkspaceTile(
                        destination: .cashDesk,
                        accent: .blue
                    )
                    agentWorkspaceTile(
                        destination: .earnings,
                        accent: .green
                    )
                    agentWorkspaceTile(
                        destination: .deposit,
                        accent: .indigo
                    )
                }

                NavigationLink {
                    WalletFundingStandaloneView(user: user, direction: .deposit)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Add float")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Top up your live float before cash desk or deposit service.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    Label("View agent activity", systemImage: "list.bullet.rectangle.portrait")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func agentWorkspaceTile(destination: AgentWorkspaceDestination, accent: Color) -> some View {
        NavigationLink {
            WalletOperationsView(
                user: user,
                initialTab: .agent,
                initialAgentDestination: destination,
                allowAgentPortalAccess: hasAgentPortalAccess
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: destination.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                Text(destination.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(destination.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func agentSectionHeaderCard(title: String, subtitle: String, icon: String) -> some View {
        WalletOpsCard(background: Color.orange.opacity(0.10)) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var agentEarningsBadge: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text("Agent earnings")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(portalCurrencyText(viewModel.agentEarningsBalance, currency: viewModel.agentEarningsCurrency))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            if viewModel.hasPendingAgentEarningsPayout,
               let pendingAmount = viewModel.pendingAgentEarningsAmount {
                Text("Cash-out pending • \(portalCurrencyText(pendingAmount, currency: viewModel.agentEarningsCurrency))")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            } else if let nextDate = viewModel.nextAgentCashoutAvailableAt {
                Text(customerPortalDeadlineText(prefix: "Next", date: nextDate))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("Ready for cash-out")
                    .font(.caption2)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.72))
        )
    }

    @ViewBuilder
    private var agentAccessRestrictedCard: some View {
        WalletOpsCard(background: Color.orange.opacity(0.10)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Agent workspace locked")
                    .font(.headline)
                Text("Enroll first or use a staff-enabled account to open customer collection, cash desk, earnings, and deposit tools.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var customerPortalCard: some View {
        WalletOpsCard(background: Color.orange.opacity(0.08)) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Serve a customer")
                        .font(.headline)
                    Text(
                        "Use the customer’s mobile money number, then move through the live approval and cash handover steps."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                customerPortalLiveLaneCard
                customerPortalProgressCard

                if viewModel.availableAgentCustomerPortalFlows.count == 1,
                   let onlyFlow = viewModel.availableAgentCustomerPortalFlows.first {
                    portalDetailRow(label: "Portal flow", value: onlyFlow.title)
                } else {
                    Picker("Portal Flow", selection: $viewModel.agentCustomerPortalFlow) {
                        ForEach(viewModel.availableAgentCustomerPortalFlows) { flow in
                            Text(flow.title).tag(flow)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                customerLookupSection

                customerMobileCollectionSection
            }
        }
    }

    @ViewBuilder
    private var customerLookupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("1. Match customer")
                .font(.headline)

            CountrySelectionField(
                title: "Country",
                selection: $viewModel.customerPortalCountry,
                options: viewModel.customerPortalCountries,
                searchPrompt: "Search African countries"
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("Network")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.customerPortalNetworks, id: \.self) { network in
                            Button {
                                viewModel.customerPortalNetwork = network
                            } label: {
                                Text(network)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule()
                                            .fill(viewModel.customerPortalNetwork == network ? Color.orange.opacity(0.24) : Color(.secondarySystemGroupedBackground))
                                    )
                                    .foregroundStyle(viewModel.customerPortalNetwork == network ? Color.orange : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Phone number")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text(viewModel.customerPortalDialCode)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )

                    TextField("Local number", text: $viewModel.customerPortalPhone)
                        .keyboardType(.phonePad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                }

                Text("Enter the local number only. We’ll combine it with the selected dial code.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button("Check phone number") {
                Task { await viewModel.lookupCustomerPortalCustomer() }
            }
            .buttonStyle(.bordered)
            .disabled(!viewModel.canLookupCustomerPortalCustomer)

            if let lookup = viewModel.customerPortalLookupRecord {
                customerLookupSummary(lookup)
            }

            if !viewModel.customerPortalRiskFlags.isEmpty {
                customerPortalRiskBanner(flags: viewModel.customerPortalRiskFlags)
            }
        }
    }

    @ViewBuilder
    private var customerMobileCollectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()

            Text("2. Request approval")
                .font(.headline)

            Text("Enter the local amount, send the approval request, then wait for confirmation before handing over cash.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .foregroundStyle(.orange)
                TextField("Amount (\(viewModel.customerPortalLocalCurrency))", text: $viewModel.customerPortalAmountText)
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

            if let lookup = viewModel.customerPortalLookupRecord {
                if lookup.supportsMobileMoneyCollection {
                    portalDetailRow(label: "Approval phone", value: lookup.maskedPhoneNumber)
                    portalDetailRow(label: "Live balance credit", value: viewModel.customerPortalCollectionWalletCurrency)
                } else {
                    Text("This country and network are not ready for mobile-money collection.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Run customer lookup first so the phone number, country, and network can be confirmed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if viewModel.isCustomerPortalCollectionQuoteLoading {
                Text("Fetching balance credit estimate…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let quote = viewModel.customerPortalCollectionQuote {
                Text("Estimated live balance credit: \(quote.targetCurrency) \(String(format: "%.2f", quote.recipientAmount))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Send approval request") {
                Task { await viewModel.startCustomerPortalMobileCollection() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(!viewModel.canStartCustomerPortalMobileCollection)

            if let session = viewModel.customerPortalMobileCollectionSession {
                Text("3. Hand over cash")
                    .font(.headline)

                Text("After the customer approves on their phone and the provider confirms the collection, complete the cash release here. This live collection flow does not use a pickup code.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                customerMobileCollectionSessionSummary(session)

                HStack(spacing: 10) {
                    Button("Refresh") {
                        Task { await viewModel.refreshCustomerPortalMobileCollectionSession() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.canRefreshCustomerPortalMobileCollectionSession)

                    if viewModel.canCancelCustomerPortalMobileCollectionSession {
                        Button("Cancel", role: .destructive) {
                            Task { await viewModel.cancelCustomerPortalMobileCollection() }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if viewModel.canConfirmCustomerPortalMobileCollectionCashHandover {
                    Button("Confirm cash handover") {
                        Task { await viewModel.confirmCustomerPortalMobileCollectionCashHandover() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(!viewModel.canConfirmCustomerPortalMobileCollectionCashHandover)
                }
            } else {
                Text("Step 3 will appear here after the customer approves and the collection is confirmed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func customerLookupSummary(_ lookup: AgentCustomerLookupRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Customer match")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                WalletOpsStatusPill(
                    text: lookup.customerType.title,
                    tint: lookup.customerType == .walletCustomer ? .mint : .orange
                )
            }

            portalDetailRow(label: "Name", value: lookup.maskedName)
            portalDetailRow(label: "Phone", value: lookup.maskedPhoneNumber)
            if lookup.customerType == .walletCustomer {
                portalDetailRow(label: "Matched account", value: "Existing app account found")
            }
            if lookup.supportsMobileMoneyCollection {
                portalDetailRow(label: "Service lane", value: "Customer Collection")
                portalDetailRow(label: "Approval", value: "Customer confirms on their phone")
            } else {
                portalDetailRow(label: "Approval mode", value: lookup.authMode.title)
            }
            if !lookup.riskFlags.isEmpty {
                portalDetailRow(label: "Review notes", value: lookup.riskFlags.map(riskFlagTitle).joined(separator: ", "))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func riskFlagTitle(_ value: String) -> String {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "HOSTED_WALLET_SERVICE_REQUIRES_PROVIDER_FLOW":
            return "This member uses the live provider route, so collection must stay on the guided provider flow."
        case "CUSTOMER_PROFILE_NOT_ACTIVE":
            return "This member profile needs review before live cash service can continue."
        case "PROVIDER_COLLECTION_NOT_ENABLED_FOR_CORRIDOR":
            return "This country and network are not enabled for live collection yet."
        case "MULTIPLE_WALLET_CUSTOMERS_MATCHED_PHONE":
            return "More than one member matched this phone number. Review carefully before proceeding."
        default:
            return value
                .replacingOccurrences(of: "_", with: " ")
                .lowercased()
                .split(separator: " ")
                .map { $0.capitalized }
                .joined(separator: " ")
        }
    }

    @ViewBuilder
    private func customerPortalRiskBanner(flags: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(.orange)
                Text("Extra review may be required")
                    .font(.subheadline.weight(.semibold))
            }

            ForEach(flags, id: \.self) { flag in
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .padding(.top, 6)
                    Text(riskFlagTitle(flag))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var customerPortalLiveLaneCard: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 10) {
                Text(countryFlagEmoji(for: viewModel.customerPortalCountry))
                    .font(.title3)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Live route")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("\(viewModel.customerPortalCountry) • \(viewModel.customerPortalNetwork)")
                        .font(.subheadline.weight(.semibold))
                    Text("Local currency: \(viewModel.customerPortalLocalCurrency)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            WalletOpsStatusPill(text: "Provider-led", tint: .orange)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var customerPortalProgressCard: some View {
        HStack(spacing: 10) {
            customerPortalProgressPill(number: "1", title: "Matched", status: customerPortalStepStatus(for: 1))
            customerPortalProgressPill(number: "2", title: "Approved", status: customerPortalStepStatus(for: 2))
            customerPortalProgressPill(number: "3", title: "Cash", status: customerPortalStepStatus(for: 3))
        }
    }

    @ViewBuilder
    private func customerWithdrawalSessionSummary(_ session: AgentCustomerWithdrawalSessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                WalletOpsStatusPill(
                    text: session.flowStage.title,
                    tint: customerPortalStageTint(session.flowStage)
                )
                Spacer()
                Text(session.status.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            portalDetailRow(label: "Customer", value: session.maskedCustomerName)
            portalDetailRow(label: "Phone", value: session.maskedPhoneNumber)
            portalDetailRow(label: "Amount", value: portalCurrencyText(session.amount, currency: session.currency))
            portalDetailRow(label: "Approval mode", value: session.authMode.title)

            if let localAmount = session.localAmount,
               let localCurrency = session.localCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
               !localCurrency.isEmpty {
                portalDetailRow(label: "Local payout", value: portalCurrencyText(localAmount, currency: localCurrency))
            }

            if let providerReference = session.providerReference?.trimmingCharacters(in: .whitespacesAndNewlines),
               !providerReference.isEmpty {
                portalDetailRow(label: "Reference", value: providerReference)
            }

            if let expiry = session.cashHandoverExpiresAt {
                portalDetailRow(label: "Cash handover", value: customerPortalDeadlineText(prefix: "Due", date: expiry))
            } else if let expiry = session.otpExpiresAt {
                portalDetailRow(label: "OTP window", value: customerPortalDeadlineText(prefix: "Expires", date: expiry))
            }

            if let reason = session.failureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
               !reason.isEmpty {
                portalDetailRow(label: "Failure reason", value: reason)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func customerMobileCollectionSessionSummary(_ session: AgentCustomerMobileMoneyCollectionSessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                WalletOpsStatusPill(
                    text: session.flowStage.title,
                    tint: customerPortalCollectionStageTint(session.flowStage)
                )
                Spacer()
                Text(session.status.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            portalDetailRow(label: "Customer", value: session.maskedCustomerName)
            portalDetailRow(label: "Phone", value: session.maskedPhoneNumber)
            if let localAmount = session.localAmount,
               let localCurrency = session.localCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
               !localCurrency.isEmpty {
                portalDetailRow(label: "Collection", value: portalCurrencyText(localAmount, currency: localCurrency))
            }
            portalDetailRow(label: "Live balance credit", value: portalCurrencyText(session.amount, currency: session.currency))
            portalDetailRow(label: "Match type", value: session.customerType.title)

            if let providerStatus = session.providerStatus?.trimmingCharacters(in: .whitespacesAndNewlines),
               !providerStatus.isEmpty {
                portalDetailRow(label: "Rail status", value: friendlyCollectionStatus(providerStatus))
            }

            if let providerReference = session.providerReference?.trimmingCharacters(in: .whitespacesAndNewlines),
               !providerReference.isEmpty {
                portalDetailRow(label: "Reference", value: providerReference)
            }

            if let providerMessage = session.providerMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
               !providerMessage.isEmpty,
               session.flowStage != .failed {
                portalDetailRow(label: "Next step", value: providerMessage)
            }

            if let confirmedAt = session.cashConfirmedAt {
                portalDetailRow(label: "Cash confirmed", value: customerPortalDeadlineText(prefix: "Confirmed", date: confirmedAt))
            }

            if let reason = session.failureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
               !reason.isEmpty {
                portalDetailRow(label: "Failure reason", value: reason)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func portalDetailRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)
            Text(value)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var cashDeskCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Redeem customer code")
                    .font(.headline)

                Text("Enter the customer’s 6-digit pickup code, then complete the cash release when the customer is in front of you.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("6-digit pickup code", text: $viewModel.payoutSecretCode)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)

                Button("Complete cash payout") {
                    Task { await viewModel.completeAgentPayout() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(!viewModel.canCompletePayout)

                Divider()

                Text("Reserve pickup from float")
                    .font(.headline)

                Text("Use this only when you intentionally want to reserve a manual pickup from your own live float. It does not create a customer phone code from the customer collection flow.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("Cash-Out Amount (\(viewModel.summary.currency))", text: $viewModel.agentAmountText)
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)

                if let feePreview = viewModel.currentAgentFeePreview {
                    portalDetailRow(
                        label: "Fee preview",
                        value: "\(portalCurrencyText(feePreview.fee, currency: viewModel.summary.currency)) fee • \(portalCurrencyText(feePreview.totalDebit, currency: viewModel.summary.currency)) total hold"
                    )
                }

                Button("Reserve cash-out code") {
                    Task { await viewModel.generateWithdrawalCode() }
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .disabled(!viewModel.canGenerateCode)

                if let record = viewModel.generatedCodeRecord {
                    VStack(alignment: .leading, spacing: 6) {
                        portalDetailRow(label: "Code", value: record.code)
                        portalDetailRow(
                            label: "Expires",
                            value: customerPortalDeadlineText(prefix: "Due", date: record.expiresAt)
                        )
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var agentEarningsCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Agent earnings payout")
                    .font(.headline)
                agentEarningsBadge
                if viewModel.isProviderHostedWalletMode {
                    Text("Agent earnings are sent to your saved bank or mobile money destination after confirmation.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Cash Out Agent Earnings") {
                    Task { await viewModel.cashOutAgentEarnings() }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isProviderHostedWalletMode ? !viewModel.canCashOutAgentEarnings : viewModel.isWorking)

                Divider()

                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    Label("Manage payout destinations", systemImage: "creditcard")
                        .font(.subheadline.weight(.semibold))
                }

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    Label("Review agent activity", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var agentDepositCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Agent deposit")
                    .font(.headline)
                if viewModel.isProviderHostedWalletMode {
                    Text("The selected user's saved bank or mobile money destination is settled automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Agent deposits are limited to the live float already available in your wallet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if viewModel.agentRecipients.isEmpty {
                    Text("No app users available for agent deposit yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        showAgentRecipientSheet = true
                    } label: {
                        HStack {
                            Label(selectedAgentRecipientLabel, systemImage: "person.crop.circle.badge.plus")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.plain)

                    TextField("Agent Deposit Amount", text: $viewModel.agentCashInAmountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)

                    Button("Send agent deposit") {
                        Task { await viewModel.submitAgentCashIn() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.canSubmitAgentCashIn)
                }

                NavigationLink {
                    WalletFundingStandaloneView(user: user, direction: .deposit)
                } label: {
                    Label("Add float before depositing", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var actionCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 8) {
                if viewModel.isLoading {
                    ProgressView("Loading wallet operations...")
                }
                if viewModel.isWorking {
                    ProgressView("Processing...")
                }
            }
        }
    }

    private var balanceText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        return formatter.string(from: NSNumber(value: viewModel.summary.balance))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", viewModel.summary.balance))"
    }

    private var filteredMobileMethods: [PaymentMethodRecord] {
        let query = mobileMethodSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.mobileMoneyMethods }
        return viewModel.mobileMoneyMethods.filter { method in
            mobileMethodLabel(method).localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedMobileMethodLabel: String {
        guard let selected = viewModel.selectedMobileMethod else {
            return "Select a mobile method"
        }
        return mobileMethodLabel(selected)
    }

    private var selectedAgentRecipientLabel: String {
        guard let selected = viewModel.selectedAgentCashInRecipient else {
            return "Select app user"
        }
        return "\(selected.name) (\(selected.phoneNumber))"
    }

    private func mobileMethodLabel(_ method: PaymentMethodRecord) -> String {
        let network = method.network ?? method.brand ?? "Mobile Money"
        let phone = method.phoneNumber ?? "No phone"
        return "\(network) - \(phone)"
    }

    private var withdrawalGuidanceText: String {
        guard let stage = viewModel.customerPortalSession?.flowStage else {
            return "Customer approval is required on the customer's phone before cash can be released. Do not ask for the customer's long-lived mobile money PIN."
        }

        switch stage {
        case .otpSent:
            return "Ask the customer for the short OTP only. Do not ask for their mobile money PIN."
        case .otpVerified:
            return "OTP verified. Reserve funds next so cash can be handed over safely."
        case .customerApprovalPending:
            return "Wait for approval on the customer's phone before handing over cash."
        case .customerApproved, .fundsReserved, .cashHandoverPending:
            return "Cash can be handed over now if you are with the customer. Confirm immediately after releasing cash."
        case .completed:
            return "Withdrawal completed and settled to the agent balance."
        case .failed, .cancelled, .expired, .reversed:
            return "This session ended. Start a new session if the customer still needs service."
        case .phoneCaptured, .customerVerified:
            return "Verify the customer and send the one-time OTP to continue."
        }
    }

    private func customerPortalStepStatus(for step: Int) -> CustomerPortalStepStatus {
        let hasLookup = viewModel.customerPortalLookupRecord != nil
        let flowStage = viewModel.customerPortalMobileCollectionSession?.flowStage

        switch step {
        case 1:
            return hasLookup ? .complete : .active
        case 2:
            switch flowStage {
            case .collectionPending:
                return .active
            case .collectionCompleted, .completed:
                return .complete
            case .failed, .cancelled, .reversed:
                return hasLookup ? .active : .pending
            case nil:
                return hasLookup ? .active : .pending
            }
        case 3:
            switch flowStage {
            case .completed:
                return .complete
            case .collectionCompleted:
                return .active
            default:
                return .pending
            }
        default:
            return .pending
        }
    }

    private func friendlyCollectionStatus(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "PENDING", "PENDING_PROVIDER":
            return "Waiting for approval"
        case "PROCESSING", "PROCESSING_PROVIDER":
            return "Processing"
        case "COMPLETED":
            return "Confirmed"
        case "FAILED":
            return "Not completed"
        case "CANCELLED":
            return "Cancelled"
        case "REVERSED":
            return "Reversed"
        default:
            let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { return "Unknown" }
            return normalized
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }

    private func countryFlagEmoji(for country: String) -> String {
        guard let regionCode = CountryDirectory.regionCode(forCountryName: country)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased(),
              regionCode.count == 2 else {
            return "🌍"
        }

        let base: UInt32 = 127397
        let scalars = regionCode.unicodeScalars.compactMap { scalar -> UnicodeScalar? in
            UnicodeScalar(base + scalar.value)
        }
        let flag = String(String.UnicodeScalarView(scalars))
        return flag.isEmpty ? "🌍" : flag
    }

    private func portalCurrencyText(_ amount: Double, currency: String) -> String {
        let normalized = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = normalized.isEmpty ? viewModel.summary.currency : normalized
        return formatter.string(from: NSNumber(value: amount))
            ?? "\((normalized.isEmpty ? viewModel.summary.currency : normalized)) \(String(format: "%.2f", amount))"
    }

    private func customerPortalDeadlineText(prefix: String, date: Date) -> String {
        let relative = RelativeDateTimeFormatter()
        relative.unitsStyle = .short

        let absolute = DateFormatter()
        absolute.dateStyle = .medium
        absolute.timeStyle = .short

        return "\(prefix) \(relative.localizedString(for: date, relativeTo: Date())) • \(absolute.string(from: date))"
    }

    private func customerPortalStageTint(_ stage: AgentCustomerWithdrawalFlowStage) -> Color {
        switch stage {
        case .phoneCaptured, .customerVerified, .otpSent, .otpVerified, .customerApprovalPending, .customerApproved, .fundsReserved, .cashHandoverPending:
            return .blue
        case .completed:
            return .mint
        case .failed, .cancelled, .expired, .reversed:
            return .orange
        }
    }

    private func customerPortalCollectionStageTint(_ stage: AgentCustomerMobileMoneyCollectionFlowStage) -> Color {
        switch stage {
        case .collectionPending:
            return .blue
        case .collectionCompleted, .completed:
            return .mint
        case .failed, .cancelled, .reversed:
            return .orange
        }
    }

    @ViewBuilder
    private func agentStepPill(number: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(number)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.7))
        )
    }

    @ViewBuilder
    private func customerPortalProgressPill(
        number: String,
        title: String,
        status: CustomerPortalStepStatus
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: status.iconName)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(status.tint)
                Text(number)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(status.tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            Text(status.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(status.background)
        )
    }

}

private enum CustomerPortalStepStatus {
    case pending
    case active
    case complete

    var tint: Color {
        switch self {
        case .pending: return .secondary
        case .active: return .orange
        case .complete: return .green
        }
    }

    var background: Color {
        switch self {
        case .pending: return Color(.secondarySystemGroupedBackground)
        case .active: return Color.orange.opacity(0.10)
        case .complete: return Color.green.opacity(0.10)
        }
    }

    var iconName: String {
        switch self {
        case .pending: return "circle"
        case .active: return "clock.fill"
        case .complete: return "checkmark.circle.fill"
        }
    }

    var label: String {
        switch self {
        case .pending: return "Waiting"
        case .active: return "Live now"
        case .complete: return "Done"
        }
    }
}

private struct AgentCashInRecipientSheet: View {
    let users: [DirectoryUserRecord]
    @Binding var selectedRecipientId: String
    let onSelect: (DirectoryUserRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredUsers: [DirectoryUserRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return users }
        return users.filter { user in
            user.name.lowercased().contains(query)
                || user.phoneNumber.lowercased().contains(query)
                || user.email.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Search by name, phone, or email", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Search")
                }

                if filteredUsers.isEmpty {
                    Text("No users found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredUsers, id: \.id) { user in
                        Button {
                            onSelect(user)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color.orange.opacity(0.16))
                                    .frame(width: 34, height: 34)
                                    .overlay(
                                        Text(String(user.name.prefix(1)).uppercased())
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.orange)
                                    )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(user.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text("\(user.phoneNumber) • \(user.email)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if user.uid == selectedRecipientId {
                                    Label("Selected", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.38)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Agent Deposit")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct WalletOpsCard<Content: View>: View {
    private let background: Color
    @ViewBuilder private var content: Content

    init(background: Color = Color(.secondarySystemBackground), @ViewBuilder content: () -> Content) {
        self.background = background
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private enum WalletOpsBannerTone {
    case success
    case error

    var icon: String {
        switch self {
        case .success: return "checkmark.seal.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var accent: Color {
        switch self {
        case .success: return .mint
        case .error: return .orange
        }
    }
}

private struct WalletOpsBanner: View {
    let tone: WalletOpsBannerTone
    let message: String

    var body: some View {
        WalletOpsCard(background: Color.black.opacity(0.04)) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: tone.icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tone.accent)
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

private struct WalletOpsStatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(tint.opacity(0.20), lineWidth: 1)
            )
    }
}
