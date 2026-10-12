import SwiftUI

private struct HomeAppUserRecipientSummary: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let country: String?
    let lastTransferAt: Date?
}

struct GlobalWalletHomeView: View {
    private enum BeneficiarySectionAnchor {
        static let dashboard = "beneficiary_dashboard"
        static let list = "beneficiary_list"
    }

    private enum WalletFullScreenDestination: String, Identifiable {
        case sendMoney
        case securityGate

        var id: String { rawValue }
    }

    let user: AppSessionUser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel = GlobalWalletHomeViewModel()
    @State private var showBeneficiaryManager = false
    @State private var beneficiaryToDelete: BeneficiaryRecord?
    @State private var beneficiaryToEdit: BeneficiaryRecord?
    @State private var appUserRecipientToRemove: HomeAppUserRecipientSummary?
    @State private var hiddenAppUserRecipientIds = Set<String>()
    @State private var beneficiarySearchQuery = ""
    @State private var showSnapshotCountryDropdown = false
    @State private var snapshotCountrySearchQuery = ""
    @State private var showCalculatorFromDropdown = false
    @State private var showCalculatorToDropdown = false
    @State private var calculatorFromSearchQuery = ""
    @State private var calculatorToSearchQuery = ""
    @State private var showAgentPortal = false
    @State private var showAgentCashOut = false
    @State private var showAgentPaymentMethodChoice = false
    @State private var hasAgentEnrollmentOverride = false
    @State private var isCalculatorExpanded = false
    @State private var activeFullScreenDestination: WalletFullScreenDestination?
    @State private var isWalletUnlocked = false
    @State private var didBackgroundWhileUnlocked = false
    @ObservedObject private var activeCallCoordinator = ActiveCallCoordinator.shared

