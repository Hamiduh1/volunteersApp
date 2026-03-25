import SwiftUI

private enum WalletRecipientLane: String, CaseIterable, Identifiable {
    case appUser = "app_user"
    case mobileMoney = "mobile_money"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appUser: return "App User"
        case .mobileMoney: return "Mobile Money"
        }
    }
}

private enum SendFundingMethodOption: String, CaseIterable, Identifiable {
    case wallet
    case mobileMoney
    case card
    case bank

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wallet: return "Wallet"
        case .mobileMoney: return "Mobile Money"
        case .card: return "Card"
        case .bank: return "Bank"
        }
    }
}

struct WalletTransactView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = WalletTransactViewModel()
    @State private var recipientLane: WalletRecipientLane = .appUser
    @State private var showAppUserRecipientSheet = false
    @State private var showAddBeneficiarySheet = false
    @State private var showBeneficiarySearchSheet = false
    @State private var beneficiarySearchQuery = ""
    @State private var appUserSearchQuery = ""
    @State private var selectedFundingMethod: SendFundingMethodOption = .wallet
    @State private var showAppUserFundingDropdown = false
    @State private var appUserFundingSearchQuery = ""
    @State private var showFundingMethodDropdown = false
    @State private var showRecentTransactionsDropdown = false
    @State private var recentTransactionsSearchQuery = ""
    @State private var selectedRecentTransactionId = ""
    @State private var quoteRefreshTask: Task<Void, Never>?
    @State private var appUserQuoteRefreshTask: Task<Void, Never>?

    private let currencyByCountry: [String: String] = [
        "Ghana": "GHS",
        "Uganda": "UGX",
        "Kenya": "KES",
        "Rwanda": "RWF",
        "Tanzania": "TZS",
        "Nigeria": "NGN",
        "United States": "USD",
        "USA": "USD",
        "China": "CNY",
        "India": "INR",
        "South Africa": "ZAR",
        "United Kingdom": "GBP",
        "Canada": "CAD"
    ]

    var body: some View {
        screenContent
    }

    private var baseContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                balanceCard
                dashboardHomeCard
                flowContent
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Send Money")
    }

    private var screenContent: AnyView {
        AnyView(
            baseContent
                .task {
                    await viewModel.refresh(uid: user.uid)
                    viewModel.ensureFundingMethodSelection(for: selectedFundingMethod.rawValue)
                }
                .onAppear {
                    recipientLane = viewModel.destinationType == .beneficiary ? .mobileMoney : .appUser
                    viewModel.ensureFundingMethodSelection(for: selectedFundingMethod.rawValue)
                    if recipientLane == .mobileMoney {
                        refreshMobileMoneyQuote()
                    } else {
                        refreshAppUserQuote()
                    }
                }
                .onChange(of: viewModel.destinationType) { _, destination in
                    recipientLane = destination == .beneficiary ? .mobileMoney : .appUser
                    if recipientLane == .mobileMoney {
                        refreshMobileMoneyQuote()
                    } else {
                        refreshAppUserQuote()
                    }
                }
                .onChange(of: viewModel.selectedBeneficiaryId) { _, _ in
                    if recipientLane == .mobileMoney {
                        refreshMobileMoneyQuote()
                    }
                }
                .onChange(of: viewModel.recipientUserId) { _, _ in
                    if recipientLane == .appUser {
                        refreshAppUserQuote()
                    }
                }
                .onChange(of: viewModel.amountText) { _, _ in
                    if recipientLane == .mobileMoney {
                        refreshMobileMoneyQuote()
                    } else {
                        refreshAppUserQuote()
                    }
                }
                .onChange(of: viewModel.fromCurrency) { _, _ in
                    if recipientLane == .appUser {
                        refreshAppUserQuote()
                    }
                }
                .onChange(of: viewModel.toCurrency) { _, _ in
                    if recipientLane == .appUser {
                        refreshAppUserQuote()
                    }
                }
                .onChange(of: viewModel.recentTransactions) { _, list in
                    guard !list.isEmpty else {
                        selectedRecentTransactionId = ""
                        return
                    }
                    if selectedRecentTransactionId.isEmpty || !list.contains(where: { $0.id == selectedRecentTransactionId }) {
                        selectedRecentTransactionId = list.first?.id ?? ""
                    }
                }
                .onChange(of: selectedFundingMethod) { _, method in
                    viewModel.ensureFundingMethodSelection(for: method.rawValue)
                }
                .onDisappear {
                    quoteRefreshTask?.cancel()
                    appUserQuoteRefreshTask?.cancel()
                }
                .sheet(isPresented: $showAddBeneficiarySheet) {
                    AddBeneficiarySheet(viewModel: viewModel, isPresented: $showAddBeneficiarySheet)
                }
                .sheet(isPresented: $showAppUserRecipientSheet) {
                    appUserRecipientSheet
                }
                .sheet(isPresented: $showBeneficiarySearchSheet) {
                    beneficiarySearchSheet
                }
                .alert("Error", isPresented: showErrorBinding) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(viewModel.errorMessage ?? "Unknown error")
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            AIAssistantView()
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.headline)
                        }
                        .accessibilityLabel("AI Assistant")
                    }
                }
        )
    }

    private var flowContent: AnyView {
        if recipientLane == .appUser {
            return AnyView(appUserFlow)
        }
        return AnyView(mobileMoneyFlow)
    }

    private var showErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )
    }

    @ViewBuilder
    private var appUserFlow: some View {
        destinationCard
        if hasSelectedAppUserRecipient {
            amountCard
            if parsedAmountValue > 0 {
                quoteCard
                actionCard
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyFlow: some View {
        destinationCard
        amountCard
        mobileEquivalentCard
        mobileFundingMethodCard
        recentTransactionsCard
        actionCard
    }

    @ViewBuilder
    private var dashboardHomeCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Dashboard Home")
                    .font(.headline)

                HStack(alignment: .top, spacing: 10) {
                    Text("To receive card or bank payouts, recipient setup must be completed in Payment Methods.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        Text("Open")
                            .font(.subheadline.weight(.semibold))
                    }
                }

                Text("Transfer Lane")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    laneTile(
                        title: "App User",
                        subtitle: "Wallet, card, or bank",
                        icon: "person.crop.circle.badge.checkmark",
                        selected: recipientLane == .appUser
                    ) {
                        recipientLane = .appUser
                        if viewModel.destinationType == .beneficiary {
                            viewModel.destinationType = .wallet
                        }
                    }

                    laneTile(
                        title: "Mobile Money",
                        subtitle: "Saved beneficiaries",
                        icon: "iphone.gen3.radiowaves.left.and.right",
                        selected: recipientLane == .mobileMoney
                    ) {
                        recipientLane = .mobileMoney
                        viewModel.destinationType = .beneficiary
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    if recipientLane == .mobileMoney {
                        Button {
                            if viewModel.beneficiaries.isEmpty {
                                showAddBeneficiarySheet = true
                            } else {
                                showBeneficiarySearchSheet = true
                            }
                        } label: {
                            quickActionTile(
                                title: "Recipients",
                                icon: "person.2.fill"
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            showAppUserRecipientSheet = true
                        } label: {
                            quickActionTile(
                                title: "Recipients",
                                icon: "person.2.fill"
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    NavigationLink {
                        WalletTransactionHistoryView(user: user)
                    } label: {
                        quickActionTile(
                            title: "History",
                            icon: "clock.arrow.circlepath"
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var balanceCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Text("Wallet Balance")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(balanceText)
                    .font(.title.weight(.bold))
                if shouldShowWalletInsufficientWarning {
                    Text("Insufficient wallet balance for this transfer.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    @ViewBuilder
    private var destinationCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Recipient")
                    .font(.headline)

                if recipientLane == .appUser {
                    appUserRecipientSection
                } else {
                    mobileRecipientSection
                }

                if let hint = viewModel.recipientDestinationHelpText, !hint.isEmpty {
                    if recipientLane == .mobileMoney || hasSelectedAppUserRecipient {
                        Text(hint)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var appUserRecipientSection: some View {
        Text("Step 1 · Select User")
            .font(.subheadline.weight(.semibold))

        if viewModel.appUsers.isEmpty {
            Text("No recipients are available yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Button {
                showAppUserRecipientSheet = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Recipients")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(selectedAppUserRecipientLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))
            )
        }

        if let selected = viewModel.selectedAppUserRecord {
            appUserSelectedRecipientCard(selected)
        } else {
            Text("Step 2 appears after you select a user.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var mobileRecipientSection: some View {
        Text("Mobile Money Recipient")
            .font(.subheadline.weight(.semibold))

        if viewModel.beneficiaries.isEmpty {
            Text("No beneficiaries found. Add one to continue.")
                .foregroundStyle(.secondary)
            Button("Add Beneficiary") {
                showAddBeneficiarySheet = true
            }
            .buttonStyle(.borderedProminent)
        } else {
            Button {
                showBeneficiarySearchSheet = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Select Recipient")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(selectedBeneficiaryLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))
            )

            Button("Add Beneficiary") {
                showAddBeneficiarySheet = true
            }
            .buttonStyle(.bordered)
        }

        TextField("Recipient User ID (optional)", text: $viewModel.recipientUserId)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textFieldStyle(.roundedBorder)

        if let linkedUser = viewModel.selectedAppUserRecord {
            Text("Linked user: \(linkedUser.name) (\(linkedUser.uid))")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("Recipient user ID is optional for this payment method.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func appUserSearchResultRow(_ item: DirectoryUserRecord) -> some View {
        Button {
            viewModel.recipientUserId = item.uid
            appUserSearchQuery = ""
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(appUserSearchSubtitle(item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func appUserSelectedRecipientCard(_ selected: DirectoryUserRecord) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Selected User")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(selected.name)
                    .font(.subheadline.weight(.semibold))
                Text(appUserSearchSubtitle(selected))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Change") {
                viewModel.recipientUserId = ""
                appUserSearchQuery = ""
            }
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.tertiarySystemBackground))
        )

        Divider()

        Text("Step 2 · Destination")
            .font(.subheadline.weight(.semibold))

        Picker("Destination", selection: $viewModel.destinationType) {
            Text(WalletDestinationType.wallet.title).tag(WalletDestinationType.wallet)
            Text(WalletDestinationType.card.title).tag(WalletDestinationType.card)
            Text(WalletDestinationType.bank.title).tag(WalletDestinationType.bank)
        }
        .pickerStyle(.segmented)

        if viewModel.isLoadingRecipientMethods &&
            (viewModel.destinationType == .card || viewModel.destinationType == .bank) {
            ProgressView("Loading recipient payout methods...")
                .font(.footnote)
        }

        if viewModel.destinationType == .card || viewModel.destinationType == .bank {
            payoutSetupStatusRow
            recipientMethodPicker
        }
    }

    @ViewBuilder
    private func laneTile(
        title: String,
        subtitle: String,
        icon: String,
        selected: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(selected ? .blue : .secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill((selected ? Color.blue : Color.secondary).opacity(0.14)))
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
                    .fill(selected ? Color.blue.opacity(0.09) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(selected ? Color.blue.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func quickActionTile(title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.blue)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var amountCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                if recipientLane == .mobileMoney {
                    Text("Amount")
                        .font(.headline)

                    TextField("Amount", text: $viewModel.amountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 10) {
                        metricChip(
                            title: "From (\(sourceCurrencyCode))",
                            value: parsedAmountValue > 0
                                ? formattedCurrency(parsedAmountValue, code: sourceCurrencyCode)
                                : "--"
                        )
                        metricChip(
                            title: "To (\(mobileTargetCurrencyCode))",
                            value: mobileEquivalentAmountText
                        )
                    }
                } else {
                    Text("Step 3 · Amount")
                        .font(.headline)

                    TextField("Enter amount", text: $viewModel.amountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)

                    if parsedAmountValue > 0 {
                        HStack(spacing: 10) {
                            metricChip(
                                title: "From (\(sourceCurrencyCode))",
                                value: formattedCurrency(parsedAmountValue, code: sourceCurrencyCode)
                            )
                            metricChip(
                                title: "To (\(appUserDestinationCurrencyCode))",
                                value: appUserEquivalentAmountText
                            )
                        }

                        if sourceCurrencyCode == appUserDestinationCurrencyCode {
                            Text("Same-currency transfer. Amount sends directly.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if viewModel.isFetchingQuote {
                            ProgressView("Fetching live quote...")
                        } else {
                            Text(appUserOneDollarEquivalentText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let formula = appUserEquivalentFormula {
                                Text(formula)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                        }
                    } else {
                        Text("Enter amount to view live conversion estimate.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var quoteCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Step 4 · Funding Method")
                    .font(.headline)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showAppUserFundingDropdown.toggle()
                    }
                } label: {
                    HStack {
                        Text(selectedFundingMethod.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: showAppUserFundingDropdown ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                )

                if showAppUserFundingDropdown {
                    TextField("Search funding method", text: $appUserFundingSearchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)

                    VStack(spacing: 6) {
                        ForEach(filteredAppUserFundingOptions) { option in
                            Button {
                                selectedFundingMethod = option
                                viewModel.ensureFundingMethodSelection(for: option.rawValue)
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showAppUserFundingDropdown = false
                                }
                                appUserFundingSearchQuery = ""
                            } label: {
                                HStack {
                                    Text(option.title)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if option == selectedFundingMethod {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if selectedFundingMethod != .wallet {
                    if linkedFundingMethodsForSelection.isEmpty {
                        Text("No linked \(selectedFundingMethod.title.lowercased()) funding methods are available. Add one in Payment Methods.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Linked Method", selection: $viewModel.selectedFundingMethodId) {
                            ForEach(linkedFundingMethodsForSelection) { method in
                                Text(viewModel.fundingMethodLabel(method))
                                    .tag(viewModel.recipientMethodIdentifier(method))
                            }
                        }
                        .pickerStyle(.menu)

                        if let selectedLabel = viewModel.selectedFundingMethodLabel(for: selectedFundingMethod.rawValue) {
                            Text("Using: \(selectedLabel)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .font(.footnote)
        }
    }

    @ViewBuilder
    private var mobileEquivalentCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Conversion Estimate")
                    .font(.headline)

                if viewModel.isFetchingQuote {
                    ProgressView("Calculating local equivalent...")
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        metricChip(
                            title: "1.00 \(sourceCurrencyCode)",
                            value: mobileOneDollarEquivalentText
                        )
                        metricChip(
                            title: "Amount to send",
                            value: mobileEquivalentFormula ?? "Enter amount and choose recipient to view local equivalent."
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mobileFundingMethodCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose Payment Method")
                    .font(.headline)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showFundingMethodDropdown.toggle()
                    }
                } label: {
                    HStack {
                        Text(selectedFundingMethod.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: showFundingMethodDropdown ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                )

                if showFundingMethodDropdown {
                    VStack(spacing: 6) {
                        ForEach(SendFundingMethodOption.allCases) { option in
                            Button {
                                selectedFundingMethod = option
                                viewModel.ensureFundingMethodSelection(for: option.rawValue)
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showFundingMethodDropdown = false
                                }
                            } label: {
                                HStack {
                                    Text(option.title)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if option == selectedFundingMethod {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if selectedFundingMethod != .wallet {
                    if linkedFundingMethodsForSelection.isEmpty {
                        Text("No linked \(selectedFundingMethod.title.lowercased()) funding methods are available. Add one in Payment Methods.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Linked Method", selection: $viewModel.selectedFundingMethodId) {
                            ForEach(linkedFundingMethodsForSelection) { method in
                                Text(viewModel.fundingMethodLabel(method))
                                    .tag(viewModel.recipientMethodIdentifier(method))
                            }
                        }
                        .pickerStyle(.menu)

                        if let selectedLabel = viewModel.selectedFundingMethodLabel(for: selectedFundingMethod.rawValue) {
                            Text("Using: \(selectedLabel)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentTransactionsCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Recent Transactions")
                    .font(.headline)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showRecentTransactionsDropdown.toggle()
                    }
                } label: {
                    HStack {
                        Text(selectedRecentTransactionLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: showRecentTransactionsDropdown ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))
                )

                if showRecentTransactionsDropdown {
                    TextField("Search recent transaction", text: $recentTransactionsSearchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)

                    if filteredRecentTransactions.isEmpty {
                        Text("No recent transactions match your search.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(filteredRecentTransactions.prefix(6)) { item in
                                Button {
                                    selectedRecentTransactionId = item.id
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showRecentTransactionsDropdown = false
                                    }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text(item.type.uppercased())
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(formattedAmount(item.amount))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(item.amount >= 0 ? .green : .red)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color(.secondarySystemGroupedBackground))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if let selected = selectedRecentTransaction {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selected.title)
                            .font(.subheadline.weight(.semibold))
                        Text("\(selected.type.uppercased()) • \(selected.status)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let date = selected.createdAt {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }

                NavigationLink {
                    WalletTransactionHistoryView(user: user)
                } label: {
                    HStack {
                        Text("View all transactions")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    @ViewBuilder
    private var actionCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Text("Confirmation")
                    .font(.headline)

                if recipientLane == .mobileMoney {
                    VStack(alignment: .leading, spacing: 6) {
                        confirmationRow(title: "Recipient", value: selectedBeneficiaryLabel)
                        confirmationRow(title: "Recipient User", value: mobileRecipientUserLabel)
                        confirmationRow(title: "Amount", value: formattedCurrency(parsedAmountValue, code: sourceCurrencyCode))
                        confirmationRow(title: "Equivalent", value: mobileEquivalentFormula ?? "--")
                        confirmationRow(title: "Payment Method", value: selectedFundingMethod.title)
                        if selectedFundingMethod != .wallet {
                            confirmationRow(title: "Funding Account", value: selectedLinkedFundingMethodLabel)
                        }
                    }
                    .padding(.vertical, 2)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        confirmationRow(
                            title: "Recipient",
                            value: viewModel.selectedAppUserRecord?.name ?? "Selected user"
                        )
                        confirmationRow(title: "Destination", value: viewModel.destinationType.title)
                        confirmationRow(title: "Funding", value: selectedFundingMethod.title)
                        if selectedFundingMethod != .wallet {
                            confirmationRow(title: "Funding Account", value: selectedLinkedFundingMethodLabel)
                        }
                        confirmationRow(
                            title: "Amount",
                            value: formattedCurrency(parsedAmountValue, code: appUserFromCurrencyCode)
                        )
                        if appUserFromCurrencyCode == appUserDestinationCurrencyCode {
                            confirmationRow(
                                title: "Equivalent",
                                value: formattedCurrency(parsedAmountValue, code: appUserDestinationCurrencyCode)
                            )
                        } else if let quote = viewModel.quote {
                            confirmationRow(
                                title: "Equivalent",
                                value: "\(formattedCurrency(quote.sourceAmount, code: quote.sourceCurrency)) = \(formattedCurrency(quote.recipientAmount, code: quote.targetCurrency))"
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }

                Button {
                    Task { await viewModel.submit(fundingSourceType: submitFundingSourceRawValue) }
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text(recipientLane == .mobileMoney ? "Confirm Transfer" : actionTitle)
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmitCurrentFlow)
            }
        }
    }

    @ViewBuilder
    private var payoutSetupStatusRow: some View {
        HStack(spacing: 10) {
            Label(
                viewModel.recipientHasPayoutAccount ? "Payout setup complete" : "Payout setup incomplete",
                systemImage: viewModel.recipientHasPayoutAccount ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
            )
            .font(.footnote)
            .foregroundStyle(viewModel.recipientHasPayoutAccount ? .green : .orange)
        }
    }

    @ViewBuilder
    private var recipientMethodPicker: some View {
        if viewModel.filteredRecipientMethods.isEmpty {
            Text("No eligible \(viewModel.destinationType == .card ? "card" : "bank") payout methods found.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Picker("Recipient payout method", selection: $viewModel.selectedRecipientMethodId) {
                ForEach(viewModel.filteredRecipientMethods) { method in
                    Text(methodLabel(method)).tag(viewModel.recipientMethodIdentifier(method))
                }
            }
        }
    }

    @ViewBuilder
    private func metricChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.tertiarySystemBackground))
        )
    }

    @ViewBuilder
    private func confirmationRow(title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 95, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer()
        }
    }

    @ViewBuilder
    private var beneficiarySearchSheet: some View {
        NavigationStack {
            List {
                if filteredBeneficiaries.isEmpty {
                    Text("No recipients match your search.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredBeneficiaries) { item in
                        Button {
                            viewModel.selectedBeneficiaryId = item.id ?? ""
                            beneficiarySearchQuery = ""
                            showBeneficiarySearchSheet = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name ?? "Beneficiary")
                                        .foregroundStyle(.primary)
                                    Text([item.network, item.phone].compactMap { $0 }.joined(separator: " • "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.id == viewModel.selectedBeneficiaryId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $beneficiarySearchQuery, prompt: "Search recipient")
            .navigationTitle("Select Recipient")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        beneficiarySearchQuery = ""
                        showBeneficiarySearchSheet = false
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var appUserRecipientSheet: some View {
        NavigationStack {
            List {
                if filteredAppUsers.isEmpty {
                    Text("No recipients match your search.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredAppUsers) { item in
                        Button {
                            viewModel.recipientUserId = item.uid
                            appUserSearchQuery = ""
                            showAppUserRecipientSheet = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .foregroundStyle(.primary)
                                    Text(appUserSearchSubtitle(item))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.uid == viewModel.recipientUserId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $appUserSearchQuery, prompt: "Search by name, phone, email")
            .navigationTitle("Select Recipient")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        appUserSearchQuery = ""
                        showAppUserRecipientSheet = false
                    }
                }
            }
        }
    }

    private var selectedAppUserRecipientLabel: String {
        if let selected = viewModel.selectedAppUserRecord {
            return selected.name
        }
        return "Select recipient"
    }

    private var selectedBeneficiaryLabel: String {
        guard let item = viewModel.selectedBeneficiaryRecord else { return "Select recipient" }
        return beneficiaryLabel(item)
    }

    private var hasSelectedAppUserRecipient: Bool {
        viewModel.selectedAppUserRecord != nil
    }

    private var submitFundingSourceRawValue: String {
        selectedFundingMethod.rawValue
    }

    private var canSubmitCurrentFlow: Bool {
        if recipientLane == .appUser && selectedFundingMethod != .wallet {
            return viewModel.canSubmitIgnoringWallet
                && !linkedFundingMethodsForSelection.isEmpty
                && !viewModel.selectedFundingMethodId.isEmpty
        }
        if recipientLane == .mobileMoney && selectedFundingMethod != .wallet {
            return viewModel.canSubmitIgnoringWallet
                && !linkedFundingMethodsForSelection.isEmpty
                && !viewModel.selectedFundingMethodId.isEmpty
        }
        return viewModel.canSubmit
    }

    private var shouldShowWalletInsufficientWarning: Bool {
        if recipientLane == .mobileMoney {
            return selectedFundingMethod == .wallet && viewModel.isWalletInsufficient
        }
        return viewModel.isWalletInsufficient
    }

    private var appUserFromCurrencyCode: String {
        let code = viewModel.fromCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.isEmpty ? sourceCurrencyCode : code
    }

    private var filteredAppUsers: [DirectoryUserRecord] {
        let query = appUserSearchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !query.isEmpty else { return viewModel.appUsersRecentFirst }

        return viewModel.appUsersRecentFirst.filter { item in
            item.name.lowercased().contains(query) ||
                item.phoneNumber.lowercased().contains(query) ||
                item.email.lowercased().contains(query)
        }
    }

    private var filteredAppUserFundingOptions: [SendFundingMethodOption] {
        let query = appUserFundingSearchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !query.isEmpty else { return SendFundingMethodOption.allCases }
        return SendFundingMethodOption.allCases.filter { $0.title.lowercased().contains(query) }
    }

    private var sourceCurrencyCode: String {
        let code = viewModel.summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.isEmpty ? "USD" : code
    }

    private var linkedFundingMethodsForSelection: [PaymentMethodRecord] {
        viewModel.fundingMethods(for: selectedFundingMethod.rawValue)
    }

    private var selectedLinkedFundingMethodLabel: String {
        viewModel.selectedFundingMethodLabel(for: selectedFundingMethod.rawValue) ?? "No linked method selected"
    }

    private var mobileTargetCurrencyCode: String {
        guard let country = viewModel.selectedBeneficiaryRecord?.country else {
            return sourceCurrencyCode
        }
        let normalized = country.trimmingCharacters(in: .whitespacesAndNewlines)
        return currencyByCountry[normalized] ?? sourceCurrencyCode
    }

    private var appUserDestinationCurrencyCode: String {
        if let walletCurrency = viewModel.selectedAppUserRecord?.walletCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
           !walletCurrency.isEmpty {
            return walletCurrency.uppercased()
        }
        if let country = viewModel.selectedAppUserRecord?.country?.trimmingCharacters(in: .whitespacesAndNewlines),
           !country.isEmpty {
            return currencyByCountry[country] ?? sourceCurrencyCode
        }
        return sourceCurrencyCode
    }

    private var parsedAmountValue: Double {
        let cleaned = viewModel.amountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    private var mobileEquivalentFormula: String? {
        guard parsedAmountValue > 0 else { return nil }

        if sourceCurrencyCode == mobileTargetCurrencyCode {
            return "\(formattedCurrency(parsedAmountValue, code: sourceCurrencyCode)) = \(formattedCurrency(parsedAmountValue, code: mobileTargetCurrencyCode))"
        }

        guard let quote = viewModel.quote,
              quote.targetCurrency.uppercased() == mobileTargetCurrencyCode else {
            return nil
        }
        return "\(formattedCurrency(quote.sourceAmount, code: quote.sourceCurrency)) = \(formattedCurrency(quote.recipientAmount, code: quote.targetCurrency))"
    }

    private var mobileOneDollarEquivalentText: String {
        if sourceCurrencyCode == mobileTargetCurrencyCode {
            return "\(formattedCurrency(1, code: sourceCurrencyCode)) = \(formattedCurrency(1, code: mobileTargetCurrencyCode))"
        }

        guard let quote = viewModel.quote,
              quote.sourceAmount > 0,
              quote.targetCurrency.uppercased() == mobileTargetCurrencyCode else {
            return "Add amount to calculate"
        }

        let ratePerDollar = quote.recipientAmount / quote.sourceAmount
        return "\(formattedCurrency(1, code: sourceCurrencyCode)) = \(formattedCurrency(ratePerDollar, code: mobileTargetCurrencyCode))"
    }

    private var mobileEquivalentAmountText: String {
        guard parsedAmountValue > 0 else { return "--" }

        if sourceCurrencyCode == mobileTargetCurrencyCode {
            return formattedCurrency(parsedAmountValue, code: mobileTargetCurrencyCode)
        }

        guard let quote = viewModel.quote,
              quote.targetCurrency.uppercased() == mobileTargetCurrencyCode else {
            return "Calculating..."
        }

        return formattedCurrency(quote.recipientAmount, code: mobileTargetCurrencyCode)
    }

    private var appUserEquivalentAmountText: String {
        guard parsedAmountValue > 0 else { return "--" }
        if sourceCurrencyCode == appUserDestinationCurrencyCode {
            return formattedCurrency(parsedAmountValue, code: appUserDestinationCurrencyCode)
        }
        guard let quote = viewModel.quote,
              quote.targetCurrency.uppercased() == appUserDestinationCurrencyCode else {
            return "Calculating..."
        }
        return formattedCurrency(quote.recipientAmount, code: appUserDestinationCurrencyCode)
    }

    private var appUserEquivalentFormula: String? {
        guard parsedAmountValue > 0 else { return nil }
        if sourceCurrencyCode == appUserDestinationCurrencyCode {
            return "\(formattedCurrency(parsedAmountValue, code: sourceCurrencyCode)) = \(formattedCurrency(parsedAmountValue, code: appUserDestinationCurrencyCode))"
        }
        guard let quote = viewModel.quote,
              quote.targetCurrency.uppercased() == appUserDestinationCurrencyCode else {
            return nil
        }
        return "\(formattedCurrency(quote.sourceAmount, code: quote.sourceCurrency)) = \(formattedCurrency(quote.recipientAmount, code: quote.targetCurrency))"
    }

    private var appUserOneDollarEquivalentText: String {
        if sourceCurrencyCode == appUserDestinationCurrencyCode {
            return "\(formattedCurrency(1, code: sourceCurrencyCode)) = \(formattedCurrency(1, code: appUserDestinationCurrencyCode))"
        }
        guard let quote = viewModel.quote,
              quote.sourceAmount > 0,
              quote.targetCurrency.uppercased() == appUserDestinationCurrencyCode else {
            return "Fetching \(sourceCurrencyCode) to \(appUserDestinationCurrencyCode) live rate..."
        }
        let ratePerDollar = quote.recipientAmount / quote.sourceAmount
        return "\(formattedCurrency(1, code: sourceCurrencyCode)) = \(formattedCurrency(ratePerDollar, code: appUserDestinationCurrencyCode))"
    }

    private var filteredRecentTransactions: [WalletTransactionRecord] {
        let query = recentTransactionsSearchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !query.isEmpty else { return viewModel.recentTransactions }

        return viewModel.recentTransactions.filter { item in
            let title = item.title.lowercased()
            let type = item.type.lowercased()
            let note = (item.note ?? "").lowercased()
            let amount = String(format: "%.2f", item.amount)
            return title.contains(query) || type.contains(query) || note.contains(query) || amount.contains(query)
        }
    }

    private var selectedRecentTransaction: WalletTransactionRecord? {
        viewModel.recentTransactions.first { $0.id == selectedRecentTransactionId }
    }

    private var selectedRecentTransactionLabel: String {
        if let selectedRecentTransaction {
            return "\(selectedRecentTransaction.title) • \(formattedAmount(selectedRecentTransaction.amount))"
        }
        if viewModel.recentTransactions.isEmpty {
            return "No recent transactions"
        }
        return "Select recent transaction"
    }

    private var filteredBeneficiaries: [BeneficiaryRecord] {
        let query = beneficiarySearchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else { return viewModel.beneficiariesRecentFirst }

        return viewModel.beneficiariesRecentFirst.filter { item in
            let name = item.name?.lowercased() ?? ""
            let phone = item.phone?.lowercased() ?? ""
            let network = item.network?.lowercased() ?? ""
            return name.contains(query) || phone.contains(query) || network.contains(query)
        }
    }

    private var mobileRecipientUserLabel: String {
        if let linkedUser = viewModel.selectedAppUserRecord {
            return "\(linkedUser.name) (\(linkedUser.uid))"
        }
        let raw = viewModel.recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            return "Not linked (optional)"
        }
        return raw
    }

    private func refreshMobileMoneyQuote() {
        guard recipientLane == .mobileMoney else { return }

        let from = sourceCurrencyCode
        let to = mobileTargetCurrencyCode
        if viewModel.fromCurrency != from {
            viewModel.fromCurrency = from
        }
        if viewModel.toCurrency != to {
            viewModel.toCurrency = to
        }

        quoteRefreshTask?.cancel()
        guard parsedAmountValue > 0 else { return }
        guard from != to else { return }

        quoteRefreshTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            await viewModel.fetchQuote()
        }
    }

    private func refreshAppUserQuote() {
        guard recipientLane == .appUser else { return }
        guard hasSelectedAppUserRecipient else { return }

        let from = appUserFromCurrencyCode
        let to = appUserDestinationCurrencyCode

        if viewModel.fromCurrency != from {
            viewModel.fromCurrency = from
        }
        if viewModel.toCurrency != to {
            viewModel.toCurrency = to
        }

        appUserQuoteRefreshTask?.cancel()
        guard parsedAmountValue > 0 else { return }
        guard from != to else { return }

        appUserQuoteRefreshTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            await viewModel.fetchQuote()
        }
    }

    private func formattedCurrency(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code.uppercased()
        return formatter.string(from: NSNumber(value: value))
            ?? "\(code.uppercased()) \(String(format: "%.2f", value))"
    }

    private var balanceText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        return formatter.string(from: NSNumber(value: viewModel.summary.balance))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", viewModel.summary.balance))"
    }

    private var actionTitle: String {
        switch viewModel.destinationType {
        case .wallet:
            return "Send to App User Wallet"
        case .card:
            return "Send to App User Card"
        case .bank:
            return "Send to App User Bank"
        case .beneficiary:
            return "Send to Beneficiary Mobile Money"
        }
    }

    private func beneficiaryLabel(_ item: BeneficiaryRecord) -> String {
        let name = item.name ?? "Beneficiary"
        let suffix = [item.network, item.phone].compactMap { $0 }.joined(separator: " - ")
        return suffix.isEmpty ? name : "\(name) - \(suffix)"
    }

    private func appUserSearchSubtitle(_ item: DirectoryUserRecord) -> String {
        let fallback = item.uid
        if !item.phoneNumber.isEmpty { return item.phoneNumber }
        if !item.email.isEmpty { return item.email }
        return fallback
    }

    private func methodLabel(_ method: PaymentMethodRecord) -> String {
        let primary = (method.bankName ?? method.brand ?? method.type ?? "Method").capitalized
        let last4 = (method.last4 ?? "0000")
        return "\(primary) ...\(last4)"
    }

    private func formattedAmount(_ amount: Double) -> String {
        let sign = amount >= 0 ? "+" : "-"
        return "\(sign)\(String(format: "%.2f", abs(amount)))"
    }
}

private struct CardContainer<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct AddBeneficiarySheet: View {
    @ObservedObject var viewModel: WalletTransactViewModel
    @Binding var isPresented: Bool

    @State private var country = "Ghana"
    @State private var network = "MTN"
    @State private var localPhoneNumber = ""
    @State private var fullName = ""

    private let countryConfigs: [String: (dialCode: String, networks: [String])] = [
        "Ghana": ("+233", ["MTN", "AirtelTigo", "Telecel"]),
        "Uganda": ("+256", ["MTN", "Airtel"]),
        "Kenya": ("+254", ["M-Pesa", "Airtel Money"]),
        "Rwanda": ("+250", ["MTN", "Airtel"]),
        "Tanzania": ("+255", ["M-Pesa", "Airtel Money", "Tigo Pesa", "HaloPesa"])
    ]

    private var availableCountries: [String] {
        countryConfigs.keys.sorted()
    }

    private var availableNetworks: [String] {
        countryConfigs[country]?.networks ?? ["MTN"]
    }

    private var selectedDialCode: String {
        countryConfigs[country]?.dialCode ?? "+233"
    }

    private var sanitizedLocalPhone: String {
        localPhoneNumber.filter(\.isNumber)
    }

    private var fullPhoneNumber: String {
        "\(selectedDialCode)\(sanitizedLocalPhone)"
    }

    private var canSubmit: Bool {
        !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            sanitizedLocalPhone.count >= 6 &&
            !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !viewModel.isCreatingBeneficiary
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Mobile Money Beneficiary", systemImage: "person.badge.plus.fill")
                            .font(.headline)
                        Text("Add a recipient for mobile money transfers.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Transfer Routing") {
                    Picker("Country", selection: $country) {
                        ForEach(availableCountries, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: country) { _, selected in
                        let first = countryConfigs[selected]?.networks.first ?? "MTN"
                        network = first
                    }

                    Picker("Network", selection: $network) {
                        ForEach(availableNetworks, id: \.self) { item in
                            Text(item).tag(item)
                        }
                    }
                    .pickerStyle(.menu)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(selectedDialCode)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(.tertiarySystemBackground))
                                )

                            TextField("Enter phone number without country code", text: $localPhoneNumber)
                                .keyboardType(.phonePad)
                        }

                        Text("Full number: \(fullPhoneNumber)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Beneficiary Details") {
                    TextField("Beneficiary Full Names", text: $fullName)
                }

                Section {
                    Button {
                        Task {
                            await viewModel.addBeneficiary(
                                name: fullName,
                                country: country,
                                network: network,
                                phone: fullPhoneNumber
                            )
                            if viewModel.errorMessage == nil {
                                isPresented = false
                            }
                        }
                    } label: {
                        if viewModel.isCreatingBeneficiary {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Save Beneficiary")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(!canSubmit)
                    .buttonStyle(.borderedProminent)
                }
            }
            .navigationTitle("Add Beneficiary")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
        }
    }
}
