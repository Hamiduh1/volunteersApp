import Foundation
import Combine

enum WalletOperationsTab: String, CaseIterable, Identifiable {
    case mobileMoney = "mobile_money"
    case agent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mobileMoney: return "Mobile Money"
        case .agent: return "Agent"
        }
    }
}

enum MobileMoneyFlowType: String, CaseIterable, Identifiable {
    case cashIn = "cash_in"
    case cashOut = "cash_out"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cashIn: return "Cash In"
        case .cashOut: return "Cash Out"
        }
    }
}

private let TWO_WEEKS_SECONDS: TimeInterval = 14 * 24 * 60 * 60

@MainActor
final class WalletOperationsViewModel: ObservableObject {
    @Published var selectedTab: WalletOperationsTab
    @Published var mobileMoneyFlow: MobileMoneyFlowType = .cashIn
    @Published var mobileAmountText = ""
    @Published var selectedMobileMethodId = ""
    @Published var agentCashInAmountText = ""
    @Published var selectedAgentCashInRecipientId = ""
    @Published var agentAmountText = ""
    @Published var payoutSecretCode = ""
    @Published var agentCustomerPortalFlow: AgentCustomerPortalFlowType = .mobileCollection
    @Published var customerPortalCountry = MobileMoneyCountryProfile.preferredMobileMoneyDepositCountry
    @Published var customerPortalNetwork =
        MobileMoneyCountryProfile.profile(for: MobileMoneyCountryProfile.preferredMobileMoneyDepositCountry)?.networks.first ?? "MTN"
    @Published var customerPortalPhone = ""
    @Published var customerPortalAmountText = ""
    @Published var customerPortalOtpCode = ""

    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
    @Published private(set) var usesProviderHostedWallet = false
    @Published private(set) var allMethods: [PaymentMethodRecord] = []
    @Published private(set) var agentRecipients: [DirectoryUserRecord] = []
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isWorking = false
    @Published private(set) var generatedCodeRecord: AgentWithdrawalCodeRecord?
    /// USD → method local currency (Option A); preview for mobile-money cash-in and cash-out.
    @Published private(set) var mobileMoneyFundingQuote: WalletQuoteRecord?
    @Published private(set) var isMobileMoneyFundingQuoteLoading = false
    @Published private(set) var customerPortalLookupRecord: AgentCustomerLookupRecord?
    @Published private(set) var customerPortalSession: AgentCustomerWithdrawalSessionRecord?
    @Published private(set) var customerPortalMobileCollectionSession: AgentCustomerMobileMoneyCollectionSessionRecord?
    @Published private(set) var customerPortalCollectionQuote: WalletQuoteRecord?
    @Published private(set) var isCustomerPortalCollectionQuoteLoading = false

    private let repository = GlobalWalletRepository()
    private let chatRepository = ChatRepository()
    private let canLoadAgentPortalData: Bool
    private var currentUserId = ""
    private var mobileMoneyFundingQuoteTask: Task<Void, Never>?
    private var customerPortalCollectionQuoteTask: Task<Void, Never>?

    init(
        initialTab: WalletOperationsTab = .mobileMoney,
        initialMobileMoneyFlow: MobileMoneyFlowType? = nil,
        canLoadAgentPortalData: Bool = false
    ) {
        selectedTab = initialTab
        self.canLoadAgentPortalData = canLoadAgentPortalData
        if let initialMobileMoneyFlow {
            mobileMoneyFlow = initialMobileMoneyFlow
        }
        if initialTab == .agent {
            agentCustomerPortalFlow = .mobileCollection
        }
    }

    deinit {
        mobileMoneyFundingQuoteTask?.cancel()
        customerPortalCollectionQuoteTask?.cancel()
    }

    var mobileMoneyMethods: [PaymentMethodRecord] {
        allMethods.filter(isMobileMoneyMethod)
    }

    var isProviderHostedWalletMode: Bool {
        usesProviderHostedWallet
    }

    private func applySummary(_ newSummary: WalletSummary) {
        summary = newSummary
        usesProviderHostedWallet = newSummary.isFullyActivatedHostedWallet
    }

    private func applySummaryAndPublish(_ newSummary: WalletSummary) {
        applySummary(newSummary)
        WalletFinancialStateNotifications.postDidChange(uid: currentUserId)
    }

    var spendableBalance: Double {
        if let availableBalanceCents = summary.availableBalanceCents {
            return max(0, Double(availableBalanceCents) / 100.0)
        }
        let pendingDebit = Double(summary.pendingDebitCents ?? 0) / 100.0
        return max(0, summary.balance - pendingDebit)
    }

