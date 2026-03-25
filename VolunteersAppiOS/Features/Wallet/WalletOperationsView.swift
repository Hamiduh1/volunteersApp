import SwiftUI

struct WalletOperationsView: View {
    let user: AppSessionUser
    private let mode: WalletOperationsTab

    @StateObject private var viewModel: WalletOperationsViewModel
    private let walletSurfaceColor = Color(red: 0.95, green: 0.97, blue: 1.0)
    private let walletPrimaryTop = Color(red: 0.10, green: 0.33, blue: 0.84)
    private let walletPrimaryBottom = Color(red: 0.15, green: 0.46, blue: 0.95)
    private let walletAccentColor = Color(red: 0.16, green: 0.43, blue: 0.90)
    private let walletSuccessTint = Color(red: 0.18, green: 0.49, blue: 0.20)

    init(user: AppSessionUser, initialTab: WalletOperationsTab = .mobileMoney) {
        self.user = user
        self.mode = initialTab
        _viewModel = StateObject(wrappedValue: WalletOperationsViewModel(initialTab: initialTab))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                balanceCard
                if mode == .mobileMoney {
                    mobileMoneyOverviewCard
                    mobileMoneyActionCard
                    mobileMoneyMethodCard
                    mobileMoneySubmitCard
                } else {
                    agentCard
                }
            }
            .padding(16)
        }
        .background(walletSurfaceColor)
        .navigationTitle(mode == .mobileMoney ? "Mobile Money" : "Agent Portal")
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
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
    private var balanceCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [walletPrimaryTop, walletPrimaryBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            VStack(alignment: .center, spacing: 10) {
                Text("Total Balance (\(viewModel.summary.currency.uppercased()))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(balanceText)
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text("Est. Global Value: \(balanceText)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.15))
                    )
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .frame(minHeight: 170)
        .shadow(color: walletAccentColor.opacity(0.25), radius: 14, y: 7)
    }

    @ViewBuilder
    private var mobileMoneyOverviewCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Internal Transfers")
                    .font(.headline)

                Text("Cash in or cash out with your linked mobile money account.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    metricTile(value: "\(viewModel.mobileMoneyMethods.count)", label: "Methods")
                    metricTile(value: viewModel.mobileMoneyFlow.title, label: "Current")
                }

                HStack(spacing: 8) {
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
    }

    @ViewBuilder
    private var mobileMoneyActionCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Transfer Type")
                    .font(.headline)

                Picker("Transfer Type", selection: $viewModel.mobileMoneyFlow) {
                    ForEach(MobileMoneyFlowType.allCases) { flow in
                        Text(flow.title).tag(flow)
                    }
                }
                .pickerStyle(.segmented)

                TextField("Amount", text: $viewModel.mobileAmountText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyMethodCard: some View {
        WalletOpsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Funding Method")
                    .font(.headline)

                if viewModel.mobileMoneyMethods.isEmpty {
                    Text("No mobile money method found. Add one in Payment Methods.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Mobile Method", selection: $viewModel.selectedMobileMethodId) {
                        ForEach(viewModel.mobileMoneyMethods) { method in
                            Text(mobileMethodLabel(method)).tag(viewModel.methodIdentifier(method))
                        }
                    }
                }

                if let selected = viewModel.selectedMobileMethod {
                    Text("Selected: \((selected.network ?? selected.brand ?? "Mobile Money")) • \(selected.phoneNumber ?? "No phone")")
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
                Button(viewModel.mobileMoneyFlow == .cashIn ? "Continue Cash In" : "Continue Cash Out") {
                    Task { await viewModel.submitMobileMoney() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canSubmitMobileMoney)
            }
        }
    }

    @ViewBuilder
    private var agentCard: some View {
        VStack(spacing: 12) {
            WalletOpsCard(background: walletAccentColor.opacity(0.12)) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Agent Earnings")
                        .font(.title3.weight(.bold))
                    Text(formattedMoney(viewModel.agentEarningsBalance, code: viewModel.summary.currency))
                        .font(.system(size: 30, weight: .black, design: .rounded))
                    if !viewModel.canCashOutAgentEarnings,
                       let nextDate = viewModel.nextAgentEarningsCashoutAt {
                        Text("Next cash-out on \(nextDate.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Cash out earnings to your wallet every 14 days.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Cash Out Earnings") {
                        Task { await viewModel.cashOutAgentEarnings() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(walletSuccessTint)
                    .disabled(viewModel.isWorking || !viewModel.canCashOutAgentEarnings)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if viewModel.resolvedRole != .agent {
                WalletOpsCard(background: Color.orange.opacity(0.14)) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Earn as an Agent")
                                .font(.subheadline.weight(.bold))
                            Text("Authorize your agent role to process cash-in and cash-out requests.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Authorize") {
                            Task { await viewModel.authorizeAgent() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isWorking)
                    }
                }
            }

            WalletOpsCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Agent Cash-Out")
                        .font(.headline)
                    Text("Enter the 6-digit code provided by the user to complete withdrawal.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    TextField("User Secret Code", text: $viewModel.payoutSecretCode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .onChange(of: viewModel.payoutSecretCode) { _, value in
                            let digitsOnly = String(value.filter(\.isNumber).prefix(6))
                            if digitsOnly != value {
                                viewModel.payoutSecretCode = digitsOnly
                            }
                        }

                    Button("Complete Withdrawal") {
                        Task { await viewModel.completeAgentPayout() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(walletAccentColor)
                    .disabled(!viewModel.canCompletePayout)
                }
            }

            WalletOpsCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Agent Cash-In")
                        .font(.headline)
                    Text("Search for a user and deposit cash directly into their wallet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    TextField("Search users by name, phone, or email", text: $viewModel.agentSearchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .onChange(of: viewModel.agentSearchQuery) { _, value in
                            viewModel.onAgentSearchQueryChanged(value)
                        }

                    if !viewModel.agentSearchResults.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(viewModel.agentSearchResults) { result in
                                Button {
                                    viewModel.selectAgentUser(result)
                                } label: {
                                    HStack {
                                        Image(systemName: "person.crop.circle.fill")
                                            .foregroundStyle(walletAccentColor)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(result.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text(agentSearchSubtitle(for: result))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if viewModel.selectedAgentUser?.uid == result.uid {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(walletSuccessTint)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color(.secondarySystemGroupedBackground))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if viewModel.agentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 {
                        Text("No users found for this query.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let selected = viewModel.selectedAgentUser {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.shield.checkmark.fill")
                                .foregroundStyle(walletAccentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selected.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(agentSearchSubtitle(for: selected))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                viewModel.onAgentSearchQueryChanged("")
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(walletAccentColor.opacity(0.10))
                        )
                    }

                    TextField("Amount to Deposit", text: $viewModel.agentDepositAmountText)
                        .keyboardType(.decimalPad)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )

                    Button("Complete Deposit") {
                        Task { await viewModel.submitAgentDeposit() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(walletAccentColor)
                    .disabled(!viewModel.canSubmitAgentDeposit)
                }
            }

            if let status = viewModel.statusMessage, !status.isEmpty {
                Text(status)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(walletSuccessTint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
            }
        }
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

    private var balanceText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        return formatter.string(from: NSNumber(value: viewModel.summary.balance))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", viewModel.summary.balance))"
    }

    private func formattedMoney(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return formatter.string(from: NSNumber(value: value))
            ?? "\(code) \(String(format: "%.2f", value))"
    }

    private func agentSearchSubtitle(for user: DirectoryUserRecord) -> String {
        let email = user.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = user.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty && !phone.isEmpty {
            return "\(email) • \(phone)"
        }
        if !email.isEmpty {
            return email
        }
        if !phone.isEmpty {
            return phone
        }
        return "No contact info"
    }

    private func mobileMethodLabel(_ method: PaymentMethodRecord) -> String {
        let network = method.network ?? method.brand ?? "Mobile Money"
        let phone = method.phoneNumber ?? "No phone"
        return "\(network) - \(phone)"
    }
}

private struct WalletOpsCard<Content: View>: View {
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
