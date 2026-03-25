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
    private let walletSurfaceColor = Color(red: 0.95, green: 0.97, blue: 1.0)
    private let walletPrimaryTop = Color(red: 0.10, green: 0.33, blue: 0.84)
    private let walletPrimaryBottom = Color(red: 0.15, green: 0.46, blue: 0.95)
    private let walletAccentColor = Color(red: 0.16, green: 0.43, blue: 0.90)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroBalanceCard
                globalCalculatorCard
                dashboardHomeCard
                if user.role == .volunteer || user.role == .user {
                    becomeAgentCard
                }
                recentTransactionsCard
            }
            .padding(16)
        }
        .background(walletSurfaceColor)
        .navigationTitle("My Global Wallet")
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .sheet(isPresented: $showBeneficiaryManager) {
            beneficiaryManagerSheet
        }
        .alert("Delete Beneficiary?", isPresented: Binding(
            get: { beneficiaryToDelete != nil },
            set: { if !$0 { beneficiaryToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) {
                beneficiaryToDelete = nil
            }
            Button("Delete", role: .destructive) {
                guard let beneficiary = beneficiaryToDelete else { return }
                Task {
                    await viewModel.deleteBeneficiary(beneficiary)
                    beneficiaryToDelete = nil
                }
            }
        } message: {
            Text("This beneficiary will be removed from your wallet recipients.")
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
    private var heroBalanceCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            walletPrimaryTop,
                            walletPrimaryBottom
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            VStack(alignment: .center, spacing: 14) {
                Text("Total Balance (\(viewModel.summary.currency.uppercased()))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)

                Text(formattedCurrency(viewModel.summary.balance, code: viewModel.summary.currency))
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                HStack(spacing: 7) {
                    Image(systemName: "globe.americas.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Est. Global Value: \(usdBalanceText) USD")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.15))
                )

                if viewModel.dashboardLocalCurrency.caseInsensitiveCompare(viewModel.summary.currency) != .orderedSame {
                    HStack(spacing: 7) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(
                            "Local (\(viewModel.dashboardLocalCountry)): \(formattedCurrency(viewModel.localDepositedAmount, code: viewModel.dashboardLocalCurrency)) \(viewModel.dashboardLocalCurrency)"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.11))
                    )
                }

                HStack(spacing: 10) {
                    NavigationLink {
                        WalletFundingView(direction: .deposit, viewModel: viewModel)
                    } label: {
                        walletHeroButton(
                            title: "DEPOSIT",
                            icon: "arrow.down.circle.fill",
                            isFilled: true
                        )
                    }

                    NavigationLink {
                        WalletFundingView(direction: .withdraw, viewModel: viewModel)
                    } label: {
                        walletHeroButton(
                            title: "WITHDRAW",
                            icon: "arrow.up.circle.fill",
                            isFilled: false
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 286)
        .shadow(color: walletAccentColor.opacity(0.24), radius: 16, y: 8)
    }

    @ViewBuilder
    private var dashboardHomeCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Text("Dashboard Home")
                    .font(.headline)

                Text("Primary Wallet Navigation")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Local Deposit View")
                        .font(.subheadline.weight(.semibold))

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Search Country")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Picker("Search Country", selection: $viewModel.dashboardLocalCountry) {
                            ForEach(viewModel.supportedCountries, id: \.self) { country in
                                Text("\(country) (\(viewModel.countryCodeLabel(country)))")
                                    .tag(country)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .onChange(of: viewModel.dashboardLocalCountry) { _, value in
                            viewModel.onDashboardLocalCountryChanged(value)
                        }
                    }

                    HStack(spacing: 10) {
                        localMetricTile(
                            title: "Local Deposited",
                            value: formattedCurrency(viewModel.localDepositedAmount, code: viewModel.dashboardLocalCurrency)
                        )
                        localMetricTile(
                            title: "USD Equivalent",
                            value: formattedCurrency(viewModel.localDepositUsdEquivalent, code: "USD")
                        )
                    }

                    if viewModel.isComputingBalanceBreakdown {
                        Text("Updating local conversion...")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let conversionError = viewModel.balanceBreakdownError, !conversionError.isEmpty {
                        Text(conversionError)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    } else if viewModel.isLocalDepositEstimated {
                        Text("Showing estimated local equivalent based on wallet USD balance.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Showing recorded local deposit amount from wallet activity.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                )

                HStack(spacing: 10) {
                    NavigationLink {
                        WalletTransactView(user: user)
                    } label: {
                        dashboardTile(
                            title: "Send Money",
                            subtitle: "App user or mobile money",
                            icon: "paperplane.fill"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        dashboardTile(
                            title: "Payment Methods",
                            subtitle: "Cards, banks, mobile money",
                            icon: "creditcard.fill"
                        )
                    }
                    .buttonStyle(.plain)
                }

                Divider()

                Text("Operations")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                NavigationLink {
                    WalletFundingView(direction: .deposit, viewModel: viewModel)
                } label: {
                    walletActionRow(
                        title: "Deposit",
                        subtitle: "Add money to wallet",
                        icon: "arrow.down.circle.fill"
                    )
                }

                NavigationLink {
                    WalletFundingView(direction: .withdraw, viewModel: viewModel)
                } label: {
                    walletActionRow(
                        title: "Withdraw",
                        subtitle: "Transfer wallet funds out",
                        icon: "arrow.up.circle.fill"
                    )
                }

                NavigationLink {
                    AgentCashOutCodeView(viewModel: viewModel)
                } label: {
                    walletActionRow(
                        title: "Agent Cash-Out Code",
                        subtitle: "Generate one-time withdrawal code",
                        icon: "qrcode.viewfinder"
                    )
                }

                NavigationLink {
                    WalletOperationsView(user: user, initialTab: .mobileMoney)
                } label: {
                    walletActionRow(
                        title: "Mobile Money",
                        subtitle: "Cash in / cash out operations",
                        icon: "iphone.gen3.radiowaves.left.and.right"
                    )
                }

                NavigationLink {
                    WalletOperationsView(user: user, initialTab: .agent)
                } label: {
                    walletActionRow(
                        title: "Agent Portal",
                        subtitle: "Agent payouts and earnings cash-out",
                        icon: "person.badge.shield.checkmark.fill"
                    )
                }

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    walletActionRow(
                        title: "Transaction History",
                        subtitle: "View full wallet receipts",
                        icon: "clock.arrow.circlepath"
                    )
                }

                Button {
                    showBeneficiaryManager = true
                } label: {
                    walletActionRow(
                        title: "Manage Beneficiaries",
                        subtitle: "Review and delete recipients",
                        icon: "person.2.fill"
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

    @ViewBuilder
    private var globalCalculatorCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Global Calculator")
                            .font(.headline)
                        Text("Quick FX estimate")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.blue.opacity(0.12))
                        )
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("You send")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            TextField("Amount", text: $viewModel.calculatorAmount)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: viewModel.calculatorAmount) { _, value in
                                    viewModel.onCalculatorInputsChanged(amount: value)
                                }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Recipient gets")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            HStack {
                                if viewModel.isCalculating {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(viewModel.calculatorError == nil ? String(format: "%.2f", viewModel.calculatorResult) : "--")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 8) {
                        Picker("From", selection: $viewModel.calculatorFromCountry) {
                            ForEach(viewModel.supportedCountries, id: \.self) { country in
                                Text("\(country) (\(viewModel.countryCodeLabel(country)))")
                                    .tag(country)
                            }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: viewModel.calculatorFromCountry) { _, value in
                            viewModel.onCalculatorInputsChanged(fromCountry: value)
                        }

                        Button {
                            let fromCountry = viewModel.calculatorFromCountry
                            viewModel.onCalculatorInputsChanged(
                                fromCountry: viewModel.calculatorToCountry,
                                toCountry: fromCountry
                            )
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.footnote.weight(.bold))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.bordered)

                        Picker("To", selection: $viewModel.calculatorToCountry) {
                            ForEach(viewModel.supportedCountries, id: \.self) { country in
                                Text("\(country) (\(viewModel.countryCodeLabel(country)))")
                                    .tag(country)
                            }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: viewModel.calculatorToCountry) { _, value in
                            viewModel.onCalculatorInputsChanged(toCountry: value)
                        }
                    }

                    Group {
                        if viewModel.isCalculating {
                            Text("Fetching exchange rate...")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if let calculatorError = viewModel.calculatorError, !calculatorError.isEmpty {
                            Label(calculatorError, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    if !viewModel.isCalculating, (viewModel.calculatorError?.isEmpty ?? true) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Conversion Estimate")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                            let toCode = viewModel.countryCodeLabel(viewModel.calculatorToCountry)
                            Text("1.00 USD = \(String(format: "%.3f", viewModel.calculatorUsdReferenceRate)) \(toCode)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)

                            Text("Total Converted: \(String(format: "%.2f", viewModel.calculatorResult)) \(toCode)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                )
            }
        }
    }

    @ViewBuilder
    private var becomeAgentCard: some View {
        CardContainer(background: Color.orange.opacity(0.12)) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Earn as an Agent")
                        .font(.subheadline.weight(.bold))
                    Text("Facilitate cash transactions and earn commissions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Authorize") {
                    Task { await viewModel.authorizeAgent() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSubmittingFunding)
            }
        }
    }

    @ViewBuilder
    private var recentTransactionsCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent Transactions")
                        .font(.headline)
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
                            Text("\(tx.type.uppercased()) - \(tx.status)")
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
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Dashboard Home")
                                .font(.headline)

                            Text("Android-style beneficiary management and quick navigation.")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 8) {
                                beneficiaryMetricTile(value: "\(viewModel.beneficiaries.count)", label: "Total")
                                beneficiaryMetricTile(value: "\(filteredBeneficiaries.count)", label: "Filtered")
                                beneficiaryMetricTile(value: "\(uniqueBeneficiaryNetworks)", label: "Networks")
                            }

                            HStack(spacing: 8) {
                                Button("Saved List") {
                                    withAnimation {
                                        proxy.scrollTo(BeneficiarySectionAnchor.list, anchor: .top)
                                    }
                                }
                                .buttonStyle(.bordered)

                                Button("Clear Search") {
                                    beneficiarySearchQuery = ""
                                }
                                .buttonStyle(.bordered)
                                .disabled(beneficiarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            NavigationLink {
                                WalletTransactView(user: user)
                            } label: {
                                Label("Open Send Money", systemImage: "paperplane.fill")
                                    .font(.subheadline.weight(.semibold))
                            }

                            if let status = viewModel.statusMessage, !status.isEmpty {
                                Text(status)
                                    .font(.footnote)
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    .id(BeneficiarySectionAnchor.dashboard)

                    Section("Saved Beneficiaries") {
                        if filteredBeneficiaries.isEmpty {
                            Text(viewModel.beneficiaries.isEmpty ? "No beneficiaries found." : "No beneficiaries match your search.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(filteredBeneficiaries) { beneficiary in
                                let name = beneficiary.name ?? "Beneficiary"
                                let details = [beneficiary.network, beneficiary.phone]
                                    .compactMap { $0 }
                                    .joined(separator: " - ")
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(name)
                                            .font(.headline)
                                        if !details.isEmpty {
                                            Text(details)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        beneficiaryToDelete = beneficiary
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .id(BeneficiarySectionAnchor.list)
                }
                .searchable(
                    text: $beneficiarySearchQuery,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search by name, phone, or network"
                )
            }
            .navigationTitle("Manage Beneficiaries")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        beneficiarySearchQuery = ""
                        showBeneficiaryManager = false
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func beneficiaryMetricTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemGroupedBackground))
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
        .font(.subheadline.weight(.bold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .foregroundStyle(isFilled ? .black : .white)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isFilled ? Color.white : Color.white.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(isFilled ? 0 : 0.6), lineWidth: isFilled ? 0 : 1)
        )
    }

    @ViewBuilder
    private func walletActionRow(title: String, subtitle: String, icon: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(walletAccentColor.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(walletAccentColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.9))
        )
    }

    @ViewBuilder
    private func dashboardTile(title: String, subtitle: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(walletAccentColor)
                .frame(width: 30, height: 30)
                .background(Circle().fill(walletAccentColor.opacity(0.14)))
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

    @ViewBuilder
    private func localMetricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var usdBalanceText: String {
        formattedCurrency(viewModel.usdBalance, code: "USD")
    }

    private func formattedCurrency(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code.uppercased()
        return formatter.string(from: NSNumber(value: value))
            ?? "\(code.uppercased()) \(String(format: "%.2f", value))"
    }

    private func formattedAmount(_ amount: Double) -> String {
        let sign = amount >= 0 ? "+" : "-"
        return "\(sign)\(String(format: "%.2f", abs(amount)))"
    }
}

private struct AgentCashOutCodeView: View {
    @ObservedObject var viewModel: GlobalWalletHomeViewModel
    private let walletAccentColor = Color(red: 0.16, green: 0.43, blue: 0.90)

    var body: some View {
        ScrollView {
            CardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Agent Cash-Out Code")
                        .font(.title3.weight(.bold))

                    Text("Generate your one-time withdrawal code and share it with an authorized agent to complete payout.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    TextField("Amount to Withdraw", text: $viewModel.agentCashOutAmountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)

                    if let fee = viewModel.currentAgentCashOutFeePreview {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fee: \(formattedCurrency(fee.fee, code: viewModel.summary.currency))")
                            Text("Total Debit: \(formattedCurrency(fee.totalDebit, code: viewModel.summary.currency))")
                                .fontWeight(.semibold)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        Task { await viewModel.generateAgentWithdrawalCode() }
                    } label: {
                        if viewModel.isGeneratingAgentWithdrawalCode {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Generate Withdrawal Code")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!viewModel.canGenerateAgentWithdrawalCode)

                    if let generated = viewModel.generatedAgentWithdrawalCode {
                        VStack(alignment: .center, spacing: 6) {
                            Text(generated.code)
                                .font(.system(size: 30, weight: .black, design: .monospaced))
                                .foregroundStyle(walletAccentColor)
                            Text("Expires \(generated.expiresAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Clear Code") {
                                viewModel.clearGeneratedAgentWithdrawalCode()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(walletAccentColor.opacity(0.10))
                        )
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("Agent Cash-Out Code")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func formattedCurrency(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code.uppercased()
        return formatter.string(from: NSNumber(value: value))
            ?? "\(code.uppercased()) \(String(format: "%.2f", value))"
    }
}

private struct WalletFundingView: View {
    let direction: WalletFundingDirection
    @ObservedObject var viewModel: GlobalWalletHomeViewModel
    @State private var showFundingMethodSearch = false
    @State private var fundingMethodSearchText = ""

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(direction == .deposit ? "Deposit to Wallet" : "Withdraw from Wallet")
                        .font(.headline)

                    Text(directionDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        metricTile(value: direction == .deposit ? "Deposit" : "Withdraw", label: "Mode")
                        metricTile(value: "\(displayedEligibleMethods.count)", label: "Linked")
                        metricTile(value: "\(viewModel.pendingDepositCount)", label: "Pending")
                    }

                    NavigationLink {
                        WalletFundingView(direction: oppositeDirection, viewModel: viewModel)
                    } label: {
                        Label(
                            oppositeDirection == .deposit ? "Switch to Deposit" : "Switch to Withdraw",
                            systemImage: "arrow.left.arrow.right.circle.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.vertical, 2)
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(
                        direction == .deposit ? "Enter deposit amount" : "Enter withdrawal amount",
                        text: $viewModel.fundingAmountText
                    )
                    .keyboardType(.decimalPad)

                    if viewModel.parsedFundingAmount > 0 {
                        Text("Entered: \(formattedMoney(viewModel.parsedFundingAmount, code: viewModel.summary.currency))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if displayedEligibleMethods.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No linked funding options available yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Label("Add a Mobile Money account in Payment Methods to use it here.", systemImage: "iphone.gen3.radiowaves.left.and.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        showFundingMethodSearch = true
                    } label: {
                        HStack {
                            Label("Choose Payment Method", systemImage: "creditcard")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(
                                viewModel.selectedFundingMethod.map(viewModel.methodLabel)
                                    ?? "Select"
                            )
                            .foregroundStyle(.secondary)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    if let selectedMethod = viewModel.selectedFundingMethod,
                       let type = selectedMethod.type?.uppercased(),
                       type.contains("MOBILE") {
                        Label("Mobile Money is active for this transfer.", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            }

            Section {
                Button {
                    Task { await viewModel.submitFunding(direction) }
                } label: {
                    if viewModel.isSubmittingFunding {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text(direction == .deposit ? "Continue Deposit" : "Continue Withdrawal")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    viewModel.isSubmittingFunding
                    || displayedEligibleMethods.isEmpty
                    || viewModel.parsedFundingAmount <= 0
                )
            }

            if let status = viewModel.statusMessage, !status.isEmpty {
                Section {
                    Text(status)
                        .foregroundStyle(.green)
                        .font(.footnote)
                }
            }
        }
        .onAppear {
            viewModel.prepareFunding(for: direction)
        }
        .sheet(isPresented: $showFundingMethodSearch) {
            NavigationStack {
                List(filteredFundingMethods, id: \.id) { method in
                    let methodId = viewModel.methodIdentifier(method)
                    Button {
                        viewModel.selectedFundingMethodId = methodId
                        showFundingMethodSearch = false
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(viewModel.methodLabel(method))
                                    .foregroundStyle(.primary)
                                Text(fundingMethodSubtitle(method))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if methodId == viewModel.selectedFundingMethodId {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
                .searchable(text: $fundingMethodSearchText, prompt: "Search cards, banks, mobile money")
                .navigationTitle("Payment Methods")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") {
                            showFundingMethodSearch = false
                        }
                    }
                }
            }
        }
        .navigationTitle(direction == .deposit ? "Deposit" : "Withdraw")
    }

    @ViewBuilder
    private func metricTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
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

    private var displayedEligibleMethods: [PaymentMethodRecord] {
        viewModel.fundingEligibleMethods(for: direction).sorted { lhs, rhs in
            let lhsMobile = ((lhs.type ?? "").uppercased().contains("MOBILE"))
            let rhsMobile = ((rhs.type ?? "").uppercased().contains("MOBILE"))
            if lhsMobile != rhsMobile { return lhsMobile && !rhsMobile }
            return viewModel.methodLabel(lhs) < viewModel.methodLabel(rhs)
        }
    }

    private var filteredFundingMethods: [PaymentMethodRecord] {
        let query = fundingMethodSearchText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else { return displayedEligibleMethods }
        return displayedEligibleMethods.filter { method in
            let label = viewModel.methodLabel(method).lowercased()
            let type = (method.type ?? "").lowercased()
            let country = (method.country ?? "").lowercased()
            let network = (method.network ?? "").lowercased()
            return label.contains(query)
                || type.contains(query)
                || country.contains(query)
                || network.contains(query)
        }
    }

    private var directionDescription: String {
        switch direction {
        case .deposit:
            return "Add funds from card, bank, or Mobile Money."
        case .withdraw:
            return "Send wallet funds to your linked card, bank, or Mobile Money."
        }
    }

    private func formattedMoney(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code.uppercased()
        return formatter.string(from: NSNumber(value: value))
            ?? "\(code.uppercased()) \(String(format: "%.2f", value))"
    }

    private func fundingMethodSubtitle(_ method: PaymentMethodRecord) -> String {
        let type = (method.type ?? "").uppercased()
        if type.contains("MOBILE") {
            return [method.country, method.currency]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " • ")
        }
        if type.contains("BANK") {
            return "Bank Account"
        }
        if type.contains("CARD") {
            return "Card"
        }
        return method.type ?? "Payment Method"
    }
}

private struct CardContainer<Content: View>: View {
    private let background: Color
    @ViewBuilder private var content: Content

    init(background: Color = Color.white.opacity(0.94), @ViewBuilder content: () -> Content) {
        self.background = background
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.black.opacity(0.03), lineWidth: 0.5)
            )
    }
}
