import SwiftUI
import UIKit
import MapKit
import Combine

private enum WalletRecipientLane: String, CaseIterable, Identifiable {
    case appUser = "app_user"
    case mobileMoney = "mobile_money"
    case bankAccount = "bank_account"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appUser: return "App User"
        case .mobileMoney: return "Mobile Money"
        case .bankAccount: return "Bank Account"
        }
    }

    var subtitle: String {
        switch self {
        case .appUser: return "Send to another member"
        case .mobileMoney: return "Send to a saved mobile money recipient"
        case .bankAccount: return "Send to a local bank or SWIFT payout beneficiary"
        }
    }

    var iconName: String {
        switch self {
        case .appUser: return "person.2.fill"
        case .mobileMoney: return "iphone.gen3.radiowaves.left.and.right"
        case .bankAccount: return "building.columns.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .appUser: return .blue
        case .mobileMoney: return WalletDesign.mobileMoneyAccent
        case .bankAccount: return .teal
        }
    }
}

private enum BeneficiaryPayoutKind: String, CaseIterable, Identifiable {
    case mobileMoney
    case bankAccount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mobileMoney: return "Mobile Money"
        case .bankAccount: return "Bank Account"
        }
    }
}

struct WalletAddressLookupSuggestion: Identifiable {
    let completion: MKLocalSearchCompletion

    var id: String { "\(completion.title)|\(completion.subtitle)" }
    var title: String { completion.title }
    var subtitle: String { completion.subtitle }
}

/// Keeps the quote countdown self-contained so its one-second tick does not
/// invalidate the full Send Money form and all recipient/quote getters.
private struct WalletQuoteExpiryCountdownText: View {
    let expiresAtMs: Int64

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int((Double(expiresAtMs) - context.date.timeIntervalSince1970 * 1000) / 1000))
            Text(
                remaining > 0
                    ? String(format: "Quote expires in %d:%02d", remaining / 60, remaining % 60)
                    : "Quote expired"
            )
        }
    }
}