    private let walletSecurityService = WalletSecurityService.shared
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                heroBalanceCard
                if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
                    transactionOnlyNoticeCard
                } else if viewModel.shouldShowHostedWalletSetupCard {
                    hostedWalletSetupCard
                }
                if let status = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !status.isEmpty {
                    walletHomeBanner(tone: .success, message: status)
                }
                if let error = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !error.isEmpty {
                    walletHomeBanner(tone: .error, message: error)
                }
                fxCalculatorSection
                if viewModel.isProviderHostedWalletMode && !WalletProductReleasePolicy.presentsAsPassThroughTransfers {
                    localCurrencySnapshotCard
                }
                dashboardHomeCard
                agentEnrollmentCard
                recentTransactionsCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(
            WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                WalletProductReleasePolicy.transferHubTitle :
                "Wallet"
        )
        .safeAreaInset(edge: .top) {
            walletQuickActionsBar
        }
        .navigationDestination(isPresented: $showAgentPortal) {
            WalletOperationsView(
                user: user,
                initialTab: .agent,
                initialAgentDestination: .workspace,
                allowAgentPortalAccess: hasAgentPortalAccess
            )
        }
        .navigationDestination(isPresented: $showAgentCashOut) {
            WalletOperationsView(
                user: user,
                initialTab: .agent,
                initialAgentDestination: .cashDesk,
                allowAgentPortalAccess: hasAgentPortalAccess
            )
        }
        .confirmationDialog(
            "Choose payment method",
            isPresented: $showAgentPaymentMethodChoice,
            titleVisibility: .visible
        ) {
            Button(AgentAuthorizationFundingPreference.stripeCard.buttonTitle) {
                beginAgentEnrollment(using: .stripeCard)
            }
            Button(AgentAuthorizationFundingPreference.afriexMobileMoney.buttonTitle) {
                beginAgentEnrollment(using: .afriexMobileMoney)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose a saved card or verified mobile money. The selected method is verified before agent access is enabled.")
        }
        .onChange(of: showAgentPortal) { _, isPresented in
            guard isPresented else { return }
            if !hasAgentPortalAccess {
                showAgentPortal = false
                viewModel.errorMessage = "Agent workspace opens after agent enrollment, and staff accounts already have complimentary access."
            }
        }
        .task(id: viewModel.statusMessage) {
            let current = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !current.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if (viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") == current {
                viewModel.statusMessage = nil
            }
        }
        .task {
            presentSecurityGateIfNeeded()
        }
        .task(id: user.uid) {
            guard refreshWalletUnlockState() else {
                presentSecurityGateIfNeeded()
                return
            }
            await viewModel.refresh(uid: user.uid)
        }
        .onChange(of: activeFullScreenDestination) { previous, destination in
            guard previous == .securityGate,
                  destination != .securityGate,
                  refreshWalletUnlockState() else { return }
            Task { await viewModel.refresh(uid: user.uid) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .userProfileDidUpdate)) { notification in
            guard let updatedUid = notification.userInfo?["uid"] as? String,
                  updatedUid == user.uid else { return }
            Task { await viewModel.refresh(uid: user.uid) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .walletFinancialStateDidChange)) { notification in
            guard let updatedUid = notification.userInfo?["uid"] as? String,
                  updatedUid == user.uid,
                  refreshWalletUnlockState() else { return }
            Task { await viewModel.refresh(uid: user.uid) }
        }
        .refreshable {
            guard refreshWalletUnlockState() else {
                presentSecurityGateIfNeeded()
                return
            }
            await viewModel.refresh(uid: user.uid)
        }
        .sheet(isPresented: $showBeneficiaryManager) {
            beneficiaryManagerSheet
        }
        .fullScreenCover(item: $activeFullScreenDestination) { destination in
            switch destination {
            case .sendMoney:
                NavigationStack {
                    WalletTransactView(user: user)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Close") {
                                    activeFullScreenDestination = nil
                                }
                            }
                        }
                }
            case .securityGate:
                WalletSecurityGateView(
                    user: user,
                    onUnlocked: {
                        activeFullScreenDestination = nil
                    },
                    onCancel: {
                        activeFullScreenDestination = nil
                        dismiss()
                    }
                )
                // Fresh identity each presentation so unlock UI state cannot leak across attempts.
                .id(user.uid)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if didBackgroundWhileUnlocked {
                    didBackgroundWhileUnlocked = false
                    // Send Money must not stay usable after a real background; relock it.
                    if activeFullScreenDestination == .sendMoney,
                       !activeCallCoordinator.blocksWalletSecurityGate,
                       !refreshWalletUnlockState() {
                        activeFullScreenDestination = .securityGate
                        return
                    }
                }
                presentSecurityGateIfNeeded()
            case .background:
                // Only expire when the app truly backgrounds. `.inactive` also fires for
                // Face ID sheets, the passcode keyboard, and control center — expiring
                // there caused unlock loops and AttributeGraph stack overflows.
                guard activeFullScreenDestination != .securityGate else { return }
                walletSecurityService.expireUnlockSession(for: user.uid)
                isWalletUnlocked = false
                didBackgroundWhileUnlocked = true
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .onChange(of: activeCallCoordinator.blocksWalletSecurityGate) { _, blocksGate in
            if blocksGate {
                // Hide the cover during an active call so CallKit UI is not blocked,
                // but expire the unlock session so the hub cannot be used unlocked.
                if activeFullScreenDestination == .securityGate {
                    activeFullScreenDestination = nil
                }
                walletSecurityService.expireUnlockSession(for: user.uid)
                isWalletUnlocked = false
            } else {
                presentSecurityGateIfNeeded()
            }
        }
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
    private var walletQuickActionsBar: some View {
        HStack(spacing: 8) {
            NavigationLink {
                PaymentMethodsView(user: user)
            } label: {
                WalletQuickActionPill(title: "Methods", icon: "creditcard.fill", tint: .blue, isPrimary: false)
            }

            Button {
                showBeneficiaryManager = true
            } label: {
                WalletQuickActionPill(title: "Recipients", icon: "person.2.circle.fill", tint: .blue, isPrimary: false)
            }
            .buttonStyle(.plain)

            NavigationLink {
                WalletTransactionHistoryView(user: user)
            } label: {
                WalletQuickActionPill(title: "Activity", icon: "clock.arrow.circlepath", tint: .blue, isPrimary: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundStyle(Color(.separator).opacity(0.35)),
            alignment: .bottom
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var fxCalculatorSection: some View {
        CardContainer(background: Color.indigo.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isCalculatorExpanded.toggle()
                        if !isCalculatorExpanded {
                            showCalculatorFromDropdown = false
                            showCalculatorToDropdown = false
                            calculatorFromSearchQuery = ""
                            calculatorToSearchQuery = ""
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .foregroundStyle(.indigo)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("FX Calculator")
                                .font(.headline)
                                .foregroundStyle(.indigo)
                            Text("Live FX estimate")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: isCalculatorExpanded ? "chevron.up" : "chevron.down")
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                if isCalculatorExpanded {
                    globalCalculatorCardBody
                } else {
                    Text("Tap to expand")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var globalCalculatorCardBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("From Amount")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Image(systemName: "banknote")
                                .foregroundStyle(.blue)
                            TextField("0.00", text: $viewModel.calculatorAmount)
                                .keyboardType(.decimalPad)
                                .onChange(of: viewModel.calculatorAmount) { _, value in
                                    viewModel.onCalculatorInputsChanged(amount: value)
                                }
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("From Country")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showCalculatorFromDropdown.toggle()
                                showCalculatorToDropdown = false
                                calculatorToSearchQuery = ""
                                if !showCalculatorFromDropdown {
                                    calculatorFromSearchQuery = ""
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(viewModel.countryCodeLabel(viewModel.calculatorFromCountry))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: showCalculatorFromDropdown ? "chevron.up" : "chevron.down")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)

                Divider()
                    .padding(.horizontal, 12)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("To Amount")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(
                            viewModel.isCalculating || viewModel.calculatorError != nil
                                ? "--"
                                : "\(viewModel.countryCodeLabel(viewModel.calculatorToCountry)) \(formattedSnapshotAmount(viewModel.calculatorResult))"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("To Country")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showCalculatorToDropdown.toggle()
                                showCalculatorFromDropdown = false
                                calculatorFromSearchQuery = ""
                                if !showCalculatorToDropdown {
                                    calculatorToSearchQuery = ""
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(viewModel.countryCodeLabel(viewModel.calculatorToCountry))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: showCalculatorToDropdown ? "chevron.up" : "chevron.down")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

            if showCalculatorFromDropdown {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search from country", text: $calculatorFromSearchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredCalculatorFromCountries, id: \.self) { country in
                            Button {
                                viewModel.onCalculatorInputsChanged(fromCountry: country)
                                calculatorFromSearchQuery = ""
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showCalculatorFromDropdown = false
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(country)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                        Text(viewModel.countryCodeLabel(country))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if country == viewModel.calculatorFromCountry {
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
                .frame(maxHeight: 220)
            }

            if showCalculatorToDropdown {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search to country", text: $calculatorToSearchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredCalculatorToCountries, id: \.self) { country in
                            Button {
                                viewModel.onCalculatorInputsChanged(toCountry: country)
                                calculatorToSearchQuery = ""
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showCalculatorToDropdown = false
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(country)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                        Text(viewModel.countryCodeLabel(country))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if country == viewModel.calculatorToCountry {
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
                .frame(maxHeight: 220)
            }

            Group {
                if viewModel.isCalculating {
                    ProgressView("Fetching exchange rate...")
                        .font(.footnote)
                } else if let calculatorError = viewModel.calculatorError, !calculatorError.isEmpty {
                    Text(calculatorError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                } else {
                    let fromCode = viewModel.countryCodeLabel(viewModel.calculatorFromCountry)
                    let toCode = viewModel.countryCodeLabel(viewModel.calculatorToCountry)
                    Text("1.00 \(fromCode) = \(String(format: "%.3f", viewModel.calculatorRate)) \(toCode)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var heroBalanceCard: some View {
        CardContainer(background: .blue.opacity(0.92)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(
                        WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                            WalletProductReleasePolicy.directTransferHeadline :
                            (viewModel.isProviderHostedWalletMode ? "Live balance (\(viewModel.summary.currency))" : "Wallet setup (\(viewModel.summary.currency))")
                    )
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                    Spacer()
                    Text(WalletProductReleasePolicy.presentsAsPassThroughTransfers ? "No stored balance" : viewModel.hostedWalletSetupState.badgeTitle)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                }
                Text(
                    WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                        "Send Money" :
                        balanceText
                )
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(
                    WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                        WalletProductReleasePolicy.directTransferSummary :
                    viewModel.isProviderHostedWalletMode
                        ? "Your balance updates after each confirmed transfer, collection, or payout."
                        : viewModel.hostedWalletSetupState.message
                )
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 10) {
                    Button {
                        presentSendMoneyIfUnlocked()
                    } label: {
                        walletHeroButton(
                            title: "Send money",
                            icon: "arrow.left.arrow.right.circle.fill",
                            isFilled: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(
                        isWalletUnlocked
                            ? "Opens the Send Money flow."
                            : "Unlock Transfers before opening the Send Money flow."
                    )

                    NavigationLink {
                        WalletTransactionHistoryView(user: user)
                    } label: {
                        walletHeroButton(
                            title: "Activity",
                            icon: "clock.arrow.circlepath",
                            isFilled: false
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var transactionOnlyNoticeCard: some View {
        CardContainer(background: Color.orange.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(WalletProductReleasePolicy.storedBalanceUnavailableTitle)
                            .font(.headline)
                        Text(WalletProductReleasePolicy.storedBalanceUnavailableMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(WalletProductReleasePolicy.storedBalanceUnavailableDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var hostedWalletSetupCard: some View {
        let state = viewModel.hostedWalletSetupState
        CardContainer(background: hostedWalletSetupBackground(for: state)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: hostedWalletSetupIcon(for: state))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(hostedWalletSetupAccent(for: state))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.title)
                            .font(.headline)
                        Text(state.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let detail = state.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !viewModel.isProviderHostedWalletMode {
                    Text("You can still manage cards, banks, and mobile money methods while setup finishes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let readiness = viewModel.walletProfileReadiness, !readiness.isReady {
                    walletProfileChecklist(readiness)
                }

                if let note = viewModel.hostedWalletSetupNote, !note.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(hostedWalletSetupAccent(for: state))
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    switch state {
                    case .profileIncomplete:
                        NavigationLink {
                            ProfileHomeView(user: user)
                        } label: {
                            walletHeroButton(
                                title: state.primaryActionTitle,
                                icon: "person.crop.circle.badge.plus",
                                isFilled: true
                            )
                        }
                    case .providerActivationPending, .setupRequired:
                        if viewModel.isActivatingHostedWallet {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Checking...")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(hostedWalletSetupAccent(for: state).opacity(0.14))
                            )
                        } else {
                            Button {
                                Task { await viewModel.activateProviderWallet() }
                            } label: {
                                walletHeroButton(
                                    title: state.primaryActionTitle,
                                    icon: "bolt.horizontal.circle.fill",
                                    isFilled: true
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    case .active:
                        EmptyView()
                    }

                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        walletHeroButton(
                            title: "Methods",
                            icon: "creditcard.fill",
                isFilled: false
                        )
                    }
                }
            }
        }
    }

    private var dashboardHomeCard: some View {
        CardContainer(background: Color(.secondarySystemGroupedBackground)) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(dashboardHomeTitle)
                        .font(.headline)
                    Text(dashboardHomeSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                dashboardPrimaryActions

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    walletActionRow(
                        title: "History",
                        subtitle: WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                            "Receipts and transfer activity" :
                            "Receipts and wallet activity",
                        icon: "clock.arrow.circlepath"
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    walletActionRow(
                        title: "Payment Methods",
                        subtitle: "Cards, banks, and mobile money",
                        icon: "creditcard.fill"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showBeneficiaryManager = true
                } label: {
                    walletActionRow(
                        title: "Beneficiaries",
                        subtitle: "Saved members, banks, and mobile money",
                        icon: "person.2.circle.fill"
                    )
                }
                .buttonStyle(.plain)

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    private var dashboardHomeTitle: String {
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            return "Transfer tools"
        }
        return viewModel.isProviderHostedWalletMode ? "Quick actions" : "Wallet access"
    }

    private var dashboardHomeSubtitle: String {
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            return "Send to members, bank accounts, or mobile money, manage recipients, and track delivery."
        }
        return viewModel.isProviderHostedWalletMode
            ? "Move money, manage destinations, and track activity."
            : "Activate wallet to unlock live services."
    }

    private var dashboardPrimaryActions: AnyView {
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            return AnyView(transactionOnlyDashboardActions)
        }
        if viewModel.isProviderHostedWalletMode {
            return AnyView(providerHostedDashboardActions)
        }
        return AnyView(EmptyView())
    }

    private var transactionOnlyDashboardActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            sendMoneyPrimaryButton(
                subtitle: "Send directly to members or saved recipients."
            )

            walletUnavailableRow(
                title: WalletProductReleasePolicy.noHeldFundsTitle,
                subtitle: WalletProductReleasePolicy.storedBalanceUnavailableMessage,
                icon: "wallet.pass.fill"
            )

            walletUnavailableRow(
                title: "No Add Money or Withdraw balance",
                subtitle: WalletProductReleasePolicy.walletFundingUnavailableMessage,
                icon: "arrow.up.arrow.down.circle.fill"
            )

            walletUnavailableRow(
                title: "Cash pickup & agent services coming soon",
                subtitle: WalletProductReleasePolicy.agentServicesUnavailableMessage,
                icon: "person.badge.shield.checkmark"
            )
        }
    }

    private var providerHostedDashboardActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                WalletFundingView(user: user, direction: .deposit, viewModel: viewModel)
            } label: {
                walletPrimaryActionRow(
                    title: "Add balance",
                    subtitle: "Top up with a saved payment method.",
                    icon: "plus.circle.fill"
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                WalletFundingView(user: user, direction: .withdraw, viewModel: viewModel)
            } label: {
                walletPrimaryActionRow(
                    title: "Withdraw",
                    subtitle: "Cash out to a saved destination.",
                    icon: "arrow.down.circle.fill"
                )
            }
            .buttonStyle(.plain)

            sendMoneyPrimaryButton(
                subtitle: "Send to members or saved recipients."
            )

            NavigationLink {
                CustomerCashPickupCodeView(user: user)
            } label: {
                walletPrimaryActionRow(
                    title: "Cash pickup code",
                    subtitle: "Create a short-lived code for desk pickup.",
                    icon: "qrcode.viewfinder"
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                WalletOperationsView(
                    user: user,
                    initialTab: .mobileMoney,
                    allowAgentPortalAccess: hasAgentPortalAccess
                )
            } label: {
                walletActionRow(
                    title: "Mobile money",
                    subtitle: "Cash in or cash out with saved methods.",
                    icon: "iphone.gen3.radiowaves.left.and.right"
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func walletProfileChecklist(_ readiness: HostedWalletProvisioningReadiness) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Profile checklist")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(readiness.profileFieldStatuses) { field in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: field.isComplete ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(field.isComplete ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(field.title)
                            .font(.caption.weight(.semibold))
                        if !field.isComplete, let hint = field.hint {
                            Text(hint)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    private func hostedWalletSetupAccent(for state: HostedWalletSetupState) -> Color {
        switch state {
        case .profileIncomplete:
            return .orange
        case .providerActivationPending:
            return .blue
        case .setupRequired:
            return .indigo
        case .active:
            return .green
        }
    }

    private func hostedWalletSetupBackground(for state: HostedWalletSetupState) -> Color {
        switch state {
        case .profileIncomplete:
            return Color.orange.opacity(0.12)
        case .providerActivationPending:
            return Color.blue.opacity(0.10)
        case .setupRequired:
            return Color.indigo.opacity(0.10)
        case .active:
            return Color.green.opacity(0.10)
        }
    }

    private func hostedWalletSetupIcon(for state: HostedWalletSetupState) -> String {
        switch state {
        case .profileIncomplete:
            return "person.crop.circle.badge.exclamationmark"
        case .providerActivationPending:
            return "clock.badge.exclamationmark.fill"
        case .setupRequired:
            return "bolt.horizontal.circle.fill"
        case .active:
            return "checkmark.seal.fill"
        }
    }

    private enum WalletHomeBannerTone {
        case success
        case error
        case info

        var icon: String {
            switch self {
            case .success: return "checkmark.seal.fill"
            case .error: return "xmark.octagon.fill"
            case .info: return "info.circle.fill"
            }
        }

        var accent: Color {
            switch self {
            case .success: return .mint
            case .error: return .orange
            case .info: return .blue
            }
        }

        var background: Color {
            switch self {
            case .success: return Color.mint.opacity(0.12)
            case .error: return Color.orange.opacity(0.12)
            case .info: return Color.blue.opacity(0.10)
            }
        }
    }

    @ViewBuilder
    private func walletHomeBanner(tone: WalletHomeBannerTone, message: String) -> some View {
        CardContainer(background: tone.background) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: tone.icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tone.accent)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var localCurrencySnapshotCard: some View {
        CardContainer(background: Color.green.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Currency Snapshot")
                            .font(.headline)
                            .foregroundStyle(Color.green)
                        Text("Based on your current USD balance")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "dollarsign.arrow.circlepath")
                        .foregroundStyle(.blue)
                }

                Text("$\(formattedSnapshotAmount(viewModel.usdEquivalent)) USD")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Equivalent Currency")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showSnapshotCountryDropdown.toggle()
                            if !showSnapshotCountryDropdown {
                                snapshotCountrySearchQuery = ""
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "globe.europe.africa.fill")
                                .foregroundStyle(.blue)
                            Text("\(viewModel.preferredCountry) (\(viewModel.preferredCurrencyCode))")
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: showSnapshotCountryDropdown ? "chevron.up" : "chevron.down")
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

                    if showSnapshotCountryDropdown {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search country", text: $snapshotCountrySearchQuery)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )

                        if filteredSnapshotCountries.isEmpty {
                            Text("No matching countries found.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(filteredSnapshotCountries, id: \.self) { country in
                                        Button {
                                            Task { await viewModel.selectSnapshotCountry(country) }
                                            snapshotCountrySearchQuery = ""
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                showSnapshotCountryDropdown = false
                                            }
                                        } label: {
                                            HStack {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(country)
                                                        .font(.subheadline)
                                                        .foregroundStyle(.primary)
                                                    Text(viewModel.snapshotCurrencyCode(for: country))
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                if country == viewModel.preferredCountry {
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
                            .frame(maxHeight: 240)
                        }
                    }
                }

                Group {
                    if viewModel.isLocalEquivalentLoading {
                        Text("Updating \(viewModel.preferredCurrencyCode) estimate...")
                            .foregroundStyle(.secondary)
                    } else if viewModel.preferredCurrencyCode.uppercased() == "USD" {
                        Text("USD only view for \(viewModel.preferredCountry).")
                            .foregroundStyle(.secondary)
                    } else if let localAmount = viewModel.localEquivalentAmount {
                        Text("\(viewModel.preferredCurrencySymbol)\(formattedSnapshotAmount(localAmount)) \(viewModel.preferredCurrencyCode)")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                    } else {
                        Text("Local equivalent unavailable")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.footnote)

                if viewModel.preferredCurrencyCode.uppercased() != "USD",
                   let rate = viewModel.localEquivalentRate {
                    Text("1 USD ≈ \(String(format: "%.4f", rate)) \(viewModel.preferredCurrencyCode)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let asOf = viewModel.localEquivalentAsOf {
                    Text("As of \(snapshotAsOfFormatter.string(from: asOf))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var agentEnrollmentCard: some View {
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text("Agent tools")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    agentEnrollmentStatusPill
                }

                Text(agentEnrollmentSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    if canAttemptAgentEnrollment || isAgentEnrollmentActive {
                        Button(isAgentEnrollmentActive ? "Already enrolled" : "Enroll as agent") {
                            guard canAttemptAgentEnrollment else { return }
                            if user.role.isStaff {
                                beginAgentEnrollment(using: .stripeCard)
                            } else {
                                showAgentPaymentMethodChoice = true
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canAttemptAgentEnrollment || viewModel.isSubmittingFunding)
                    }

                    if hasAgentPortalAccess {
                        Button {
                            showAgentPortal = true
                        } label: {
                            Text("Agent workspace")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            showAgentCashOut = true
                        } label: {
                            Text("Cash desk")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.orange.opacity(0.12))
            )
        }
    }

    private func beginAgentEnrollment(using fundingPreference: AgentAuthorizationFundingPreference) {
        Task {
            await viewModel.authorizeAgent(fundingPreference: fundingPreference)
            if viewModel.errorMessage == nil {
                hasAgentEnrollmentOverride = true
                await viewModel.refresh(uid: user.uid)
            }
        }
    }

    private var isAgentEnrollmentActive: Bool {
        user.role == .agent || hasAgentEnrollmentOverride
    }

    private var hasAgentPortalAccess: Bool {
        user.role.canAccessAgentPortal || hasAgentEnrollmentOverride
    }

    private var canAttemptAgentEnrollment: Bool {
        guard !hasAgentPortalAccess else { return false }
        switch user.role {
        case .user, .volunteer:
            return true
        default:
            return false
        }
    }

    private var agentEnrollmentSubtitle: String {
        if user.role.isStaff {
            return "Staff accounts already have access. No extra enrollment is needed."
        }
        if isAgentEnrollmentActive {
            return "Your agent workspace is ready for customer collection, cash desk service, earnings, and desk deposits."
        }
        if canAttemptAgentEnrollment {
            return "Enroll to unlock the agent workspace and cash desk tools."
        }
        return "Enrollment is available for standard user accounts."
    }

    private var agentEnrollmentStatusPill: some View {
        let label = user.role.isStaff ? "Staff Included" : (isAgentEnrollmentActive ? "Enrolled" : "Not enrolled")
        let icon = user.role.isStaff
            ? "checkmark.shield.fill"
            : (isAgentEnrollmentActive ? "checkmark.seal.fill" : "info.circle.fill")
        return HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(hasAgentPortalAccess ? Color.green : Color.secondary)
        .background(
            Capsule(style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .accessibilityLabel(Text("Agent access status: \(label)"))
    }

    @ViewBuilder
    private var recentTransactionsCard: some View {
        CardContainer(background: Color.teal.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent activity")
                        .font(.headline)
                        .foregroundStyle(.teal)
                    Spacer()
                    NavigationLink {
                        WalletTransactionHistoryView(user: user)
                    } label: {
                        Text("View all")
                            .font(.caption.weight(.semibold))
                    }
                }

                if viewModel.isLoading && viewModel.transactions.isEmpty {
                    ProgressView("Loading activity...")
                } else if viewModel.transactions.isEmpty {
                    Text("No transactions yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.transactions.prefix(10)) { tx in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                CountryFlagBadge(country: tx.recipientCountry, size: 40)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(tx.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if let name = tx.recipientName?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !name.isEmpty {
                                        Text(name)
                                            .font(.caption.weight(.semibold))
                                    }
                                    CountryFlagNameChip(country: tx.recipientCountry)
                                    Text(activityDescriptorText(tx))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 6) {
                                    activityStatusBadge(for: tx)
                                    Text(formattedAmount(tx.amount))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tx.amount >= 0 ? .green : .red)
                                }
                            }
                            if let note = tx.note, !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if tx.isReturnedStatus {
                                Label("This send did not complete. The collection from your funding method was released or refunded.", systemImage: "arrow.uturn.backward.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }

                    if hasReturnedRecentTransactions {
                        Label(
                            WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                                "If a send is not approved, the pending collection is released or refunded automatically." :
                                "If a transfer is not approved, the held amount returns to the balance automatically.",
                            systemImage: "info.circle.fill"
                        )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var beneficiaryManagerSheet: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        CardContainer(background: Color(.secondarySystemGroupedBackground)) {
                            VStack(alignment: .leading, spacing: 14) {
                                Label("Saved recipients", systemImage: "person.2.circle.fill")
                                    .font(.headline)
                                    .foregroundStyle(.primary)

                                Text("Manage saved mobile-money and bank recipients. App-member recipients come from recent transfers; their payout details are managed by that member.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 10) {
                                    beneficiaryMetricTile(value: "\(managedRecipientCount)", label: "Saved")
                                    beneficiaryMetricTile(value: "\(filteredManagedRecipientCount)", label: "Showing")
                                    beneficiaryMetricTile(value: "\(uniqueBeneficiaryRoutes)", label: "Routes")
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.35)) {
                                            proxy.scrollTo(BeneficiarySectionAnchor.list, anchor: .top)
                                        }
                                    } label: {
                                        Label("Jump to list", systemImage: "list.bullet")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.blue)

                                    Button {
                                        beneficiarySearchQuery = ""
                                    } label: {
                                        Label("Clear", systemImage: "xmark.circle.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(beneficiarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }

                                if let status = viewModel.statusMessage, !status.isEmpty {
                                    Text(status)
                                        .font(.footnote)
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .id(BeneficiarySectionAnchor.dashboard)

                        Text("Your list")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .id(BeneficiarySectionAnchor.list)

                        if filteredBeneficiaries.isEmpty && filteredAppUserRecipients.isEmpty {
                            beneficiaryEmptyStateCard
                        } else {
                            VStack(alignment: .leading, spacing: 18) {
                                if !filteredBeneficiaries.isEmpty {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text("Saved payout recipients")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        LazyVStack(spacing: 12) {
                                            ForEach(filteredBeneficiaries) { beneficiary in
                                                beneficiaryRecipientCard(beneficiary: beneficiary)
                                            }
                                        }
                                    }
                                }

                                if !filteredAppUserRecipients.isEmpty {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text("App members")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        LazyVStack(spacing: 12) {
                                            ForEach(filteredAppUserRecipients) { recipient in
                                                appUserRecipientCard(recipient)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .searchable(
                    text: $beneficiarySearchQuery,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search name, country, phone, bank, or network"
                )
            }
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.45)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Recipients")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        beneficiarySearchQuery = ""
                        beneficiaryToDelete = nil
                        appUserRecipientToRemove = nil
                        showBeneficiaryManager = false
                    }
                }
            }
            .alert(
                "Remove saved recipient?",
                isPresented: Binding(
                    get: { beneficiaryToDelete != nil },
                    set: { if !$0 { beneficiaryToDelete = nil } }
                )
            ) {
                Button("Cancel", role: .cancel) {
                    beneficiaryToDelete = nil
                }
                Button("Remove", role: .destructive) {
                    guard let beneficiary = beneficiaryToDelete else { return }
                    Task {
                        await viewModel.deleteBeneficiary(beneficiary)
                        await MainActor.run {
                            beneficiaryToDelete = nil
                        }
                    }
                }
            } message: {
                if let beneficiary = beneficiaryToDelete {
                    Text(beneficiaryDeleteConfirmationMessage(beneficiary))
                }
            }
            .alert(
                "Remove app member from this list?",
                isPresented: Binding(
                    get: { appUserRecipientToRemove != nil },
                    set: { if !$0 { appUserRecipientToRemove = nil } }
                )
            ) {
                Button("Cancel", role: .cancel) {
                    appUserRecipientToRemove = nil
                }
                Button("Remove", role: .destructive) {
                    if let recipient = appUserRecipientToRemove {
                        hiddenAppUserRecipientIds.insert(recipient.id)
                    }
                    appUserRecipientToRemove = nil
                }
            } message: {
                if let recipient = appUserRecipientToRemove {
                    Text("\(recipient.name) will be removed from this recent app-member list. Past transfers and the member account are not changed.")
                }
            }
            .sheet(isPresented: Binding(
                get: { beneficiaryToEdit != nil },
                set: { if !$0 { beneficiaryToEdit = nil } }
            )) {
                if let beneficiary = beneficiaryToEdit {
                    if isBankBeneficiary(beneficiary) {
                        HomeBankBeneficiaryEditorSheet(
                            beneficiary: beneficiary,
                            supportedCountries: MobileMoneyCountryProfile.bankRecipientCountries,
                            onCancel: { beneficiaryToEdit = nil },
                            onSave: { name, country, bankName, institutionCode, accountNumber, providerChannel, recipientEmail, recipientAddress, institutionAddress in
                                let ok = await viewModel.updateBankBeneficiary(
                                    beneficiary,
                                    name: name,
                                    country: country,
                                    bankName: bankName,
                                    institutionCode: institutionCode,
                                    accountNumber: accountNumber,
                                    providerChannel: providerChannel,
                                    recipientEmail: recipientEmail,
                                    recipientAddress: recipientAddress,
                                    institutionAddress: institutionAddress
                                )
                                if ok {
                                    await MainActor.run { beneficiaryToEdit = nil }
                                }
                                return ok
                            }
                        )
                    } else {
                        HomeBeneficiaryEditorSheet(
                            beneficiary: beneficiary,
                            supportedCountries: viewModel.supportedCountries.isEmpty
                                ? MobileMoneyCountryProfile.africanCountries
                                : viewModel.supportedCountries,
                            onCancel: { beneficiaryToEdit = nil },
                            onSave: { name, country, network, phone in
                                let ok = await viewModel.updateBeneficiary(
                                    beneficiary,
                                    name: name,
                                    country: country,
                                    network: network,
                                    phone: phone
                                )
                                if ok {
                                    await MainActor.run { beneficiaryToEdit = nil }
                                }
                                return ok
                            }
                        )
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var beneficiaryEmptyStateCard: some View {
        CardContainer(background: Color(.tertiarySystemGroupedBackground)) {
            VStack(spacing: 14) {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.system(size: 44, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                Text(managedRecipientCount == 0 ? "No saved recipients yet" : "No matches")
                    .font(.headline)
                Text(
                    managedRecipientCount == 0 ?
                        "Mobile-money and bank recipients you save will appear here. App members appear after your first transfer to them." :
                        "Try a different name, country, phone number, bank, or network."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func beneficiaryRecipientCard(beneficiary: BeneficiaryRecord) -> some View {
        let name = beneficiaryDisplayName(beneficiary)
        let isBank = isBankBeneficiary(beneficiary)
        HStack(alignment: .top, spacing: 12) {
            CountryFlagBadge(country: beneficiary.country, size: 44)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(isBank ? beneficiaryBankRouteLabel(beneficiary) : "Mobile money")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(isBank ? Color.indigo : WalletDesign.mobileMoneyAccent)
                        .background(
                            Capsule(style: .continuous)
                                .fill((isBank ? Color.indigo : WalletDesign.mobileMoneyAccent).opacity(0.12))
                        )
                }

                let detail = beneficiaryDetailLine(beneficiary)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    if let country = beneficiary.country,
                       !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        CountryFlagNameChip(country: country)
                    }
                    if let status = beneficiary.verificationStatus?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !status.isEmpty {
                        Text(BeneficiaryRecord.isServerVerifiedStatus(status) ? "Verified" : "Needs verification")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(.secondary)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                    }
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 8) {
                Button {
                    beneficiaryToEdit = beneficiary
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    beneficiaryToDelete = beneficiary
                } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder((isBank ? Color.indigo : WalletDesign.mobileMoneyAccent).opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(beneficiary.country ?? "recipient")")
    }

    @ViewBuilder
    private func appUserRecipientCard(_ recipient: HomeAppUserRecipientSummary) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CountryFlagBadge(country: recipient.country, size: 44)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(recipient.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("App member")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.blue)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.blue.opacity(0.12))
                        )
                }

                Text(recipient.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let country = recipient.country,
                   !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    CountryFlagNameChip(country: country)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 8) {
                Button {
                    showBeneficiaryManager = false
                    // Let the beneficiary sheet finish dismissing before presenting the
                    // full-screen transfer flow; UIKit cannot safely present both at once.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        presentSendMoneyIfUnlocked()
                    }
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    appUserRecipientToRemove = recipient
                } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.blue.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(recipient.name), app member")
    }

    private func beneficiaryDisplayName(_ beneficiary: BeneficiaryRecord) -> String {
        let trimmed = (beneficiary.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Recipient" : trimmed
    }

    private func beneficiaryDetailLine(_ beneficiary: BeneficiaryRecord) -> String {
        if isBankBeneficiary(beneficiary) {
            let bankName = beneficiary.bankName?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? beneficiary.institutionName?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? beneficiary.network?.trimmingCharacters(in: .whitespacesAndNewlines)
            let accountLast4 = beneficiary.accountLast4?.trimmingCharacters(in: .whitespacesAndNewlines)
            let accountNumber = beneficiary.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
            let accountTail = accountLast4?.isEmpty == false ? accountLast4 : accountNumber.map { String($0.suffix(4)) }
            let account = accountTail.map { "Acct ••••\($0)" }
            return AppErrorMapper.neutralizingPartnerNames(
                [bankName, account, beneficiary.institutionCode?.trimmingCharacters(in: .whitespacesAndNewlines)]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
            )
        }

        return AppErrorMapper.neutralizingPartnerNames(
            [beneficiary.network, beneficiary.phone]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        )
    }

    private func beneficiaryBankRouteLabel(_ beneficiary: BeneficiaryRecord) -> String {
        return beneficiaryUsesSwiftBankRoute(beneficiary) ? "SWIFT bank" : "Bank account"
    }

    private func beneficiaryUsesSwiftBankRoute(_ beneficiary: BeneficiaryRecord) -> Bool {
        let channel = normalizedBeneficiaryRoute(beneficiary.providerChannel ?? beneficiary.afriexProviderChannel)
        guard channel == "SWIFT", isLocalBankCountry(beneficiary.country) else {
            return channel == "SWIFT"
        }
        return [
            beneficiary.swiftBic,
            beneficiary.recipientEmail,
            beneficiary.recipientAddress,
            beneficiary.institutionAddress
        ].contains { $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
    }

    private func isLocalBankCountry(_ country: String?) -> Bool {
        guard let regionCode = CountryDirectory.regionCode(forCountryName: country) else {
            return false
        }
        return MobileMoneyCountryProfile.bankInstitutionListCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0) == regionCode
        }
    }

    private func beneficiaryInitials(from name: String?) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "?" }
        let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
        if parts.count >= 2,
           let a = parts[0].first,
           let b = parts[1].first {
            return "\(a)\(b)".uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    private func beneficiaryDeleteConfirmationMessage(_ beneficiary: BeneficiaryRecord) -> String {
        let name = beneficiaryDisplayName(beneficiary)
        let detail = beneficiaryDetailLine(beneficiary)
        if detail.isEmpty {
            return "\(name) will be removed from your saved list. You can add them again later if recipient transfers return."
        }
        return "\(name) — \(detail)\n\nRemove from saved recipients? This does not undo completed transfers."
    }

    @ViewBuilder
    private func beneficiaryMetricTile(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.8)
                .lineLimit(1)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.blue.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.blue.opacity(0.22), lineWidth: 1)
        )
    }

    private var filteredBeneficiaries: [BeneficiaryRecord] {
        let query = beneficiarySearchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else { return viewModel.beneficiaries }

        return viewModel.beneficiaries.filter { beneficiary in
            beneficiarySearchText(beneficiary).contains(query)
        }
    }

    private var filteredAppUserRecipients: [HomeAppUserRecipientSummary] {
        let query = beneficiarySearchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else { return appUserRecipientSummaries }

        return appUserRecipientSummaries.filter { recipient in
            [recipient.name, recipient.detail, recipient.country ?? ""]
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    private var appUserRecipientSummaries: [HomeAppUserRecipientSummary] {
        var latestByUser: [String: WalletTransactionRecord] = [:]
        for transaction in viewModel.transactions {
            guard let recipientId = transaction.recipientUserId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !recipientId.isEmpty,
                  recipientId != user.uid,
                  !hiddenAppUserRecipientIds.contains(recipientId) else {
                continue
            }
            let txDate = transaction.createdAt ?? .distantPast
            let currentDate = latestByUser[recipientId]?.createdAt ?? .distantPast
            if txDate >= currentDate {
                latestByUser[recipientId] = transaction
            }
        }

        return latestByUser.map { recipientId, transaction in
            let name = transaction.recipientName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let country = transaction.recipientCountry?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detailParts = [
                country,
                transaction.createdAt.map { "Last sent \(Self.shortDateFormatter.string(from: $0))" }
            ]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            let detail = detailParts.isEmpty ? "Recent app-member transfer" : detailParts.joined(separator: " · ")
            return HomeAppUserRecipientSummary(
                id: recipientId,
                name: (name?.isEmpty == false ? name! : "App member"),
                detail: detail,
                country: country,
                lastTransferAt: transaction.createdAt
            )
        }
        .sorted { lhs, rhs in
            let l = lhs.lastTransferAt ?? .distantPast
            let r = rhs.lastTransferAt ?? .distantPast
            if l != r { return l > r }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private var managedRecipientCount: Int {
        viewModel.beneficiaries.count + appUserRecipientSummaries.count
    }

    private var filteredManagedRecipientCount: Int {
        filteredBeneficiaries.count + filteredAppUserRecipients.count
    }

    private var uniqueBeneficiaryRoutes: Int {
        var routes = Set<String>()
        for beneficiary in viewModel.beneficiaries {
            if isBankBeneficiary(beneficiary) {
                routes.insert(beneficiaryBankRouteLabel(beneficiary).lowercased())
            } else if let network = beneficiary.network?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !network.isEmpty {
                routes.insert("mobile:\(network.lowercased())")
            } else {
                routes.insert("mobile-money")
            }
        }
        if !appUserRecipientSummaries.isEmpty {
            routes.insert("app-user")
        }
        return routes.count
    }

    private func beneficiarySearchText(_ beneficiary: BeneficiaryRecord) -> String {
        [
            beneficiary.name,
            beneficiary.country,
            beneficiary.network,
            beneficiary.phone,
            beneficiary.bankName,
            beneficiary.institutionName,
            beneficiary.providerInstitutionName,
            beneficiary.institutionCode,
            beneficiary.providerInstitutionCode,
            beneficiary.accountNumber,
            beneficiary.accountLast4,
            beneficiary.type,
            beneficiary.providerChannel,
            beneficiary.afriexProviderChannel
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
        .lowercased()
    }

    private func isBankBeneficiary(_ beneficiary: BeneficiaryRecord) -> Bool {
        let normalizedType = normalizedBeneficiaryRoute(beneficiary.type)
        if normalizedType.contains("BANK") {
            return true
        }
        let normalizedChannel = normalizedBeneficiaryRoute(beneficiary.providerChannel ?? beneficiary.afriexProviderChannel)
        if normalizedChannel == "SWIFT" || normalizedChannel == "BANK_ACCOUNT" || normalizedChannel == "WIRE" {
            return true
        }
        let normalizedNetwork = normalizedBeneficiaryRoute(beneficiary.network)
        if normalizedNetwork == "BANK" || normalizedNetwork == "BANK_ACCOUNT" || normalizedNetwork == "SWIFT" || normalizedNetwork == "WIRE" {
            return true
        }
        let isExplicitMobileMoney =
            normalizedType.contains("MOBILE") ||
            normalizedType == "MOMO" ||
            normalizedChannel.contains("MOBILE") ||
            normalizedChannel == "MOMO" ||
            normalizedNetwork.contains("MOBILE") ||
            normalizedNetwork == "MOMO" ||
            beneficiary.mobileMoneyInstitutionCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if isExplicitMobileMoney {
            return false
        }
        return beneficiary.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            beneficiary.bankName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            beneficiary.institutionName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            beneficiary.swiftBic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            beneficiary.providerInstitutionCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            beneficiary.afriexInstitutionCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            beneficiary.institutionCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func normalizedBeneficiaryRoute(_ value: String?) -> String {
        (value ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")
    }

    @ViewBuilder
    private func walletHeroButton(title: String, icon: String, isFilled: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title)
                .fontWeight(.semibold)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .foregroundStyle(isFilled ? .black : .white)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isFilled ? Color.white : Color.white.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(isFilled ? 0 : 0.6), lineWidth: isFilled ? 0 : 1)
        )
    }

    @ViewBuilder
    private func walletActionRow(title: String, subtitle: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
    }

    private func sendMoneyPrimaryButton(subtitle: String) -> some View {
        Button {
            presentSendMoneyIfUnlocked()
        } label: {
            walletPrimaryActionRow(
                title: "Send money",
                subtitle: subtitle,
                icon: "arrow.left.arrow.right.circle.fill"
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint(
            isWalletUnlocked
                ? "Opens the Send Money flow."
                : "Unlock Transfers before opening the Send Money flow."
        )
    }

    @discardableResult
    private func refreshWalletUnlockState() -> Bool {
        let isUnlocked = walletSecurityService.hasValidUnlockSession(for: user.uid)
        isWalletUnlocked = isUnlocked
        if !isUnlocked {
            walletSecurityService.expireUnlockSession(for: user.uid)
        }
        return isUnlocked
    }

    private func presentSecurityGateIfNeeded() {
        guard !activeCallCoordinator.blocksWalletSecurityGate,
              activeFullScreenDestination != .sendMoney,
              activeFullScreenDestination != .securityGate,
              !refreshWalletUnlockState() else { return }
        activeFullScreenDestination = .securityGate
    }

    private func presentSendMoneyIfUnlocked() {
        guard !activeCallCoordinator.blocksWalletSecurityGate else { return }
        guard refreshWalletUnlockState() else {
            activeFullScreenDestination = .securityGate
            return
        }
        activeFullScreenDestination = .sendMoney
    }

    @ViewBuilder
    private func walletPrimaryActionRow(title: String, subtitle: String, icon: String) -> some View {
        let tintColors: [Color] = title.localizedCaseInsensitiveContains("send") ?
            [Color.yellow.opacity(0.92), Color.orange.opacity(0.82)] :
            [Color.green.opacity(0.90), Color.blue.opacity(0.70)]
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.black)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.62)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.black)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.black.opacity(0.72))
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.black.opacity(0.72))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: tintColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder
    private func walletUnavailableRow(title: String, subtitle: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(.orange)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder
    private func dashboardTile(title: String, subtitle: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(.blue)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.blue.opacity(0.14)))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var balanceText: String {
        guard viewModel.isProviderHostedWalletMode else {
            return "Awaiting Activation"
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        return formatter.string(from: NSNumber(value: viewModel.summary.balance))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", viewModel.summary.balance))"
    }

    private func formattedAmount(_ amount: Double) -> String {
        let sign = amount >= 0 ? "+" : "-"
        return "\(sign)\(String(format: "%.2f", abs(amount)))"
    }

    private var hasReturnedRecentTransactions: Bool {
        viewModel.transactions.prefix(10).contains { $0.isReturnedStatus }
    }

    private func activityDescriptorText(_ transaction: WalletTransactionRecord) -> String {
        var parts: [String] = [transaction.type.uppercased()]
        if let dateText = shortActivityTimestamp(transaction.createdAt) {
            parts.append(dateText)
        }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private func activityStatusBadge(for transaction: WalletTransactionRecord) -> some View {
        Text(transaction.normalizedPayoutStatusLabel)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(activityStatusForeground(for: transaction))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(activityStatusBackground(for: transaction))
            )
    }

    private func activityStatusForeground(for transaction: WalletTransactionRecord) -> Color {
        if transaction.isDeliveredStatus { return .green }
        if transaction.isReturnedStatus { return .orange }
        if transaction.isFailedStatus { return .red }
        if transaction.isPendingStatus { return .blue }
        return .secondary
    }

    private func activityStatusBackground(for transaction: WalletTransactionRecord) -> Color {
        if transaction.isDeliveredStatus { return Color.green.opacity(0.14) }
        if transaction.isReturnedStatus { return Color.orange.opacity(0.16) }
        if transaction.isFailedStatus { return Color.red.opacity(0.14) }
        if transaction.isPendingStatus { return Color.blue.opacity(0.12) }
        return Color(.tertiarySystemFill)
    }

    private func shortActivityTimestamp(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func formattedSnapshotAmount(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount))
            ?? String(format: "%.2f", amount)
    }

    private var snapshotAsOfFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMM dd, HH:mm"
        return formatter
    }

    private var filteredSnapshotCountries: [String] {
        let query = snapshotCountrySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.snapshotCountryOptions }
        return viewModel.snapshotCountryOptions.filter { country in
            country.localizedCaseInsensitiveContains(query) ||
            viewModel.snapshotCurrencyCode(for: country).localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredCalculatorFromCountries: [String] {
        let query = calculatorFromSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.supportedCountries }
        return viewModel.supportedCountries.filter { country in
            country.localizedCaseInsensitiveContains(query) ||
            viewModel.countryCodeLabel(country).localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredCalculatorToCountries: [String] {
        let query = calculatorToSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.supportedCountries }
        return viewModel.supportedCountries.filter { country in
            country.localizedCaseInsensitiveContains(query) ||
            viewModel.countryCodeLabel(country).localizedCaseInsensitiveContains(query)
        }
    }
}

private struct CustomerCashPickupCodeView: View {
    let user: AppSessionUser
    @StateObject private var viewModel: WalletOperationsViewModel

    init(user: AppSessionUser) {
        self.user = user
        _viewModel = StateObject(
            wrappedValue: WalletOperationsViewModel(
                initialTab: .mobileMoney,
                canLoadAgentPortalData: false
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
                    CardContainer(background: Color.orange.opacity(0.16)) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Cash pickup coming soon", systemImage: "clock.badge.exclamationmark.fill")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(WalletProductReleasePolicy.storedBalanceUnavailableDetail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    CardContainer {
                        VStack(alignment: .leading, spacing: 8) {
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
                                Label("Review transfer activity", systemImage: "clock.arrow.circlepath")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                } else {
                    CardContainer(background: Color.orange.opacity(0.16)) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Cash pickup code")
                                        .font(.headline)
                                    Text("Create a short-lived code from your live balance, then show it at a staffed cash desk to collect cash.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }

                            HStack(spacing: 10) {
                                cashPickupStepPill(number: "1", title: "Enter amount")
                                cashPickupStepPill(number: "2", title: "Get code")
                                cashPickupStepPill(number: "3", title: "Collect cash")
                            }
                        }
                    }

                    if let status = pickupStatusMessage {
                        CardContainer(background: Color.green.opacity(0.12)) {
                            Text(status)
                                .font(.footnote)
                        }
                    }
                    if let error = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !error.isEmpty {
                        CardContainer(background: Color.orange.opacity(0.12)) {
                            Text(error)
                                .font(.footnote)
                        }
                    }

                    CardContainer(background: Color.blue.opacity(0.9)) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Available balance")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.82))
                            Text(balanceText)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                            if let pendingDebitCents = viewModel.summary.pendingDebitCents,
                               pendingDebitCents > 0 {
                                Text("Pending hold: \(currencyText(Double(pendingDebitCents) / 100.0, currency: viewModel.summary.currency))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                    }

                    CardContainer {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Generate code")
                                .font(.headline)

                            TextField("Amount (\(viewModel.summary.currency))", text: $viewModel.agentAmountText)
                                .keyboardType(.decimalPad)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textFieldStyle(.roundedBorder)

                            if let feePreview = viewModel.currentAgentFeePreview {
                                Text("\(currencyText(feePreview.fee, currency: viewModel.summary.currency)) fee • \(currencyText(feePreview.totalDebit, currency: viewModel.summary.currency)) total hold")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }

                            Button("Generate code") {
                                Task { await viewModel.generateWithdrawalCode() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .disabled(!viewModel.canGenerateCode)

                            if let record = viewModel.generatedCodeRecord {
                                VStack(alignment: .leading, spacing: 8) {
                                    detailRow(label: "Code", value: record.code)
                                    detailRow(label: "Expires", value: expiryText(for: record.expiresAt))
                                    Text("Bring this code and your phone number to a staffed cash desk before it expires.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                            }
                        }
                    }

                    CardContainer(background: Color.orange.opacity(0.08)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Before you go")
                                .font(.headline)
                            Text("Codes are short-lived and reserve funds from your live balance until you collect cash or the code expires.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    CardContainer {
                        VStack(alignment: .leading, spacing: 8) {
                            NavigationLink {
                                WalletFundingStandaloneView(user: user, direction: .withdraw)
                            } label: {
                                Label("Withdraw to bank or mobile money", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.semibold))
                            }

                            NavigationLink {
                                WalletTransactionHistoryView(user: user)
                            } label: {
                                Label("Review activity", systemImage: "clock.arrow.circlepath")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Cash Pickup")
        .task {
            guard !WalletProductReleasePolicy.presentsAsPassThroughTransfers else { return }
            await viewModel.refresh(user: user)
        }
        .refreshable {
            guard !WalletProductReleasePolicy.presentsAsPassThroughTransfers else { return }
            await viewModel.refresh(user: user)
        }
        .onAppear {
            guard !WalletProductReleasePolicy.presentsAsPassThroughTransfers else { return }
            Task { await viewModel.refresh(user: user) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .walletFinancialStateDidChange)) { notification in
            guard !WalletProductReleasePolicy.presentsAsPassThroughTransfers else { return }
            guard let updatedUid = notification.userInfo?["uid"] as? String,
                  updatedUid == user.uid else { return }
            Task { await viewModel.refresh(user: user) }
        }
    }

    private var balanceText: String {
        currencyText(viewModel.summary.balance, currency: viewModel.summary.currency)
    }

    private var pickupStatusMessage: String? {
        guard let status = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !status.isEmpty else {
            return nil
        }
        return viewModel.generatedCodeRecord != nil ? status : nil
    }

    private func currencyText(_ amount: Double, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        return formatter.string(from: NSNumber(value: amount))
            ?? "\(currency) \(String(format: "%.2f", amount))"
    }

    @ViewBuilder
    private func detailRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            Text(value)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
    }

    private func expiryText(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    @ViewBuilder
    private func cashPickupStepPill(number: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(number)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.orange.opacity(0.14)))
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.72))
        )
    }
}

/// Owns a dedicated funding view model when opened outside wallet home (e.g. transfers).
struct WalletFundingStandaloneView: View {
    let user: AppSessionUser
    let direction: WalletFundingDirection
    @StateObject private var viewModel = GlobalWalletHomeViewModel()

    var body: some View {
        WalletFundingView(user: user, direction: direction, viewModel: viewModel)
    }
}

struct WalletFundingView: View {
    let user: AppSessionUser
    let direction: WalletFundingDirection
    @ObservedObject var viewModel: GlobalWalletHomeViewModel
    @State private var showMethodPicker = false
    @State private var methodSearchQuery = ""
    @State private var fundingTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
                    CardContainer(background: Color.orange.opacity(0.12)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(
                                direction == .deposit ? "No wallet deposits" : "No wallet withdrawals",
                                systemImage: "info.circle.fill"
                            )
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(WalletProductReleasePolicy.noHeldFundsDetail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    CardContainer {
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
                } else {
                    CardContainer(background: Color.green.opacity(0.12)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(direction == .deposit ? "Add Money" : "Withdraw")
                                .font(.headline)
                            Text(direction == .deposit ?
                                 "Fund with mobile money or a local bank where supported. SWIFT cannot deposit." :
                                 "Withdraw to mobile money, a local or SWIFT bank, or a card.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    CardContainer {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Amount (\(viewModel.summary.currency))")
                                .font(.subheadline.weight(.semibold))
                            TextField("0.00", text: $viewModel.fundingAmountText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: viewModel.fundingAmountText) { _, _ in
                                    viewModel.scheduleFundingQuotesIfNeeded(for: direction)
                                }

                            if direction == .deposit, viewModel.isDepositLocalFundingQuoteLoading || viewModel.isMobileMoneyFundingQuoteLoading {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Fetching quote...")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if let quote = viewModel.activeMobileMoneyFundingQuote(for: direction) {
                                Text("Local estimate: \(quote.targetCurrency) \(String(format: "%.2f", quote.recipientAmount))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let quote = viewModel.activeDepositLocalFundingQuote() {
                                Text("Local estimate: \(quote.targetCurrency) \(String(format: "%.2f", quote.recipientAmount))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Text("Payment method")
                                .font(.subheadline.weight(.semibold))
                            Button {
                                showMethodPicker = true
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(viewModel.selectedFundingMethod.map { viewModel.methodLabel($0) } ?? "Select method")
                                            .font(.subheadline.weight(.semibold))
                                        if let method = viewModel.selectedFundingMethod {
                                            let hint = direction == .deposit ?
                                                viewModel.depositReadinessHint(for: method) :
                                                viewModel.withdrawReadinessHint(for: method)
                                            if let hint, !hint.isEmpty {
                                                Text(hint)
                                                    .font(.caption2)
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.down")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            NavigationLink {
                                PaymentMethodsView(user: user)
                            } label: {
                                Label("Manage payment methods", systemImage: "creditcard")
                                    .font(.footnote.weight(.semibold))
                            }

                            Button {
                                fundingTask?.cancel()
                                fundingTask = Task {
                                    await viewModel.submitFunding(direction)
                                }
                            } label: {
                                Group {
                                    if viewModel.isSubmittingFunding {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Text(direction == .deposit ? "Add Money" : "Withdraw")
                                            .font(.headline)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(direction == .deposit ? .green : .orange)
                            .disabled(viewModel.isSubmittingFunding || viewModel.fundingSubmitBlocker(for: direction) != nil)

                            if let blocker = viewModel.fundingSubmitBlocker(for: direction) {
                                Text(blocker)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }

                    if direction == .deposit {
                        NavigationLink {
                            WalletOperationsView(
                                user: user,
                                initialTab: .mobileMoney,
                                initialMobileMoneyFlow: .cashIn,
                                allowAgentPortalAccess: user.role.canAccessAgentPortal
                            )
                        } label: {
                            Label("Mobile money cash-in (quick)", systemImage: "iphone.gen3.radiowaves.left.and.right")
                                .font(.footnote.weight(.semibold))
                        }
                    }

                    if let status = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
                        CardContainer(background: Color.green.opacity(0.14)) {
                            Text(status)
                                .font(.footnote)
                        }
                    }

                    if let error = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !error.isEmpty {
                        CardContainer(background: Color.orange.opacity(0.12)) {
                            Text(error)
                                .font(.footnote)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(direction == .deposit ? "Add Money" : "Withdraw")
        .task {
            guard !WalletProductReleasePolicy.presentsAsPassThroughTransfers else { return }
            viewModel.prepareFunding(for: direction)
            await viewModel.refresh(uid: user.uid)
        }
        .onReceive(NotificationCenter.default.publisher(for: .walletFinancialStateDidChange)) { notification in
            guard !WalletProductReleasePolicy.presentsAsPassThroughTransfers else { return }
            guard let updatedUid = notification.userInfo?["uid"] as? String,
                  updatedUid == user.uid else { return }
            Task { await viewModel.refresh(uid: user.uid) }
        }
        .onDisappear {
            fundingTask?.cancel()
            fundingTask = nil
        }
        .sheet(isPresented: $showMethodPicker) {
            WalletFundingMethodPickerSheet(
                title: "Select method",
                methods: viewModel.fundingEligibleMethods(for: direction),
                selectedMethodId: $viewModel.selectedFundingMethodId,
                methodLabel: { viewModel.methodLabel($0) },
                methodIdProvider: { viewModel.methodIdentifier($0) },
                iconProvider: fundingMethodIcon,
                searchQuery: $methodSearchQuery,
                readinessHintProvider: { method in
                    direction == .deposit ?
                        viewModel.depositReadinessHint(for: method) :
                        viewModel.withdrawReadinessHint(for: method)
                }
            )
        }
    }

    private func fundingMethodIcon(_ method: PaymentMethodRecord) -> String {
        let type = (method.type ?? "").uppercased()
        if type.contains("MOBILE") { return "iphone.gen3.radiowaves.left.and.right" }
        if type.contains("BANK") { return "building.columns" }
        if type.contains("CARD") { return "creditcard" }
        return "wallet.pass"
    }
}

private struct WalletFundingMethodPickerSheet: View {
    let title: String
    let methods: [PaymentMethodRecord]
    @Binding var selectedMethodId: String
    let methodLabel: (PaymentMethodRecord) -> String
    let methodIdProvider: (PaymentMethodRecord) -> String
    let iconProvider: (PaymentMethodRecord) -> String
    @Binding var searchQuery: String
    /// Secondary caption under each method when non-empty (deposit or withdraw readiness).
    let readinessHintProvider: (PaymentMethodRecord) -> String?

    @Environment(\.dismiss) private var dismiss

    private var filtered: [PaymentMethodRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return methods }
        return methods.filter { method in
            methodLabel(method).lowercased().contains(query)
        }
    }

    private var mobile: [PaymentMethodRecord] {
        filtered.filter { ($0.type ?? "").uppercased().contains("MOBILE") }
    }

    private var cards: [PaymentMethodRecord] {
        filtered.filter { ($0.type ?? "").uppercased().contains("CARD") }
    }

    private var banks: [PaymentMethodRecord] {
        filtered.filter { ($0.type ?? "").uppercased().contains("BANK") }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search methods", text: $searchQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if filtered.isEmpty {
                    Section {
                        Text("No matching methods found.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    if !mobile.isEmpty {
                        Section("Mobile money") { methodRows(mobile) }
                    }
                    if !cards.isEmpty {
                        Section("Cards") { methodRows(cards) }
                    }
                    if !banks.isEmpty {
                        Section("Banks") { methodRows(banks) }
                    }
                    if mobile.isEmpty, cards.isEmpty, banks.isEmpty {
                        Section("Methods") { methodRows(filtered) }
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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func methodRows(_ sectionMethods: [PaymentMethodRecord]) -> some View {
        ForEach(sectionMethods) { method in
            let methodId = methodIdProvider(method)
            let hint = readinessHintProvider(method)
            Button {
                selectedMethodId = methodId
                dismiss()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: iconProvider(method))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(methodLabel(method))
                            .foregroundStyle(.primary)
                            .font(.subheadline)
                            .multilineTextAlignment(.leading)
                        if let hint, !hint.isEmpty {
                            Text(hint)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                    if methodId == selectedMethodId {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
            .disabled(methodId.isEmpty)
        }
    }
}

private struct CardContainer<Content: View>: View {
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

private struct HomeBeneficiaryEditorSheet: View {
    let beneficiary: BeneficiaryRecord
    let supportedCountries: [String]
    let onCancel: () -> Void
    let onSave: (String, String, String, String) async -> Bool

    @State private var fullName: String
    @State private var country: String
    @State private var network: String
    @State private var phone: String
    @State private var isSaving = false
    @State private var localError: String?

    init(
        beneficiary: BeneficiaryRecord,
        supportedCountries: [String],
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, String, String, String) async -> Bool
    ) {
        self.beneficiary = beneficiary
        self.supportedCountries = supportedCountries
        self.onCancel = onCancel
        self.onSave = onSave
        let profileCountry = beneficiary.country ?? MobileMoneyCountryProfile.preferredLiveCorridorCountry
        _fullName = State(initialValue: beneficiary.name ?? "")
        _country = State(initialValue: profileCountry)
        _network = State(initialValue: beneficiary.network
            ?? MobileMoneyCountryProfile.profile(for: profileCountry)?.networks.first
            ?? "MTN")
        let dial = MobileMoneyCountryProfile.profile(for: profileCountry)?.dialCode ?? "+256"
        let digits = (beneficiary.phone ?? "").filter(\.isNumber)
        let dialDigits = dial.filter(\.isNumber)
        let local = digits.hasPrefix(dialDigits) ? String(digits.dropFirst(dialDigits.count)) : digits
        _phone = State(initialValue: local)
    }

    private var availableCountries: [String] {
        supportedCountries.isEmpty ? MobileMoneyCountryProfile.africanCountries : supportedCountries
    }

    private var profile: MobileMoneyCountryProfile {
        MobileMoneyCountryProfile.profile(for: country)
            ?? MobileMoneyCountryProfile.africanDefaults[0]
    }

    private var canSave: Bool {
        !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !country.isEmpty &&
            !network.isEmpty &&
            phone.filter(\.isNumber).count >= 7 &&
            !isSaving
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        CountryFlagBadge(country: country, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Recipient" : fullName)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                            CountryFlagNameChip(country: country)
                            if !network.isEmpty {
                                Text(network)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(WalletDesign.mobileMoneyAccent.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(WalletDesign.mobileMoneyAccent.opacity(0.30), lineWidth: 1)
                    )

                    if let localError, !localError.isEmpty {
                        Label(localError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.red.opacity(0.10))
                            )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Full name")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("Full name", text: $fullName)
                            .textInputAutocapitalization(.words)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                    }

                    CountrySelectionField(
                        title: "Country",
                        selection: $country,
                        options: availableCountries,
                        searchPrompt: "Search mobile money countries"
                    )
                    .onChange(of: country) { _, selected in
                        network = MobileMoneyCountryProfile.profile(for: selected)?.networks.first ?? network
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Network")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(profile.networks, id: \.self) { item in
                                    Button {
                                        network = item
                                    } label: {
                                        Text(item)
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                Capsule()
                                                    .fill(network == item ? WalletDesign.mobileMoneyAccent.opacity(0.18) : Color(.secondarySystemGroupedBackground))
                                            )
                                            .foregroundStyle(network == item ? WalletDesign.mobileMoneyAccent : .primary)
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
                            Text(profile.dialCode)
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                            TextField("Local number", text: $phone)
                                .keyboardType(.phonePad)
                                .onChange(of: phone) { _, newValue in
                                    let digits = newValue.filter(\.isNumber)
                                    if digits != newValue {
                                        phone = digits
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                        }
                        Text("Enter the local number without country code.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Edit recipient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            isSaving = true
                            localError = nil
                            let e164 = MobileMoneyCountryProfile.e164Phone(
                                phone: phone,
                                dialCode: profile.dialCode
                            )
                            let ok = await onSave(fullName, country, network, e164)
                            if !ok {
                                localError = "Could not save changes."
                            }
                            isSaving = false
                        }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text("Save")
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}

private struct HomeBankBeneficiaryEditorSheet: View {
    private enum AddressLookupTarget: String, Identifiable {
        case recipient
        case institution

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recipient: return "Find recipient address"
            case .institution: return "Find bank official address"
            }
        }
    }

    let beneficiary: BeneficiaryRecord
    let supportedCountries: [String]
    let onCancel: () -> Void
    let onSave: (String, String, String, String?, String, String?, String?, String?, String?) async -> Bool

    @State private var fullName: String
    @State private var country: String
    @State private var bankName: String
    @State private var institutionCode: String
    @State private var accountNumber: String
    @State private var providerChannel: String
    @State private var recipientEmail: String
    @State private var recipientAddress: String
    @State private var institutionAddress: String
    @State private var isSaving = false
    @State private var localError: String?
    @State private var addressLookupTarget: AddressLookupTarget?

    init(
        beneficiary: BeneficiaryRecord,
        supportedCountries: [String],
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, String, String, String?, String, String?, String?, String?, String?) async -> Bool
    ) {
        self.beneficiary = beneficiary
        self.supportedCountries = supportedCountries
        self.onCancel = onCancel
        self.onSave = onSave

        let cleanChannel = Self.normalizedChannel(
            beneficiary.providerChannel ?? beneficiary.afriexProviderChannel
        )
        _fullName = State(initialValue: beneficiary.name ?? "")
        _country = State(initialValue: beneficiary.country ?? CountryDirectory.defaultSupportedBankCountry)
        _bankName = State(initialValue: beneficiary.bankName ?? beneficiary.institutionName ?? beneficiary.network ?? "")
        _institutionCode = State(initialValue: beneficiary.institutionCode ?? beneficiary.providerInstitutionCode ?? beneficiary.afriexInstitutionCode ?? beneficiary.swiftBic ?? "")
        _accountNumber = State(initialValue: beneficiary.accountNumber ?? "")
        _providerChannel = State(initialValue: cleanChannel == "SWIFT" ? "SWIFT" : "BANK_ACCOUNT")
        _recipientEmail = State(initialValue: beneficiary.recipientEmail ?? "")
        _recipientAddress = State(initialValue: beneficiary.recipientAddress ?? "")
        _institutionAddress = State(initialValue: beneficiary.institutionAddress ?? "")
    }

    private var availableCountries: [String] {
        supportedCountries.isEmpty ? MobileMoneyCountryProfile.bankRecipientCountries : supportedCountries
    }

    private var isSwift: Bool {
        providerChannel == "SWIFT"
    }

    private var isUSRoutingBankRoute: Bool {
        !isSwift && CountryDirectory.regionCode(forCountryName: country)?.uppercased() == "US"
    }

    private var cleanName: String {
        fullName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanBankName: String {
        bankName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanInstitutionCode: String {
        institutionCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private var cleanAccountNumber: String {
        accountNumber
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isWhitespace && $0 != "-" }
    }

    private var cleanEmail: String {
        recipientEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanAddress: String {
        recipientAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanInstitutionAddress: String {
        institutionAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        guard !isSaving,
              !cleanName.isEmpty,
              !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (!cleanBankName.isEmpty || !cleanInstitutionCode.isEmpty),
              !cleanAccountNumber.isEmpty else {
            return false
        }
        guard isSwift else { return true }
        return cleanInstitutionCode.count >= 8 &&
            cleanEmail.contains("@") &&
            !cleanAddress.isEmpty &&
            !cleanInstitutionAddress.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        CountryFlagBadge(country: country, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cleanName.isEmpty ? "Bank recipient" : cleanName)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                            CountryFlagNameChip(country: country)
                            Text(isSwift ? "International SWIFT bank payout" : "Local bank payout")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.indigo.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.indigo.opacity(0.28), lineWidth: 1)
                    )

                    if let localError, !localError.isEmpty {
                        Label(localError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.red.opacity(0.10))
                            )
                    }

                    Picker("Bank route", selection: $providerChannel) {
                        Text("Local bank").tag("BANK_ACCOUNT")
                        Text("SWIFT").tag("SWIFT")
                    }
                    .pickerStyle(.segmented)

                    CountrySelectionField(
                        title: "Country",
                        selection: $country,
                        options: availableCountries,
                        searchPrompt: "Search bank payout countries"
                    )

                    bankTextField(title: "Recipient full name", placeholder: "Full name", text: $fullName)
                    bankTextField(title: "Bank name", placeholder: "Bank or institution", text: $bankName)
                    bankTextField(
                        title: isUSRoutingBankRoute ? "Routing number" : (isSwift ? "SWIFT/BIC code" : "Institution code"),
                        placeholder: isUSRoutingBankRoute ? "Example: 021000021" : (isSwift ? "Example: CITIUS33" : "Institution code if required"),
                        text: $institutionCode
                    )
                    .textInputAutocapitalization(.characters)
                    bankTextField(title: isSwift ? "Account number / IBAN" : "Account number", placeholder: "Account number", text: $accountNumber)
                        .textInputAutocapitalization(.characters)

                    if isSwift {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Required for SWIFT payouts", systemImage: "globe.americas.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.indigo)
                            bankTextField(title: "Recipient email", placeholder: "name@example.com", text: $recipientEmail)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                            bankTextField(title: "Recipient address", placeholder: "Street, city, country", text: $recipientAddress)
                            addressLookupButton(for: .recipient)
                            bankTextField(title: "Bank official address", placeholder: "Official mailing address from the bank website", text: $institutionAddress)
                            addressLookupButton(for: .institution)
                            Text("Use the bank's published head-office or official mailing address, not a recipient branch address.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Label("SoftSolutions creates the required invoice automatically after submission and emails it to your account.", systemImage: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.indigo.opacity(0.08))
                        )
                    } else if isUSRoutingBankRoute {
                        VStack(alignment: .leading, spacing: 10) {
                            bankTextField(title: "Recipient address (optional)", placeholder: "Street, city, state, ZIP", text: $recipientAddress)
                            addressLookupButton(for: .recipient)
                            Text("This saves the recipient address only. A U.S. routing-number recipient does not need a bank branch address.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.indigo.opacity(0.08))
                        )
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Edit bank recipient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            isSaving = true
                            localError = nil
                            let ok = await onSave(
                                cleanName,
                                country,
                                cleanBankName,
                                cleanInstitutionCode.isEmpty ? nil : cleanInstitutionCode,
                                cleanAccountNumber,
                                providerChannel,
                                isSwift ? cleanEmail : nil,
                                (isSwift || isUSRoutingBankRoute) ? cleanAddress : nil,
                                isSwift ? cleanInstitutionAddress : nil
                            )
                            if !ok {
                                localError = "Could not save changes."
                            }
                            isSaving = false
                        }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text("Save")
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .sheet(item: $addressLookupTarget) { target in
                WalletAddressLookupSheet(
                    title: target.title,
                    country: country,
                    initialQuery: addressLookupQuery(for: target)
                ) { selectedAddress in
                    switch target {
                    case .recipient:
                        recipientAddress = selectedAddress
                    case .institution:
                        institutionAddress = selectedAddress
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func addressLookupButton(for target: AddressLookupTarget) -> some View {
        Button {
            addressLookupTarget = target
        } label: {
            Label("Find address", systemImage: "magnifyingglass")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.teal)
    }

    private func addressLookupQuery(for target: AddressLookupTarget) -> String {
        switch target {
        case .recipient:
            return cleanAddress.isEmpty ? country : "\(cleanAddress), \(country)"
        case .institution:
            let value = cleanInstitutionAddress.isEmpty ? cleanBankName : cleanInstitutionAddress
            return value.isEmpty ? country : "\(value), \(country)"
        }
    }

    @ViewBuilder
    private func bankTextField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
        }
    }

    private static func normalizedChannel(_ value: String?) -> String {
        (value ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")
    }
}











































