import SwiftUI

struct GlobalWalletHomeView: View {
    private enum BeneficiarySectionAnchor {
        static let dashboard = "beneficiary_dashboard"
        static let list = "beneficiary_list"
    }

    let user: AppSessionUser
    @StateObject private var viewModel = GlobalWalletHomeViewModel()
    @State private var showBeneficiaryManager = false
    @State private var beneficiaryToDelete: BeneficiaryRecord?
    @State private var beneficiarySearchQuery = ""
    @State private var showSnapshotCountryDropdown = false
    @State private var snapshotCountrySearchQuery = ""
    @State private var showCalculatorFromDropdown = false
    @State private var showCalculatorToDropdown = false
    @State private var calculatorFromSearchQuery = ""
    @State private var calculatorToSearchQuery = ""
    @State private var showAgentPortal = false
    @State private var showAgentCashOut = false
    @State private var hasAgentEnrollmentOverride = false
    @State private var isCalculatorExpanded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                heroBalanceCard
                if let status = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !status.isEmpty {
                    walletHomeBanner(tone: .success, message: status)
                }
                if let error = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !error.isEmpty {
                    walletHomeBanner(tone: .error, message: error)
                }
                fxCalculatorSection
                localCurrencySnapshotCard
                dashboardHomeCard
                recentTransactionsCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("My Global Wallet")
        .safeAreaInset(edge: .top) {
            walletQuickActionsBar
        }
        .navigationDestination(isPresented: $showAgentPortal) {
            WalletOperationsView(user: user, initialTab: .agent)
        }
        .navigationDestination(isPresented: $showAgentCashOut) {
            AgentCashOutCodeView(user: user)
        }
        .onChange(of: showAgentPortal) { _, isPresented in
            guard isPresented else { return }
            if !isAgentEnrollmentActive {
                showAgentPortal = false
                viewModel.errorMessage = "Enroll as Agent first to access Agent Portal."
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
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .sheet(isPresented: $showBeneficiaryManager) {
            beneficiaryManagerSheet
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
        HStack(spacing: 10) {
            NavigationLink {
                WalletFundingView(direction: .deposit, viewModel: viewModel)
            } label: {
                Label("Deposit", systemImage: "arrow.down.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)

            NavigationLink {
                WalletFundingView(direction: .withdraw, viewModel: viewModel)
            } label: {
                Label("Withdraw", systemImage: "arrow.up.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            NavigationLink {
                WalletTransactView(user: user)
            } label: {
                Label("Send", systemImage: "paperplane.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(Color.yellow.opacity(0.92))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundStyle(Color.white.opacity(0.18)),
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
                            Text("Live wallet FX estimate")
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
                Text("Total Balance (\(viewModel.summary.currency))")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                Text(balanceText)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                if viewModel.pendingDepositCount > 0 {
                    Label("Pending deposits: \(viewModel.pendingDepositCount)", systemImage: "clock.badge.exclamationmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Card deposits run in your wallet’s currency and are usually quick. US ACH bank debits are USD-only and may take 1–3 business days.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.86))
                }

                HStack(spacing: 10) {
                    NavigationLink {
                        WalletFundingView(direction: .deposit, viewModel: viewModel)
                    } label: {
                        walletHeroButton(
                            title: "Deposit",
                            icon: "arrow.down.circle.fill",
                            isFilled: true
                        )
                    }

                    NavigationLink {
                        WalletFundingView(direction: .withdraw, viewModel: viewModel)
                    } label: {
                        walletHeroButton(
                            title: "Withdraw",
                            icon: "arrow.up.circle.fill",
                            isFilled: false
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var dashboardHomeCard: some View {
        CardContainer(background: Color.orange.opacity(0.10)) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Wallet Services")
                    .font(.headline)
                    .foregroundStyle(Color.orange)

                Text("Organizer-style wallet operations")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                NavigationLink {
                    WalletTransactView(user: user)
                } label: {
                    walletPrimaryActionRow(
                        title: "Send Money",
                        subtitle: "Transfer to app users or mobile money",
                        icon: "paperplane.fill"
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    WalletOperationsView(user: user, initialTab: .mobileMoney)
                } label: {
                    walletActionRow(
                        title: "Mobile Money",
                        subtitle: "Cash in / cash out operations",
                        icon: "iphone.gen3.radiowaves.left.and.right"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    if isAgentEnrollmentActive {
                        showAgentPortal = true
                    } else {
                        viewModel.errorMessage = "Enroll as Agent first to access Agent Portal."
                    }
                } label: {
                    walletActionRow(
                        title: "Agent Portal (Agent Only)",
                        subtitle: "Agent cash-in, payout completion, and earnings",
                        icon: "person.badge.shield.checkmark.fill"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showAgentCashOut = true
                } label: {
                    walletActionRow(
                        title: "Agent Cash-Out",
                        subtitle: "Generate a code to get cash from an agent",
                        icon: "qrcode.viewfinder"
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    walletActionRow(
                        title: "History",
                        subtitle: "View full wallet receipts",
                        icon: "clock.arrow.circlepath"
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    walletActionRow(
                        title: "Payment Methods",
                        subtitle: "Cards, banks, and mobile money methods",
                        icon: "creditcard.fill"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showBeneficiaryManager = true
                } label: {
                    walletActionRow(
                        title: "Beneficiaries",
                        subtitle: "Manage saved mobile money recipients",
                        icon: "person.2.fill"
                    )
                }
                .buttonStyle(.plain)

                agentEnrollmentCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    private enum WalletHomeBannerTone {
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

        var background: Color {
            switch self {
            case .success: return Color.mint.opacity(0.12)
            case .error: return Color.orange.opacity(0.12)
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
                        Text("Converted from USD ledger balance")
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
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text("Agent enrollment")
                    .font(.subheadline.weight(.bold))
                Spacer()
                agentEnrollmentStatusPill
            }

            Text(agentEnrollmentSubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button(isAgentEnrollmentActive ? "Already enrolled" : "Enroll as agent") {
                    guard canAttemptAgentEnrollment else { return }
                    Task {
                        await viewModel.authorizeAgent()
                        if viewModel.errorMessage == nil {
                            hasAgentEnrollmentOverride = true
                            await viewModel.refresh(uid: user.uid)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canAttemptAgentEnrollment || viewModel.isSubmittingFunding)

                if isAgentEnrollmentActive {
                    Button {
                        showAgentPortal = true
                    } label: {
                        Text("Agent portal")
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

    private var isAgentEnrollmentActive: Bool {
        user.role == .agent || hasAgentEnrollmentOverride
    }

    private var canAttemptAgentEnrollment: Bool {
        guard !isAgentEnrollmentActive else { return false }
        switch user.role {
        case .user, .volunteer:
            return true
        default:
            return false
        }
    }

    private var agentEnrollmentSubtitle: String {
        if isAgentEnrollmentActive {
            return "Enrolled. You can use Agent Portal for agent cash-in, payout completion, and earnings cash-out."
        }
        if canAttemptAgentEnrollment {
            return "Enroll to unlock agent workflows. A fee may apply (staff accounts are exempt)."
        }
        return "Enrollment is available for standard user accounts. Staff/admin accounts should not enroll from here."
    }

    @ViewBuilder
    private var agentEnrollmentStatusPill: some View {
        let label = isAgentEnrollmentActive ? "Enrolled" : "Not enrolled"
        let icon = isAgentEnrollmentActive ? "checkmark.seal.fill" : "info.circle.fill"
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isAgentEnrollmentActive ? Color.green : Color.secondary)
        .background(
            Capsule(style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .accessibilityLabel(Text("Agent enrollment status: \(label)"))
    }

    @ViewBuilder
    private var recentTransactionsCard: some View {
        CardContainer(background: Color.teal.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent Transactions")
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
                    ProgressView("Loading wallet...")
                } else if viewModel.transactions.isEmpty {
                    Text("No transactions yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.transactions.prefix(10)) { tx in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(tx.title)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(formattedAmount(tx.amount))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tx.amount >= 0 ? .green : .red)
                            }
                            Text("\(tx.type.uppercased()) • \(tx.normalizedPayoutStatusLabel)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let note = tx.note, !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let date = tx.createdAt {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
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

                                Text("People you send mobile money to. You can remove anyone you no longer pay—past transfers are not reversed.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 10) {
                                    beneficiaryMetricTile(value: "\(viewModel.beneficiaries.count)", label: "Saved")
                                    beneficiaryMetricTile(value: "\(filteredBeneficiaries.count)", label: "Showing")
                                    beneficiaryMetricTile(value: "\(uniqueBeneficiaryNetworks)", label: "Networks")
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

                                NavigationLink {
                                    WalletTransactView(user: user)
                                } label: {
                                    Label("Send money", systemImage: "paperplane.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)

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

                        if filteredBeneficiaries.isEmpty {
                            beneficiaryEmptyStateCard
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(filteredBeneficiaries) { beneficiary in
                                    beneficiaryRecipientCard(beneficiary: beneficiary)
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
                    prompt: "Search name, phone, or network"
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
                Text(viewModel.beneficiaries.isEmpty ? "No saved recipients yet" : "No matches")
                    .font(.headline)
                Text(
                    viewModel.beneficiaries.isEmpty ?
                        "When you send mobile money, you can save a recipient for next time." :
                        "Try a different name, phone number, or network."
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
        let subline = beneficiaryDetailLine(beneficiary)
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.22), Color.cyan.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 50, height: 50)
                Text(beneficiaryInitials(from: beneficiary.name))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.blue)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                if let country = beneficiary.country?.trimmingCharacters(in: .whitespacesAndNewlines), !country.isEmpty {
                    Text(country)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if !subline.isEmpty {
                    Text(subline)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let vs = beneficiary.verificationStatus?.trimmingCharacters(in: .whitespacesAndNewlines), !vs.isEmpty {
                    Label(vs, systemImage: "checkmark.shield.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.teal)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(role: .destructive) {
                beneficiaryToDelete = beneficiary
            } label: {
                Image(systemName: "trash.fill")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
            .tint(.red.opacity(0.9))
            .accessibilityLabel("Remove \(name)")
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .contextMenu {
            Button(role: .destructive) {
                beneficiaryToDelete = beneficiary
            } label: {
                Label("Remove recipient", systemImage: "trash")
            }
        }
    }

    private func beneficiaryDisplayName(_ beneficiary: BeneficiaryRecord) -> String {
        let trimmed = (beneficiary.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Recipient" : trimmed
    }

    private func beneficiaryDetailLine(_ beneficiary: BeneficiaryRecord) -> String {
        [beneficiary.network, beneficiary.phone]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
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
            return "\(name) will be removed from your saved list. You can add them again later from Send Money."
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
            let name = beneficiary.name?.lowercased() ?? ""
            let phone = beneficiary.phone?.lowercased() ?? ""
            let network = beneficiary.network?.lowercased() ?? ""
            return name.contains(query) || phone.contains(query) || network.contains(query)
        }
    }

    private var uniqueBeneficiaryNetworks: Int {
        Set(
            viewModel.beneficiaries.compactMap { beneficiary in
                beneficiary.network?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
            }
        ).count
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

    @ViewBuilder
    private func walletPrimaryActionRow(title: String, subtitle: String, icon: String) -> some View {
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
                        colors: [Color.yellow.opacity(0.92), Color.orange.opacity(0.82)],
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

private struct AgentCashOutCodeView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = WalletOperationsViewModel(initialTab: .agent)

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                CardContainer(background: Color.orange.opacity(0.16)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Agent Cash-Out")
                            .font(.headline)
                        Text("Generate a secure code to collect cash from an enrolled agent. Funds are reserved immediately and released if the code expires unused.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                CardContainer {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Amount")
                            .font(.headline)

                        TextField("Withdrawal Amount", text: $viewModel.agentAmountText)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)

                        if let fee = viewModel.currentAgentFeePreview {
                            Text("Fee: \(String(format: "%.2f", fee.fee)) (\(String(format: "%.3f", fee.rate * 100))%)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text("Total debit: \(String(format: "%.2f", fee.totalDebit))")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        Button("Generate Cash-Out Code") {
                            Task { await viewModel.generateWithdrawalCode() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!viewModel.canGenerateCode)

                        if let code = viewModel.generatedCodeRecord {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Generated Code")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(code.code)
                                    .font(.title3.monospacedDigit().weight(.bold))
                                Text("Expires: \(code.expiresAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 4)
                        }
                    }
                }

                if user.role == .agent {
                    CardContainer {
                        NavigationLink {
                            WalletOperationsView(user: user, initialTab: .agent)
                        } label: {
                            HStack {
                                Label("Open Agent Portal", systemImage: "person.badge.shield.checkmark.fill")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    CardContainer {
                        Text("Agent portal remains available only after agent enrollment.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                CardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        if viewModel.isLoading {
                            ProgressView("Loading...")
                        }
                        if viewModel.isWorking {
                            ProgressView("Processing...")
                        }
                        if let status = viewModel.statusMessage, !status.isEmpty {
                            Text(status)
                                .font(.subheadline)
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Agent Cash-Out")
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.clearError() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }
}

private struct WalletFundingView: View {
    let direction: WalletFundingDirection
    @ObservedObject var viewModel: GlobalWalletHomeViewModel
    @State private var methodSearchQuery = ""
    @State private var showMethodPickerSheet = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color.blue.opacity(0.06),
                    Color(.systemGroupedBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 14) {
                    CardContainer(background: .blue.opacity(0.92)) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(direction == .deposit ? "Deposit" : "Withdraw")
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(.white)
                                    Text(directionDescription)
                                        .font(.footnote)
                                        .foregroundStyle(.white.opacity(0.88))
                                }
                                Spacer()
                                Image(systemName: direction == .deposit ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.white.opacity(0.92))
                            }

                            HStack(spacing: 8) {
                                metricTile(value: "\(eligibleMethods.count)", label: "Methods")
                                metricTile(value: "\(viewModel.pendingDepositCount)", label: "Pending")
                                if direction == .withdraw {
                                    metricTile(value: balanceTextCompact, label: "Available")
                                }
                            }

                            NavigationLink {
                                WalletFundingView(direction: oppositeDirection, viewModel: viewModel)
                            } label: {
                                Label(
                                    oppositeDirection == .deposit ? "Switch to Deposit" : "Switch to Withdraw",
                                    systemImage: "arrow.left.arrow.right.circle.fill"
                                )
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            }
                        }
                    }

                    if let status = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !status.isEmpty {
                        fundingBanner(tone: .success, message: status)
                    }
                    if let error = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !error.isEmpty {
                        fundingBanner(tone: .error, message: error)
                    }

                    CardContainer {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Amount")
                                .font(.headline)

                            HStack(spacing: 10) {
                                Image(systemName: "banknote")
                                    .foregroundStyle(.blue)
                                TextField("0.00", text: $viewModel.fundingAmountText)
                                    .keyboardType(.decimalPad)
                                    .textInputAutocapitalization(.never)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )

                            if let method = viewModel.selectedFundingMethod,
                               (method.type ?? "").uppercased().contains("MOBILE") {
                                Text("Amount is in USD (Option A: single USD ledger).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if viewModel.isMobileMoneyFundingQuoteLoading {
                                    Text("Fetching FX estimate…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else if let quote = viewModel.mobileMoneyFundingQuote {
                                    Text(mobileMoneyFxCaption(direction: direction, quote: quote))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else if let method = viewModel.selectedFundingMethod {
                                let typeUpper = (method.type ?? "").uppercased()
                                if typeUpper.contains("CARD") {
                                    Text(stripeCardFundingCaption(direction: direction))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else if typeUpper.contains("BANK") {
                                    Text(stripeBankFundingCaption(direction: direction))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if direction == .withdraw {
                                Text("Withdrawals cannot exceed your available wallet balance.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Deposits post after provider or bank confirmation.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    CardContainer {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Payment method")
                                .font(.headline)

                            if eligibleMethods.isEmpty {
                                Text("No eligible methods available. Add one from Payment Methods.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    Button {
                                        methodSearchQuery = ""
                                        showMethodPickerSheet = true
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: selectedMethodIcon)
                                                .foregroundStyle(.blue)
                                            Text(selectedMethodLabel)
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Image(systemName: "chevron.right")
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
                                    if let method = viewModel.selectedFundingMethod,
                                       let hint = fundingReadinessHint(for: method) {
                                        Text(hint)
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                    }

                    if let selectedMethod = viewModel.selectedFundingMethod,
                       let type = selectedMethod.type?.uppercased(),
                       type.contains("MOBILE") {
                        CardContainer {
                            Text("Mobile money uses the linked network and phone number on the selected method.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            viewModel.prepareFunding(for: direction)
            methodSearchQuery = ""
            showMethodPickerSheet = false
            viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
        }
        .onChange(of: viewModel.fundingAmountText) { _, _ in
            viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
        }
        .onChange(of: viewModel.selectedFundingMethodId) { _, _ in
            viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
        }
        .navigationTitle(direction == .deposit ? "Deposit" : "Withdraw")
        .safeAreaInset(edge: .bottom) {
            CardContainer {
                Button {
                    Task { await viewModel.submitFunding(direction) }
                } label: {
                    if viewModel.isSubmittingFunding {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Text(direction == .deposit ? "Continue deposit" : "Continue withdrawal")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSubmittingFunding || eligibleMethods.isEmpty || viewModel.parsedFundingAmount <= 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background(.ultraThinMaterial)
        }
        .sheet(isPresented: $showMethodPickerSheet) {
            WalletFundingMethodPickerSheet(
                title: direction == .deposit ? "Deposit method" : "Withdrawal method",
                methods: eligibleMethods,
                selectedMethodId: $viewModel.selectedFundingMethodId,
                methodLabel: viewModel.methodLabel,
                methodIdProvider: viewModel.methodIdentifier,
                iconProvider: icon(for:),
                searchQuery: $methodSearchQuery,
                readinessHintProvider: { fundingReadinessHint(for: $0) }
            )
        }
    }

    private func fundingReadinessHint(for method: PaymentMethodRecord) -> String? {
        switch direction {
        case .deposit:
            return viewModel.depositReadinessHint(for: method)
        case .withdraw:
            return viewModel.withdrawReadinessHint(for: method)
        }
    }

    private func mobileMoneyFxCaption(direction: WalletFundingDirection, quote: WalletQuoteRecord) -> String {
        let amt = String(format: "%.2f", quote.recipientAmount)
        switch direction {
        case .deposit:
            return "Estimated collection (approve on phone): \(quote.targetCurrency) \(amt)"
        case .withdraw:
            return "Estimated payout: \(quote.targetCurrency) \(amt)"
        }
    }

    private func stripeCardFundingCaption(direction: WalletFundingDirection) -> String {
        let cc = viewModel.summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch direction {
        case .deposit:
            return "Card: Stripe charges in your wallet currency (\(cc)). Same amount credits your wallet; FX is only for mobile money (USD ledger ↔ local)."
        case .withdraw:
            return "Card: wallet debits in \(cc). Stripe Connect pays your linked card—settlement follows Stripe and your bank."
        }
    }

    private func stripeBankFundingCaption(direction: WalletFundingDirection) -> String {
        let cc = viewModel.summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch direction {
        case .deposit:
            return "Bank (ACH): debits settle in USD. Use USD wallet for ACH, or use a card for wallet currency \(cc)."
        case .withdraw:
            return "Bank: wallet debits in \(cc); Stripe Connect pays your linked bank account (US ACH path)."
        }
    }

    private var balanceTextCompact: String {
        let amount = viewModel.summary.balance
        return String(format: "%.2f", amount)
    }

    private var selectedMethodIcon: String {
        guard let method = viewModel.selectedFundingMethod else { return "creditcard" }
        return icon(for: method)
    }

    private func icon(for method: PaymentMethodRecord) -> String {
        let type = (method.type ?? "").uppercased()
        if type.contains("MOBILE") { return "iphone.gen3.radiowaves.left.and.right" }
        if type.contains("BANK") { return "building.columns.fill" }
        if type.contains("CARD") { return "creditcard.fill" }
        return "creditcard"
    }

    private enum FundingBannerTone {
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

        var background: Color {
            switch self {
            case .success: return Color.mint.opacity(0.12)
            case .error: return Color.orange.opacity(0.12)
            }
        }
    }

    @ViewBuilder
    private func fundingBanner(tone: FundingBannerTone, message: String) -> some View {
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
    private func metricTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.16))
        )
    }

    private var oppositeDirection: WalletFundingDirection {
        switch direction {
        case .deposit:
            return .withdraw
        case .withdraw:
            return .deposit
        }
    }

    private var eligibleMethods: [PaymentMethodRecord] {
        viewModel.fundingEligibleMethods(for: direction)
    }

    private var selectedMethodLabel: String {
        guard let selected = viewModel.selectedFundingMethod else {
            return "Select a payment method"
        }
        return viewModel.methodLabel(selected)
    }

    private var directionDescription: String {
        switch direction {
        case .deposit:
            return "Cards settle in your wallet currency (Visa, Mastercard, Amex, and other major networks). US bank links use ACH in USD; use mobile money where supported."
        case .withdraw:
            return "Withdraw to a payout-ready card or bank, or to verified mobile money. Supported brands follow Stripe in your region."
        }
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