@MainActor
final class WalletAddressLookupModel: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    let objectWillChange = ObservableObjectPublisher()

    @Published private(set) var suggestions: [WalletAddressLookupSuggestion] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var isResolving = false

    private let completer = MKLocalSearchCompleter()
    private let country: String

    init(initialQuery: String, country: String) {
        self.country = country.trimmingCharacters(in: .whitespacesAndNewlines)
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        update(query: initialQuery)
    }

    func update(query: String) {
        errorMessage = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            completer.queryFragment = ""
            return
        }
        completer.queryFragment = country.isEmpty || trimmed.localizedCaseInsensitiveContains(country) ?
            trimmed :
            "\(trimmed), \(country)"
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        suggestions = completer.results.map(WalletAddressLookupSuggestion.init)
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        suggestions = []
        errorMessage = "Address suggestions are unavailable right now. Enter the address manually."
    }

    func resolve(_ suggestion: WalletAddressLookupSuggestion) async -> String? {
        isResolving = true
        errorMessage = nil
        defer { isResolving = false }

        do {
            let response = try await MKLocalSearch(
                request: MKLocalSearch.Request(completion: suggestion.completion)
            ).start()
            guard let placemark = response.mapItems.first?.placemark else {
                return fallbackAddress(for: suggestion)
            }
            let street = [placemark.subThoroughfare, placemark.thoroughfare]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let parts = [
                street,
                placemark.locality,
                placemark.administrativeArea,
                placemark.postalCode,
                placemark.country,
            ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            let address = parts.joined(separator: ", ")
            return address.isEmpty ? fallbackAddress(for: suggestion) : address
        } catch {
            errorMessage = "Could not open that address. Choose another result or enter it manually."
            return nil
        }
    }

    private func fallbackAddress(for suggestion: WalletAddressLookupSuggestion) -> String {
        [suggestion.title, suggestion.subtitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

struct WalletAddressLookupSheet: View {
    let title: String
    let country: String
    let initialQuery: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: WalletAddressLookupModel
    @State private var query: String

    init(
        title: String,
        country: String,
        initialQuery: String,
        onSelect: @escaping (String) -> Void
    ) {
        self.title = title
        self.country = country
        self.initialQuery = initialQuery
        self.onSelect = onSelect
        _query = State(initialValue: initialQuery)
        _model = StateObject(wrappedValue: WalletAddressLookupModel(
            initialQuery: initialQuery,
            country: country
        ))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Search an address or institution", text: $query)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .onChange(of: query) { _, newValue in
                            model.update(query: newValue)
                        }
                    Text("Search includes \(country). Review the selected address before saving.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage = model.errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Suggestions") {
                    if model.suggestions.isEmpty {
                        Text("Enter an address or institution name to search.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.suggestions) { suggestion in
                            Button {
                                Task {
                                    if let address = await model.resolve(suggestion) {
                                        onSelect(address)
                                        dismiss()
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(suggestion.title)
                                        .foregroundStyle(.primary)
                                    if !suggestion.subtitle.isEmpty {
                                        Text(suggestion.subtitle)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .disabled(model.isResolving)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

private enum AppUserTransferStep: Hashable {
    case recipient
    case destination
    case amount
    case funding
}

private enum MobileMoneyTransferStep: Hashable {
    case recipient
    case amount
    case funding
}

struct WalletTransactView: View {
    let user: AppSessionUser
    /// Opens the verified add/edit recipient form for this saved recipient on first load.
    var initialEditBeneficiary: BeneficiaryRecord? = nil

    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var viewModel = WalletTransactViewModel()
    @State private var selectedRoute: WalletRecipientLane? = nil
    @State private var recipientLane: WalletRecipientLane = .appUser
    @State private var showAddRecipientSheet = false
    @State private var editingBeneficiary: BeneficiaryRecord?
    @State private var showPendingRefreshConfirm = false
    @State private var pendingRefreshBeneficiary: BeneficiaryRecord?
    @State private var showMobileRecipientSheet = false
    @State private var showAppUserRecipientSheet = false
    @State private var showFundingPicker = false
    @State private var showMobileHistorySheet = false
    @State private var showAppUserHistorySheet = false
    @State private var showAppUserReview = false
    @State private var showMobileMoneyReview = false
    @State private var transferReceipt: WalletTransferReceiptRecord?
    @State private var isOpeningActiveTransferProgress = false
    @State private var selectedActivityDetailTransaction: WalletTransactionRecord?
    @State private var submitTask: Task<Void, Never>?
    @State private var confirmationTask: Task<Void, Never>?
    @State private var expandedAppUserSteps: Set<AppUserTransferStep> = [.recipient]
    @State private var expandedMobileMoneySteps: Set<MobileMoneyTransferStep> = [.recipient]
    @State private var mobileMoneySearchQuery = ""
    @State private var selectedMobileMoneyBeneficiaryId = ""
    @State private var selectedBankBeneficiaryId = ""
    @State private var didOpenInitialEdit = false
    @State private var highlightTransferSetupPrompt = false
    @State private var isOpeningRoute = false
    @State private var routeOpeningTask: Task<Void, Never>?
    private var isAppUserActiveFlow: Bool {
        selectedRoute == .appUser
    }
    private var isMobileMoneyActiveFlow: Bool {
        selectedRoute == .mobileMoney
    }
    private var isBankAccountActiveFlow: Bool {
        selectedRoute == .bankAccount
    }
    private var isBeneficiaryActiveFlow: Bool {
        isMobileMoneyActiveFlow || isBankAccountActiveFlow
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                balanceCard
                if !viewModel.isDirectTransferReady {
                    appUserWalletActivationPrompt
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.orange.opacity(highlightTransferSetupPrompt ? 0.9 : 0), lineWidth: 2)
                        )
                }
                destinationRouterCard
                activeTransferStatusCard

                if isOpeningRoute {
                    routeOpeningCard
                } else if selectedRoute == nil {
                    routeStartHintCard
                } else if isAppUserActiveFlow {
                    appUserTransferFlowContent
                } else if isBeneficiaryActiveFlow {
                    mobileMoneyTransferFlowContent
                }
            }
            .padding(16)
            .padding(.bottom, (isAppUserActiveFlow || isBeneficiaryActiveFlow) ? 168 : 0)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(
            isOpeningRoute ? "Preparing transfer" :
                (isAppUserActiveFlow ? "Send money" :
                    (isMobileMoneyActiveFlow ? "Send to mobile money" : (isBankAccountActiveFlow ? "Send to bank account" : "Transfers")))
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Keep Close / back tappable while a lane is opening: only mount the
            // sticky review bar after setup is ready (locked taps never reach here).
            if viewModel.isDirectTransferReady {
                if isAppUserActiveFlow {
                    appUserReviewBottomBar
                } else if isBeneficiaryActiveFlow {
                    mobileMoneyReviewBottomBar
                }
            }
        }
        .task(id: user.uid) {
            await Task.yield()
            await viewModel.refresh(uid: user.uid)
            openInitialEditIfNeeded()
        }
        .onChange(of: viewModel.hasLoadedTransferData) { _, isReady in
            guard isReady else { return }
            openInitialEditIfNeeded()
        }
        .task(id: viewModel.activeTransferPayoutRequestId) {
            // Keep the Send Money screen accurate even after the customer closes
            // the receipt while delivery is still awaiting provider confirmation.
            while !Task.isCancelled && viewModel.hasActiveTransfer {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, viewModel.hasActiveTransfer else { break }
                await viewModel.refreshActiveTransferStatus()
            }
        }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .onReceive(NotificationCenter.default.publisher(for: .walletFinancialStateDidChange)) { notification in
            guard let updatedUid = notification.userInfo?["uid"] as? String,
                  updatedUid == user.uid else { return }
            Task { await viewModel.refresh(uid: user.uid) }
        }
        .onDisappear {
            routeOpeningTask?.cancel()
            routeOpeningTask = nil
            submitTask?.cancel()
            submitTask = nil
            confirmationTask?.cancel()
            confirmationTask = nil
        }
        .onChange(of: viewModel.selectedBeneficiaryId) { _, newValue in
            rememberBeneficiarySelection(newValue)
        }
        .sheet(isPresented: $showAddRecipientSheet) {
            AddBeneficiarySheet(
                viewModel: viewModel,
                isPresented: $showAddRecipientSheet,
                editingBeneficiary: editingBeneficiary,
                initialKind: isBankAccountActiveFlow ? .bankAccount : .mobileMoney
            )
            .onDisappear { editingBeneficiary = nil }
        }
        .sheet(isPresented: $showMobileRecipientSheet, onDismiss: {
            viewModel.setBeneficiaryPickerPresented(false)
        }) {
            MobileRecipientSheet(
                recipients: activeBeneficiaryRecipients,
                selectedRecipientId: $viewModel.selectedBeneficiaryId,
                recencyText: { relativeTimeText(for: viewModel.lastTransferDate(for: $0)) },
                label: beneficiaryLabel,
                title: isBankAccountActiveFlow ? "Bank Recipients" : "Mobile Money Recipients",
                searchPrompt: isBankAccountActiveFlow ? "Search name, bank, account, or country" : "Search name, phone, network, or country",
                onAddRecipient: {
                    showAddRecipientSheet = true
                }
            )
        }
        .sheet(isPresented: $showAppUserRecipientSheet) {
            AppUserRecipientSheet(
                recentRecipients: viewModel.appUserRecipients,
                users: viewModel.appUserRecipientDirectoryUsers,
                selectedRecipientId: $viewModel.recipientUserId,
                onSelectRecent: { option in
                    viewModel.selectAppUserRecipient(option)
                },
                onSelect: { userRecord in
                    viewModel.selectAppUser(userRecord)
                }
            )
        }
        .sheet(isPresented: $showFundingPicker) {
            FundingOptionSearchSheet(
                options: viewModel.displayedFundingOptions,
                selectedOptionId: $viewModel.selectedFundingMethodId
            )
        }
        .sheet(isPresented: $showMobileHistorySheet) {
            TransactionHistorySearchSheet(
                title: isBankAccountActiveFlow ? "Bank Transfer History" : "Mobile Money History",
                prompt: isBankAccountActiveFlow ? "Search bank transfers" : "Search mobile money transfers",
                items: activeBeneficiaryHistoryItems,
                selectedTransactionId: isBankAccountActiveFlow ? $viewModel.selectedBankActivityId : $viewModel.selectedRecentActivityId
            )
        }
        .sheet(isPresented: $showAppUserHistorySheet) {
            TransactionHistorySearchSheet(
                title: "App User History",
                prompt: "Search app user transfers",
                items: viewModel.recentAppUserActivity,
                selectedTransactionId: $viewModel.selectedAppUserActivityId
            )
        }
        .sheet(isPresented: $showMobileMoneyReview) {
            MobileMoneyTransferReviewSheet(
                user: user,
                viewModel: viewModel,
                amountText: currencyText(parsedTransferAmount),
                recipientSummary: selectedRecipientLabel,
                recipient: selectedMobileMoneyBeneficiary,
                lane: activeBeneficiaryReceiptLane,
                onComplete: { showMobileMoneyReview = false },
                onDismiss: { showMobileMoneyReview = false }
            )
        }
        .sheet(isPresented: $showAppUserReview) {
            AppUserTransferReviewSheet(
                user: user,
                viewModel: viewModel,
                amountText: currencyText(parsedTransferAmount),
                receiveMethod: appUserDestinationStepSummary,
                onComplete: { showAppUserReview = false },
                onDismiss: { showAppUserReview = false }
            )
        }
        .sheet(item: $transferReceipt) { receipt in
            WalletTransferReceiptSheet(
                receipt: receipt,
                viewModel: viewModel,
                user: user,
                onDone: { transferReceipt = nil }
            )
        }
        .sheet(item: $selectedActivityDetailTransaction) { transaction in
            TransactionActivityDetailSheet(transaction: transaction)
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .confirmationDialog(
            "Check recipient again?",
            isPresented: $showPendingRefreshConfirm,
            titleVisibility: .visible
        ) {
            Button("Check again") {
                guard let beneficiary = pendingRefreshBeneficiary else { return }
                pendingRefreshBeneficiary = nil
                Task { await viewModel.refreshSavedBeneficiaryVerification(beneficiary) }
            }
            Button("Cancel", role: .cancel) {
                pendingRefreshBeneficiary = nil
            }
        } message: {
            Text("We'll re-check this recipient with the payout provider. Continue only if you want to refresh verification now.")
        }
    }

    @ViewBuilder
    private var appUserTransferFlowContent: some View {
        Group {
            WalletLaneHeaderCard(
                title: "Member transfer",
                subtitle: "Use verified funding to deliver to a member's verified bank or mobile money route.",
                icon: "person.2.fill",
                accent: WalletDesign.appUserAccent,
                onChange: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedRoute = nil
                    }
                }
            )

            WalletProgressRail(
                steps: ["Recipient", "Delivery", "Amount", "Fund"],
                completedCount: appUserCompletedStepCount,
                accent: WalletDesign.appUserAccent
            )

            if !viewModel.isDirectTransferReady {
                appUserWalletActivationPrompt
            }

            TransferCollapsibleStepView(
                step: AppUserTransferStep.recipient,
                title: "1. Recipient",
                icon: "person.crop.circle.badge.checkmark",
                summary: appUserRecipientStepSummary,
                isComplete: isAppUserRecipientStepComplete,
                expandedSteps: $expandedAppUserSteps
            ) {
                modernAppUserRecipientSection
            }

            TransferCollapsibleStepView(
                step: AppUserTransferStep.destination,
                title: "2. Delivery",
                icon: "creditcard",
                summary: appUserDestinationStepSummary,
                isComplete: isAppUserDestinationStepComplete,
                expandedSteps: $expandedAppUserSteps
            ) {
                if viewModel.isDirectTransferReady {
                    appUserReceiveDestinationSection
                } else {
                    appUserDeliveryLockedCard
                }
            }

            TransferCollapsibleStepView(
                step: AppUserTransferStep.amount,
                title: "3. Amount",
                icon: "dollarsign.circle",
                summary: appUserAmountStepSummary,
                isComplete: isAppUserAmountStepComplete,
                expandedSteps: $expandedAppUserSteps
            ) {
                modernAppUserAmountSection
            }

            TransferCollapsibleStepView(
                step: AppUserTransferStep.funding,
                title: "4. Funding",
                icon: "creditcard",
                summary: viewModel.selectedFundingOption.title,
                isComplete: isAppUserFundingStepComplete,
                expandedSteps: $expandedAppUserSteps
            ) {
                appUserFundingSection
            }

            transferStatusAlertsSection

            if !isAppUserRecipientStepComplete {
                transactionHistoryCardNeutral
            }
        }
        .onChange(of: viewModel.recipientUserId) { _, newValue in
            guard isAppUserActiveFlow,
                  !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                expandedAppUserSteps = [.destination]
            }
        }
        .onChange(of: viewModel.isAppUserReceiveSelectionValid) { _, isValid in
            guard isAppUserActiveFlow, isValid else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                expandedAppUserSteps = [.amount]
            }
        }
    }

    @ViewBuilder
    private var appUserWalletActivationPrompt: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Transfer setup needed", systemImage: "exclamationmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Add a funding method and any receive routes in Payment Methods, then continue with Send Money. This app does not hold customer funds.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            NavigationLink {
                PaymentMethodsView(user: user)
            } label: {
                Label("Open Payment Methods", systemImage: "creditcard.and.123")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }

    @ViewBuilder
    private var appUserDeliveryLockedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Finish transfer setup to load member routes.")
                .font(.subheadline.weight(.semibold))
            Text("Member sends use the recipient's saved bank or mobile money route after your direct-transfer setup is complete.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.blue.opacity(0.08))
        )
    }

    @ViewBuilder
    private var mobileMoneyTransferFlowContent: some View {
        Group {
            WalletLaneHeaderCard(
                title: isBankAccountActiveFlow ? "Bank account transfer" : "Mobile money transfer",
                subtitle: isBankAccountActiveFlow
                    ? "Send to a local bank or SWIFT payout beneficiary. Provider confirmation may be required."
                    : "Send to a saved recipient. Provider confirmation may be required.",
                icon: isBankAccountActiveFlow ? "building.columns.fill" : "iphone.gen3.radiowaves.left.and.right",
                accent: beneficiaryAccentColor,
                onChange: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedRoute = nil
                    }
                }
            )

            WalletProgressRail(
                steps: ["Recipient", "Amount", "Fund"],
                completedCount: mobileMoneyCompletedStepCount,
                accent: beneficiaryAccentColor
            )

            if !viewModel.isDirectTransferReady {
                appUserWalletActivationPrompt
            }

            TransferCollapsibleStepView(
                step: MobileMoneyTransferStep.recipient,
                title: "1. Recipient",
                icon: "person.crop.circle.badge.checkmark",
                summary: mobileMoneyRecipientStepSummary,
                isComplete: isMobileMoneyRecipientStepComplete,
                accentColor: beneficiaryAccentColor,
                expandedSteps: $expandedMobileMoneySteps
            ) {
                modernMobileMoneyRecipientSection
            }

            TransferCollapsibleStepView(
                step: MobileMoneyTransferStep.amount,
                title: "2. Amount",
                icon: "dollarsign.circle",
                summary: mobileMoneyAmountStepSummary,
                isComplete: isMobileMoneyAmountStepComplete,
                accentColor: beneficiaryAccentColor,
                expandedSteps: $expandedMobileMoneySteps
            ) {
                modernMobileMoneyAmountSection
            }

            TransferCollapsibleStepView(
                step: MobileMoneyTransferStep.funding,
                title: "3. Funding",
                icon: "creditcard",
                summary: viewModel.selectedFundingOption.title,
                isComplete: isMobileMoneyFundingStepComplete,
                accentColor: beneficiaryAccentColor,
                expandedSteps: $expandedMobileMoneySteps
            ) {
                mobileMoneyFundingSection
            }

            transferStatusAlertsSection

            if !isMobileMoneyRecipientStepComplete {
                transactionHistoryCardNeutral
            }
        }
        .onChange(of: viewModel.selectedBeneficiaryId) { _, newValue in
            guard isBeneficiaryActiveFlow,
                  !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                expandedMobileMoneySteps = selectedMobileMoneyBeneficiary?.hasServerVerifiedStatus == true ? [.amount] : [.recipient]
            }
        }
    }

    private var appUserCompletedStepCount: Int {
        var count = 0
        if isAppUserRecipientStepComplete { count += 1 }
        if isAppUserDestinationStepComplete { count += 1 }
        if isAppUserAmountStepComplete { count += 1 }
        if isAppUserFundingStepComplete { count += 1 }
        return count
    }

    private var mobileMoneyCompletedStepCount: Int {
        var count = 0
        if isMobileMoneyRecipientStepComplete { count += 1 }
        if isMobileMoneyAmountStepComplete { count += 1 }
        if isMobileMoneyFundingStepComplete { count += 1 }
        return count
    }

    @ViewBuilder
    private var compactLaneHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Member transfer", systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                Text("Send to a member's saved delivery route.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedRoute = nil
                }
            } label: {
                Text("Change")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 4)

    }

    @ViewBuilder
    private var balanceCard: some View {
        let usesNeutralBalance = (isAppUserActiveFlow || isBeneficiaryActiveFlow) && viewModel.isProviderHostedWalletMode
        CardContainer(
            background: usesNeutralBalance ?
                Color(.secondarySystemGroupedBackground) :
                Color.blue.opacity(0.92)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                    (viewModel.isDirectTransferReady ? "Direct Transfer" : "Transfer Setup") :
                    (viewModel.isDirectTransferReady ? "Available Balance" : "Transfer Setup"))
                    .font(.caption)
                    .foregroundStyle(usesNeutralBalance ? Color.secondary : Color.white.opacity(0.84))
                if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
                    Text(viewModel.isDirectTransferReady ? "Ready to send" : "Setup pending")
                        .font(.title.weight(.bold))
                        .foregroundStyle(usesNeutralBalance ? Color.primary : Color.white)
                    Text(
                        viewModel.isDirectTransferReady ?
                            "Use saved funding methods to send to members, bank accounts, and mobile money." :
                            "Direct transfers unlock after your account setup is approved."
                    )
                    .font(.footnote)
                    .foregroundStyle(usesNeutralBalance ? Color.secondary : Color.white.opacity(0.88))
                    if !viewModel.isDirectTransferReady {
                        Text("Finish your routes in Payment Methods and try again once approval is complete.")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(usesNeutralBalance ? Color.orange : Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    usesNeutralBalance ?
                                        Color.orange.opacity(0.15) :
                                        Color.orange.opacity(0.28)
                                )
                            )
                    }
                } else {
                    Text(balanceText)
                        .font(.title.weight(.bold))
                        .foregroundStyle(usesNeutralBalance ? Color.primary : Color.white)
                    if !viewModel.isDirectTransferReady {
                        Text("Direct transfers unlock after your account setup is approved.")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(usesNeutralBalance ? Color.orange : Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    usesNeutralBalance ?
                                        Color.orange.opacity(0.15) :
                                        Color.orange.opacity(0.28)
                                )
                            )
                    }
                    if let pendingDebitCents = viewModel.summary.pendingDebitCents, pendingDebitCents > 0 {
                        Text("Pending transfer hold: \(currencyText(Double(pendingDebitCents) / 100.0))")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(usesNeutralBalance ? Color.secondary : Color.white.opacity(0.9))
                    }
                    if viewModel.isWalletInsufficient {
                        Text("Insufficient available balance for this transfer.")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(usesNeutralBalance ? Color.orange : Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    usesNeutralBalance ?
                                        Color.orange.opacity(0.15) :
                                        Color.red.opacity(0.35)
                                )
                            )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var destinationRouterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Where are you sending?")
                    .font(.title3.weight(.bold))
                Text("Choose the transfer type that matches your recipient.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                routeOptionCard(.appUser)
                routeOptionCard(.mobileMoney)
                routeOptionCard(.bankAccount)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .stroke(Color(.separator).opacity(0.35), lineWidth: 0.8)
        )
    }

    @ViewBuilder
    private var activeTransferStatusCard: some View {
        if viewModel.hasActiveTransfer {
            VStack(alignment: .leading, spacing: 10) {
                Label("Transfer in progress", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.blue)

                if let receipt = viewModel.activeTransferReceipt {
                    Text(AppErrorMapper.neutralizingPartnerNames(receipt.subtitle))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text("\(receipt.currency) \(String(format: "%.2f", receipt.amount))")
                            .font(.subheadline.weight(.semibold))
                        Text("to \(receipt.recipientName)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        transferReceipt = receipt
                    } label: {
                        Label("View transfer progress", systemImage: "doc.text.magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("We are loading the latest transfer status. New transfers stay paused until it is complete.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        openActiveTransferProgress()
                    } label: {
                        if isOpeningActiveTransferProgress {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("View transfer progress", systemImage: "doc.text.magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(isOpeningActiveTransferProgress)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.blue.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.blue.opacity(0.22), lineWidth: 1)
            )
        }
    }

    private func openActiveTransferProgress() {
        guard !isOpeningActiveTransferProgress else { return }
        isOpeningActiveTransferProgress = true
        Task {
            let receipt = await viewModel.activeTransferProgressReceipt()
            guard !Task.isCancelled else { return }
            transferReceipt = receipt
            isOpeningActiveTransferProgress = false
        }
    }

    @ViewBuilder
    private func routeOptionCard(_ lane: WalletRecipientLane) -> some View {
        let isSelected = selectedRoute == lane
        // Never gray out the three routes while the snapshot loads — only lock
        // when transfer setup itself is incomplete.
        let isLocked = !viewModel.isDirectTransferReady
        Button {
            activateRoute(lane)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: lane.iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isLocked ? Color.secondary : lane.accentColor)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill((isLocked ? Color.secondary : lane.accentColor).opacity(0.14)))
                    Spacer()
                    if isLocked {
                        Label("Setup", systemImage: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    } else if isSelected {
                        Label("Selected", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }

                Text(lane.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Text(
                    isLocked
                        ? "Finish transfer setup in Payment Methods before choosing this route."
                        : routeSubtitle(for: lane)
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        isLocked
                            ? Color.orange.opacity(0.35)
                            : (isSelected ? lane.accentColor : lane.accentColor.opacity(0.2)),
                        lineWidth: isSelected && !isLocked ? 2 : 1
                    )
            )
            .opacity(isLocked ? 0.72 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isLocked || isOpeningRoute)
        .accessibilityHint(
            isLocked
                ? "Transfer setup is still pending. Open Payment Methods to finish approval first."
                : "Starts the \(lane.title) transfer flow."
        )
    }

    @ViewBuilder
    private var appUserReceiveDestinationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if viewModel.recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Pick a recipient first.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if viewModel.isLoadingRecipientMethods {
                recipientMethodsLoadingSkeleton
            } else if viewModel.appUserReceiveOptions.isEmpty {
                appUserRecipientReceiveSetupCard
            } else {
                Text(viewModel.appUserReceivePickerInstructions)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                appUserReceivePickerRow
                appUserDeliveryContextCard

                if let hint = viewModel.appUserReceiveDestinationHint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var appUserReceivePickerRow: some View {
        VStack(spacing: 8) {
            ForEach(viewModel.appUserReceiveOptions) { option in
                let isSelected = viewModel.selectedAppUserReceiveOptionId == option.id
                let isEnabled = viewModel.isAppUserReceiveOptionEnabled(option)
                Button {
                    guard isEnabled else { return }
                    viewModel.selectedAppUserReceiveOptionId = option.id
                    transferHaptic(.light)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: appUserReceiveOptionIconName(option))
                            .font(.title3)
                            .foregroundStyle(isSelected ? .blue : .secondary)
                            .frame(width: 34)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(option.routeKindLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(option.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                            if let reason = viewModel.appUserReceiveOptionUnavailableReason(option) {
                                Text(reason)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Spacer(minLength: 0)

                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected && isEnabled ? .blue : .secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? Color.blue.opacity(0.1) : Color(.tertiarySystemGroupedBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isSelected && isEnabled ? Color.blue.opacity(0.28) : Color(.separator).opacity(0.22), lineWidth: 0.9)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.58)
            }
        }
    }

    @ViewBuilder
    private var appUserDeliveryContextCard: some View {
        HStack(spacing: 12) {
            transferCountryPill(
                title: "Delivery country",
                country: viewModel.targetCountryDisplay,
                currency: viewModel.targetCurrencyDisplay,
                accent: .blue
            )

            if let routingPreview = viewModel.recipientRoutingPreview?.trimmedNonEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Verified route")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(routingPreview)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.blue.opacity(0.08))
        )
    }

    @ViewBuilder
    private var appUserRecipientReceiveSetupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This recipient cannot receive transfers yet.")
                .font(.subheadline.weight(.semibold))
            Text(viewModel.appUserRecipientReceiveSetupInstructions)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }

    private func appUserReceiveOptionIconName(_ option: AppUserReceiveOption) -> String {
        let normalizedLabel = option.routeKindLabel.lowercased()
        if normalizedLabel.contains("mobile") {
            return "iphone.gen3.radiowaves.left.and.right"
        }
        return "building.columns.fill"
    }

    @ViewBuilder
    private func appUserSetupPromptCard(message: String, buttonTitle: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            NavigationLink {
                PaymentMethodsView(user: user)
            } label: {
                Label(buttonTitle, systemImage: "creditcard")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }

    @ViewBuilder
    private var routeStartHintCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Start a transfer", systemImage: "paperplane.fill")
                .font(.headline)
            Text("Pick member, mobile money, or bank account above. You'll confirm amount, fees, and funding before sending.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                quickHintPill(title: "Members", icon: "person.2.fill")
                quickHintPill(title: "Mobile money", icon: "iphone.gen3.radiowaves.left.and.right")
                quickHintPill(title: "Bank", icon: "building.columns.fill")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    private var activeAppUserRecipientId: String? {
        viewModel.recipientUserId.trimmedNonEmpty
    }

    @ViewBuilder
    private var modernAppUserRecipientSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let selectedId = activeAppUserRecipientId {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color.blue.opacity(0.15))
                        .frame(width: 48, height: 48)
                        .overlay(
                            Text(String(viewModel.selectedAppUserName.prefix(1)).uppercased())
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.blue)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(viewModel.selectedAppUserName)
                            .font(.headline)
                        Text(viewModel.selectedAppUserSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Button("Change") {
                        showAppUserRecipientSheet = true
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Name, phone, or email", text: $viewModel.appUserSearchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

            Button {
                showAppUserRecipientSheet = true
            } label: {
                Label("Browse all recipients", systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            let query = viewModel.appUserSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let suggestedUsers = viewModel.appUserRecipientDirectoryUsers
                .filter { candidate in
                    !viewModel.appUserRecipients.contains(where: { $0.uid == candidate.uid })
                }
                .prefix(6)
            if !query.isEmpty {
                if viewModel.filteredAppUserSearchResults.isEmpty {
                    Text("No app users found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(viewModel.filteredAppUserSearchResults.prefix(5), id: \.id) { candidate in
                            Button {
                                viewModel.selectAppUser(candidate)
                                transferHaptic(.light)
                            } label: {
                                appUserSearchResultRow(candidate)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if !suggestedUsers.isEmpty {
                recentShortcutSection(
                    title: "Suggested members",
                    subtitle: "Available members you can route money to."
                ) {
                    ForEach(Array(suggestedUsers), id: \.id) { candidate in
                        Button {
                            viewModel.selectAppUser(candidate)
                            transferHaptic(.light)
                        } label: {
                            recentShortcutCard(
                                title: candidate.name,
                                subtitle: candidate.phoneNumber.trimmedNonEmpty ?? candidate.email.trimmedNonEmpty ?? "Member",
                                meta: "Saved route will load next",
                                isSelected: candidate.uid == activeAppUserRecipientId,
                                accent: .teal,
                                icon: "person.crop.circle.badge.checkmark"
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !viewModel.appUserRecipients.isEmpty {
                recentShortcutSection(
                    title: "Send again",
                    subtitle: "Quick picks from your latest member transfers."
                ) {
                    ForEach(viewModel.appUserRecipients.prefix(8)) { recent in
                        Button {
                            viewModel.selectAppUserRecipient(recent)
                            transferHaptic(.light)
                        } label: {
                            recentShortcutCard(
                                title: recent.name,
                                subtitle: recent.phoneNumber?.trimmedNonEmpty ?? "Recent member",
                                meta: recent.lastTransferAt.map { relativeTimeText(for: $0) } ?? "Sent recently",
                                isSelected: recent.uid == activeAppUserRecipientId,
                                accent: .blue,
                                icon: "paperplane.fill"
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func activityPreviewRow(_ item: WalletTransactionRecord) -> some View {
        let country = resolvedActivityCountry(for: item)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                CountryFlagBadge(country: country, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(AppErrorMapper.neutralizingPartnerNames(item.title))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let name = item.recipientName?.trimmedNonEmpty {
                        Text(name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    CountryFlagNameChip(country: country)
                    Text(activityDescriptorText(item))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    activityStatusBadge(for: item)
                    Text(activityAmountText(item))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(activityAmountForeground(for: item))
                }
            }

            if let note = item.note, !note.isEmpty {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if item.isReturnedStatus {
                Label("This send did not complete. Check its payment status or contact support for help.", systemImage: "arrow.uturn.backward.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func resolvedActivityCountry(for item: WalletTransactionRecord) -> String? {
        if let country = item.recipientCountry?.trimmedNonEmpty {
            return CountryDirectory.countryDisplayLabel(forCountryName: country)
        }
        if let beneficiaryId = item.beneficiaryId?.trimmedNonEmpty,
           let match = viewModel.beneficiaries.first(where: { $0.id == beneficiaryId }) {
            return CountryDirectory.countryDisplayLabel(forCountryName: match.country)
        }
        return nil
    }


    private var balanceText: String {
        currencyText(viewModel.spendableBalance)
    }

    private var laneAccentColor: Color {
        recipientLane == .appUser ? .blue : beneficiaryAccentColor
    }

    private var mobileMoneyAccentColor: Color {
        WalletDesign.mobileMoneyAccent
    }

    private var bankAccountAccentColor: Color {
        .teal
    }

    private var beneficiaryAccentColor: Color {
        isBankAccountActiveFlow ? bankAccountAccentColor : mobileMoneyAccentColor
    }

    private var activeHistoryItems: [WalletTransactionRecord] {
        switch recipientLane {
        case .appUser:
            return viewModel.recentAppUserActivity
        case .mobileMoney:
            return viewModel.recentMobileMoneyActivity
        case .bankAccount:
            return viewModel.recentBankAccountActivity
        }
    }

    private var activeBeneficiaryHistoryItems: [WalletTransactionRecord] {
        isBankAccountActiveFlow ? viewModel.recentBankAccountActivity : viewModel.recentMobileMoneyActivity
    }

    private var activeBeneficiaryReceiptLane: WalletTransferReceiptLane {
        isBankAccountActiveFlow ? .bankAccount : .mobileMoney
    }

    private var recentHistoryPreviewItems: [WalletTransactionRecord] {
        Array(activeHistoryItems.prefix(5))
    }

    private var hasReturnedPreviewItems: Bool {
        recentHistoryPreviewItems.contains { $0.isReturnedStatus }
    }

    private var transferReturnDisclosureText: String {
        WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
            "If a send is not completed, check its payment status or contact support for help." :
            "If a send is not approved, the held amount is returned to the balance automatically."
    }

    private func openHistorySheetForCurrentLane() {
        if recipientLane == .appUser {
            showAppUserHistorySheet = true
        } else {
            showMobileHistorySheet = true
        }
    }

    private func openInitialEditIfNeeded() {
        guard !didOpenInitialEdit,
              let beneficiary = initialEditBeneficiary,
              viewModel.hasTransferSnapshotReady else { return }
        guard viewModel.isDirectTransferReady else {
            highlightTransferSetupPrompt = true
            return
        }
        didOpenInitialEdit = true
        if let id = beneficiary.id?.trimmedNonEmpty,
           viewModel.beneficiaries.contains(where: { $0.id == id }) {
            viewModel.selectedBeneficiaryId = id
        }
        activateRoute(beneficiary.walletBeneficiaryPayoutKind == .bankAccount ? .bankAccount : .mobileMoney)
        editingBeneficiary = beneficiary
        showAddRecipientSheet = true
    }

    private func activateRoute(_ lane: WalletRecipientLane) {
        // Never enter a send lane while direct-transfer setup is pending. The old
        // path rebuilt funding pickers immediately and could hard-freeze the
        // full-screen Send Money cover (Close / back became untappable).
        // Snapshot loading no longer blocks the three route tiles — wait below
        // only if the customer taps before the first refresh finishes.
        guard viewModel.isDirectTransferReady, !isOpeningRoute else {
            transferHaptic(.warning)
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedRoute = nil
                highlightTransferSetupPrompt = true
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                withAnimation(.easeOut(duration: 0.25)) {
                    highlightTransferSetupPrompt = false
                }
            }
            return
        }

        rememberBeneficiarySelection(viewModel.selectedBeneficiaryId)
        recipientLane = lane
        if lane == .mobileMoney || lane == .bankAccount {
            mobileMoneySearchQuery = ""
        }
        expandedAppUserSteps = lane == .appUser ? [.recipient] : []
        expandedMobileMoneySteps = lane == .mobileMoney || lane == .bankAccount ? [.recipient] : []
        let rememberedBeneficiaryId: String = {
            guard lane == .mobileMoney || lane == .bankAccount else { return "" }
            let candidates = lane == .bankAccount
                ? viewModel.sortedBankBeneficiariesByRecency
                : viewModel.sortedMobileMoneyBeneficiariesByRecency
            let rememberedId = lane == .bankAccount
                ? selectedBankBeneficiaryId
                : selectedMobileMoneyBeneficiaryId
            return candidates.contains(where: { $0.id == rememberedId }) ? rememberedId : ""
        }()

        // Configure the lane before mounting its large SwiftUI form. This
        // prevents a partial recipient/funding rebuild from blocking Close or
        // back while the Send Money cover transitions in.
        routeOpeningTask?.cancel()
        let needsSnapshotWait = !viewModel.hasTransferSnapshotReady
        if needsSnapshotWait {
            isOpeningRoute = true
        }
        let mobileMoney = lane != .appUser
        let bankAccount = lane == .bankAccount
        routeOpeningTask = Task { @MainActor in
            if needsSnapshotWait {
                let ready = await viewModel.waitForTransferSnapshotIfNeeded()
                guard !Task.isCancelled, ready else {
                    isOpeningRoute = false
                    if !ready, viewModel.errorMessage == nil {
                        viewModel.errorMessage = "Could not load transfer routes. Pull to refresh and try again."
                    }
                    return
                }
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled, viewModel.isDirectTransferReady else {
                isOpeningRoute = false
                return
            }
            viewModel.configureForTransferLane(
                mobileMoney: mobileMoney,
                bankAccount: bankAccount
            )
            if lane == .mobileMoney || lane == .bankAccount {
                viewModel.selectedBeneficiaryId = rememberedBeneficiaryId
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedRoute = lane
                isOpeningRoute = false
            }
        }
    }

    @ViewBuilder
    private var routeOpeningCard: some View {
        CardContainer(background: Color(.secondarySystemGroupedBackground)) {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(WalletDesign.appUserAccent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preparing your transfer")
                        .font(.subheadline.weight(.semibold))
                    Text("Loading the selected recipient, delivery route, and funding options.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }

    private func rememberBeneficiarySelection(_ rawId: String) {
        guard let cleanId = rawId.trimmedNonEmpty,
              let beneficiary = viewModel.beneficiaries.first(where: { $0.id == cleanId }) else {
            return
        }
        if viewModel.isBankBeneficiary(beneficiary) {
            selectedBankBeneficiaryId = cleanId
        } else {
            selectedMobileMoneyBeneficiaryId = cleanId
        }
    }

    private func presentBeneficiaryBrowser() {
        viewModel.setBeneficiaryPickerPresented(true)
        showMobileRecipientSheet = true
    }

    private var selectedRecipientLabel: String {
        guard let selected = selectedMobileMoneyBeneficiary else {
            return "Choose recipient"
        }
        return beneficiaryLabel(selected)
    }

    private var selectedMobileMoneyBeneficiary: BeneficiaryRecord? {
        activeBeneficiaryRecipients.first { $0.id == viewModel.selectedBeneficiaryId }
    }

    private var activeBeneficiaryRecipients: [BeneficiaryRecord] {
        isBankAccountActiveFlow
            ? viewModel.sortedBankBeneficiariesByRecency
            : viewModel.sortedMobileMoneyBeneficiariesByRecency
    }

    private func beneficiaryLabel(_ item: BeneficiaryRecord) -> String {
        let name = item.name ?? "Recipient"
        let suffix = viewModel.beneficiaryAccountDisplay(item)
        return suffix.isEmpty ? name : "\(name) - \(suffix)"
    }

    private func activityAmountText(_ item: WalletTransactionRecord) -> String {
        currencyText(abs(item.amount))
    }

    private func activityAmountForeground(for item: WalletTransactionRecord) -> Color {
        if item.isTransferFundingActivity {
            return .secondary
        }
        return item.amount >= 0 ? .green : .red
    }

    private func activityDescriptorText(_ item: WalletTransactionRecord) -> String {
        var parts: [String] = [item.normalizedActivityTypeLabel]
        if let timestamp = shortActivityTimestamp(item.createdAt) {
            parts.append(timestamp)
        }
        return parts.joined(separator: " • ")
    }

    private func routeSubtitle(for lane: WalletRecipientLane) -> String {
        if viewModel.isDirectTransferReady {
            switch lane {
            case .appUser:
                return "Send to their saved mobile money, local bank, or SWIFT route."
            case .mobileMoney:
                return "Send to a saved mobile money recipient."
            case .bankAccount:
                return "Send to a local bank or SWIFT payout beneficiary."
            }
        }
        return lane.subtitle
    }

    private func currencyText(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        return formatter.string(from: NSNumber(value: value))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", value))"
    }

    private func relativeTimeText(for date: Date?) -> String {
        guard let date else { return "No recent transfer yet" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Last transfer \(formatter.localizedString(for: date, relativeTo: Date()))"
    }

    private func shortActivityTimestamp(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    @ViewBuilder
    private func activityStatusBadge(for item: WalletTransactionRecord) -> some View {
        Text(item.normalizedPayoutStatusLabel)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(activityStatusForeground(for: item))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(activityStatusBackground(for: item))
            )
    }

    private func activityStatusForeground(for item: WalletTransactionRecord) -> Color {
        if item.isDeliveredStatus { return .green }
        if item.isReturnedStatus { return .orange }
        if item.isFailedStatus { return .red }
        if item.isPendingStatus { return .blue }
        return .secondary
    }

    private func activityStatusBackground(for item: WalletTransactionRecord) -> Color {
        if item.isDeliveredStatus { return Color.green.opacity(0.14) }
        if item.isReturnedStatus { return Color.orange.opacity(0.16) }
        if item.isFailedStatus { return Color.red.opacity(0.14) }
        if item.isPendingStatus { return Color.blue.opacity(0.12) }
        return Color(.tertiarySystemFill)
    }

    @ViewBuilder
    private func quickHintPill(title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func recentShortcutSection<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    content()
                }
            }
        }
    }

    @ViewBuilder
    private func recentShortcutCard(
        title: String,
        subtitle: String,
        meta: String,
        isSelected: Bool,
        accent: Color,
        icon: String,
        country: String? = nil
    ) -> some View {
        HStack(spacing: 10) {
            if let country, CountryDirectory.countryDisplayLabel(forCountryName: country) != nil {
                CountryFlagBadge(country: country, size: 34)
            } else {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(accent)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let countryLabel = CountryDirectory.countryDisplayLabel(forCountryName: country) {
                    Text("\(CountryDirectory.flagEmoji(forCountryName: countryLabel)) \(countryLabel)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(meta)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            if isSelected {
                Spacer(minLength: 0)
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(accent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 180, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? accent.opacity(0.12) : Color(.tertiarySystemFill))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? accent.opacity(0.28) : Color.clear, lineWidth: 1)
        )
    }

    private func supportContextSummary(_ context: TransferSupportContext) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let timestampText = formatter.string(from: context.timestamp)
        var lines = ["Checked at \(timestampText)."]
        if let reference = context.payoutRequestId?.trimmedNonEmpty ?? context.beneficiaryVerificationId?.trimmedNonEmpty {
            lines.append("Reference: \(reference)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - App user flow (modern UI)

    private var parsedTransferAmount: Double {
        WalletAmountParser.parse(viewModel.amountText)
    }

    private var isAppUserRecipientStepComplete: Bool {
        viewModel.recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private var isAppUserDestinationStepComplete: Bool {
        guard isAppUserRecipientStepComplete else { return false }
        guard !viewModel.isLoadingRecipientMethods else { return false }
        return viewModel.isAppUserReceiveSelectionValid
    }

    private var isAppUserAmountStepComplete: Bool {
        viewModel.hasMinimumTransferAmount
    }

    private var isAppUserFundingStepComplete: Bool {
        isAppUserAmountStepComplete &&
            isAppUserDestinationStepComplete &&
            viewModel.fundingValidationError == nil
    }

    private var appUserRecipientStepSummary: String {
        isAppUserRecipientStepComplete ? viewModel.selectedAppUserName : "Not selected"
    }

    private var appUserDestinationStepSummary: String {
        viewModel.appUserReceiveMethodTitle
    }

    private var appUserAmountStepSummary: String {
        if parsedTransferAmount <= 0 { return "Enter amount" }
        if !viewModel.hasMinimumTransferAmount { return viewModel.transferMinimumMessage }
        if viewModel.activeConversionQuote != nil {
            return viewModel.transferTotalDebitBreakdownLabel
        }
        return currencyText(parsedTransferAmount)
    }

    private func transferHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private func transferHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    @ViewBuilder
    private var compactMobileLaneHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Mobile money transfer", systemImage: "iphone.gen3.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                Text("Send to a saved recipient. Phone approval or provider confirmation may be required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedRoute = nil
                }
            } label: {
                Text("Change")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func neutralSectionCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.bold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(.separator).opacity(0.5), lineWidth: 0.8)
        )
    }

    // MARK: - Mobile money flow (modern UI)

    private var isMobileMoneyRecipientStepComplete: Bool {
        guard let selectedId = viewModel.selectedBeneficiaryId.trimmedNonEmpty,
              let beneficiary = activeBeneficiaryRecipients.first(where: { $0.id == selectedId }) else {
            return false
        }
        return beneficiary.hasServerVerifiedStatus
    }

    private var isMobileMoneyAmountStepComplete: Bool {
        viewModel.hasMinimumTransferAmount
    }

    private var isMobileMoneyFundingStepComplete: Bool {
        isMobileMoneyAmountStepComplete &&
            isMobileMoneyRecipientStepComplete &&
            viewModel.fundingValidationError == nil
    }

    private var mobileMoneyRecipientStepSummary: String {
        guard let beneficiary = selectedMobileMoneyBeneficiary else {
            return "Not selected"
        }
        guard beneficiary.hasServerVerifiedStatus else {
            return beneficiary.isProviderRouteVerificationPending
                ? "Pending provider confirmation"
                : "Needs verification"
        }
        return beneficiary.name ?? "Recipient"
    }

    private var mobileMoneyAmountStepSummary: String {
        if parsedTransferAmount <= 0 { return "Enter amount" }
        if !viewModel.hasMinimumTransferAmount { return viewModel.transferMinimumMessage }
        if viewModel.activeConversionQuote != nil {
            return viewModel.transferTotalDebitBreakdownLabel
        }
        return currencyText(parsedTransferAmount)
    }

    private var filteredMobileMoneySearchResults: [BeneficiaryRecord] {
        let query = mobileMoneySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard query.count >= 2 else { return [] }
        return activeBeneficiaryRecipients.filter { beneficiary in
            let name = (beneficiary.name ?? "").lowercased()
            let phone = (beneficiary.phone ?? "").lowercased()
            let account = (beneficiary.accountNumber ?? beneficiary.accountLast4 ?? "").lowercased()
            let bank = (beneficiary.bankName ?? beneficiary.institutionName ?? "").lowercased()
            let network = (beneficiary.network ?? "").lowercased()
            let country = (beneficiary.country ?? "").lowercased()
            return name.contains(query) || phone.contains(query) || account.contains(query) || bank.contains(query) || network.contains(query) || country.contains(query)
        }
    }

    @ViewBuilder
    private var modernMobileMoneyRecipientSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let beneficiary = selectedMobileMoneyBeneficiary {
                MobileMoneyRecipientCard(
                    name: beneficiary.name ?? "Recipient",
                    country: beneficiary.country,
                    network: beneficiary.network,
                    phone: viewModel.isBankBeneficiary(beneficiary) ? viewModel.beneficiaryAccountDisplay(beneficiary) : beneficiary.phone,
                    verificationStatus: beneficiary.verificationStatus,
                    isRouteVerified: beneficiary.hasServerVerifiedStatus,
                    isVerificationPending: beneficiary.isProviderRouteVerificationPending,
                    isSelected: true,
                    accent: beneficiaryAccentColor,
                    onEdit: {
                        editingBeneficiary = beneficiary
                        showAddRecipientSheet = true
                    },
                    onChange: {
                        presentBeneficiaryBrowser()
                    }
                )

                if beneficiary.isResolveOutageCustomerConfirmed {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Recipient details confirmed. The number will be checked when you send.")
                                .font(.footnote.weight(.semibold))
                            Text("Provider name lookup was unavailable; your confirmation is enough to quote and send.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.teal.opacity(0.10))
                    )
                } else if !beneficiary.hasServerVerifiedStatus {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(
                                beneficiary.isProviderRouteVerificationPending
                                    ? "Saved as pending until the provider can confirm the number."
                                    : (viewModel.isBankBeneficiary(beneficiary) ? "This bank recipient needs verification." : "This mobile money recipient needs verification.")
                            )
                                .font(.footnote.weight(.semibold))
                            Text(
                                beneficiary.isProviderRouteVerificationPending
                                    ? "Quote and Send stay locked. Tap Check again when you want to re-check with the payout provider."
                                    : "Review the saved details and verify before requesting a quote or sending money."
                            )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button(beneficiary.isProviderRouteVerificationPending ? "Check again" : "Verify") {
                            if beneficiary.isProviderRouteVerificationPending,
                               !viewModel.isBankBeneficiary(beneficiary) {
                                pendingRefreshBeneficiary = beneficiary
                                showPendingRefreshConfirm = true
                            } else {
                                editingBeneficiary = beneficiary
                                showAddRecipientSheet = true
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(viewModel.isCreatingBeneficiary)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.10))
                    )
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(isBankAccountActiveFlow ? "Name, bank, account, or country" : "Name, phone, network, or country", text: $mobileMoneySearchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

            HStack(spacing: 8) {
                Button {
                    presentBeneficiaryBrowser()
                } label: {
                    Label(isBankAccountActiveFlow ? "Browse banks" : "Browse recipients", systemImage: "person.2.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    editingBeneficiary = nil
                    showAddRecipientSheet = true
                } label: {
                    Label("Add", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if activeBeneficiaryRecipients.isEmpty {
                Text(isBankAccountActiveFlow ? "No bank recipients yet. Add a bank beneficiary to get started." : "No recipients yet. Add a mobile money beneficiary to get started.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if !filteredMobileMoneySearchResults.isEmpty {
                VStack(spacing: 6) {
                    ForEach(Array(filteredMobileMoneySearchResults.prefix(5).enumerated()), id: \.offset) { _, candidate in
                        Button {
                            if let id = candidate.id {
                                // Yield so the tap/haptic can commit before the
                                // funding rebuild that follows beneficiary selection.
                                transferHaptic(.light)
                                Task { @MainActor in
                                    await Task.yield()
                                    viewModel.selectedBeneficiaryId = id
                                }
                            }
                        } label: {
                            mobileMoneySearchResultRow(candidate)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if mobileMoneySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                Text("No recipients found.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if !activeBeneficiaryRecipients.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isBankAccountActiveFlow ? "Recent bank recipients" : "Recent mobile money recipients")
                                .font(.subheadline.weight(.semibold))
                            Text(isBankAccountActiveFlow ? "Pick a bank beneficiary you have sent to before." : "Pick a mobile money recipient you have sent to before.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(Array(activeBeneficiaryRecipients.prefix(12).enumerated()), id: \.offset) { _, recent in
                                Button {
                                    if let id = recent.id {
                                        transferHaptic(.light)
                                        Task { @MainActor in
                                            await Task.yield()
                                            viewModel.selectedBeneficiaryId = id
                                        }
                                    }
                                } label: {
                                    let country = recent.country ?? ""
                                    let flag = CountryDirectory.flagEmoji(forCountryName: country)
                                    let countryLabel = CountryDirectory.countryDisplayLabel(forCountryName: country) ?? "Mobile money"
                                    Label(
                                        "\(flag) \(recent.name ?? "Recipient") · \(countryLabel)",
                                        systemImage: recent.id == viewModel.selectedBeneficiaryId
                                            ? "checkmark.circle.fill"
                                            : (isBankAccountActiveFlow ? "building.columns" : "paperplane")
                                    )
                                }
                            }
                        } label: {
                            Label("Send again", systemImage: "arrow.clockwise.circle")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(beneficiaryAccentColor)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(activeBeneficiaryRecipients.prefix(8).enumerated()), id: \.offset) { _, recent in
                                Button {
                                    if let id = recent.id {
                                        transferHaptic(.light)
                                        Task { @MainActor in
                                            await Task.yield()
                                            viewModel.selectedBeneficiaryId = id
                                        }
                                    }
                                } label: {
                                    recentShortcutCard(
                                        title: recent.name ?? "Recipient",
                                        subtitle: mobileMoneyRecipientSubtitle(recent),
                                        meta: "Send again",
                                        isSelected: recent.id == viewModel.selectedBeneficiaryId,
                                        accent: beneficiaryAccentColor,
                                        icon: isBankAccountActiveFlow ? "building.columns.fill" : "paperplane.fill",
                                        country: recent.country
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            }
        }
    }

    private func mobileMoneyRecipientSubtitle(_ beneficiary: BeneficiaryRecord) -> String {
        let verificationNote = beneficiary.hasServerVerifiedStatus
            ? nil
            : (beneficiary.isProviderRouteVerificationPending ? "Pending provider confirmation" : "Needs verification")
        if viewModel.isBankBeneficiary(beneficiary) {
            let country = beneficiary.country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let account = viewModel.beneficiaryAccountDisplay(beneficiary)
            let parts = [account, country].filter { !$0.isEmpty }
            let details = parts.isEmpty ? "Bank account recipient" : parts.joined(separator: " • ")
            return verificationNote.map { "\(details) • \($0)" } ?? details
        }
        let network = beneficiary.network?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let phone = beneficiary.phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let country = beneficiary.country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = [network, phone, country].filter { !$0.isEmpty }
        let details = parts.isEmpty ? "Mobile money recipient" : AppErrorMapper.neutralizingPartnerNames(parts.joined(separator: " • "))
        return verificationNote.map { "\(details) • \($0)" } ?? details
    }

    @ViewBuilder
    private func mobileMoneySearchResultRow(_ candidate: BeneficiaryRecord) -> some View {
        HStack(spacing: 10) {
            CountryFlagBadge(country: candidate.country, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name ?? "Recipient")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                CountryFlagNameChip(country: candidate.country)
                Text(mobileMoneyRecipientSubtitle(candidate))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if candidate.id == viewModel.selectedBeneficiaryId {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var modernMobileMoneyAmountSection: some View {
        VStack(spacing: 14) {
            transferAmountEntryStack

            Text(viewModel.transferMinimumMessage)
                .font(.footnote)
                .foregroundStyle(parsedTransferAmount > 0 && !viewModel.hasMinimumTransferAmount ? .orange : .secondary)
                .frame(maxWidth: .infinity, alignment: .center)

            if isMobileMoneyRecipientStepComplete {
                // Resolve the live quote once for this body pass. Re-entering
                // `activeConversionQuote` from the corridor rail + pricing card
                // previously stack-overflowed around transferRouteRecipientAmountLabel.
                let activeQuote = viewModel.activeConversionQuote
                transferRouteProgressView(accent: beneficiaryAccentColor, quote: activeQuote)

                if let routingPreview = viewModel.recipientRoutingPreview, !routingPreview.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: isBankAccountActiveFlow ? "building.columns.fill" : "iphone.gen3.radiowaves.left.and.right")
                            .foregroundStyle(beneficiaryAccentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Delivery route")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(routingPreview)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(beneficiaryAccentColor.opacity(0.08))
                    )
                }

                if viewModel.isFetchingQuote && activeQuote == nil {
                    ProgressView("Calculating recipient amount...")
                        .font(.footnote)
                } else if let quote = activeQuote {
                    transferQuotePricingPreview(quote: quote, accent: beneficiaryAccentColor)
                } else if parsedTransferAmount > 0 {
                    Text("Enter an amount to preview what your recipient receives.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let conversionError = viewModel.conversionValidationError ?? viewModel.conversionError,
               !conversionError.isEmpty {
                Text(conversionError)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyFundingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(viewModel.fundingSelectionHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            let fundingOptions = viewModel.displayedFundingOptions
            let options = Array(fundingOptions.prefix(6))
            if options.isEmpty {
                appUserSetupPromptCard(
                    message: isBankAccountActiveFlow ? "Add or verify a supported card, bank, or mobile money method in Payment Methods before sending to a bank recipient." : "Add or verify a supported card, bank, or mobile money method in Payment Methods before sending to mobile money.",
                    buttonTitle: "Open Payment Methods"
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(options) { option in
                        fundingOptionRow(option, accent: beneficiaryAccentColor)
                    }
                }
            }

            if let route = viewModel.recipientRoutingPreview?.trimmedNonEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(beneficiaryAccentColor)
                    Text("Delivery route ready: \(route)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if fundingOptions.count > 6 {
                Button {
                    showFundingPicker = true
                } label: {
                    Label("See all funding methods", systemImage: "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if viewModel.needsAddMoneyBeforeTransfer && WalletProductReleasePolicy.allowsStoredBalance {
                NavigationLink {
                    WalletFundingStandaloneView(user: user, direction: .deposit)
                } label: {
                    Label("Add balance", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(beneficiaryAccentColor)
            }

            if let assist = viewModel.fundingSetupAssistMessage, !assist.isEmpty {
                Text(assist)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            transferNoteField(accent: beneficiaryAccentColor)
        }
    }

    @ViewBuilder
    private func transferNoteField(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Note (optional)", systemImage: "text.bubble")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("Add a note for this transfer", text: $viewModel.note)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accent.opacity(0.05))
        )
    }

    @ViewBuilder
    private var mobileMoneyReviewBottomBar: some View {
        WalletTransferStickyBar(
            summaryTitle: "Estimated total",
            summaryValue: viewModel.transferTotalDebitBreakdownLabel,
            supportingText: parsedTransferAmount > 0 ?
                "Review shows send amount, transfer fee, and total debit." :
                "Complete the steps above to review pricing.",
            actionTitle: viewModel.reviewActionTitle,
            actionSubtitle: "Check details before sending",
            accent: beneficiaryAccentColor,
            isEnabled: viewModel.canStartConfirmation && !viewModel.isSubmitting,
            isLoading: viewModel.isSubmitting,
            blockingMessage: viewModel.mobileMoneyContinueBlockingMessage,
            action: openMobileMoneyReview
        )
    }

    private func openMobileMoneyReview() {
        guard !viewModel.isSubmitting else { return }
        transferHaptic(.medium)
        confirmationTask?.cancel()
        confirmationTask = Task {
            if await viewModel.prepareForConfirmation() {
                guard !Task.isCancelled else { return }
                showMobileMoneyReview = true
            }
        }
    }

    @ViewBuilder
    private var appUserFundingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            let hint = viewModel.fundingSelectionHint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Label(
                viewModel.fundingLocaleLockMessage == nil
                    ? "Only your verified funding methods for your country can send. The member receives only on their own verified bank, SWIFT, or mobile money route."
                    : (viewModel.fundingLocaleLockMessage ?? ""),
                systemImage: viewModel.fundingLocaleLockMessage == nil ? "checkmark.shield.fill" : "lock.fill"
            )
            .font(.caption)
            .foregroundStyle(viewModel.fundingLocaleLockMessage == nil ? Color.secondary : Color.orange)

            VStack(spacing: 8) {
                ForEach(viewModel.appUserFundingOptions) { option in
                    fundingOptionRow(option)
                }
            }

            if viewModel.appUserFundingOptions.isEmpty {
                appUserSetupPromptCard(
                    message: "Add or verify a supported funding method in Payment Methods before sending to another app user.",
                    buttonTitle: "Open Payment Methods"
                )
            } else if viewModel.appUserFundingOptions.count <= 1 {
                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    Label("Manage funding methods", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                }
            }

            transferNoteField(accent: WalletDesign.appUserAccent)
        }
    }

    @ViewBuilder
    private var appUserReviewBottomBar: some View {
        WalletTransferStickyBar(
            summaryTitle: "Estimated total",
            summaryValue: viewModel.transferTotalDebitBreakdownLabel,
            supportingText: parsedTransferAmount > 0 ?
                "Review shows send amount, transfer fee, and total debit." :
                "Complete the steps above to review pricing.",
            actionTitle: viewModel.reviewActionTitle,
            actionSubtitle: "Check details before sending",
            accent: .blue,
            isEnabled: viewModel.canStartConfirmation && !viewModel.isSubmitting,
            isLoading: viewModel.isSubmitting,
            blockingMessage: viewModel.appUserContinueBlockingMessage,
            action: openAppUserReview
        )
    }

    private func openAppUserReview() {
        guard !viewModel.isSubmitting else { return }
        transferHaptic(.medium)
        confirmationTask?.cancel()
        confirmationTask = Task {
            if await viewModel.prepareForConfirmation() {
                guard !Task.isCancelled else { return }
                showAppUserReview = true
            }
        }
    }

    @ViewBuilder
    private func summaryRow(label: String, value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.blue)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var modernAppUserAmountSection: some View {
        VStack(spacing: 14) {
            transferAmountEntryStack

            Text(viewModel.transferMinimumMessage)
                .font(.footnote)
                .foregroundStyle(parsedTransferAmount > 0 && !viewModel.hasMinimumTransferAmount ? .orange : .secondary)
                .frame(maxWidth: .infinity, alignment: .center)

            if isAppUserRecipientStepComplete, isAppUserDestinationStepComplete {
                let activeQuote = viewModel.activeConversionQuote
                transferRouteProgressView(accent: .blue, quote: activeQuote)

                if viewModel.isFetchingQuote && activeQuote == nil {
                    ProgressView("Calculating recipient amount...")
                        .font(.footnote)
                } else if let quote = activeQuote {
                    transferQuotePricingPreview(quote: quote, accent: .blue)
                } else if parsedTransferAmount > 0 {
                    Text("Enter an amount to preview what your recipient receives.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let conversionError = viewModel.conversionValidationError ?? viewModel.conversionError,
               !conversionError.isEmpty {
                Text(conversionError)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func transferQuotePricingPreview(quote: WalletQuoteRecord, accent: Color) -> some View {
        // All lines come from the passed quote. Do not call activeConversionQuote
        // getters again — that re-entered corridor validation and crashed.
        let recipientGets = viewModel.recipientGetsLabel(forDisplayQuote: quote)
        let fxLine = viewModel.transferFxRateBreakdownLabel(forDisplayQuote: quote)
            ?? "1 \(quote.sourceCurrency) = \(String(format: "%.4f", quote.rate)) \(quote.targetCurrency)"
        let feeLine = viewModel.transferCorridorFeeBreakdown(forDisplayQuote: quote)?.value
        let totalDebit = viewModel.transferTotalDebitBreakdownLabel(forDisplayQuote: quote)
        let estimate = viewModel.fundingEstimateLabel(forDisplayQuote: quote)
        VStack(alignment: .leading, spacing: 6) {
            WalletQuotePreviewCard(
                youSendLine: viewModel.transferYouSendBreakdownLabel,
                fxLine: fxLine,
                recipientGetsLine: recipientGets,
                feeLine: feeLine,
                totalDebitLine: totalDebit,
                accent: accent
            )
            if let estimate {
                Text(estimate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let expiresAtMs = quote.effectiveExpiresAtMs {
                WalletQuoteExpiryCountdownText(expiresAtMs: expiresAtMs)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func quoteExpiryCountdownText(font: Font) -> some View {
        if let expiresAtMs = viewModel.activeConversionQuote?.effectiveExpiresAtMs {
            WalletQuoteExpiryCountdownText(expiresAtMs: expiresAtMs)
                .font(font)
                .foregroundStyle(.secondary)
        }
    }

    /// Local currency first, then its USD equivalent; the quote preview below shows what the recipient gets.
    @ViewBuilder
    private var transferAmountEntryStack: some View {
        if viewModel.showsLocalReferenceEntry {
            VStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("You enter")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        localCurrencyMenu(label: viewModel.senderLocalCurrency)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(viewModel.senderLocalCurrency)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("0.00", text: $viewModel.localReferenceText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                        if viewModel.isConvertingLocalReference {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                )

                Image(systemName: "arrow.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("You send (\(viewModel.amountEntryCurrency))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(viewModel.amountEntryCurrencyPrefix)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("0.00", text: $viewModel.amountText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                    }
                    if let walletEquivalent = viewModel.amountEntryWalletEquivalentLabel {
                        Text(walletEquivalent)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                )

                if let hint = viewModel.localReferenceHint {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(viewModel.localReferenceError == nil ? Color.secondary : Color.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(viewModel.amountEntryCurrencyPrefix)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("0.00", text: $viewModel.amountText)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)

                if let walletEquivalent = viewModel.amountEntryWalletEquivalentLabel {
                    Text(walletEquivalent)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                localCurrencyMenu(label: "Enter in another currency")
            }
        }
    }

    private func localCurrencyMenu(label: String) -> some View {
        Menu {
            if viewModel.localCurrencyOverride != nil {
                Button("Use my country's currency") {
                    viewModel.localCurrencyOverride = nil
                }
            }
            Picker(
                "Currency",
                selection: Binding(
                    get: { viewModel.senderLocalCurrency },
                    set: { viewModel.selectLocalCurrency($0) }
                )
            ) {
                ForEach(viewModel.localCurrencyOptions, id: \.self) { code in
                    Text(code).tag(code)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(Color.accentColor)
        }
    }

    /// Sender country (local) → USD principal → recipient country; two steps when the sender is already in USD.
    @ViewBuilder
    private func transferRouteProgressView(accent: Color, quote: WalletQuoteRecord? = nil) -> some View {
        // Prefer the already-fetched quote for recipient amount/currency so this
        // rail never re-enters activeConversionQuote during the same body pass.
        let showsThreeStep = viewModel.showsThreeStepTransferRoute
        let senderCountry = viewModel.senderCountryDisplay
        let senderLocal = viewModel.senderLocalCurrency
        let chargedCurrency = viewModel.amountEntryCurrency
        let targetCountry = viewModel.targetCountryDisplay
        let targetCurrency = quote?.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().trimmedNonEmpty
            ?? viewModel.targetCurrencyDisplay
        let localAmount = viewModel.transferRouteLocalAmountLabel
        let usdAmount = viewModel.transferRouteUsdAmountLabel
        // Format only from the quote passed into this view. Never touch
        // `transferRouteRecipientAmountLabel` / stored `quote` here — that path
        // was the AttributeGraph crash point after recipient selection.
        let recipientAmount: String? = {
            guard let quote else { return nil }
            guard !quote.isExpired() else { return nil }
            let currency = quote.targetCurrency
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            let amount = quote.recipientAmount
            guard !currency.isEmpty, amount.isFinite, amount >= 0 else { return nil }
            return "\(currency) \(String(format: "%.2f", amount))"
        }()
        let corridorSummary = showsThreeStep
            ? "\(senderCountry) (\(senderLocal)) → \(chargedCurrency) → \(targetCountry) (\(targetCurrency))"
            : "\(senderCountry) (\(chargedCurrency)) → \(targetCountry) (\(targetCurrency))"

        HStack(alignment: .center, spacing: 6) {
            if showsThreeStep {
                transferRouteNode(
                    title: "You pay",
                    country: senderCountry,
                    currency: senderLocal,
                    amount: localAmount,
                    accent: accent
                )
                transferRouteArrow
                transferRouteNode(
                    title: "Charged in",
                    country: nil,
                    currency: chargedCurrency,
                    amount: usdAmount,
                    accent: accent
                )
            } else {
                transferRouteNode(
                    title: "You send",
                    country: senderCountry,
                    currency: chargedCurrency,
                    amount: usdAmount,
                    accent: accent
                )
            }
            transferRouteArrow
            transferRouteNode(
                title: "They get",
                country: targetCountry,
                currency: targetCurrency,
                amount: recipientAmount,
                accent: accent
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(corridorSummary)
    }

    private var transferRouteArrow: some View {
        Image(systemName: "arrow.right")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
    }

    /// `country == nil` renders the USD settlement step.
    private func transferRouteNode(
        title: String,
        country: String?,
        currency: String,
        amount: String?,
        accent: Color
    ) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let country {
                CountryFlagBadge(country: country, size: 28)
                Text(country)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(accent)
                    .frame(height: 28)
                Text(Locale.current.localizedString(forCurrencyCode: currency) ?? currency)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(amount ?? currency)
                .font(.caption2.weight(.bold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemFill))
        )
    }

    @ViewBuilder
    private func transferCountryPill(title: String, country: String, currency: String, accent: Color) -> some View {
        HStack(spacing: 8) {
            CountryFlagBadge(country: country, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(country)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(currency)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemFill))
        )
    }

    @ViewBuilder
    private var modernFundingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(viewModel.fundingSelectionHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            let fundingOptions = viewModel.displayedFundingOptions
            let options = Array(fundingOptions.prefix(6))
            if options.isEmpty {
                appUserSetupPromptCard(
                    message: "Add or verify a supported funding method in Payment Methods before starting this transfer.",
                    buttonTitle: "Open Payment Methods"
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(options) { option in
                        fundingOptionRow(option)
                    }
                }
            }

            if fundingOptions.count > 6 {
                Button {
                    showFundingPicker = true
                } label: {
                    Label("See all funding methods", systemImage: "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if viewModel.needsAddMoneyBeforeTransfer && WalletProductReleasePolicy.allowsStoredBalance {
                NavigationLink {
                    WalletFundingStandaloneView(user: user, direction: .deposit)
                } label: {
                    Label("Add balance", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
            }

            transferNoteField(accent: laneAccentColor)
        }
    }

    @ViewBuilder
    private func fundingOptionRow(_ option: WalletFundingOption, accent: Color = .blue) -> some View {
        let isSelected = viewModel.selectedFundingMethodId == option.id
        Button {
            guard option.isSelectable else { return }
            viewModel.selectedFundingMethodId = option.id
            transferHaptic(.light)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: fundingIconName(for: option))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(option.isSelectable ? accent : .secondary)
                    .frame(width: 36, height: 36)
                    .background(
                        Circle()
                            .fill((option.isSelectable ? accent : Color.secondary).opacity(0.12))
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(option.isSelectable ? .primary : .secondary)
                    Text(option.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let reason = option.unavailableReason, !option.isSelectable {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected && option.isSelectable ? accent : .secondary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.08) : Color(.tertiarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? accent.opacity(0.35) : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!option.isSelectable && !isSelected)
        .accessibilityLabel("\(option.title). \(option.subtitle)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func fundingIconName(for option: WalletFundingOption) -> String {
        if option.id == "wallet_balance" {
            return "wallet.pass.fill"
        }
        let title = option.title.lowercased()
        let subtitle = option.subtitle.lowercased()
        if title.contains("card") { return "creditcard.fill" }
        if title.contains("bank") { return "building.columns.fill" }
        if title.contains("mobile") || subtitle.contains("mobile money") {
            return "iphone.gen3.radiowaves.left.and.right"
        }
        return "dollarsign.circle"
    }

    @ViewBuilder
    private var transferStatusAlertsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = viewModel.statusMessage,
               !status.isEmpty,
               !showAppUserReview,
               transferReceipt == nil,
               !showMobileMoneyReview {
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.green.opacity(0.1))
                    )
            }

            if viewModel.hasAfriexProviderBlock {
                afriexProviderBlockPanel
            }

            if let warning = viewModel.fundingValidationError {
                Text(warning)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            if let warning = viewModel.conversionValidationError {
                Text(warning)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var afriexProviderBlockPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(viewModel.afriexProviderBlockMessage, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            if let context = viewModel.transferSupportContext {
                Text(supportContextSummary(context))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let guidance = viewModel.afriexApiApprovalGuidance {
                Text(guidance)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button {
                    if let url = viewModel.supportContactEmailURL() {
                        openURL(url)
                    }
                } label: {
                    Label("Contact Support", systemImage: "envelope.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                Button("Dismiss") {
                    viewModel.clearTransferSupportContext()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.1))
        )
    }

    @ViewBuilder
    private func transferBottomBar(accent: Color) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Button {
                    guard !viewModel.isSubmitting else { return }
                    transferHaptic(.medium)
                    confirmationTask?.cancel()
                    confirmationTask = Task {
                        if await viewModel.prepareForConfirmation() {
                            guard !Task.isCancelled else { return }
                            if recipientLane == .appUser {
                                showAppUserReview = true
                            } else {
                                showMobileMoneyReview = true
                            }
                        }
                    }
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 2) {
                            Text(primarySendButtonTitle)
                                .font(.headline)
                            if parsedTransferAmount > 0 {
                                Text("Review details before sending")
                                    .font(.caption2)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(!viewModel.canStartConfirmation)
                .accessibilityLabel(primarySendButtonTitle)

                if !viewModel.canStartConfirmation {
                    Text(transferSendDisabledReason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private var transferSendDisabledReason: String {
        viewModel.transferContinueBlockingMessage ?? "Complete all steps above to send."
    }

    private var appUserSendDisabledReason: String {
        viewModel.appUserContinueBlockingMessage ?? "Complete all steps above to send."
    }

    private var primarySendButtonTitle: String {
        if parsedTransferAmount > 0 {
            return "Send \(currencyText(parsedTransferAmount))"
        }
        return "Send money"
    }

    @ViewBuilder
    private var transactionHistoryCardNeutral: some View {
        CardContainer(background: Color(.secondarySystemGroupedBackground)) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Recent Activity", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                Button {
                    openHistorySheetForCurrentLane()
                } label: {
                    stepActionButton(
                        title: recipientLane == .appUser ? "App User History" : (recipientLane == .bankAccount ? "Bank Transfer History" : "Mobile Money History"),
                        icon: "clock.arrow.circlepath",
                        tint: laneAccentColor
                    )
                }
                .buttonStyle(.plain)
                if recentHistoryPreviewItems.isEmpty {
                    Text("No recent transfers yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(recentHistoryPreviewItems) { item in
                        Button {
                            selectedActivityDetailTransaction = item
                        } label: {
                            activityPreviewRow(item)
                        }
                        .buttonStyle(.plain)
                    }
                    if hasReturnedPreviewItems {
                        Label(transferReturnDisclosureText, systemImage: "info.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func appUserSearchResultRow(_ candidate: DirectoryUserRecord) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.blue.opacity(0.15))
                .frame(width: 36, height: 36)
                .overlay(
                    Text(String(candidate.name.prefix(1)).uppercased())
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.blue)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(candidate.phoneNumber.isEmpty ? candidate.email : "\(candidate.phoneNumber) • \(candidate.email)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if candidate.uid == viewModel.recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func hostedDestinationOptionCard(
        _ destination: WalletDestinationType,
        title: String,
        subtitle: String,
        icon: String,
        isAvailable: Bool
    ) -> some View {
        let isSelected = viewModel.destinationType == destination
        Button {
            guard isAvailable else { return }
            viewModel.destinationType = destination
            transferHaptic(.light)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(isAvailable ? .blue : .secondary)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isAvailable ? .primary : .secondary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(isAvailable ? .blue : .orange)
                } else if !isAvailable {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.blue.opacity(0.1) : Color(.tertiarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? Color.blue.opacity(0.35) : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable && !isSelected)
    }

    @ViewBuilder
    private var recipientMethodsLoadingSkeleton: some View {
        VStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(.systemFill))
                    .frame(height: 44)
            }
        }
        .redacted(reason: .placeholder)
    }

    @ViewBuilder
    private func stepActionButton(title: String, icon: String, tint: Color = .blue) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
    }
}

private struct AppUserTransferReviewSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: WalletTransactViewModel
    let amountText: String
    let receiveMethod: String
    let onComplete: () -> Void
    let onDismiss: () -> Void

    @State private var submitTask: Task<Void, Never>?
    @State private var submittedReceipt: WalletTransferReceiptRecord?

    private var processingDisclosureText: String {
        WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
            "Your activity updates after the provider confirms collection and payout." :
            "Your balance and activity update after the provider confirms the send."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TransferReviewHeroCard(
                        title: viewModel.selectedAppUserName,
                        subtitle: receiveMethod,
                        amountText: viewModel.transferTotalDebitBreakdownLabel,
                        accent: .blue
                    )

                    TransferReviewSectionCard(title: "Transfer details") {
                        TransferReviewRow(label: "Recipient", value: viewModel.selectedAppUserName)
                        TransferReviewRow(label: "Corridor", value: viewModel.transferCorridorRouteSummary)
                        TransferReviewRow(label: "Send amount", value: viewModel.transferAmountBreakdownLabel)
                        TransferReviewRow(label: "Delivery", value: receiveMethod)
                        if let detail = viewModel.appUserReceiveRouteDetailSummary, !detail.isEmpty {
                            TransferReviewRow(label: "Route", value: detail)
                        }
                        TransferReviewRow(label: "Funding", value: viewModel.selectedFundingOption.title)
                        if let note = viewModel.note.trimmedNonEmpty {
                            TransferReviewRow(label: "Note", value: note)
                        }
                    }

                    TransferReviewSectionCard(title: "Pricing & quote") {
                        TransferReviewRow(label: "You send", value: viewModel.transferYouSendBreakdownLabel)
                        TransferReviewRow(label: "Transfer amount", value: viewModel.transferAmountBreakdownLabel)
                        if let corridorFee = viewModel.transferCorridorFeeBreakdown {
                            TransferReviewRow(label: corridorFee.label, value: corridorFee.value)
                        }
                        TransferReviewRow(label: "Total debit", value: viewModel.transferTotalDebitBreakdownLabel)
                        if let estimate = viewModel.fundingEstimateLabel {
                            Text(estimate)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if viewModel.isFetchingQuote {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Refreshing transfer quote…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let fxRate = viewModel.transferFxRateBreakdownLabel {
                            TransferReviewRow(label: "Conversion rate", value: fxRate)
                        }
                        if let recipientGets = viewModel.transferRecipientGetsBreakdownLabel {
                            TransferReviewRow(label: "Estimated recipient amount", value: recipientGets)
                        }
                        if let quoteUpdated = viewModel.transferQuoteUpdatedLabel {
                            TransferReviewRow(label: "Quote updated", value: quoteUpdated)
                        }
                        if let expiresAtMs = viewModel.activeConversionQuote?.effectiveExpiresAtMs {
                            WalletQuoteExpiryCountdownText(expiresAtMs: expiresAtMs)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Text(viewModel.transferPricingDisclosure)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("The provider rate is not reserved and may change before payout.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if viewModel.isQuoteStaleForSubmission && !viewModel.isFetchingQuote {
                        VStack(alignment: .leading, spacing: 8) {
                            TransferReviewStatusCard(
                                message: viewModel.isDisplayedQuoteExpired ?
                                    "This quote expired. Refresh it to see current pricing before you send." :
                                    "Pricing is not available yet. Refresh the quote before you send.",
                                tint: .orange
                            )
                            Button("Refresh quote") {
                                viewModel.refreshExpiredQuote()
                            }
                            .buttonStyle(.bordered)
                        }
                    } else if viewModel.hasAfriexProviderBlock {
                        TransferReviewStatusCard(
                            message: viewModel.afriexProviderBlockMessage,
                            tint: .orange
                        )
                    } else if let error = viewModel.errorMessage, !error.isEmpty {
                        TransferReviewStatusCard(
                            message: error,
                            tint: .orange
                        )
                    }

                    Text(processingDisclosureText)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        guard !viewModel.isSubmitting else { return }
                        // Do not cancel an in-flight submit — that can unlock a second
                        // initiateTransfer after the first already committed.
                        guard submitTask == nil else { return }
                        submitTask = Task {
                            defer { submitTask = nil }
                            let reviewedDraft = viewModel.prepareTransferReceiptDraft(lane: .appUser, user: user)
                            await viewModel.submit()
                            guard let receipt = await viewModel.finalizeSubmittedTransferReceipt(
                                lane: .appUser,
                                user: user,
                                reviewedDraft: reviewedDraft
                            ) else { return }
                            submittedReceipt = receipt
                        }
                    } label: {
                        if viewModel.isSubmitting {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Send now")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(viewModel.isSubmitting || !viewModel.canSubmit)
                    .padding(.top, 8)
                }
                .padding(20)
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back") { onDismiss() }
                        .disabled(viewModel.isSubmitting || submittedReceipt != nil)
                }
            }
        }
        .task {
            await viewModel.refreshQuoteForReview()
        }
        .onDisappear {
            if !viewModel.isSubmitting {
                submitTask = nil
            }
        }
        .interactiveDismissDisabled(viewModel.isSubmitting || submittedReceipt != nil)
        .sheet(item: $submittedReceipt) { receipt in
            WalletTransferReceiptSheet(
                receipt: receipt,
                viewModel: viewModel,
                user: user,
                onDone: {
                    submittedReceipt = nil
                    onComplete()
                }
            )
        }
    }
}

private struct WalletTransferReceiptSheet: View {
    let receipt: WalletTransferReceiptRecord
    @ObservedObject var viewModel: WalletTransactViewModel
    let user: AppSessionUser
    let onDone: () -> Void

    @State private var workingReceipt: WalletTransferReceiptRecord
    @State private var didAutoSendReceiptCopy = false
    @State private var receiptExportURL: URL?
    @State private var receiptExportError: String?

    init(
        receipt: WalletTransferReceiptRecord,
        viewModel: WalletTransactViewModel,
        user: AppSessionUser,
        onDone: @escaping () -> Void
    ) {
        self.receipt = receipt
        self.viewModel = viewModel
        self.user = user
        self.onDone = onDone
        _workingReceipt = State(initialValue: receipt)
    }

    private var accentColor: Color {
        switch workingReceipt.progressState {
        case .pending: return .orange
        case .inProgress: return .blue
        case .delivered: return .green
        case .failed: return .red
        }
    }

    private var statusIcon: String {
        switch workingReceipt.progressState {
        case .pending: return "clock.badge.checkmark.fill"
        case .inProgress: return "arrow.triangle.2.circlepath.circle.fill"
        case .delivered: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    /// Sends rejected before a payout request exists have nothing for the server to email.
    private var hasServerTransfer: Bool {
        workingReceipt.payoutRequestId?.trimmedNonEmpty != nil
    }

    private var canSendReceiptCopy: Bool {
        hasServerTransfer && workingReceipt.progressState.isTerminal
    }

    private var shouldAnimateRefreshIcon: Bool {
        !workingReceipt.progressState.isTerminal
    }

    private var receiptPrintJobName: String {
        let reference = workingReceipt.reference?.trimmedNonEmpty
            ?? workingReceipt.payoutRequestId?.trimmedNonEmpty
            ?? workingReceipt.id
        return "SoftSolutions Receipt \(reference)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 10) {
                        ReceiptHeaderStatusIcon(
                            systemName: statusIcon,
                            tint: accentColor,
                            isAnimating: shouldAnimateRefreshIcon
                        )

                        Text(AppErrorMapper.neutralizingPartnerNames(workingReceipt.title))
                            .font(.title2.weight(.bold))
                            .frame(maxWidth: .infinity)

                        Text(AppErrorMapper.neutralizingPartnerNames(workingReceipt.subtitle))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    ReceiptProgressCard(receipt: workingReceipt, accentColor: accentColor)

                    if !workingReceipt.progressState.isTerminal {
                        Text("Status updates refresh automatically while this receipt is open.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    TransferReviewSectionCard(title: "Receipt") {
                        TransferReviewRow(
                            label: "Transfer amount",
                            value: "\(workingReceipt.currency) \(String(format: "%.2f", workingReceipt.amount))"
                        )
                        if let transferFeeAmount = workingReceipt.transferFeeAmount {
                            let feeCurrency = workingReceipt.transferFeeCurrency?.trimmedNonEmpty ?? workingReceipt.currency
                            TransferReviewRow(
                                label: "Transfer fee",
                                value: "\(feeCurrency) \(String(format: "%.2f", transferFeeAmount))"
                            )
                        }
                        if let totalDebitAmount = workingReceipt.totalDebitAmount {
                            let totalDebitCurrency = workingReceipt.totalDebitCurrency?.trimmedNonEmpty ?? workingReceipt.currency
                            TransferReviewRow(
                                label: "Total debit",
                                value: "\(totalDebitCurrency) \(String(format: "%.2f", totalDebitAmount))"
                            )
                        }
                        TransferReviewRow(label: "Status", value: workingReceipt.title)
                        TransferReviewRow(label: "Date", value: workingReceipt.createdAt.formatted(date: .abbreviated, time: .shortened))
                        if let updatedAt = workingReceipt.updatedAt {
                            TransferReviewRow(label: "Updated", value: updatedAt.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let reference = workingReceipt.reference?.trimmedNonEmpty {
                            TransferReviewRow(label: "Reference", value: reference)
                        }
                    }

                    TransferReviewSectionCard(title: "Recipient") {
                        HStack(spacing: 12) {
                            CountryFlagBadge(country: workingReceipt.recipientCountry, size: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(workingReceipt.recipientName)
                                    .font(.headline.weight(.semibold))
                                CountryFlagNameChip(country: workingReceipt.recipientCountry)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 4)

                        TransferReviewRow(label: "Name", value: workingReceipt.recipientName)
                        if let country = CountryDirectory.countryDisplayLabel(forCountryName: workingReceipt.recipientCountry) {
                            TransferReviewRow(
                                label: "Country",
                                value: "\(CountryDirectory.flagEmoji(forCountryName: country)) \(country)"
                            )
                        }
                        TransferReviewRow(label: "Delivery", value: workingReceipt.deliveryMethod)
                        if let route = workingReceipt.deliveryRoute?.trimmedNonEmpty {
                            TransferReviewRow(label: "Route", value: route)
                        }
                        let routeSummary = workingReceipt.deliveryRoute?.trimmedNonEmpty
                        if let detail = workingReceipt.recipientDetail?.trimmedNonEmpty, detail != routeSummary {
                            TransferReviewRow(label: "Detail", value: detail)
                        }
                        if let recipientGets = workingReceipt.recipientGets?.trimmedNonEmpty {
                            TransferReviewRow(label: "Estimated recipient amount", value: recipientGets)
                        }
                    }

                    TransferReviewSectionCard(title: "Customer") {
                        TransferReviewRow(label: "Transfer type", value: workingReceipt.lane.title)
                        TransferReviewRow(label: "Funding", value: workingReceipt.fundingMethod)
                        if let email = workingReceipt.customerEmail?.trimmedNonEmpty {
                            TransferReviewRow(label: "Email", value: email)
                        }
                        if let phone = workingReceipt.customerPhone?.trimmedNonEmpty {
                            TransferReviewRow(label: "Phone", value: phone)
                        }
                    }

                    TransferReviewStatusCard(
                        message: workingReceipt.statusMessage,
                        tint: workingReceipt.isFailure ? .red : accentColor
                    )

                    if let deliveryMessage = viewModel.receiptDeliveryMessage?.trimmedNonEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            if !viewModel.receiptDeliveryIsError {
                                HStack(spacing: 10) {
                                    CountryFlagBadge(country: workingReceipt.recipientCountry, size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Notification sent")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        Text(workingReceipt.recipientName)
                                            .font(.subheadline.weight(.semibold))
                                        CountryFlagNameChip(country: workingReceipt.recipientCountry)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            TransferReviewStatusCard(
                                message: deliveryMessage,
                                tint: viewModel.receiptDeliveryIsError ? .orange : .green
                            )
                        }
                    }

                    VStack(spacing: 12) {
                        Button {
                            Task {
                                await refreshWorkingReceipt()
                            }
                        } label: {
                            Label("Refresh status", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!workingReceipt.canRefreshStatus)

                        if let receiptExportURL {
                            ShareLink(item: receiptExportURL) {
                                Label("Download receipt PDF", systemImage: "square.and.arrow.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                WalletReceiptExportSupport.printPDF(
                                    at: receiptExportURL,
                                    jobName: receiptPrintJobName
                                )
                            } label: {
                                Label("Print receipt", systemImage: "printer.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button {
                                rebuildReceiptExport()
                            } label: {
                                Label("Prepare receipt PDF", systemImage: "doc.badge.gearshape")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }

                        if let receiptExportError {
                            Text(receiptExportError)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }

                        if hasServerTransfer {
                            Button {
                                Task {
                                    await viewModel.sendTransferReceipt(workingReceipt)
                                }
                            } label: {
                                if viewModel.isSendingReceiptDelivery {
                                    ProgressView()
                                        .frame(maxWidth: .infinity)
                                } else {
                                    Label("Send receipt copy", systemImage: "paperplane.fill")
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(!canSendReceiptCopy || viewModel.isSendingReceiptDelivery)

                            if !canSendReceiptCopy {
                                Text("Receipt copy becomes available after the transfer reaches a final status.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        NavigationLink {
                            WalletTransactionHistoryView(
                                user: user,
                                initialFilter: workingReceipt.lane == .bankAccount ? .bankAccount : (workingReceipt.lane == .mobileMoney ? .mobileMoney : .appUserTransfers)
                            )
                        } label: {
                            Label("View in activity", systemImage: "clock.arrow.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button("Done") { onDone() }
                            .buttonStyle(.borderedProminent)
                            .tint(accentColor)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            rebuildReceiptExport()
            await autoSendReceiptCopyIfReady()
        }
        .onChange(of: workingReceipt) { _, _ in
            rebuildReceiptExport()
        }
        .task(id: workingReceipt.payoutRequestId ?? workingReceipt.id) {
            guard workingReceipt.canRefreshStatus else { return }
            await refreshWorkingReceipt()
            while !Task.isCancelled && !workingReceipt.progressState.isTerminal {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { break }
                await refreshWorkingReceipt()
            }
        }
    }

    @MainActor
    private func refreshWorkingReceipt() async {
        let refreshed = await viewModel.refreshTransferReceipt(workingReceipt)
        workingReceipt = refreshed
        await autoSendReceiptCopyIfReady()
    }

    private func rebuildReceiptExport() {
        do {
            receiptExportURL = try WalletReceiptExportSupport.transferReceiptPDFURL(for: workingReceipt)
            receiptExportError = nil
        } catch {
            receiptExportURL = nil
            receiptExportError = "Could not prepare receipt PDF: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func autoSendReceiptCopyIfReady() async {
        guard canSendReceiptCopy else { return }
        guard !didAutoSendReceiptCopy else { return }
        didAutoSendReceiptCopy = true
        await viewModel.sendTransferReceipt(workingReceipt)
    }
}

private struct ReceiptHeaderStatusIcon: View {
    let systemName: String
    let tint: Color
    let isAnimating: Bool

    var body: some View {
        Group {
            if isAnimating {
                AnimatedReceiptHeaderStatusIcon(systemName: systemName, tint: tint)
            } else {
                Image(systemName: systemName)
                    .font(.system(size: 46))
                    .foregroundStyle(tint)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AnimatedReceiptHeaderStatusIcon: View {
    let systemName: String
    let tint: Color

    @State private var rotation = 0.0

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 46))
            .foregroundStyle(tint)
            .rotationEffect(.degrees(rotation))
            .onAppear {
                rotation = 0
                withAnimation(.linear(duration: 1.0).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            }
    }
}

private struct ReceiptProgressCard: View {
    let receipt: WalletTransferReceiptRecord
    let accentColor: Color

    private struct Step: Identifiable {
        let id: String
        let title: String
        let state: WalletTransferReceiptProgressState
    }

    private var steps: [Step] {
        [
            Step(id: "pending", title: "Initiated", state: .pending),
            Step(id: "progress", title: "In progress", state: .inProgress),
            Step(id: "delivered", title: receipt.isFailure ? "Declined" : "Delivered", state: receipt.isFailure ? .failed : .delivered)
        ]
    }

    private func stepState(for step: Step) -> String {
        switch receipt.progressState {
        case .pending:
            return step.state == .pending ? "current" : "upcoming"
        case .inProgress:
            if step.state == .pending { return "complete" }
            return step.state == .inProgress ? "current" : "upcoming"
        case .delivered:
            return step.state == .delivered ? "current" : "complete"
        case .failed:
            if step.state == .failed { return "current" }
            return step.state == .pending ? "complete" : "upcoming"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Funds status")
                .font(.headline)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    VStack(spacing: 8) {
                        Circle()
                            .fill(fillColor(for: step))
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle()
                                    .stroke(borderColor(for: step), lineWidth: 2)
                            )
                        Text(step.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(textColor(for: step))
                            .multilineTextAlignment(.center)
                    }
                    if index < steps.count - 1 {
                        Rectangle()
                            .fill(connectorColor(after: step))
                            .frame(height: 2)
                            .padding(.top, 6)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func fillColor(for step: Step) -> Color {
        switch stepState(for: step) {
        case "complete", "current":
            return step.state == .failed ? .red : accentColor
        default:
            return Color(.systemBackground)
        }
    }

    private func borderColor(for step: Step) -> Color {
        switch stepState(for: step) {
        case "complete", "current":
            return step.state == .failed ? .red : accentColor
        default:
            return Color(.separator)
        }
    }

    private func connectorColor(after step: Step) -> Color {
        switch receipt.progressState {
        case .pending:
            return Color(.separator).opacity(0.35)
        case .inProgress:
            return step.state == .pending ? accentColor : Color(.separator).opacity(0.35)
        case .delivered:
            return accentColor
        case .failed:
            return step.state == .pending ? accentColor : Color(.separator).opacity(0.35)
        }
    }

    private func textColor(for step: Step) -> Color {
        stepState(for: step) == "upcoming" ? .secondary : .primary
    }
}

private struct TransferCollapsibleStepView<Step: Hashable, Content: View>: View {
    let step: Step
    let title: String
    let icon: String
    let summary: String
    let isComplete: Bool
    var accentColor: Color = .blue
    @Binding var expandedSteps: Set<Step>
    @ViewBuilder let content: () -> Content

    private var isExpanded: Bool {
        expandedSteps.contains(step)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded {
                        expandedSteps.remove(step)
                    } else {
                        expandedSteps = [step]
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(accentColor.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if isComplete {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            if isExpanded {
                content()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isComplete ? accentColor.opacity(0.35) : Color(.separator).opacity(0.5), lineWidth: isComplete ? 1.2 : 0.8)
        )
    }
}

private struct MobileMoneyTransferReviewSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: WalletTransactViewModel
    let amountText: String
    let recipientSummary: String
    var recipient: BeneficiaryRecord? = nil
    let lane: WalletTransferReceiptLane
    let onComplete: () -> Void
    let onDismiss: () -> Void

    @State private var submitTask: Task<Void, Never>?
    @State private var submittedReceipt: WalletTransferReceiptRecord?

    private var accentColor: Color {
        lane == .bankAccount ? .teal : WalletDesign.mobileMoneyAccent
    }

    private var recipientDisplayName: String {
        recipient?.name?.trimmedNonEmpty ?? recipientSummary
    }

    private var isBankRecipient: Bool {
        guard let recipient else { return false }
        return viewModel.isBankBeneficiary(recipient)
    }

    private var recipientContactDetail: String? {
        guard let recipient else { return nil }
        if viewModel.isBankBeneficiary(recipient) {
            return viewModel.beneficiaryAccountDisplay(recipient).trimmedNonEmpty
        }
        let network = recipient.network?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let phone = recipient.phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = [network, phone].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private var processingDisclosureText: String {
        WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
            "Your activity updates after the provider confirms collection and payout." :
            "Your balance and activity update after the provider confirms the send."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TransferReviewHeroCard(
                        title: recipientDisplayName,
                        subtitle: isBankRecipient ? "Bank account delivery" : "Mobile money delivery",
                        amountText: viewModel.transferTotalDebitBreakdownLabel,
                        accent: accentColor
                    )

                    TransferReviewSectionCard(title: "Recipient") {
                        HStack(spacing: 12) {
                            CountryFlagBadge(country: recipient?.country, size: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(recipientDisplayName)
                                    .font(.headline.weight(.semibold))
                                CountryFlagNameChip(country: recipient?.country)
                                if let detail = recipientContactDetail {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 4)

                        if let country = CountryDirectory.countryDisplayLabel(forCountryName: recipient?.country) {
                            TransferReviewRow(
                                label: "Country",
                                value: "\(CountryDirectory.flagEmoji(forCountryName: country)) \(country)"
                            )
                        }
                        if let detail = recipientContactDetail {
                            TransferReviewRow(
                                label: isBankRecipient ? "Account" : "Mobile money",
                                value: detail
                            )
                        }
                    }

                    TransferReviewSectionCard(title: "Transfer details") {
                        TransferReviewRow(label: "Corridor", value: viewModel.transferCorridorRouteSummary)
                        TransferReviewRow(label: "Send amount", value: viewModel.transferAmountBreakdownLabel)
                        if let route = viewModel.recipientRoutingPreview?.trimmedNonEmpty {
                            TransferReviewRow(label: "Route", value: route)
                        }
                        TransferReviewRow(label: "Funding", value: viewModel.selectedFundingOption.title)
                        let fundingDetail = viewModel.selectedFundingOption.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !fundingDetail.isEmpty {
                            TransferReviewRow(label: "Funding detail", value: fundingDetail)
                        }
                        if let note = viewModel.note.trimmedNonEmpty {
                            TransferReviewRow(label: "Note", value: note)
                        }
                    }

                    TransferReviewSectionCard(title: "What happens next") {
                        Text("This app does not hold funds. We collect from your funding method first. After the provider confirms collection, payout to the recipient starts automatically.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    TransferReviewSectionCard(title: "Pricing & quote") {
                        TransferReviewRow(label: "You send", value: viewModel.transferYouSendBreakdownLabel)
                        TransferReviewRow(label: "Transfer amount", value: viewModel.transferAmountBreakdownLabel)
                        if let corridorFee = viewModel.transferCorridorFeeBreakdown {
                            TransferReviewRow(label: corridorFee.label, value: corridorFee.value)
                        }
                        TransferReviewRow(label: "Total debit", value: viewModel.transferTotalDebitBreakdownLabel)
                        if let estimate = viewModel.fundingEstimateLabel {
                            Text(estimate)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if viewModel.isFetchingQuote {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Refreshing transfer quote…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let fxRate = viewModel.transferFxRateBreakdownLabel {
                            TransferReviewRow(label: "Conversion rate", value: fxRate)
                        }
                        if let recipientGets = viewModel.transferRecipientGetsBreakdownLabel {
                            TransferReviewRow(label: "Estimated recipient amount", value: recipientGets)
                        }
                        if let quoteUpdated = viewModel.transferQuoteUpdatedLabel {
                            TransferReviewRow(label: "Quote updated", value: quoteUpdated)
                        }
                        if let expiresAtMs = viewModel.activeConversionQuote?.effectiveExpiresAtMs {
                            WalletQuoteExpiryCountdownText(expiresAtMs: expiresAtMs)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Text(viewModel.transferPricingDisclosure)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("The provider rate is not reserved and may change before payout.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if viewModel.isQuoteStaleForSubmission && !viewModel.isFetchingQuote {
                        VStack(alignment: .leading, spacing: 8) {
                            TransferReviewStatusCard(
                                message: viewModel.isDisplayedQuoteExpired ?
                                    "This quote expired. Refresh it to see current pricing before you send." :
                                    "Pricing is not available yet. Refresh the quote before you send.",
                                tint: .orange
                            )
                            Button("Refresh quote") {
                                viewModel.refreshExpiredQuote()
                            }
                            .buttonStyle(.bordered)
                        }
                    } else if viewModel.hasAfriexProviderBlock {
                        TransferReviewStatusCard(
                            message: viewModel.afriexProviderBlockMessage,
                            tint: .orange
                        )
                    } else if let error = viewModel.errorMessage, !error.isEmpty {
                        TransferReviewStatusCard(
                            message: error,
                            tint: .orange
                        )
                    }

                    Text(processingDisclosureText)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        guard !viewModel.isSubmitting else { return }
                        // Do not cancel an in-flight submit — that can unlock a second
                        // initiateTransfer after the first already committed.
                        guard submitTask == nil else { return }
                        submitTask = Task {
                            defer { submitTask = nil }
                            let reviewedDraft = viewModel.prepareTransferReceiptDraft(lane: lane, user: user)
                            await viewModel.submit()
                            guard let receipt = await viewModel.finalizeSubmittedTransferReceipt(
                                lane: lane,
                                user: user,
                                reviewedDraft: reviewedDraft
                            ) else { return }
                            if !receipt.isFailure {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            }
                            submittedReceipt = receipt
                        }
                    } label: {
                        if viewModel.isSubmitting {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Send now")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .disabled(viewModel.isSubmitting || !viewModel.canSubmit)
                    .padding(.top, 8)
                }
                .padding(20)
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back") { onDismiss() }
                        .disabled(viewModel.isSubmitting || submittedReceipt != nil)
                }
            }
        }
        .task {
            await viewModel.refreshQuoteForReview()
        }
        .onDisappear {
            if !viewModel.isSubmitting {
                submitTask = nil
            }
        }
        .interactiveDismissDisabled(viewModel.isSubmitting || submittedReceipt != nil)
        .sheet(item: $submittedReceipt) { receipt in
            WalletTransferReceiptSheet(
                receipt: receipt,
                viewModel: viewModel,
                user: user,
                onDone: {
                    submittedReceipt = nil
                    onComplete()
                }
            )
        }
    }
}

private struct TransferReviewHeroCard: View {
    let title: String
    let subtitle: String
    let amountText: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ready to send")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Text(amountText)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(accent.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(accent.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct TransferReviewSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(.separator).opacity(0.45), lineWidth: 0.8)
        )
    }
}

private struct TransferReviewRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(AppErrorMapper.neutralizingPartnerNames(value))
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TransferReviewStatusCard: View {
    let message: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(tint)
            Text(AppErrorMapper.neutralizingPartnerNames(message))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }
}

private struct CardContainer<Content: View>: View {
    var background: Color = Color(.secondarySystemBackground)
    @ViewBuilder var content: Content

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(background)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(.separator).opacity(0.6), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 8, y: 3)
    }
}

private struct AppUserRecipientSheet: View {
    let recentRecipients: [AppUserRecipientOption]
    let users: [DirectoryUserRecord]
    @Binding var selectedRecipientId: String
    let onSelectRecent: (AppUserRecipientOption) -> Void
    let onSelect: (DirectoryUserRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""
    @State private var visibleCount = 30
    private let pageSize = 30

    private var recentRecipientIds: Set<String> {
        Set(recentRecipients.map(\.uid))
    }

    private var filteredRecentRecipients: [AppUserRecipientOption] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return recentRecipients }
        return recentRecipients.filter { recipient in
            recipient.name.lowercased().contains(query)
                || (recipient.phoneNumber ?? "").lowercased().contains(query)
        }
    }

    private var filteredUsers: [DirectoryUserRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nonRecentUsers = users.filter { !recentRecipientIds.contains($0.uid) }
        guard !query.isEmpty else { return nonRecentUsers }
        return nonRecentUsers.filter { user in
            user.name.lowercased().contains(query)
                || user.phoneNumber.lowercased().contains(query)
                || user.email.lowercased().contains(query)
        }
    }

    private var visibleUsers: [DirectoryUserRecord] {
        Array(filteredUsers.prefix(visibleCount))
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

                if !filteredRecentRecipients.isEmpty {
                    Section {
                        ForEach(filteredRecentRecipients) { recipient in
                            Button {
                                onSelectRecent(recipient)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(Color.blue.opacity(0.15))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Text(String(recipient.name.prefix(1)).uppercased())
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.blue)
                                        )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(recipient.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(
                                            recipient.phoneNumber?
                                                .trimmingCharacters(in: .whitespacesAndNewlines)
                                                .isEmpty == false
                                            ? (recipient.phoneNumber ?? "")
                                            : "Recent app user recipient"
                                        )
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if recipient.uid == selectedRecipientId {
                                        Label("Selected", systemImage: "checkmark.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Saved / Recent Recipients" : "Matching Saved Recipients")
                    }
                }

                if filteredRecentRecipients.isEmpty && filteredUsers.isEmpty {
                    Text("No users found.")
                        .foregroundStyle(.secondary)
                } else if !filteredUsers.isEmpty {
                    Section {
                        ForEach(visibleUsers, id: \.id) { user in
                            Button {
                                onSelect(user)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(Color.blue.opacity(0.15))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Text(String(user.name.prefix(1)).uppercased())
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.blue)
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

                        if visibleUsers.count < filteredUsers.count {
                            Button {
                                visibleCount += pageSize
                            } label: {
                                Label("Load more users", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "All App Users" : "Matching App Users")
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
            .navigationTitle("App User Recipients")
            .onChange(of: searchQuery) { _, _ in
                visibleCount = pageSize
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MobileRecipientSheet: View {
    let recipients: [BeneficiaryRecord]
    @Binding var selectedRecipientId: String
    let recencyText: (BeneficiaryRecord) -> String
    let label: (BeneficiaryRecord) -> String
    let title: String
    let searchPrompt: String
    let onAddRecipient: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredRecipients: [BeneficiaryRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return recipients }
        return recipients.filter { recipient in
            let name = (recipient.name ?? "").lowercased()
            let phone = (recipient.phone ?? "").lowercased()
            let account = (recipient.accountNumber ?? recipient.accountLast4 ?? "").lowercased()
            let bank = (recipient.bankName ?? recipient.institutionName ?? "").lowercased()
            let network = (recipient.network ?? "").lowercased()
            let country = (recipient.country ?? "").lowercased()
            return name.contains(query) || phone.contains(query) || account.contains(query) || bank.contains(query) || network.contains(query) || country.contains(query)
        }
    }

    private func beginAddRecipientFlow() {
        dismiss()
        DispatchQueue.main.async {
            onAddRecipient()
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(searchPrompt, text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Search")
                }

                Section {
                    Text("Most recent recipients appear first.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        beginAddRecipientFlow()
                    } label: {
                        Label("Add Recipient", systemImage: "plus.circle.fill")
                    }
                }

                if filteredRecipients.isEmpty {
                    Text("No recipients found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredRecipients, id: \.id) { recipient in
                        Button {
                            selectedRecipientId = recipient.id ?? selectedRecipientId
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                CountryFlagBadge(country: recipient.country, size: 40)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(label(recipient))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    CountryFlagNameChip(country: recipient.country)
                                    Text(recencyText(recipient))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if recipient.id == selectedRecipientId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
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
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Add") {
                        beginAddRecipientFlow()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct FundingOptionSearchSheet: View {
    let options: [WalletFundingOption]
    @Binding var selectedOptionId: String

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredOptions: [WalletFundingOption] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return options }
        return options.filter { option in
            option.title.lowercased().contains(query)
                || option.subtitle.lowercased().contains(query)
                || (option.unavailableReason ?? "").lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredOptions.isEmpty {
                    Text("No funding sources found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredOptions) { option in
                        Button {
                            guard option.isSelectable else { return }
                            selectedOptionId = option.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(option.isSelectable ? .primary : .secondary)
                                    Text(option.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if let reason = option.unavailableReason, !reason.isEmpty {
                                        Text(reason)
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer()
                                if option.id == selectedOptionId && option.isSelectable {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else if !option.isSelectable {
                                    Image(systemName: "lock.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!option.isSelectable)
                        .opacity(option.isSelectable ? 1 : 0.72)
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
            .searchable(text: $searchQuery, prompt: "Search funding method")
            .navigationTitle("Funding Source")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct TransactionHistorySearchSheet: View {
    let title: String
    let prompt: String
    let items: [WalletTransactionRecord]
    @Binding var selectedTransactionId: String

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredItems: [WalletTransactionRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter { item in
            item.title.lowercased().contains(query)
                || item.type.lowercased().contains(query)
                || item.status.lowercased().contains(query)
                || item.normalizedPayoutStatusLabel.lowercased().contains(query)
                || (item.source ?? "").lowercased().contains(query)
                || (item.note ?? "").lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredItems.isEmpty {
                    Text("No transactions found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredItems) { item in
                        Button {
                            selectedTransactionId = item.id
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                CountryFlagBadge(country: item.recipientCountry, size: 36)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(AppErrorMapper.neutralizingPartnerNames(item.title))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if let name = item.recipientName?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !name.isEmpty {
                                        Text(name)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                    }
                                    CountryFlagNameChip(country: item.recipientCountry)
                                    Text("\(item.type.uppercased()) • \(item.normalizedPayoutStatusLabel)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.id == selectedTransactionId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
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
            .searchable(text: $searchQuery, prompt: prompt)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct BankInstitutionPickerSheet: View {
    let title: String
    @Binding var selectionCode: String
    let institutions: [AfriexInstitutionRecord]
    let displayName: (AfriexInstitutionRecord) -> String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredInstitutions: [AfriexInstitutionRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return institutions }
        return institutions.filter { institution in
            let name = displayName(institution).lowercased()
            let code = (institution.institutionCode ?? "").lowercased()
            return name.contains(query) || code.contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredInstitutions.isEmpty {
                    Text("No matching banks found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredInstitutions) { institution in
                        if let code = institution.institutionCode?.trimmedNonEmpty {
                            Button {
                                selectionCode = code
                                onSelect(code)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "building.columns.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.teal)
                                        .frame(width: 32, height: 32)
                                        .background(Circle().fill(Color.teal.opacity(0.12)))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(displayName(institution))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(code)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 0)

                                    if code.caseInsensitiveCompare(selectionCode) == .orderedSame {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .searchable(text: $searchQuery, prompt: "Search bank name or code")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct AddBeneficiarySheet: View {
    @ObservedObject var viewModel: WalletTransactViewModel
    @Binding var isPresented: Bool
    var editingBeneficiary: BeneficiaryRecord? = nil

    private enum BankTransferRail: String, CaseIterable, Identifiable, Hashable {
        case local
        case internationalSwift

        var id: String { rawValue }

        var title: String {
            switch self {
            case .local:
                return "Local bank"
            case .internationalSwift:
                return "SWIFT bank"
            }
        }

        var providerChannel: String {
            switch self {
            case .local:
                return "BANK_ACCOUNT"
            case .internationalSwift:
                return "SWIFT"
            }
        }
    }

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

    private enum BankBeneficiaryFormStep: Hashable {
        case recipient
        case bankDetails
        case swiftDetails
        case verification
    }

    @State private var payoutKind: BeneficiaryPayoutKind
    @State private var bankRail: BankTransferRail = .local
    @State private var fullName = ""
    @State private var country = MobileMoneyCountryProfile.preferredLiveCorridorCountry
    @State private var network =
        MobileMoneyCountryProfile.profile(for: MobileMoneyCountryProfile.preferredLiveCorridorCountry)?.networks.first ?? "MTN"
    @State private var phone = ""
    @State private var confirmPhone = ""
    @State private var mobileRecipientVerification: MobileMoneyRecipientVerification?
    @State private var didConfirmMobileRecipient = false
    @State private var mobileRecipientVerificationGeneration = 0
    @State private var bankRecipientVerification: BankRecipientVerification?
    @State private var didConfirmBankRecipient = false
    @State private var bankRecipientVerificationGeneration = 0
    @State private var bankName = ""
    @State private var institutionCode = ""
    @State private var accountNumber = ""
    @State private var recipientEmail = ""
    @State private var recipientAddress = ""
    @State private var institutionAddress = ""
    @State private var correspondentBankName = ""
    @State private var correspondentBankAccountNumber = ""
    @State private var bankInstitutions: [AfriexInstitutionRecord] = []
    @State private var bankInstitutionCountryCode = ""
    @State private var isLoadingBankInstitutions = false
    @State private var bankInstitutionErrorMessage: String?
    @State private var isResolvingBankCode = false
    @State private var bankCodeResolutionMessage: String?
    @State private var addressLookupTarget: AddressLookupTarget?
    @State private var showBankInstitutionPicker = false

    @State private var localErrorMessage: String?
    @State private var didLoadEditingValues = false
    @State private var skipsNextBankRailReset = false
    @State private var expandedBankFormSteps: Set<BankBeneficiaryFormStep> = [.recipient]

    private let bankInstitutionRepository = AfriexLiveModeRepository()

    init(
        viewModel: WalletTransactViewModel,
        isPresented: Binding<Bool>,
        editingBeneficiary: BeneficiaryRecord? = nil,
        initialKind: BeneficiaryPayoutKind = .mobileMoney
    ) {
        self.viewModel = viewModel
        self._isPresented = isPresented
        self.editingBeneficiary = editingBeneficiary
        let resolvedKind: BeneficiaryPayoutKind = {
            guard let editingBeneficiary else { return initialKind }
            return editingBeneficiary.walletBeneficiaryPayoutKind
        }()
        self._payoutKind = State(initialValue: resolvedKind)
    }

    private var isEditing: Bool { editingBeneficiary != nil }

    private static var bankPayoutCountries: [String] {
        MobileMoneyCountryProfile.bankPayoutCountries
    }

    private static var localBankPayoutCountries: [String] {
        let localProviderCountries = Set(MobileMoneyCountryProfile.bankInstitutionListCountries)
        // Trust the server bank allowlist as-is (including empty). Never expand an
        // empty server list into the full institution catalog, and never inject US
        // unless the server explicitly included it. China local-bank is incomplete
        // in-app (phone + government ID), so keep it out of the local picker.
        return bankPayoutCountries
            .filter { country in
                let code = CountryDirectory.regionCode(forCountryName: country)?.uppercased()
                if code == "CN" { return false }
                if code == "US" { return true }
                if localProviderCountries.isEmpty { return true }
                return localProviderCountries.contains(country)
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var swiftBankPayoutCountries: [String] {
        // Local-bank and SWIFT pickers are independent. A country with a local
        // bank route may still need SWIFT for USD international delivery.
        var countries = MobileMoneyCountryProfile.swiftPayoutCountries

        // Keep an explicit legacy SWIFT recipient editable on its saved rail,
        // even if that country is not in the current server SWIFT allowlist.
        if let editingBeneficiary,
           Self.shouldUseSwiftBankRail(for: editingBeneficiary),
           let legacyCountry = editingBeneficiary.country?.trimmedNonEmpty,
           let legacyCountryCode = CountryDirectory.regionCode(forCountryName: legacyCountry)?.uppercased(),
           !countries.contains(where: {
               CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == legacyCountryCode
           }) {
            countries.append(legacyCountry)
        }

        return countries.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static let bankDialCodeByRegionCode: [String: String] = [
        "AE": "+971", "AR": "+54", "AT": "+43", "AU": "+61", "BD": "+880",
        "BE": "+32", "BG": "+359", "BR": "+55", "CA": "+1", "CH": "+41",
        "CL": "+56", "CN": "+86", "CO": "+57", "CY": "+357", "CZ": "+420",
        "DE": "+49", "DK": "+45", "EE": "+372", "ES": "+34", "FI": "+358",
        "FR": "+33", "GB": "+44", "GI": "+350", "GR": "+30", "HK": "+852",
        "HR": "+385", "HT": "+509", "HU": "+36", "ID": "+62", "IE": "+353",
        "IN": "+91", "IT": "+39", "JP": "+81", "KR": "+82", "KW": "+965",
        "LI": "+423", "LT": "+370", "LU": "+352", "LV": "+371", "MT": "+356",
        "MX": "+52", "MY": "+60", "NL": "+31", "NO": "+47", "NZ": "+64",
        "PE": "+51", "PH": "+63", "PK": "+92", "PL": "+48", "PT": "+351",
        "QA": "+974", "RO": "+40", "RU": "+7", "SA": "+966", "SE": "+46",
        "SG": "+65", "SI": "+386", "SK": "+421", "TH": "+66", "TR": "+90",
        "UA": "+380", "US": "+1", "UY": "+598", "VN": "+84"
    ]

    private var availableCountries: [String] {
        if payoutKind == .bankAccount {
            return bankRail == .internationalSwift ? swiftBankPayoutCountries : Self.localBankPayoutCountries
        }
        return viewModel.supportedCountries.isEmpty ? MobileMoneyCountryProfile.africanCountries : viewModel.supportedCountries
    }

    private var preferredBankCountryForSelectedRail: String {
        if bankRail == .internationalSwift {
            return MobileMoneyCountryProfile.preferredSwiftPayoutCountry
        }
        if Self.localBankPayoutCountries.contains("Nigeria") {
            return "Nigeria"
        }
        return Self.localBankPayoutCountries.first ?? "Nigeria"
    }

    private var bankCountryCode: String {
        CountryDirectory.regionCode(forCountryName: country)?.uppercased()
            ?? country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // Afriex creates U.S. bank destinations with BANK_ACCOUNT plus an ABA
    // routing number. Its SWIFT institution helper is not a U.S. bank directory.
    private var isUSRoutingBankRoute: Bool {
        payoutKind == .bankAccount && bankCountryCode == "US"
    }

    private var effectiveBankProviderChannel: String {
        isUSRoutingBankRoute ? "BANK_ACCOUNT" : bankRail.providerChannel
    }

    private var requiresSwiftRecipientDetails: Bool {
        bankRail == .internationalSwift && !isUSRoutingBankRoute
    }

    private var bankInstitutionRequestKey: String {
        payoutKind == .bankAccount ? "\(bankCountryCode)_\(effectiveBankProviderChannel)" : ""
    }

    private var bankInstitutionLookupChannels: [String] {
        [effectiveBankProviderChannel]
    }

    private var bankCodeType: String {
        bankCountryCode == "US" ? "routing_number" : "swift_code"
    }

    private var bankCodeFieldTitle: String {
        if bankCountryCode == "US" {
            return "Routing number"
        }
        return bankRail == .internationalSwift ? "SWIFT/BIC code" : "Bank code or SWIFT/BIC"
    }

    private var bankCodePlaceholder: String {
        if bankCountryCode == "US" {
            return "e.g. 021000021"
        }
        return bankRail == .internationalSwift ? "e.g. BARCGB22" : "e.g. 000013 or BARCGB22"
    }

    private var sanitizedBankInstitutionCode: String {
        if bankCountryCode == "US" {
            return institutionCode.filter(\.isNumber)
        }
        return institutionCode
            .uppercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    private var bankInstitutionCodeValidationMessage: String? {
        let code = sanitizedBankInstitutionCode
        guard !code.isEmpty else { return nil }
        if bankRail == .local, !isUSRoutingBankRoute {
            if isLoadingBankInstitutions {
                return "Loading the supported bank list from the payment partner."
            }
            guard bankInstitutionCountryCode == bankInstitutionRequestKey,
                  !codedBankInstitutions.isEmpty else {
                return "The payment partner did not return a supported bank list. Refresh the list before saving."
            }
            guard selectedListedBankInstitution != nil else {
                return "Choose a supported bank from the list before saving."
            }
            return nil
        }
        if selectedListedBankInstitution != nil { return nil }
        if bankCountryCode == "US" {
            let digits = code.compactMap(\.wholeNumberValue)
            guard digits.count == 9, code.count == 9 else { return "US routing number must be 9 digits." }
            let checksum = 3 * (digits[0] + digits[3] + digits[6]) + 7 * (digits[1] + digits[4] + digits[7]) + digits[2] + digits[5] + digits[8]
            return checksum % 10 == 0 && digits.contains(where: { $0 != 0 }) ? nil : "Check the US routing number."
        }
        if bankRail == .internationalSwift {
            guard [8, 11].contains(code.count) else {
                return "SWIFT/BIC code must be 8 or 11 characters."
            }
            // BIC characters 5–6 are the ISO country; Afriex rejects mismatches.
            if code.count >= 6 {
                let bicCountry = String(code.dropFirst(4).prefix(2))
                if bicCountry.count == 2,
                   bicCountry.unicodeScalars.allSatisfy({ CharacterSet.uppercaseLetters.contains($0) }),
                   bicCountry != bankCountryCode {
                    return "That SWIFT/BIC belongs to \(bicCountry), but the recipient country is \(bankCountryCode). Change the country or the BIC so they match."
                }
            }
            return nil
        }
        return code.count >= 2 ? nil : "Bank code is too short."
    }

    private var normalizedRecipientEmail: String {
        recipientEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedRecipientAddress: String {
        recipientAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedInstitutionAddress: String {
        institutionAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedCorrespondentBankName: String {
        correspondentBankName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedCorrespondentBankAccountNumber: String {
        correspondentBankAccountNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var recipientEmailValidationMessage: String? {
        guard requiresSwiftRecipientDetails, !normalizedRecipientEmail.isEmpty else { return nil }
        guard let atIndex = normalizedRecipientEmail.firstIndex(of: "@"),
              atIndex != normalizedRecipientEmail.startIndex,
              atIndex != normalizedRecipientEmail.index(before: normalizedRecipientEmail.endIndex) else {
            return "Enter a valid recipient email."
        }
        let domain = normalizedRecipientEmail[normalizedRecipientEmail.index(after: atIndex)...]
        return domain.contains(".") && !normalizedRecipientEmail.contains(" ") ? nil : "Enter a valid recipient email."
    }

    private var swiftRequiredFieldsAreReady: Bool {
        guard requiresSwiftRecipientDetails else { return true }
        return !normalizedRecipientEmail.isEmpty &&
            recipientEmailValidationMessage == nil &&
            !normalizedRecipientAddress.isEmpty &&
            !normalizedInstitutionAddress.isEmpty &&
            !normalizedCorrespondentBankName.isEmpty &&
            !normalizedCorrespondentBankAccountNumber.isEmpty
    }

    private var bankRouteGuidanceText: String {
        if isUSRoutingBankRoute {
            return "U.S. bank recipients use a routing number and account number. No bank list or branch address is required."
        }
        switch bankRail {
        case .local:
            return "Use this where a local bank list is available. Choose SWIFT bank for wider international coverage."
        case .internationalSwift:
            return "Use this for USD international bank payouts. The app will fill the routing or SWIFT/BIC code when a listed institution is available."
        }
    }

    private var codedBankInstitutions: [AfriexInstitutionRecord] {
        bankInstitutions
            .filter { $0.institutionCode?.trimmedNonEmpty != nil }
            .sorted {
                bankInstitutionDisplayName($0).localizedStandardCompare(bankInstitutionDisplayName($1)) == .orderedAscending
            }
    }

    private var selectedCountryProfile: MobileMoneyCountryProfile {
        MobileMoneyCountryProfile.profile(for: country)
            ?? MobileMoneyCountryProfile.profile(for: availableCountries.first ?? "Uganda")
            ?? MobileMoneyCountryProfile.africanDefaults[0]
    }

    private var availableNetworks: [String] {
        selectedCountryProfile.networks
    }

    private var networkGuidanceText: String {
        let specificNetworks = MobileMoneyCountryProfile.supportedNetworkOptions(for: country)
        if MobileMoneyCountryProfile.requiresSpecificNetworkSelection(for: country),
           !specificNetworks.isEmpty {
            let optionsText = ListFormatter.localizedString(byJoining: specificNetworks)
            return "\(country) requires the exact mobile money network. Choose \(optionsText)."
        }
        return "Country list matches server-supported mobile money corridors. Choose the recipient's mobile money network."
    }

    private var dialCode: String {
        selectedCountryProfile.dialCode
    }

    private var bankDialCode: String {
        MobileMoneyCountryProfile.profile(for: country)?.dialCode
            ?? Self.bankDialCodeByRegionCode[bankCountryCode]
            ?? "+1"
    }

    private var normalizedPhone: String {
        phone.filter(\.isNumber)
    }

    private var normalizedConfirmPhone: String {
        confirmPhone.filter(\.isNumber)
    }

    private var mobileRecipientPhoneE164: String {
        MobileMoneyCountryProfile.e164Phone(phone: phone, dialCode: dialCode)
    }

    private var mobileRecipientPhonesMatch: Bool {
        !normalizedPhone.isEmpty && normalizedPhone == normalizedConfirmPhone
    }

    /// Another saved recipient already uses the entered number.
    private var savedRecipientWithSamePhone: BeneficiaryRecord? {
        guard payoutKind == .mobileMoney, normalizedPhone.count >= 7 else { return nil }
        let enteredDigits = mobileRecipientPhoneE164.filter(\.isNumber)
        return viewModel.beneficiaries.first { saved in
            saved.id != editingBeneficiary?.id && saved.mobileMoneyPhoneDigits == enteredDigits
        }
    }

    private var mobileRecipientVerificationReady: Bool {
        if reusableSavedMobileVerificationId != nil {
            return mobileRecipientPhonesMatch
        }
        guard let mobileRecipientVerification, mobileRecipientVerification.canProceed else { return false }
        return mobileRecipientPhonesMatch && didConfirmMobileRecipient
    }

    /// Saved provider proof is reused only while name, country, network, and phone are unchanged.
    private var reusableSavedMobileVerificationId: String? {
        guard payoutKind == .mobileMoney,
              let saved = editingBeneficiary,
              saved.hasServerVerifiedStatus,
              let savedId = saved.verificationId?.trimmedNonEmpty else { return nil }
        let sameName = (saved.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(fullName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        let sameCountry = CountryDirectory.regionCode(forCountryName: saved.country) != nil &&
            CountryDirectory.regionCode(forCountryName: saved.country) == CountryDirectory.regionCode(forCountryName: country)
        let sameNetwork = (saved.network ?? "").caseInsensitiveCompare(network) == .orderedSame
        let samePhone = (saved.phone ?? "").filter(\.isNumber) == mobileRecipientPhoneE164.filter(\.isNumber)
        return sameName && sameCountry && sameNetwork && samePhone ? savedId : nil
    }

    private var approvedMobileVerificationId: String? {
        if let verificationId = mobileRecipientVerification?.verificationId?.trimmedNonEmpty,
           mobileRecipientVerification?.canProceed == true {
            return verificationId
        }
        return reusableSavedMobileVerificationId
    }

    private var bankRecipientVerificationReady: Bool {
        guard let bankRecipientVerification,
              bankRecipientVerification.canProceed,
              bankRecipientVerification.verificationId?.trimmedNonEmpty != nil else {
            return false
        }
        return didConfirmBankRecipient
    }

    private var normalizedAccountNumber: String {
        accountNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isWhitespace && $0 != "-" }
    }

    private var phoneValidationMessage: String? {
        if normalizedPhone.isEmpty { return nil }
        if normalizedPhone.count < 7 { return "Phone number is too short." }
        if normalizedPhone.count > 15 { return "Phone number is too long." }
        return nil
    }

    private var bankRecipientPhoneValidationMessage: String? {
        if normalizedPhone.isEmpty { return "Recipient phone number is required for bank transfers." }
        if let phoneValidationMessage { return phoneValidationMessage }
        return countrySpecificBankRecipientPhoneValidationMessage
    }

    private var bankRecipientPhoneE164: String {
        MobileMoneyCountryProfile.e164Phone(phone: phone, dialCode: bankDialCode)
    }

    private var countrySpecificBankRecipientPhoneValidationMessage: String? {
        switch bankCountryCode {
        case "NG":
            let nationalDigits = nationalPhoneDigits(from: bankRecipientPhoneE164, dialCode: "+234")
            guard nationalDigits.count == 10,
                  let firstDigit = nationalDigits.first,
                  ["7", "8", "9"].contains(String(firstDigit)) else {
                return "Enter a valid Nigerian phone number, e.g. 8012345678."
            }
        case "GH":
            let nationalDigits = nationalPhoneDigits(from: bankRecipientPhoneE164, dialCode: "+233")
            guard nationalDigits.count == 9 else {
                return "Enter a valid Ghana phone number, e.g. 0241234567."
            }
        default:
            break
        }
        return nil
    }

    private func nationalPhoneDigits(from storedPhone: String?, dialCode: String) -> String {
        let digits = (storedPhone ?? "").filter(\.isNumber)
        let dialDigits = dialCode.filter(\.isNumber)
        guard !digits.isEmpty, !dialDigits.isEmpty else { return digits }
        return digits.hasPrefix(dialDigits) ? String(digits.dropFirst(dialDigits.count)) : digits
    }

    private var canSubmit: Bool {
        guard !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !viewModel.isCreatingBeneficiary else {
            return false
        }
        switch payoutKind {
        case .mobileMoney:
            return !network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !normalizedPhone.isEmpty &&
                phoneValidationMessage == nil &&
                savedRecipientWithSamePhone == nil &&
                mobileRecipientVerificationReady &&
                !viewModel.isVerifyingMobileRecipient
        case .bankAccount:
            return !sanitizedBankInstitutionCode.isEmpty &&
                bankInstitutionCodeValidationMessage == nil &&
                (!isUSRoutingBankRoute || !bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
                !normalizedAccountNumber.isEmpty &&
                bankRecipientPhoneValidationMessage == nil &&
                swiftRequiredFieldsAreReady &&
                bankRecipientVerificationReady &&
                !isLoadingBankInstitutions &&
                !viewModel.isVerifyingBankRecipient
        }
    }

    private var bankAccentColor: Color { .teal }

    private var mobileMoneyAccentColor: Color { WalletDesign.mobileMoneyAccent }

    private var bankFormProgressSteps: [String] {
        requiresSwiftRecipientDetails ? ["Who", "Bank", "SWIFT", "Verify"] : ["Who", "Bank", "Verify"]
    }

    private var isBankRecipientProfileStepComplete: Bool {
        !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !normalizedPhone.isEmpty &&
            bankRecipientPhoneValidationMessage == nil
    }

    private var isBankAccountDetailsStepComplete: Bool {
        !sanitizedBankInstitutionCode.isEmpty &&
            bankInstitutionCodeValidationMessage == nil &&
            (!isUSRoutingBankRoute || !bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
            !normalizedAccountNumber.isEmpty
    }

    private var bankFormCompletedStepCount: Int {
        var count = 0
        if isBankRecipientProfileStepComplete { count += 1 }
        if isBankAccountDetailsStepComplete { count += 1 }
        if requiresSwiftRecipientDetails, isSwiftDetailsStepComplete { count += 1 }
        if bankRecipientVerificationReady { count += 1 }
        return count
    }

    private var isSwiftDetailsStepComplete: Bool {
        swiftRequiredFieldsAreReady
    }

    private var bankRecipientProfileStepSummary: String {
        let name = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Add name, country, and phone" }
        return "\(name) · \(country)"
    }

    private var bankAccountDetailsStepSummary: String {
        guard !normalizedAccountNumber.isEmpty else {
            return isUSRoutingBankRoute ? "Add routing and account numbers" : "Add bank and account details"
        }
        let bank = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = String(normalizedAccountNumber.suffix(4))
        if bank.isEmpty {
            return "Account ending \(suffix)"
        }
        return "\(bank) · ••\(suffix)"
    }

    private var swiftDetailsStepSummary: String {
        isSwiftDetailsStepComplete ? normalizedRecipientEmail : "Email and addresses required"
    }

    private var bankVerificationStepSummary: String {
        if bankRecipientVerificationReady { return "Ready to save" }
        if bankRecipientVerification != nil { return "Confirm account details" }
        return "Verify before saving"
    }

    private var bankVerificationStepTitle: String {
        let index = requiresSwiftRecipientDetails ? 4 : 3
        return "\(index). Verify account"
    }

    private var bankCodeLengthAccessory: String? {
        if bankCountryCode == "US" {
            return "\(sanitizedBankInstitutionCode.count)/9"
        }
        if bankRail == .internationalSwift {
            return "\(sanitizedBankInstitutionCode.count)/11"
        }
        return nil
    }

    private var selectedBankInstitutionLabel: String {
        if let selected = selectedListedBankInstitution {
            return bankInstitutionDisplayName(selected)
        }
        return institutionCode.trimmedNonEmpty ?? ""
    }

    private var navigationTitleText: String {
        if isEditing { return "Edit Recipient" }
        switch payoutKind {
        case .mobileMoney:
            return "Add Recipient"
        case .bankAccount:
            if requiresSwiftRecipientDetails || bankRail == .internationalSwift {
                return "SWIFT Bank Account"
            }
            return "Bank Account"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroCard

                    if let msg = (localErrorMessage ?? viewModel.errorMessage)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !msg.isEmpty {
                        banner(tone: .error, message: msg)
                    }

                    if payoutKind == .bankAccount {
                        bankBeneficiaryFormContent
                    } else {
                        mobileMoneyBeneficiaryFormContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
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
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
            .onAppear {
                if !didLoadEditingValues, let editingBeneficiary {
                    didLoadEditingValues = true
                    payoutKind = editingBeneficiary.walletBeneficiaryPayoutKind
                    fullName = editingBeneficiary.name ?? ""
                    country = editingBeneficiary.country
                        ?? MobileMoneyCountryProfile.preferredLiveCorridorCountry
                    if payoutKind == .bankAccount {
                        let savedRail = Self.resolvedBankRail(for: editingBeneficiary)
                        if bankRail != savedRail {
                            // Do not let the normal user-driven rail change clear
                            // the values being loaded for an existing recipient.
                            skipsNextBankRailReset = true
                            bankRail = savedRail
                        }
                        bankName = editingBeneficiary.bankName?.trimmedNonEmpty
                            ?? editingBeneficiary.institutionName?.trimmedNonEmpty
                            ?? editingBeneficiary.network?.trimmedNonEmpty
                            ?? ""
                        institutionCode = editingBeneficiary.institutionCode?.trimmedNonEmpty
                            ?? editingBeneficiary.providerInstitutionCode?.trimmedNonEmpty
                            ?? editingBeneficiary.afriexInstitutionCode?.trimmedNonEmpty
                            ?? editingBeneficiary.swiftBic?.trimmedNonEmpty
                            ?? ""
                        accountNumber = editingBeneficiary.accountNumber?.trimmedNonEmpty ?? ""
                        phone = nationalPhoneDigits(
                            from: editingBeneficiary.phone?.trimmedNonEmpty,
                            dialCode: bankDialCode
                        )
                        recipientEmail = editingBeneficiary.recipientEmail?.trimmedNonEmpty ?? ""
                        recipientAddress = editingBeneficiary.recipientAddress?.trimmedNonEmpty ?? ""
                        institutionAddress = editingBeneficiary.institutionAddress?.trimmedNonEmpty ?? ""
                        correspondentBankName = editingBeneficiary.correspondentBankName?.trimmedNonEmpty ?? ""
                        correspondentBankAccountNumber =
                            editingBeneficiary.correspondentBankAccountNumber?.trimmedNonEmpty ?? ""
                    } else {
                        network = editingBeneficiary.network
                            ?? MobileMoneyCountryProfile.profile(for: country)?.networks.first
                            ?? "MTN"
                        let dial = MobileMoneyCountryProfile.profile(for: country)?.dialCode ?? "+256"
                        let digits = (editingBeneficiary.phone ?? "").filter(\.isNumber)
                        let dialDigits = dial.filter(\.isNumber)
                        phone = digits.hasPrefix(dialDigits) ? String(digits.dropFirst(dialDigits.count)) : digits
                        confirmPhone = phone
                    }
                }
                if availableCountries.contains(country) == false {
                    let preferredBankCountry = preferredBankCountryForSelectedRail
                    country = availableCountries.first(where: {
                        $0 == (payoutKind == .bankAccount ?
                            preferredBankCountry :
                            "Uganda")
                    }) ??
                        availableCountries.first ??
                        (payoutKind == .bankAccount ?
                            preferredBankCountry :
                            MobileMoneyCountryProfile.preferredLiveCorridorCountry)
                }
                if payoutKind == .mobileMoney, availableNetworks.contains(network) == false {
                    network = MobileMoneyCountryProfile.profile(for: country)?.networks.first ?? network
                }
            }
            .onChange(of: payoutKind) { _, newKind in
                if newKind == .bankAccount {
                    country = preferredBankCountryForSelectedRail
                    clearBankInstitutionSelection()
                    invalidateBankRecipientVerification()
                } else if availableCountries.contains(country) == false {
                    country = availableCountries.first ?? country
                }
                if payoutKind == .mobileMoney, availableNetworks.contains(network) == false {
                    network = MobileMoneyCountryProfile.profile(for: country)?.networks.first ?? "MTN"
                }
            }
            .onChange(of: bankRail) { _, newRail in
                guard payoutKind == .bankAccount else { return }
                if skipsNextBankRailReset {
                    skipsNextBankRailReset = false
                    return
                }
                country = preferredBankCountryForSelectedRail
                clearBankInstitutionSelection()
                invalidateBankRecipientVerification()
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedBankFormSteps = [.recipient]
                }
            }
            .onChange(of: isBankRecipientProfileStepComplete) { _, isComplete in
                guard payoutKind == .bankAccount, isComplete else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedBankFormSteps = [.bankDetails]
                }
            }
            .onChange(of: isBankAccountDetailsStepComplete) { _, isComplete in
                guard payoutKind == .bankAccount, isComplete else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedBankFormSteps = requiresSwiftRecipientDetails ? [.swiftDetails] : [.verification]
                }
            }
            .onChange(of: isSwiftDetailsStepComplete) { _, isComplete in
                guard payoutKind == .bankAccount, requiresSwiftRecipientDetails, isComplete else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedBankFormSteps = [.verification]
                }
            }
            .task(id: bankInstitutionRequestKey) {
                await loadBankInstitutionsIfNeeded()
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
                    invalidateBankRecipientVerification()
                }
            }
        }
    }

    private var selectedListedBankInstitution: AfriexInstitutionRecord? {
        let code = sanitizedBankInstitutionCode
        guard !code.isEmpty else { return nil }
        return codedBankInstitutions.first {
            ($0.institutionCode?.trimmedNonEmpty ?? "")
                .uppercased()
                .filter { $0.isLetter || $0.isNumber } == code
        }
    }

    private enum BannerTone {
        case error

        var icon: String { "xmark.octagon.fill" }
        var accent: Color { .red }
        var fill: Color { Color.red.opacity(0.10) }
        var stroke: Color { Color.red.opacity(0.20) }
    }

    @ViewBuilder
    private func banner(tone: BannerTone, message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tone.icon)
                .foregroundStyle(tone.accent)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tone.fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tone.stroke, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var heroCard: some View {
        card(tint: payoutKind == .bankAccount ? bankAccentColor : mobileMoneyAccentColor) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: heroIconName)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(heroAccentColor)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(heroAccentColor.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(heroTitle)
                        .font(.headline.weight(.semibold))
                    Text(heroSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                CountryFlagBadge(country: country, size: 40)
            }
        }
    }

    private var heroIconName: String {
        switch payoutKind {
        case .mobileMoney:
            return "person.crop.circle.badge.plus"
        case .bankAccount:
            return requiresSwiftRecipientDetails || bankRail == .internationalSwift ?
                "globe.americas.fill" :
                "building.columns.fill"
        }
    }

    private var heroAccentColor: Color {
        payoutKind == .bankAccount ? bankAccentColor : mobileMoneyAccentColor
    }

    private var heroTitle: String {
        if isEditing { return "Edit Recipient" }
        switch payoutKind {
        case .mobileMoney:
            return "Add mobile money recipient"
        case .bankAccount:
            if requiresSwiftRecipientDetails || bankRail == .internationalSwift {
                return "Add SWIFT bank recipient"
            }
            return "Add bank recipient"
        }
    }

    private var heroSubtitle: String {
        if isEditing {
            return "Update this saved recipient's payout details."
        }
        switch payoutKind {
        case .mobileMoney:
            return "Save mobile money details so you can send again without retyping them."
        case .bankAccount:
            if requiresSwiftRecipientDetails || bankRail == .internationalSwift {
                return "International wires need the recipient's contact details and the bank's official address."
            }
            return "Save bank account details for faster payouts to this beneficiary."
        }
    }

    @ViewBuilder
    private var payoutKindSelectorCard: some View {
        card(tint: payoutKind == .bankAccount ? bankAccentColor : mobileMoneyAccentColor) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Payout type")
                    .font(.headline.weight(.semibold))

                Picker("Payout type", selection: $payoutKind) {
                    ForEach(BeneficiaryPayoutKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    @ViewBuilder
    private var bankBeneficiaryFormContent: some View {
        payoutKindSelectorCard

        card(tint: bankAccentColor) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Transfer route")
                    .font(.headline.weight(.semibold))
                bankRailSelector
            }
        }

        WalletProgressRail(
            steps: bankFormProgressSteps,
            completedCount: bankFormCompletedStepCount,
            accent: bankAccentColor
        )

        TransferCollapsibleStepView(
            step: BankBeneficiaryFormStep.recipient,
            title: "1. Who receives this?",
            icon: "person.fill",
            summary: bankRecipientProfileStepSummary,
            isComplete: isBankRecipientProfileStepComplete,
            accentColor: bankAccentColor,
            expandedSteps: $expandedBankFormSteps
        ) {
            bankRecipientProfileFields
        }

        TransferCollapsibleStepView(
            step: BankBeneficiaryFormStep.bankDetails,
            title: "2. Bank account",
            icon: "building.columns.fill",
            summary: bankAccountDetailsStepSummary,
            isComplete: isBankAccountDetailsStepComplete,
            accentColor: bankAccentColor,
            expandedSteps: $expandedBankFormSteps
        ) {
            bankAccountDetailsFields
        }

        if requiresSwiftRecipientDetails {
            TransferCollapsibleStepView(
                step: BankBeneficiaryFormStep.swiftDetails,
                title: "3. SWIFT details",
                icon: "globe.americas.fill",
                summary: swiftDetailsStepSummary,
                isComplete: isSwiftDetailsStepComplete,
                accentColor: bankAccentColor,
                expandedSteps: $expandedBankFormSteps
            ) {
                swiftRecipientDetailsSection
            }
        }

        TransferCollapsibleStepView(
            step: BankBeneficiaryFormStep.verification,
            title: bankVerificationStepTitle,
            icon: "checkmark.shield.fill",
            summary: bankVerificationStepSummary,
            isComplete: bankRecipientVerificationReady,
            accentColor: bankAccentColor,
            expandedSteps: $expandedBankFormSteps
        ) {
            bankRecipientVerificationSection

            Text(requiresSwiftRecipientDetails ?
                "SWIFT payouts require the recipient's details and the bank's official address; a branch address is not required." :
                (isUSRoutingBankRoute ?
                    "U.S. bank payouts use the recipient's routing number and account number. Confirm the details directly with the recipient before saving." :
                    "Bank payouts use the configured supported bank corridors. Some routes require an exact supported bank and an alphanumeric account or IBAN."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var bankRecipientProfileFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            WalletFormField(
                title: "Full name",
                icon: "person.fill",
                placeholder: "Account holder full name",
                text: $fullName,
                hint: "Must match the bank account holder name.",
                isRequired: true,
                accent: bankAccentColor,
                textInputAutocapitalization: .words
            ) { _ in
                invalidateBankRecipientVerification()
            }

            VStack(alignment: .leading, spacing: 8) {
                WalletFormFieldLabel(
                    title: "Country",
                    icon: "globe.americas.fill",
                    isRequired: true,
                    accent: bankAccentColor
                )

                CountrySelectionField(
                    title: "Country",
                    selection: $country,
                    options: availableCountries,
                    searchPrompt: bankRail == .internationalSwift ?
                        "Search SWIFT payout countries" :
                        "Search bank payout countries"
                )
            }
            .onChange(of: country) { _, _ in
                clearBankInstitutionSelection()
                invalidateBankRecipientVerification()
            }

            WalletPhoneFormField(
                title: "Recipient phone",
                dialCode: bankDialCode,
                localNumber: $phone,
                hint: "Required by the payout partner. This is separate from the bank account number.",
                validationMessage: bankRecipientPhoneValidationMessage,
                accent: bankAccentColor
            ) { newValue in
                let digits = newValue.filter(\.isNumber)
                if digits != newValue {
                    phone = digits
                }
                invalidateBankRecipientVerification()
            }
        }
    }

    @ViewBuilder
    private var bankAccountDetailsFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            bankInstitutionSection

            WalletFormField(
                title: requiresSwiftRecipientDetails ? "Account number / IBAN" : "Account number",
                icon: "number",
                placeholder: requiresSwiftRecipientDetails ? "Account number or IBAN" : "Full account number",
                text: $accountNumber,
                hint: requiresSwiftRecipientDetails ?
                    "Enter the full account number or IBAN exactly as it appears on bank records." :
                    "Enter the full account number without spaces or dashes.",
                isRequired: true,
                accent: bankAccentColor,
                keyboardType: .asciiCapable,
                textInputAutocapitalization: .characters,
                monospace: true
            ) { newValue in
                let cleaned = newValue
                    .filter { !$0.isWhitespace && $0 != "-" }
                    .uppercased()
                if cleaned != newValue {
                    accountNumber = cleaned
                } else {
                    invalidateBankRecipientVerification()
                }
            }

            if isUSRoutingBankRoute {
                usRecipientAddressSection
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyBeneficiaryFormContent: some View {
        payoutKindSelectorCard

        card(tint: mobileMoneyAccentColor) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Recipient details")
                    .font(.headline.weight(.semibold))

                WalletFormField(
                    title: "Full name",
                    icon: "person.fill",
                    placeholder: "Recipient full name",
                    text: $fullName,
                    hint: "Enter the name registered on the mobile money account.",
                    isRequired: true,
                    accent: mobileMoneyAccentColor,
                    textInputAutocapitalization: .words
                ) { _ in
                    invalidateMobileRecipientVerification()
                }

                VStack(alignment: .leading, spacing: 8) {
                    WalletFormFieldLabel(
                        title: "Country",
                        icon: "globe.americas.fill",
                        isRequired: true,
                        accent: mobileMoneyAccentColor
                    )

                    CountrySelectionField(
                        title: "Country",
                        selection: $country,
                        options: availableCountries,
                        searchPrompt: "Search mobile money countries"
                    )
                }
                .onChange(of: country) { _, selected in
                    let first = MobileMoneyCountryProfile.profile(for: selected)?.networks.first ?? "MTN"
                    network = first
                    invalidateMobileRecipientVerification()
                }

                mobileMoneyNetworkSection

                WalletPhoneFormField(
                    title: "Phone number",
                    dialCode: dialCode,
                    localNumber: $phone,
                    hint: "Enter the local number without country code.",
                    validationMessage: phoneValidationMessage,
                    accent: mobileMoneyAccentColor
                ) { newValue in
                    let digits = newValue.filter(\.isNumber)
                    if digits != newValue {
                        phone = digits
                    }
                    invalidateMobileRecipientVerification()
                }

                WalletPhoneFormField(
                    title: "Re-enter phone number",
                    dialCode: dialCode,
                    localNumber: $confirmPhone,
                    hint: "Re-enter the number to prevent a payout to the wrong account.",
                    validationMessage: !normalizedConfirmPhone.isEmpty && !mobileRecipientPhonesMatch ?
                        "The two phone numbers do not match." :
                        nil,
                    accent: mobileMoneyAccentColor
                ) { newValue in
                    let digits = newValue.filter(\.isNumber)
                    if digits != newValue {
                        confirmPhone = digits
                    }
                    didConfirmMobileRecipient = false
                }

                mobileRecipientVerificationSection
            }
        }
    }

    @ViewBuilder
    private var mobileMoneyNetworkSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            WalletFormFieldLabel(
                title: "Network",
                icon: "antenna.radiowaves.left.and.right",
                isRequired: true,
                accent: mobileMoneyAccentColor
            )

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(mobileMoneyAccentColor)
                Text(networkGuidanceText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(mobileMoneyAccentColor.opacity(0.08))
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableNetworks, id: \.self) { item in
                        mobileMoneyNetworkChip(item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func mobileMoneyNetworkChip(_ item: String) -> some View {
        let isSelected = network == item
        Button {
            network = item
            invalidateMobileRecipientVerification()
        } label: {
            HStack(spacing: 6) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                }
                Text(item)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? mobileMoneyAccentColor.opacity(0.18) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(
                        isSelected ? mobileMoneyAccentColor.opacity(0.40) : Color(.separator).opacity(0.45),
                        lineWidth: isSelected ? 1.2 : 0.8
                    )
            )
            .foregroundStyle(isSelected ? mobileMoneyAccentColor : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var mobileRecipientVerificationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Confirm recipient details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let existing = savedRecipientWithSamePhone {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("This number is already saved as \(existing.name?.trimmedNonEmpty ?? "a recipient").")
                            .font(.footnote.weight(.semibold))
                        Text("Each mobile number is saved once. Use the saved recipient, or edit it to change its details.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Use saved recipient") {
                            if let id = existing.id?.trimmedNonEmpty {
                                viewModel.selectedBeneficiaryId = id
                            }
                            isPresented = false
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
            }

            Button {
                localErrorMessage = nil
                let requestedName = fullName
                let requestedCountry = country
                let requestedNetwork = network
                let requestedPhone = mobileRecipientPhoneE164
                let requestGeneration = mobileRecipientVerificationGeneration
                Task {
                    let verification = await viewModel.verifyMobileMoneyRecipient(
                        name: requestedName,
                        country: requestedCountry,
                        network: requestedNetwork,
                        phone: requestedPhone
                    )
                    // A late response must not validate recipient fields the
                    // sender has changed while the provider was checking them.
                    guard !Task.isCancelled,
                          requestGeneration == mobileRecipientVerificationGeneration,
                          requestedName == fullName,
                          requestedCountry == country,
                          requestedNetwork == network,
                          requestedPhone == mobileRecipientPhoneE164 else {
                        return
                    }
                    mobileRecipientVerification = verification
                    didConfirmMobileRecipient = false
                    if verification?.canProceed == true {
                        // Pending registration is saveable — never keep a hard-fail banner.
                        localErrorMessage = nil
                        viewModel.errorMessage = nil
                    } else if let message = verification?.reasonMessage?.trimmedNonEmpty,
                              verification?.canProceed == false {
                        localErrorMessage = message
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isVerifyingMobileRecipient {
                        ProgressView()
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                    }
                    Text(viewModel.isVerifyingMobileRecipient ? "Checking recipient..." : "Verify mobile-money account")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(mobileMoneyAccentColor)
            .disabled(
                fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                !mobileRecipientPhonesMatch ||
                phoneValidationMessage != nil ||
                savedRecipientWithSamePhone != nil ||
                viewModel.isVerifyingMobileRecipient
            )

            if let verification = mobileRecipientVerification {
                let isPendingRoute = verification.isPendingProviderRoute
                if let providerName = verification.providerAccountName?.trimmedNonEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: isPendingRoute
                              ? "clock.badge.exclamationmark.fill"
                              : (verification.canProceed ? "checkmark.seal.fill" : "xmark.seal.fill"))
                            .foregroundStyle(isPendingRoute ? .orange : (verification.canProceed ? .green : .red))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(
                                isPendingRoute
                                    ? "Pending provider confirmation"
                                    : (verification.canProceed ? "Recipient details confirmed" : "Recipient details need review")
                            )
                                .font(.footnote.weight(.semibold))
                            Text(providerName)
                                .font(.subheadline.weight(.bold))
                            if let institution = verification.providerInstitutionName?.trimmedNonEmpty {
                                Text(institution)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if isPendingRoute {
                                Text("You can save this recipient now as pending until the provider can confirm the number. Quote and Send stay locked.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if verification.canProceed {
                        Toggle(
                            "I confirm this is the person who should receive the money.",
                            isOn: $didConfirmMobileRecipient
                        )
                        .font(.footnote)
                    } else if let message = verification.reasonMessage?.trimmedNonEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)

                        Button("Use returned name") {
                            fullName = providerName
                            invalidateMobileRecipientVerification()
                        }
                        .font(.footnote.weight(.semibold))
                    }
                } else if verification.canProceed {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: isPendingRoute ? "clock.badge.exclamationmark.fill" : "checkmark.seal.fill")
                            .foregroundStyle(isPendingRoute ? .orange : .green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(isPendingRoute ? "Pending provider confirmation" : "Number and network verified")
                                .font(.footnote.weight(.semibold))
                            Text(
                                isPendingRoute
                                    ? "You can save this recipient now as pending until the provider can confirm the number. Quote and Send stay locked."
                                    : (verification.reasonMessage?.trimmedNonEmpty
                                        ?? "Confirm the recipient's name with them before saving. Provider name lookup is only available for Nigeria and Ghana.")
                            )
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }

                    Toggle(
                        "I confirmed this phone number with the recipient.",
                        isOn: $didConfirmMobileRecipient
                    )
                    .font(.footnote)
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: verification.isTemporaryRouteCheckUnavailable ? "clock.badge.exclamationmark" : "xmark.seal.fill")
                            .foregroundStyle(verification.isTemporaryRouteCheckUnavailable ? .orange : .red)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verification.isTemporaryRouteCheckUnavailable ? "Verification temporarily unavailable" : "Number not verified")
                                .font(.footnote.weight(.semibold))
                            Text(verification.reasonMessage?.trimmedNonEmpty ?? "Check the number and mobile-money network, then try again.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                Text("Verify after entering the recipient's full name and matching phone number. If a registered name is returned, it must match before this recipient can be saved.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(mobileMoneyAccentColor.opacity(0.07))
        )
    }

    private func invalidateMobileRecipientVerification() {
        mobileRecipientVerificationGeneration += 1
        mobileRecipientVerification = nil
        didConfirmMobileRecipient = false
        localErrorMessage = nil
        viewModel.errorMessage = nil
    }

    private func invalidateBankRecipientVerification() {
        bankRecipientVerificationGeneration += 1
        bankRecipientVerification = nil
        didConfirmBankRecipient = false
    }

    /// NG and GH banks return the account holder's name, and the server rejects any other spelling
    /// without saying what the bank has on file. Look the name up first so verification can succeed;
    /// the sender still confirms the provider-confirmed account before saving.
    private func bankHolderNameForVerification() async -> String? {
        let typedName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard effectiveBankProviderChannel != "SWIFT",
              ["NG", "GH"].contains(bankCountryCode) else {
            return typedName
        }
        do {
            let resolved = try await bankInstitutionRepository.resolveAccount(
                channel: "BANK_ACCOUNT",
                countryCode: bankCountryCode,
                accountNumber: normalizedAccountNumber,
                institutionCode: sanitizedBankInstitutionCode
            )
            guard let providerName = resolved.recipientName?.trimmedNonEmpty else {
                return typedName
            }
            let normalize: (String) -> String = {
                $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            }
            if normalize(providerName) != normalize(typedName) {
                fullName = providerName
            }
            return providerName
        } catch {
            localErrorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    @ViewBuilder
    private var bankRecipientVerificationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Confirm with payment partner")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Button {
                localErrorMessage = nil
                let requestedCountry = country
                let requestedInstitutionCode = sanitizedBankInstitutionCode
                let requestedAccountNumber = normalizedAccountNumber
                let requestedChannel = effectiveBankProviderChannel
                let requestedPhone = bankRecipientPhoneE164
                let requestedEmail = requiresSwiftRecipientDetails ? normalizedRecipientEmail : nil
                let requestedAddress = (requiresSwiftRecipientDetails || isUSRoutingBankRoute) ? normalizedRecipientAddress : nil
                let requestedInstitutionAddress = requiresSwiftRecipientDetails ? normalizedInstitutionAddress : nil
                let requestGeneration = bankRecipientVerificationGeneration
                Task {
                    guard let verifyName = await bankHolderNameForVerification() else { return }
                    let verification = await viewModel.verifyBankRecipient(
                        name: verifyName,
                        country: requestedCountry,
                        institutionCode: requestedInstitutionCode,
                        accountNumber: requestedAccountNumber,
                        providerChannel: requestedChannel,
                        recipientPhone: requestedPhone,
                        recipientEmail: requestedEmail,
                        recipientAddress: requestedAddress,
                        institutionAddress: requestedInstitutionAddress,
                        correspondentBankName: requiresSwiftRecipientDetails ? normalizedCorrespondentBankName : nil,
                        correspondentBankAccountNumber: requiresSwiftRecipientDetails ?
                            normalizedCorrespondentBankAccountNumber : nil
                    )
                    // A late response must not validate bank fields the sender
                    // changed while the provider was checking them.
                    guard !Task.isCancelled,
                          requestGeneration == bankRecipientVerificationGeneration,
                          requestedCountry == country,
                          requestedInstitutionCode == sanitizedBankInstitutionCode,
                          requestedAccountNumber == normalizedAccountNumber,
                          requestedChannel == effectiveBankProviderChannel else {
                        return
                    }
                    bankRecipientVerification = verification
                    didConfirmBankRecipient = false
                    if let message = verification?.reasonMessage?.trimmedNonEmpty,
                       verification?.canProceed == false {
                        localErrorMessage = message
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isVerifyingBankRecipient {
                        ProgressView()
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                    }
                    Text(viewModel.isVerifyingBankRecipient ? "Checking account..." : "Verify bank account")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(bankAccentColor)
            .disabled(
                fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                sanitizedBankInstitutionCode.isEmpty ||
                bankInstitutionCodeValidationMessage != nil ||
                normalizedAccountNumber.isEmpty ||
                bankRecipientPhoneValidationMessage != nil ||
                !swiftRequiredFieldsAreReady ||
                viewModel.isVerifyingBankRecipient
            )

            if let verification = bankRecipientVerification {
                if let providerName = verification.providerAccountName?.trimmedNonEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: verification.canProceed ? "checkmark.seal.fill" : "xmark.seal.fill")
                            .foregroundStyle(verification.canProceed ? .green : .red)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verification.canProceed ? "Provider-confirmed account" : "Account details need review")
                                .font(.footnote.weight(.semibold))
                            Text(providerName)
                                .font(.subheadline.weight(.bold))
                            if let institution = verification.providerInstitutionName?.trimmedNonEmpty {
                                Text(institution)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if verification.canProceed {
                        Toggle(
                            "I confirm this is the account that should receive the money.",
                            isOn: $didConfirmBankRecipient
                        )
                        .font(.footnote)
                    } else if let message = verification.reasonMessage?.trimmedNonEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)

                        Button("Use provider name") {
                            fullName = providerName
                            invalidateBankRecipientVerification()
                        }
                        .font(.footnote.weight(.semibold))
                    }
                } else if verification.canProceed {
                    let hasRoutingDetailsOnly = verification.matchLevel?.trimmedNonEmpty == "ROUTING_DETAILS_CONFIRMED"
                    let hasSwiftInstitutionValidation = verification.matchLevel?.trimmedNonEmpty == "SWIFT_INSTITUTION_VALIDATED"
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(
                                hasRoutingDetailsOnly ? "Bank institution confirmed" :
                                (hasSwiftInstitutionValidation ? "SWIFT institution confirmed" : "Bank details received")
                            )
                                .font(.footnote.weight(.semibold))
                            Text("The account and account holder were not verified. Confirm the details directly with the recipient before saving.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }

                    Toggle(
                        "I confirmed these bank details with the recipient.",
                        isOn: $didConfirmBankRecipient
                    )
                    .font(.footnote)
                } else if let message = verification.reasonMessage?.trimmedNonEmpty {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } else {
                Text("Verify the account before saving. The payment partner will check it again before any transfer is funded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(bankAccentColor.opacity(0.07))
        )
    }

    @ViewBuilder
    private var bankRailSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                bankRailOptionCard(.local)
                bankRailOptionCard(.internationalSwift)
            }

            Text(bankRouteGuidanceText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func bankRailOptionCard(_ rail: BankTransferRail) -> some View {
        let isSelected = bankRail == rail
        Button {
            bankRail = rail
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: rail == .local ? "building.columns.fill" : "globe.americas.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? bankAccentColor : .secondary)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(bankAccentColor)
                    }
                }

                Text(rail.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(rail == .local ? "Supported local bank corridors" : "USD international wire / SWIFT")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? bankAccentColor.opacity(0.10) : Color(.tertiarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? bankAccentColor.opacity(0.35) : Color(.separator).opacity(0.45), lineWidth: isSelected ? 1.2 : 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var swiftRecipientDetailsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(bankAccentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Required for international wires")
                        .font(.subheadline.weight(.semibold))
                    Text("SWIFT payouts need the recipient's contact details and the bank's official mailing address.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(bankAccentColor.opacity(0.08))
            )

            swiftRequirementChecklist

            WalletFormField(
                title: "Recipient email",
                icon: "envelope.fill",
                placeholder: "recipient@example.com",
                text: $recipientEmail,
                hint: "Used for payout notifications and compliance checks.",
                validationMessage: recipientEmailValidationMessage,
                validationTone: .warning,
                isRequired: true,
                accent: bankAccentColor,
                keyboardType: .emailAddress,
                textInputAutocapitalization: .never
            ) { _ in
                invalidateBankRecipientVerification()
            }

            WalletFormTextArea(
                title: "Recipient address",
                icon: "mappin.and.ellipse",
                placeholder: "Street, city, country",
                text: $recipientAddress,
                hint: "Street, city, and country where the account holder receives mail.",
                isRequired: true,
                accent: bankAccentColor
            ) { _ in
                invalidateBankRecipientVerification()
            }

            addressLookupButton(for: .recipient)

            WalletFormTextArea(
                title: "Bank official address",
                icon: "building.2.fill",
                placeholder: "Official mailing address from the bank website",
                text: $institutionAddress,
                hint: "Use the bank's published head-office or official mailing address.",
                isRequired: true,
                accent: bankAccentColor
            ) { _ in
                invalidateBankRecipientVerification()
            }

            addressLookupButton(for: .institution)

            WalletFormField(
                title: "Correspondent bank name",
                icon: "arrow.left.arrow.right",
                placeholder: "e.g. Citibank N.A. New York",
                text: $correspondentBankName,
                hint: "The intermediary bank in the recipient bank's USD wire instructions.",
                isRequired: true,
                accent: bankAccentColor
            ) { _ in
                invalidateBankRecipientVerification()
            }

            WalletFormField(
                title: "Correspondent bank account number",
                icon: "number",
                placeholder: "Account the recipient bank holds there",
                text: $correspondentBankAccountNumber,
                hint: "Ask the recipient's bank for its USD correspondent account if it is not published.",
                isRequired: true,
                accent: bankAccentColor,
                keyboardType: .asciiCapable,
                textInputAutocapitalization: .characters
            ) { _ in
                invalidateBankRecipientVerification()
            }

            Label(
                "Do not use a branch address unless it is the bank's official published address.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)

            Label(
                "Your transaction invoice is created securely after the transfer is submitted and emailed to your account.",
                systemImage: "checkmark.seal.fill"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var swiftRequirementChecklist: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What's needed")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            swiftRequirementRow(
                "Recipient email",
                isComplete: !normalizedRecipientEmail.isEmpty && recipientEmailValidationMessage == nil
            )
            swiftRequirementRow(
                "Recipient address",
                isComplete: !normalizedRecipientAddress.isEmpty
            )
            swiftRequirementRow(
                "Bank official address",
                isComplete: !normalizedInstitutionAddress.isEmpty
            )
            swiftRequirementRow(
                "Correspondent bank",
                isComplete: !normalizedCorrespondentBankName.isEmpty &&
                    !normalizedCorrespondentBankAccountNumber.isEmpty
            )
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func swiftRequirementRow(_ title: String, isComplete: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isComplete ? .green : .secondary)
            Text(title)
                .font(.footnote)
                .foregroundStyle(isComplete ? .primary : .secondary)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var usRecipientAddressSection: some View {
        WalletFormTextArea(
            title: "Recipient address (optional)",
            icon: "mappin.and.ellipse",
            placeholder: "Street, city, state, ZIP",
            text: $recipientAddress,
            hint: "This is the recipient's address, not a bank branch address. Optional for the U.S. routing-number route.",
            isRequired: false,
            accent: bankAccentColor
        ) { _ in
            invalidateBankRecipientVerification()
        }

        addressLookupButton(for: .recipient)
    }

    @ViewBuilder
    private func addressLookupButton(for target: AddressLookupTarget) -> some View {
        Button {
            addressLookupTarget = target
        } label: {
            Label(target.title, systemImage: "magnifyingglass")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(bankAccentColor)
    }

    private func addressLookupQuery(for target: AddressLookupTarget) -> String {
        switch target {
        case .recipient:
            return normalizedRecipientAddress.isEmpty ? country : "\(normalizedRecipientAddress), \(country)"
        case .institution:
            let value = normalizedInstitutionAddress.isEmpty ? bankName : normalizedInstitutionAddress
            return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? country : "\(value), \(country)"
        }
    }

    @ViewBuilder
    private var bankInstitutionSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: bankRail == .internationalSwift ? "globe" : (bankCountryCode == "US" ? "number.square.fill" : "network"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(bankAccentColor)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(bankAccentColor.opacity(0.12)))

                VStack(alignment: .leading, spacing: 4) {
                    Text(bankRail == .internationalSwift ? "SWIFT institution" : "Bank details")
                        .font(.subheadline.weight(.semibold))
                    Text(bankInstitutionGuidanceText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isLoadingBankInstitutions {
                    Spacer(minLength: 0)
                    ProgressView()
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(bankAccentColor.opacity(0.07))
            )

            if !isUSRoutingBankRoute, !codedBankInstitutions.isEmpty {
                WalletPickerFormField(
                    title: "Bank list",
                    icon: "building.columns.fill",
                    value: selectedBankInstitutionLabel,
                    placeholder: "Select listed bank",
                    hint: "Choose a supported bank when available.",
                    isRequired: bankRail == .local && !codedBankInstitutions.isEmpty,
                    accent: bankAccentColor
                ) {
                    showBankInstitutionPicker = true
                }
                .sheet(isPresented: $showBankInstitutionPicker) {
                    BankInstitutionPickerSheet(
                        title: "Select bank",
                        selectionCode: $institutionCode,
                        institutions: codedBankInstitutions,
                        displayName: bankInstitutionDisplayName
                    ) { selectedCode in
                        syncSelectedBankInstitution(selectedCode)
                        invalidateBankRecipientVerification()
                    }
                }
            }

            WalletFormField(
                title: bankCodeFieldTitle,
                icon: "number.square.fill",
                placeholder: bankCodePlaceholder,
                text: $institutionCode,
                validationMessage: bankInstitutionCodeValidationMessage,
                validationTone: .warning,
                isRequired: true,
                accent: bankAccentColor,
                textInputAutocapitalization: .characters,
                monospace: true,
                trailingAccessory: bankCodeLengthAccessory
            ) { newValue in
                let sanitized = bankCountryCode == "US" ?
                    newValue.filter(\.isNumber) :
                    newValue.uppercased().filter { $0.isLetter || $0.isNumber }
                if sanitized != newValue {
                    institutionCode = sanitized
                } else {
                    bankCodeResolutionMessage = nil
                }
                invalidateBankRecipientVerification()
            }

            HStack(spacing: 10) {
                Button {
                    Task { await resolveBankCodeIfNeeded() }
                } label: {
                    Label(
                        isResolvingBankCode ? "Resolving..." : "Resolve bank name",
                        systemImage: "magnifyingglass.circle"
                    )
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(bankAccentColor)
                .disabled(isResolvingBankCode || sanitizedBankInstitutionCode.isEmpty || bankInstitutionCodeValidationMessage != nil)

                if !isUSRoutingBankRoute {
                    Button {
                        Task { await loadBankInstitutionsIfNeeded(forceRefresh: true) }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(bankAccentColor)
                    .disabled(isLoadingBankInstitutions)
                }
            }

            if let bankCodeResolutionMessage {
                Label(
                    bankCodeResolutionMessage,
                    systemImage: bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .font(.footnote)
                .foregroundStyle(bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .orange : .secondary)
            } else if let bankInstitutionErrorMessage {
                Label(bankInstitutionErrorMessage, systemImage: "info.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            WalletFormField(
                title: "Bank name",
                icon: "building.columns.fill",
                placeholder: "Resolved or enter manually",
                text: $bankName,
                hint: isUSRoutingBankRoute ?
                    "Resolve from the routing number or enter the bank name manually." :
                    "Auto-filled when you pick or resolve a supported institution.",
                isRequired: isUSRoutingBankRoute,
                accent: bankAccentColor,
                textInputAutocapitalization: .words
            ) { _ in
                invalidateBankRecipientVerification()
            }
        }
    }

    @MainActor
    private func loadBankInstitutionsIfNeeded(forceRefresh: Bool = false) async {
        guard payoutKind == .bankAccount else { return }
        let countryCode = bankCountryCode
        let requestKey = bankInstitutionRequestKey
        guard !countryCode.isEmpty else {
            bankInstitutions = []
            bankInstitutionCountryCode = ""
            bankInstitutionErrorMessage = "Choose a supported bank payout country first."
            return
        }
        if isUSRoutingBankRoute {
            bankInstitutionCountryCode = requestKey
            bankInstitutions = []
            bankInstitutionErrorMessage = nil
            return
        }
        if !forceRefresh,
           bankInstitutionCountryCode == requestKey,
           !bankInstitutions.isEmpty {
            return
        }

        isLoadingBankInstitutions = true
        bankInstitutionErrorMessage = nil
        defer { isLoadingBankInstitutions = false }

        do {
            var fetched: [AfriexInstitutionRecord] = []
            var loadedChannel = bankInstitutionLookupChannels.first ?? "BANK_ACCOUNT"
            for candidateChannel in bankInstitutionLookupChannels {
                do {
                    let rows = try await bankInstitutionRepository.getInstitutions(
                        channel: candidateChannel,
                        countryCode: countryCode,
                        forceRefresh: forceRefresh
                    )
                    if !rows.isEmpty || candidateChannel == bankInstitutionLookupChannels.last {
                        fetched = rows
                        loadedChannel = candidateChannel
                        break
                    }
                } catch {
                    if candidateChannel == bankInstitutionLookupChannels.last {
                        throw error
                    }
                }
            }
            guard payoutKind == .bankAccount, bankInstitutionRequestKey == requestKey else { return }
            bankInstitutionCountryCode = requestKey
            bankInstitutions = fetched.filter {
                $0.institutionCode?.trimmedNonEmpty != nil || $0.institutionName?.trimmedNonEmpty != nil
            }
            if bankInstitutions.isEmpty {
                bankInstitutionErrorMessage = bankRail == .internationalSwift
                    ? "No SWIFT institution list was returned for \(country). Enter a valid SWIFT/BIC code."
                    : "The payment partner did not return a supported bank list for \(country). Refresh the list before saving this recipient."
                return
            }
            if loadedChannel == "SWIFT" {
                bankInstitutionErrorMessage = "Showing SWIFT/BIC institutions for \(country)."
            }
            reconcileSelectedBankInstitution()
        } catch {
            guard payoutKind == .bankAccount, bankInstitutionRequestKey == requestKey else { return }
            bankInstitutionCountryCode = requestKey
            bankInstitutions = []
            bankInstitutionErrorMessage = AppErrorMapper.message(from: error)
        }
    }

    private var bankInstitutionGuidanceText: String {
        if isUSRoutingBankRoute {
            return "Enter the recipient's 9-digit routing number, then resolve or enter the bank name. A bank list and branch address are not needed."
        }
        if bankRail == .internationalSwift {
            return "Choose a listed SWIFT institution when available, or enter the SWIFT/BIC code."
        }
        return "Choose a supported local bank. The payment partner validates the selected bank code before this recipient can be saved."
    }

    @MainActor
    private func resolveBankCodeIfNeeded() async {
        guard payoutKind == .bankAccount else { return }
        let code = sanitizedBankInstitutionCode
        guard !code.isEmpty, bankInstitutionCodeValidationMessage == nil else { return }

        isResolvingBankCode = true
        bankCodeResolutionMessage = nil
        defer { isResolvingBankCode = false }

        do {
            let resolved = try await bankInstitutionRepository.resolveInstitutionCode(
                searchTerm: code,
                countryCode: bankCountryCode,
                codeType: bankCodeType
            )
            if let name = resolved.bankName?.trimmedNonEmpty {
                bankName = name
                bankCodeResolutionMessage = "Resolved bank: \(name)."
            } else {
                bankCodeResolutionMessage = "No bank name was found for that code. Confirm it before saving."
            }
        } catch {
            bankCodeResolutionMessage = AppErrorMapper.message(from: error)
        }
    }

    private func reconcileSelectedBankInstitution() {
        if let code = institutionCode.trimmedNonEmpty {
            syncSelectedBankInstitution(code)
            return
        }
        if let currentBankName = bankName.trimmedNonEmpty,
           let match = codedBankInstitutions.first(where: {
               guard let candidateName = $0.institutionName?.trimmedNonEmpty else { return false }
               return candidateName.localizedCaseInsensitiveContains(currentBankName) ||
                   currentBankName.localizedCaseInsensitiveContains(candidateName)
           }),
           let code = match.institutionCode?.trimmedNonEmpty {
            institutionCode = code
            syncSelectedBankInstitution(code)
            return
        }
        if codedBankInstitutions.count == 1,
           let code = codedBankInstitutions[0].institutionCode?.trimmedNonEmpty {
            institutionCode = code
            syncSelectedBankInstitution(code)
        }
    }

    private func syncSelectedBankInstitution(_ selectedCode: String) {
        guard let code = selectedCode.trimmedNonEmpty,
              let selected = codedBankInstitutions.first(where: {
                  $0.institutionCode?.trimmedNonEmpty?.caseInsensitiveCompare(code) == .orderedSame
              }) else {
            return
        }
        bankName = selected.institutionName?.trimmedNonEmpty ?? code
        if institutionCode != code {
            institutionCode = code
        }
    }

    private func clearBankInstitutionSelection() {
        invalidateBankRecipientVerification()
        bankName = ""
        institutionCode = ""
        bankInstitutions = []
        bankInstitutionCountryCode = ""
        bankInstitutionErrorMessage = nil
        bankCodeResolutionMessage = nil
    }

    private static func resolvedBankRail(for beneficiary: BeneficiaryRecord) -> BankTransferRail {
        let country = beneficiary.country?.trimmedNonEmpty ?? ""
        let countryCode = CountryDirectory.regionCode(forCountryName: country)?.uppercased()
        if countryCode == "US" {
            return .local
        }
        if beneficiary.type?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "SWIFT_BANK" {
            return .internationalSwift
        }

        let savedChannel = (
            beneficiary.afriexProviderChannel ?? beneficiary.providerChannel ?? ""
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .uppercased()
        if savedChannel == "SWIFT" {
            return .internationalSwift
        }
        if Self.localBankPayoutCountries.contains(country) {
            return .local
        }
        return .internationalSwift
    }

    private static func shouldUseSwiftBankRail(for beneficiary: BeneficiaryRecord) -> Bool {
        resolvedBankRail(for: beneficiary) == .internationalSwift
    }

    private func bankInstitutionDisplayName(_ institution: AfriexInstitutionRecord) -> String {
        let name = institution.institutionName?.trimmedNonEmpty
        let code = institution.institutionCode?.trimmedNonEmpty
        if let name, let code, name.caseInsensitiveCompare(code) != .orderedSame {
            return "\(name) (\(code))"
        }
        return name ?? code ?? "Supported bank"
    }

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 10) {
            Button {
                localErrorMessage = nil
                Task {
                    if payoutKind == .bankAccount {
                        let savedRecipientAddress = (requiresSwiftRecipientDetails || isUSRoutingBankRoute) ?
                            normalizedRecipientAddress :
                            nil
                        let verifiedName = bankRecipientVerification?.providerAccountName?.trimmedNonEmpty
                            ?? fullName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let verifiedBankName = bankRecipientVerification?.providerInstitutionName?.trimmedNonEmpty
                            ?? bankName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let verifiedInstitutionCode = bankRecipientVerification?.providerInstitutionCode?.trimmedNonEmpty
                            ?? sanitizedBankInstitutionCode.trimmedNonEmpty
                        if let editingId = editingBeneficiary?.id?.trimmedNonEmpty {
                            await viewModel.updateBankBeneficiary(
                                id: editingId,
                                name: verifiedName,
                                country: country,
                                bankName: verifiedBankName,
                                institutionCode: verifiedInstitutionCode,
                                accountNumber: normalizedAccountNumber,
                                recipientPhone: bankRecipientPhoneE164,
                                providerChannel: effectiveBankProviderChannel,
                                recipientEmail: requiresSwiftRecipientDetails ? normalizedRecipientEmail : nil,
                                recipientAddress: savedRecipientAddress,
                                institutionAddress: requiresSwiftRecipientDetails ? normalizedInstitutionAddress : nil,
                                approvedVerificationId: bankRecipientVerification?.verificationId
                            )
                        } else {
                            await viewModel.addBankBeneficiary(
                                name: verifiedName,
                                country: country,
                                bankName: verifiedBankName,
                                institutionCode: verifiedInstitutionCode,
                                accountNumber: normalizedAccountNumber,
                                recipientPhone: bankRecipientPhoneE164,
                                providerChannel: effectiveBankProviderChannel,
                                recipientEmail: requiresSwiftRecipientDetails ? normalizedRecipientEmail : nil,
                                recipientAddress: savedRecipientAddress,
                                institutionAddress: requiresSwiftRecipientDetails ? normalizedInstitutionAddress : nil,
                                approvedVerificationId: bankRecipientVerification?.verificationId
                            )
                        }
                    } else {
                        let e164 = mobileRecipientPhoneE164
                        let verifiedName = mobileRecipientVerification?.providerAccountName?.trimmedNonEmpty
                            ?? fullName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let editingId = editingBeneficiary?.id?.trimmedNonEmpty {
                            await viewModel.updateBeneficiary(
                                id: editingId,
                                name: verifiedName,
                                country: country,
                                network: network,
                                phone: e164,
                                approvedVerificationId: approvedMobileVerificationId
                            )
                        } else {
                            await viewModel.addBeneficiary(
                                name: verifiedName,
                                country: country,
                                network: network,
                                phone: e164,
                                approvedVerificationId: approvedMobileVerificationId
                            )
                        }
                    }
                    if viewModel.errorMessage == nil {
                        isPresented = false
                    } else {
                        localErrorMessage = viewModel.errorMessage
                    }
                }
            } label: {
                if viewModel.isCreatingBeneficiary {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(isEditing ? "Save changes" : "Add recipient")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(payoutKind == .bankAccount ? bankAccentColor : mobileMoneyAccentColor)
            .disabled(!canSubmit)

            Text(
                payoutKind == .mobileMoney ?
                    "Verified recipients stay verified unless their details change. Transfer safety checks still apply." :
                    (isEditing ? "Updates apply to future sends on this recipient." : "Next: select this recipient for a transfer.")
            )
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundStyle(Color.white.opacity(0.18)),
            alignment: .top
        )
    }

    private enum FieldFeedbackTone {
        case error
        case warning

        var color: Color {
            switch self {
            case .error: return .red
            case .warning: return .orange
            }
        }
    }

    @ViewBuilder
    private func fieldFeedback(_ message: String, tone: FieldFeedbackTone) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(tone.color)
    }

    @ViewBuilder
    private func labeledField<Content: View>(
        title: String,
        icon: String,
        hint: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func card<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
    }
}

private extension BeneficiaryRecord {
    var walletBeneficiaryPayoutKind: BeneficiaryPayoutKind {
        let normalizedType = (type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")
        if normalizedType.contains("BANK") {
            return .bankAccount
        }
        let normalizedNetwork = (network ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")
        return normalizedNetwork == "BANK" || normalizedNetwork == "BANK_ACCOUNT" ? .bankAccount : .mobileMoney
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