    var agentEarningsBalance: Double {
        max(0, summary.agentEarningsBalance)
    }

    var agentEarningsCurrency: String {
        summary.agentEarningsCurrency?.trimmedNonEmpty ?? summary.currency
    }

    var hasPendingAgentEarningsPayout: Bool {
        let status = summary.agentEarningsPendingStatus?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return ["PENDING", "PENDING_PROVIDER", "PROCESSING", "PROCESSING_PROVIDER"].contains(status)
    }

    var pendingAgentEarningsAmount: Double? {
        summary.agentEarningsPendingAmount
    }

    var nextAgentCashoutAvailableAt: Date? {
        guard let lastCashout = summary.agentEarningsLastCashoutAt else { return nil }
        let next = lastCashout.addingTimeInterval(TWO_WEEKS_SECONDS)
        return next > Date() ? next : nil
    }

    var availableAgentCustomerPortalFlows: [AgentCustomerPortalFlowType] {
        [.mobileCollection]
    }

    var selectedMobileMethod: PaymentMethodRecord? {
        mobileMoneyMethods.first { methodIdentifier($0) == selectedMobileMethodId }
    }

    var parsedMobileAmount: Double {
        let cleaned = mobileAmountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    var parsedAgentAmount: Double {
        let cleaned = agentAmountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    var parsedAgentCashInAmount: Double {
        let cleaned = agentCashInAmountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    var customerPortalCountryProfile: MobileMoneyCountryProfile? {
        MobileMoneyCountryProfile.profile(for: customerPortalCountry)
    }

    var customerPortalCountries: [String] {
        MobileMoneyCountryProfile.mobileMoneyDepositCountries
    }

    var customerPortalNetworks: [String] {
        let networks = customerPortalCountryProfile?.networks ?? ["Mobile Money"]
        return networks.isEmpty ? ["Mobile Money"] : networks
    }

    var customerPortalDialCode: String {
        customerPortalCountryProfile?.dialCode ?? "+1"
    }

    var customerPortalLocalCurrency: String {
        customerPortalCountryProfile?.currency ?? summary.currency
    }

    var customerPortalE164Phone: String {
        MobileMoneyCountryProfile.e164Phone(phone: customerPortalPhone, dialCode: customerPortalDialCode)
    }

    var parsedCustomerPortalAmount: Double {
        let cleaned = customerPortalAmountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    var normalizedCustomerPortalOtp: String {
        String(customerPortalOtpCode.filter(\.isNumber).prefix(6))
    }

    var customerPortalAuthMode: AgentCustomerWithdrawalAuthMode? {
        customerPortalSession?.authMode ?? customerPortalLookupRecord?.authMode
    }

    var customerPortalRiskFlags: [String] {
        let combined =
            (customerPortalLookupRecord?.riskFlags ?? []) +
            (customerPortalSession?.riskFlags ?? []) +
            (customerPortalMobileCollectionSession?.riskFlags ?? [])
        var ordered: [String] = []
        for item in combined where !item.isEmpty && !ordered.contains(item) {
            ordered.append(item)
        }
        return ordered
    }

    var customerPortalWalletCurrency: String {
        customerPortalSession?.currency.trimmedNonEmpty
            ?? customerPortalLookupRecord?.walletCurrency.trimmedNonEmpty
            ?? summary.currency
    }

    var customerPortalCollectionWalletCurrency: String {
        customerPortalMobileCollectionSession?.currency.trimmedNonEmpty
            ?? summary.currency
    }

    var customerPortalMaxWithdrawableAmount: Double {
        customerPortalLookupRecord?.maxWithdrawableAmount ?? 0
    }

    var canLookupCustomerPortalCustomer: Bool {
        !customerPortalCountry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !customerPortalNetwork.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            customerPortalPhone.filter(\.isNumber).count >= 8 &&
            !isWorking
    }

    var canStartCustomerPortalWithdrawal: Bool {
        guard agentCustomerPortalFlow == .withdrawal,
              let lookup = customerPortalLookupRecord,
              lookup.supportsWalletWithdrawal,
              parsedCustomerPortalAmount > 0,
              !isWorking else {
            return false
        }

        if customerPortalMaxWithdrawableAmount > 0 && parsedCustomerPortalAmount > customerPortalMaxWithdrawableAmount {
            return false
        }

        if let session = customerPortalSession, !session.flowStage.isTerminal {
            return false
        }
        if let session = customerPortalMobileCollectionSession, !session.flowStage.isTerminal {
            return false
        }

        return true
    }

    var canVerifyCustomerPortalOtp: Bool {
        guard agentCustomerPortalFlow == .withdrawal,
              let session = customerPortalSession,
              session.flowStage == .otpSent,
              !isWorking else {
            return false
        }
        return normalizedCustomerPortalOtp.count == 6
    }

    var canRequestCustomerPortalApproval: Bool {
        guard agentCustomerPortalFlow == .withdrawal,
              let session = customerPortalSession,
              !isWorking else {
            return false
        }
        return session.flowStage == .otpVerified
    }

    var canRefreshCustomerPortalSession: Bool {
        agentCustomerPortalFlow == .withdrawal &&
            customerPortalSession?.id.trimmedNonEmpty != nil &&
            !isWorking
    }

    var canConfirmCustomerPortalCashHandover: Bool {
        guard agentCustomerPortalFlow == .withdrawal,
              let session = customerPortalSession,
              !isWorking else {
            return false
        }

        switch session.flowStage {
        case .customerApproved, .fundsReserved, .cashHandoverPending:
            return true
        default:
            return false
        }
    }

    var canCancelCustomerPortalSession: Bool {
        guard agentCustomerPortalFlow == .withdrawal,
              let session = customerPortalSession,
              !isWorking else {
            return false
        }
        return !session.flowStage.isTerminal
    }

    var canSubmitCustomerPortalDeposit: Bool {
        guard agentCustomerPortalFlow == .deposit,
              (customerPortalLookupRecord?.supportsWalletDeposit ?? false),
              !customerPortalCountry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !customerPortalNetwork.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              customerPortalPhone.filter(\.isNumber).count >= 8,
              parsedCustomerPortalAmount > 0,
              !isWorking else {
            return false
        }

        if let session = customerPortalSession, !session.flowStage.isTerminal {
            return false
        }
        if let session = customerPortalMobileCollectionSession, !session.flowStage.isTerminal {
            return false
        }

        return true
    }

    var canStartCustomerPortalMobileCollection: Bool {
        guard agentCustomerPortalFlow == .mobileCollection,
              isProviderHostedWalletMode,
              customerPortalLookupRecord?.supportsMobileMoneyCollection == true,
              !customerPortalCountry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !customerPortalNetwork.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              customerPortalPhone.filter(\.isNumber).count >= 8,
              parsedCustomerPortalAmount > 0,
              !isWorking else {
            return false
        }

        if let session = customerPortalMobileCollectionSession, !session.flowStage.isTerminal {
            return false
        }
        if let session = customerPortalSession, !session.flowStage.isTerminal {
            return false
        }

        return true
    }

    var canRefreshCustomerPortalMobileCollectionSession: Bool {
        agentCustomerPortalFlow == .mobileCollection &&
            customerPortalMobileCollectionSession?.id.trimmedNonEmpty != nil &&
            !isWorking
    }

    var canConfirmCustomerPortalMobileCollectionCashHandover: Bool {
        guard agentCustomerPortalFlow == .mobileCollection,
              let session = customerPortalMobileCollectionSession,
              !isWorking else {
            return false
        }

        return session.flowStage == .collectionCompleted
    }

    var canCancelCustomerPortalMobileCollectionSession: Bool {
        guard agentCustomerPortalFlow == .mobileCollection,
              let session = customerPortalMobileCollectionSession,
              !isWorking else {
            return false
        }

        switch session.flowStage {
        case .collectionPending:
            return true
        case .collectionCompleted, .completed, .failed, .cancelled, .reversed:
            return false
        }
    }

    var currentAgentFeePreview: AgentCashOutFeeRecord? {
        let amount = parsedAgentAmount
        guard amount > 0 else { return nil }
        return repository.calculateAgentCashOutFee(amount: amount)
    }

    var canSubmitMobileMoney: Bool {
        parsedMobileAmount > 0 && selectedMobileMethod != nil && isProviderHostedWalletMode && !isWorking
    }

    var canGenerateCode: Bool {
        guard parsedAgentAmount > 0, isProviderHostedWalletMode, !isWorking else { return false }
        guard let feePreview = currentAgentFeePreview else { return false }
        return spendableBalance >= feePreview.totalDebit
    }

    var selectedAgentCashInRecipient: DirectoryUserRecord? {
        agentRecipients.first { $0.uid == selectedAgentCashInRecipientId }
    }

    var canSubmitAgentCashIn: Bool {
        parsedAgentCashInAmount > 0 &&
            selectedAgentCashInRecipient != nil &&
            isProviderHostedWalletMode &&
            spendableBalance >= parsedAgentCashInAmount &&
            !isWorking
    }

    var canCashOutAgentEarnings: Bool {
        isProviderHostedWalletMode && hasAfriexReadyPayoutDestination && !isWorking
    }

    var canCompletePayout: Bool {
        payoutSecretCode.filter(\.isNumber).count == 6 && !isWorking
    }

    func clearError() {
        errorMessage = nil
    }

    func refresh(user: AppSessionUser) async {
        currentUserId = user.uid
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            applySummary(try await ensuredProviderHostedSummary(uid: user.uid))
            async let methodsTask = repository.fetchPaymentMethods(uid: user.uid)
            allMethods = try await methodsTask
            if canLoadAgentPortalData {
                agentRecipients = try await chatRepository.fetchDirectoryUsers(currentUid: user.uid, limit: 300)
                _ = try? await repository.fetchSupportedMobileMoneyDepositCountries()
            } else {
                agentRecipients = []
                if selectedTab == .agent {
                    resetCustomerPortalLookupAndSession()
                }
            }

            if selectedMobileMethod == nil || !mobileMoneyMethods.contains(where: { methodIdentifier($0) == selectedMobileMethodId }) {
                selectedMobileMethodId = mobileMoneyMethods.first.map(methodIdentifier) ?? ""
            }
            if selectedAgentCashInRecipient == nil {
                selectedAgentCashInRecipientId = agentRecipients.first?.uid ?? ""
            }
            if !availableAgentCustomerPortalFlows.contains(agentCustomerPortalFlow) {
                agentCustomerPortalFlow = availableAgentCustomerPortalFlows.first ?? .mobileCollection
            }
            syncCustomerPortalCountryProfile()
            if isProviderHostedWalletMode {
                statusMessage = selectedTab == .agent ?
                    "Agent workspace is ready." :
                    (WalletProductReleasePolicy.isTransactionOnlyRelease ?
                        "Transfer setup is ready." :
                        "Mobile money and wallet tools are ready.")
            } else {
                statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    WalletProductReleasePolicy.transferSetupLoadedMessage :
                    "Wallet setup loaded."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func ensuredProviderHostedSummary(uid: String) async throws -> WalletSummary {
        let fetched = try await repository.fetchSummary(uid: uid)
        if fetched.isFullyActivatedHostedWallet {
            return fetched
        }
        let readiness = try await repository.fetchHostedWalletProvisioningReadiness(uid: uid)
        guard readiness.isReady else {
            statusMessage = readiness.missingFieldsMessage
            errorMessage = nil
            return fetched
        }
        statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
            WalletProductReleasePolicy.futureMoneyToolsSetupMessage :
            "Activate your wallet from Wallet home to use mobile money and agent tools."
        errorMessage = nil
        return fetched
    }

    @discardableResult
    private func applyHostedWalletSetupMessage(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()

        if lower.contains("complete your profile to activate the hosted wallet")
            || lower.contains("missing:") {
            statusMessage = trimmed
            errorMessage = nil
            return true
        }

        if lower.contains("hosted wallet activation is not enabled")
            || lower.contains("business api access")
            || lower.contains("provider account yet") {
            statusMessage = "Wallet activation is still pending for this account. Mobile money and agent tools will unlock automatically once setup is complete."
            errorMessage = nil
            return true
        }

        return false
    }

    func submitMobileMoney() async {
        guard isProviderHostedWalletMode else {
            errorMessage = hostedWalletActivationRequiredMessage
            return
        }
        guard let method = selectedMobileMethod else {
            errorMessage = "Select a mobile money method."
            return
        }

        let amount = parsedMobileAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }

        if mobileMoneyFlow == .cashOut && spendableBalance < amount {
            errorMessage = "Insufficient available balance."
            return
        }
        let verificationStatus = (method.verificationStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
            errorMessage = "This mobile money method must complete phone ownership and verification first."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        guard let methodId = method.id?.trimmedNonEmpty else {
            errorMessage = "Select a saved mobile money method."
            return
        }

        let phone = method.phoneNumber?.trimmedNonEmpty ?? ""
        let network = method.network?.trimmedNonEmpty ?? (method.brand?.trimmedNonEmpty ?? "")
        let country = method.country?.trimmedNonEmpty ?? ""
        let dialCode = method.dialCode?.trimmedNonEmpty ?? inferredDialCode(from: phone)
        let methodCurrency = mobileMoneyLocalCurrencyCode(for: method)

        guard !phone.isEmpty else {
            errorMessage = "This mobile money method is missing a phone number."
            return
        }
        guard !network.isEmpty else {
            errorMessage = "This mobile money method is missing a network."
            return
        }
        guard !country.isEmpty else {
            errorMessage = "This mobile money method is missing a country."
            return
        }

        do {
            let submittedMobileMoneyQuote = mobileMoneyFundingQuote
            let message: String
            switch mobileMoneyFlow {
            case .cashIn:
                message = try await repository.depositWithMobileMoney(
                    uid: currentUserId,
                    amount: amount,
                    phone: phone,
                    network: network,
                    country: country,
                    dialCode: dialCode,
                    localCurrency: methodCurrency.isEmpty ? "USD" : methodCurrency,
                    paymentMethodId: methodId,
                    localAmount: submittedMobileMoneyQuote?.recipientAmount
                )
            case .cashOut:
                message = try await repository.withdrawToMobileMoney(
                    uid: currentUserId,
                    amount: amount,
                    phone: phone,
                    network: network,
                    country: country,
                    dialCode: dialCode,
                    localCurrency: methodCurrency.isEmpty ? "USD" : methodCurrency,
                    paymentMethodId: methodId,
                    localAmount: nil
                )
            }

            if mobileMoneyFlow == .cashIn,
               let quote = submittedMobileMoneyQuote,
               quote.targetCurrency.uppercased() != "USD" {
                let amount = String(format: "%.2f", quote.recipientAmount)
                statusMessage = "\(message) Local estimate: \(quote.targetCurrency) \(amount)."
            } else {
                statusMessage = message
            }
            mobileMoneyFundingQuote = nil
            mobileAmountText = ""
            applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func authorizeAgent() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            statusMessage = try await repository.authorizeAgent()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func selectAgentCashInRecipient(_ user: DirectoryUserRecord) {
        selectedAgentCashInRecipientId = user.uid
    }

    func submitAgentCashIn() async {
        guard isProviderHostedWalletMode else {
            errorMessage = hostedWalletActivationRequiredMessage
            return
        }
        guard let recipient = selectedAgentCashInRecipient else {
            errorMessage = "Select the user receiving the cash-in."
            return
        }
        let amount = parsedAgentCashInAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid cash-in amount."
            return
        }
        guard spendableBalance >= amount else {
            errorMessage = isProviderHostedWalletMode ?
                "Insufficient available balance." :
                "Insufficient available balance."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            statusMessage = try await repository.processAgentCashIn(
                recipientUserId: recipient.uid,
                amount: amount,
                currency: summary.currency
            )
            agentCashInAmountText = ""
            applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func generateWithdrawalCode() async {
        guard isProviderHostedWalletMode else {
            errorMessage = hostedWalletActivationRequiredMessage
            return
        }
        let amount = parsedAgentAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        guard let feePreview = currentAgentFeePreview else {
            errorMessage = "Fee preview is unavailable for this amount."
            return
        }
        guard spendableBalance >= feePreview.totalDebit else {
            errorMessage = "Insufficient available balance."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            generatedCodeRecord = try await repository.generateAgentWithdrawalCode(
                uid: currentUserId,
                amount: amount,
                currency: summary.currency,
                currentBalance: spendableBalance
            )
            statusMessage = "Code generated. Funds are reserved for 15 minutes."
            applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func completeAgentPayout() async {
        let code = payoutSecretCode.filter(\.isNumber)
        guard code.count == 6 else {
            errorMessage = "Enter the 6-digit payout code."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let message = try await repository.completeAgentCashOut(secretCode: code)
            statusMessage = message
            payoutSecretCode = ""
            applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func cashOutAgentEarnings() async {
        guard isProviderHostedWalletMode else {
            errorMessage = hostedWalletActivationRequiredMessage
            return
        }
        guard hasAfriexReadyPayoutDestination else {
            errorMessage = "Save a bank or mobile money payout destination in Wallet > Payment Methods before cashing out agent earnings."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            statusMessage = try await repository.cashOutAgentEarnings()
            applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func syncCustomerPortalCountryProfile() {
        if !customerPortalCountries.contains(customerPortalCountry) {
            customerPortalCountry = MobileMoneyCountryProfile.preferredMobileMoneyDepositCountry
        }

        guard let profile = customerPortalCountryProfile else {
            if customerPortalNetwork.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                customerPortalNetwork = "Mobile Money"
            }
            return
        }

        if !profile.networks.contains(customerPortalNetwork) {
            customerPortalNetwork = profile.networks.first ?? "Mobile Money"
        }
    }

    func normalizeCustomerPortalPhoneInput() {
        let digits = customerPortalPhone.filter(\.isNumber)
        let dialDigits = customerPortalDialCode.filter(\.isNumber)

        let normalized: String
        if !dialDigits.isEmpty && digits.hasPrefix(dialDigits) {
            normalized = String(digits.dropFirst(dialDigits.count))
        } else {
            normalized = digits
        }

        if normalized != customerPortalPhone {
            customerPortalPhone = normalized
        }
    }

    func normalizeCustomerPortalOtpInput() {
        let normalized = normalizedCustomerPortalOtp
        if normalized != customerPortalOtpCode {
            customerPortalOtpCode = normalized
        }
    }

    func resetCustomerPortalLookupAndSession() {
        customerPortalCollectionQuoteTask?.cancel()
        customerPortalCollectionQuote = nil
        isCustomerPortalCollectionQuoteLoading = false
        customerPortalLookupRecord = nil
        customerPortalSession = nil
        customerPortalMobileCollectionSession = nil
        customerPortalOtpCode = ""
    }

    func lookupCustomerPortalCustomer() async {
        guard canLookupCustomerPortalCustomer else {
            errorMessage = "Enter a valid customer phone number."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let record = try await repository.lookupAgentCustomerByPhone(
                country: customerPortalCountry,
                network: customerPortalNetwork,
                phoneNumber: customerPortalE164Phone
            )
            customerPortalLookupRecord = record
            customerPortalSession = nil
            customerPortalMobileCollectionSession = nil
            customerPortalOtpCode = ""
            customerPortalCollectionQuote = nil

            switch record.customerType {
            case .walletCustomer:
                statusMessage = record.supportsMobileMoneyCollection ?
                    "Customer found. Customer collection is ready on this phone number." :
                    "Customer found, but this corridor needs extra review before agent service."
            case .walkInCustomer:
                statusMessage = record.supportsMobileMoneyCollection ?
                    "No matching app account was found. Customer collection can still use this number." :
                    "No matching app account was found for this phone number."
            case .reviewRequired:
                statusMessage = record.supportsMobileMoneyCollection ?
                    "Multiple or risky matches were found. Continue only with customer collection on this phone number." :
                    "Multiple or risky matches were found for this phone number. Manual review is required."
            }

            scheduleCustomerPortalCollectionQuoteIfNeeded()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func startCustomerPortalWithdrawal() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func verifyCustomerPortalOtp() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func requestCustomerPortalApproval() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func refreshCustomerPortalSession() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func confirmCustomerPortalCashHandover() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func cancelCustomerPortalWithdrawal() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func submitCustomerPortalDeposit() async {
        statusMessage = nil
        errorMessage = legacyCustomerCashServiceMessage
    }

    func startCustomerPortalMobileCollection() async {
        guard isProviderHostedWalletMode else {
            errorMessage = hostedWalletActivationRequiredMessage
            return
        }
        guard customerPortalLookupRecord?.supportsMobileMoneyCollection == true else {
            errorMessage = "Find a supported customer phone number first."
            return
        }

        let localAmount = parsedCustomerPortalAmount
        guard localAmount > 0 else {
            errorMessage = "Enter a valid collection amount."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let session = try await repository.startAgentCustomerMobileMoneyCollection(
                country: customerPortalCountry,
                network: customerPortalNetwork,
                phoneNumber: customerPortalE164Phone,
                localAmount: localAmount,
                localCurrency: customerPortalLocalCurrency
            )
            mergeCustomerPortalMobileCollectionSession(session)
            statusMessage = "Approval request sent. Ask the customer to confirm it on their phone."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func refreshCustomerPortalMobileCollectionSession() async {
        guard let sessionId = customerPortalMobileCollectionSession?.id.trimmedNonEmpty else {
            errorMessage = "No mobile-money collection session to refresh."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let session = try await repository.getAgentCustomerMobileMoneyCollectionSession(sessionId: sessionId)
            mergeCustomerPortalMobileCollectionSession(session)
            if session.flowStage == .collectionCompleted || session.flowStage == .completed {
                applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
                statusMessage = "Collection confirmed. Hand over cash, then mark cash handover complete."
            } else {
                statusMessage = "Customer collection status refreshed."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func confirmCustomerPortalMobileCollectionCashHandover() async {
        guard let sessionId = customerPortalMobileCollectionSession?.id.trimmedNonEmpty else {
            errorMessage = "No mobile-money collection session to complete."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let session = try await repository.confirmAgentCustomerMobileMoneyCollectionCashHandover(
                sessionId: sessionId
            )
            mergeCustomerPortalMobileCollectionSession(session)
            applySummaryAndPublish(try await repository.fetchSummary(uid: currentUserId))
            statusMessage = "Cash handover confirmed for this mobile-money collection."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func cancelCustomerPortalMobileCollection() async {
        guard let sessionId = customerPortalMobileCollectionSession?.id.trimmedNonEmpty else {
            errorMessage = "No mobile-money collection session to cancel."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let session = try await repository.cancelAgentCustomerMobileMoneyCollection(
                sessionId: sessionId,
                reason: "CANCELLED_BY_AGENT"
            )
            mergeCustomerPortalMobileCollectionSession(session)
            statusMessage = "Customer collection session cancelled."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func methodIdentifier(_ method: PaymentMethodRecord) -> String {
        if let id = method.id?.trimmedNonEmpty {
            return id
        }
        if let external = method.externalAccountId?.trimmedNonEmpty {
            return external
        }
        return ""
    }

    private func inferredDialCode(from phone: String) -> String {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("+") else { return "+1" }
        let digits = trimmed.dropFirst().prefix(3).filter(\.isNumber)
        if digits.isEmpty {
            return "+1"
        }
        return "+\(digits)"
    }

    private func normalizedMethodType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private func isMobileMoneyMethod(_ method: PaymentMethodRecord) -> Bool {
        let normalizedType = normalizedMethodType(method)
        return normalizedType.contains("MOBILE")
    }

    private var hasAfriexReadyPayoutDestination: Bool {
        allMethods.contains { isAfriexReadyPayoutMethod($0) }
    }

    private func isAfriexReadyPayoutMethod(_ method: PaymentMethodRecord) -> Bool {
        let normalizedType = normalizedMethodType(method)
        let destinationId =
            method.providerDestinationPaymentMethodId?.trimmedNonEmpty ??
            method.afriexDestinationPaymentMethodId?.trimmedNonEmpty ??
            method.destinationId?.trimmedNonEmpty

        if normalizedType.contains("MOBILE") {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            let hasPhone = method.phoneNumber?.trimmedNonEmpty != nil
            let hasNetwork = method.network?.trimmedNonEmpty != nil
            let hasCountry = method.country?.trimmedNonEmpty != nil
            return hasPhone &&
                hasNetwork &&
                hasCountry &&
                method.phoneOwnershipVerified == true &&
                verificationStatus == "VERIFIED" &&
                destinationId != nil
        }

        if normalizedType.contains("BANK") || normalizedType.contains("ACCOUNT") {
            let holderName =
                method.accountHolderName?.trimmedNonEmpty ??
                method.registeredName?.trimmedNonEmpty ??
                method.holderName?.trimmedNonEmpty
            let hasCountry = method.country?.trimmedNonEmpty != nil
            let hasAccountNumber = method.accountNumber?.trimmedNonEmpty != nil
            let hasInstitution = method.institutionCode?.trimmedNonEmpty != nil || method.bankName?.trimmedNonEmpty != nil
            return hasCountry &&
                holderName != nil &&
                (destinationId != nil || (hasAccountNumber && hasInstitution))
        }

        return false
    }

    private var hostedWalletActivationRequiredMessage: String {
        WalletProductReleasePolicy.isTransactionOnlyRelease ?
            WalletProductReleasePolicy.futureMoneyToolsSetupMessage :
            "Activate your wallet first from Wallet home before using mobile money or agent services."
    }

    private var legacyCustomerCashServiceMessage: String {
        "Legacy wallet cash service is no longer live here. Use Customer Collection instead."
    }

    func scheduleMobileMoneyFundingQuoteIfNeeded() {
        mobileMoneyFundingQuoteTask?.cancel()
        mobileMoneyFundingQuote = nil

        guard let method = selectedMobileMethod, isMobileMoneyMethod(method) else { return }

        let localCurrency = mobileMoneyLocalCurrencyCode(for: method)
        guard !localCurrency.isEmpty, localCurrency != "USD" else { return }

        let amount = parsedMobileAmount
        guard amount > 0 else { return }

        isMobileMoneyFundingQuoteLoading = true

        mobileMoneyFundingQuoteTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }

            do {
                let quote = try await self.repository.getQuote(
                    amount: amount,
                    fromCurrency: "USD",
                    toCurrency: localCurrency
                )
                if Task.isCancelled { return }
                self.mobileMoneyFundingQuote = quote
                self.isMobileMoneyFundingQuoteLoading = false
            } catch {
                if Task.isCancelled { return }
                self.mobileMoneyFundingQuote = nil
                self.isMobileMoneyFundingQuoteLoading = false
            }
        }
    }

    func scheduleCustomerPortalCollectionQuoteIfNeeded() {
        customerPortalCollectionQuoteTask?.cancel()
        customerPortalCollectionQuote = nil
        isCustomerPortalCollectionQuoteLoading = false

        guard agentCustomerPortalFlow == .mobileCollection,
              customerPortalLookupRecord?.supportsMobileMoneyCollection == true else { return }

        let localCurrency = customerPortalLocalCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let walletCurrency = summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !localCurrency.isEmpty, !walletCurrency.isEmpty else { return }

        let amount = parsedCustomerPortalAmount
        guard amount > 0 else { return }

        isCustomerPortalCollectionQuoteLoading = true

        customerPortalCollectionQuoteTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }

            do {
                let quote = try await self.repository.getQuote(
                    amount: amount,
                    fromCurrency: localCurrency,
                    toCurrency: walletCurrency
                )
                if Task.isCancelled { return }
                self.customerPortalCollectionQuote = quote
                self.isCustomerPortalCollectionQuoteLoading = false
            } catch {
                if Task.isCancelled { return }
                self.customerPortalCollectionQuote = nil
                self.isCustomerPortalCollectionQuoteLoading = false
            }
        }
    }

    private func mobileMoneyLocalCurrencyCode(for method: PaymentMethodRecord) -> String {
        (method.currency ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private func mergeCustomerPortalSession(_ session: AgentCustomerWithdrawalSessionRecord) {
        let merged = AgentCustomerWithdrawalSessionRecord(
            id: session.id,
            status: session.status,
            flowStage: session.flowStage,
            authMode: session.authMode,
            agentId: session.agentId,
            customerUserId: session.customerUserId.trimmedNonEmpty
                ?? customerPortalLookupRecord?.customerUserId
                ?? "",
            maskedCustomerName: session.maskedCustomerName.trimmedNonEmpty
                ?? customerPortalLookupRecord?.maskedName
                ?? "",
            maskedPhoneNumber: session.maskedPhoneNumber.trimmedNonEmpty
                ?? customerPortalLookupRecord?.maskedPhoneNumber
                ?? customerPortalE164Phone,
            amount: session.amount > 0 ? session.amount : parsedCustomerPortalAmount,
            currency: session.currency.trimmedNonEmpty
                ?? customerPortalLookupRecord?.walletCurrency
                ?? summary.currency,
            localAmount: session.localAmount,
            localCurrency: session.localCurrency ?? customerPortalCountryProfile?.currency,
            providerReference: session.providerReference,
            otpExpiresAt: session.otpExpiresAt,
            cashHandoverExpiresAt: session.cashHandoverExpiresAt,
            riskFlags: session.riskFlags.isEmpty ? (customerPortalLookupRecord?.riskFlags ?? []) : session.riskFlags,
            failureReason: session.failureReason
        )
        customerPortalSession = merged
    }

    private func mergeCustomerPortalMobileCollectionSession(_ session: AgentCustomerMobileMoneyCollectionSessionRecord) {
        let merged = AgentCustomerMobileMoneyCollectionSessionRecord(
            id: session.id,
            status: session.status,
            flowStage: session.flowStage,
            agentId: session.agentId,
            customerUserId: session.customerUserId.flatMap { $0.trimmedNonEmpty }
                ?? customerPortalLookupRecord?.customerUserId,
            customerType: session.customerType,
            maskedCustomerName: session.maskedCustomerName.trimmedNonEmpty
                ?? customerPortalLookupRecord?.maskedName
                ?? "Customer",
            maskedPhoneNumber: session.maskedPhoneNumber.trimmedNonEmpty
                ?? customerPortalLookupRecord?.maskedPhoneNumber
                ?? customerPortalE164Phone,
            amount: session.amount > 0 ? session.amount : (customerPortalCollectionQuote?.recipientAmount ?? 0),
            currency: session.currency.trimmedNonEmpty
                ?? customerPortalCollectionQuote?.targetCurrency
                ?? summary.currency,
            localAmount: session.localAmount ?? (parsedCustomerPortalAmount > 0 ? parsedCustomerPortalAmount : nil),
            localCurrency: session.localCurrency.flatMap { $0.trimmedNonEmpty }
                ?? customerPortalCollectionQuote?.sourceCurrency
                ?? customerPortalLocalCurrency,
            providerReference: session.providerReference,
            providerStatus: session.providerStatus,
            providerMessage: session.providerMessage,
            cashConfirmedAt: session.cashConfirmedAt,
            riskFlags: session.riskFlags.isEmpty ? (customerPortalLookupRecord?.riskFlags ?? []) : session.riskFlags,
            failureReason: session.failureReason
        )
        customerPortalMobileCollectionSession = merged
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
