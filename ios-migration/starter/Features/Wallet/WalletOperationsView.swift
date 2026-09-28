import SwiftUI

struct WalletOperationsView: View {
    let user: AppSessionUser
    private let screenMode: WalletOperationsTab
    @StateObject private var viewModel: WalletOperationsViewModel
    @State private var showMobileMethodDropdown = false
    @State private var mobileMethodSearchQuery = ""
    @State private var showAgentRecipientSheet = false

    init(user: AppSessionUser, initialTab: WalletOperationsTab = .mobileMoney) {
        self.user = user
        self.screenMode = initialTab
        _viewModel = StateObject(wrappedValue: WalletOperationsViewModel(initialTab: initialTab))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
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
                } else {
                    agentOverviewCard
                    agentCard
                }

                actionCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(screenMode == .mobileMoney ? "Mobile Money Operations" : "Agent Operations")
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .onAppear {
            if screenMode == .mobileMoney {
                viewModel.scheduleMobileMoneyFundingQuoteIfNeeded()
            }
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
    private var balanceCard: some View {
        WalletOpsCard(background: .blue.opacity(0.92)) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Wallet Balance")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                Text(balanceText)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyOverviewCard: some View {
        WalletOpsCard(background: Color.blue.opacity(0.10)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Mobile Money Operations")
                    .font(.headline)
                Text("Manage direct wallet cash-in and cash-out only. Agent Portal is separate.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyActionCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Cash Flow")
                    .font(.headline)

                Picker("Cash Flow", selection: $viewModel.mobileMoneyFlow) {
                    ForEach(MobileMoneyFlowType.allCases) { flow in
                        Text(flow.title).tag(flow)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 10) {
                    Image(systemName: "dollarsign.circle.fill")
                        .foregroundStyle(.blue)
                    TextField(
                        viewModel.mobileMoneyFlow == .cashIn ? "Cash In Amount (USD)" : "Cash Out Amount (USD)",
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

                Text("Amount is in USD (single USD ledger).")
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
                Text("Select Mobile Method")
                    .font(.headline)

                if viewModel.mobileMoneyMethods.isEmpty {
                    Text("No verified mobile money methods found. Add one in Payment Methods.")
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
                Text("Review and Continue")
                    .font(.headline)

                Text(
                    viewModel.mobileMoneyFlow == .cashIn
                        ? "Submit your cash-in request. Wallet credit happens only after provider confirmation."
                        : "Submit your cash-out request. The backend owns the debit and payout request."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)

                Button(viewModel.mobileMoneyFlow == .cashIn ? "Continue Cash In" : "Continue Cash Out") {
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
                    Label("Payment Methods", systemImage: "creditcard.fill")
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
    private var agentOverviewCard: some View {
        WalletOpsCard(background: Color.orange.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Agent Operations")
                    .font(.headline)
                Text("Agent-only cash workflows: cash-in to user wallets, payout completion, earnings cash-out, and transaction tracking.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var agentCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Cash-Out Completion")
                    .font(.headline)

                TextField("Payout Secret Code", text: $viewModel.payoutSecretCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)

                Button("Complete Agent Payout") {
                    Task { await viewModel.completeAgentPayout() }
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.canCompletePayout)

                Divider()

                Text("Agent Earnings")
                    .font(.headline)
                Button("Cash Out Agent Earnings") {
                    Task { await viewModel.cashOutAgentEarnings() }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isWorking)

                Divider()

                Text("Agent Cash-In")
                    .font(.headline)
                if viewModel.agentRecipients.isEmpty {
                    Text("No app users available for agent cash-in yet.")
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

                    TextField("Agent Cash-In Amount", text: $viewModel.agentCashInAmountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)

                    Button("Complete Agent Cash-In") {
                        Task { await viewModel.submitAgentCashIn() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.canSubmitAgentCashIn)
                }

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    Label("Agent Transaction List", systemImage: "list.bullet.rectangle.portrait")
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
                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.green)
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
            .navigationTitle("Agent Cash-In")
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
