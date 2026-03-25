import Foundation
import Combine

enum WalletDestinationType: String, CaseIterable, Identifiable {
    case wallet
    case card
    case bank
    case beneficiary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wallet: return "App User Wallet"
        case .card: return "App User Card"
        case .bank: return "App User Bank"
        case .beneficiary: return "Beneficiary Mobile Money"
        }
    }

    var backendDestinationType: String? {
        switch self {
        case .wallet: return "WALLET"
        case .card: return "CARD"
        case .bank: return "BANK"
        case .beneficiary: return nil
        }
    }
}

@MainActor
final class WalletTransactViewModel: ObservableObject {
    private enum Constants {
        static let minCurrencyLength = 3
        static let maxRecentRecipients = 60
    }

    private enum TransferFundingSource: String {
        case wallet
        case mobileMoney
        case card
        case bank

        var backendValue: String {
            switch self {
            case .wallet: return "WALLET"
            case .mobileMoney: return "MOBILE_MONEY"
            case .card: return "CARD"
            case .bank: return "BANK"
            }
        }

        var requiresLinkedMethod: Bool {
            self != .wallet
        }

        var missingMethodMessage: String {
            switch self {
            case .wallet:
                return "Wallet funding is unavailable."
            case .mobileMoney:
                return "No mobile money funding method found. Add one in Payment Methods."
            case .card:
                return "No charge-enabled card funding method found. Add or re-link a card in Payment Methods."
            case .bank:
                return "No ACH-enabled bank funding method found. Add one in Payment Methods."
            }
        }
    }

    @Published var destinationType: WalletDestinationType = .wallet {
        didSet {
            statusMessage = nil
            quote = nil
            errorMessage = nil
            if destinationType == .beneficiary {
                clearRecipientRoutingState()
            } else {
                scheduleRecipientRoutingLookup()
            }
        }
    }
    @Published var recipientUserId = "" {
        didSet {
            quote = nil
            scheduleRecipientRoutingLookup()
        }
    }
    @Published var selectedBeneficiaryId = "" {
        didSet { quote = nil }
    }
    @Published var selectedRecipientMethodId = "" {
        didSet { quote = nil }
    }
    @Published var amountText = "" {
        didSet { quote = nil }
    }
    @Published var fromCurrency = "USD" {
        didSet { quote = nil }
    }
    @Published var toCurrency = "USD" {
        didSet { quote = nil }
    }
    @Published var note = ""

    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
    @Published private(set) var beneficiaries: [BeneficiaryRecord] = []
    @Published private(set) var recentTransactions: [WalletTransactionRecord] = []
    @Published private(set) var appUsers: [DirectoryUserRecord] = []
    @Published private(set) var recipientMethods: [PaymentMethodRecord] = []
    @Published private(set) var linkedFundingMethods: [PaymentMethodRecord] = []
    @Published private(set) var recipientHasPayoutAccount = false
    @Published private(set) var isLoadingRecipientMethods = false
    @Published private(set) var quote: WalletQuoteRecord?
    @Published var selectedFundingMethodId = "" {
        didSet { quote = nil }
    }
    @Published var isLoading = false
    @Published var isFetchingQuote = false
    @Published var isSubmitting = false
    @Published var isCreatingBeneficiary = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = GlobalWalletRepository()
    private let chatRepository = ChatRepository()
    private var currentUserId = ""
    private var recipientLookupTask: Task<Void, Never>?
    private var recentAppRecipientIds: [String] = []
    private var recentBeneficiaryIds: [String] = []

    deinit {
        recipientLookupTask?.cancel()
    }

    var canFetchQuote: Bool {
        amountValue > 0 &&
            !normalizedFromCurrency.isEmpty &&
            !normalizedToCurrency.isEmpty &&
            !isFetchingQuote
    }

    var canSubmit: Bool {
        amountValue > 0 &&
            destinationValidationError == nil &&
            !isWalletInsufficient &&
            !isSubmitting
    }

    var canSubmitIgnoringWallet: Bool {
        amountValue > 0 &&
            destinationValidationError == nil &&
            !isSubmitting
    }

    var selectedBeneficiaryRecord: BeneficiaryRecord? {
        beneficiaries.first { $0.id == selectedBeneficiaryId }
    }

    var selectedAppUserRecord: DirectoryUserRecord? {
        let selectedUid = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selectedUid.isEmpty else { return nil }
        return appUsers.first { $0.uid == selectedUid }
    }

    var appUsersRecentFirst: [DirectoryUserRecord] {
        appUsers.sorted { lhs, rhs in
            let lhsRank = recencyRank(forAppUserId: lhs.uid)
            let rhsRank = recencyRank(forAppUserId: rhs.uid)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var beneficiariesRecentFirst: [BeneficiaryRecord] {
        beneficiaries.sorted { lhs, rhs in
            let lhsRank = recencyRank(forBeneficiaryId: lhs.id)
            let rhsRank = recencyRank(forBeneficiaryId: rhs.id)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return (lhs.name ?? "").localizedCaseInsensitiveCompare(rhs.name ?? "") == .orderedAscending
        }
    }

    var isWalletInsufficient: Bool {
        amountValue > summary.balance
    }

    var recipientDestinationHelpText: String? {
        switch destinationType {
        case .wallet:
            return "Transfers directly into another app user's wallet."
        case .card, .bank:
            if recipientUserId.trimmedNonEmpty == nil {
                return "Enter recipient user ID to validate payout setup."
            }
            if !recipientHasPayoutAccount {
                return "Recipient must complete payout setup in Payment Methods first."
            }
            if filteredRecipientMethods.isEmpty {
                return destinationType == .card
                    ? "Recipient has no eligible card payout method."
                    : "Recipient has no eligible bank payout method."
            }
            return "Recipient payout routing ready."
        case .beneficiary:
            return "Use saved beneficiary details for mobile money transfer."
        }
    }

    var filteredRecipientMethods: [PaymentMethodRecord] {
        switch destinationType {
        case .card:
            return recipientMethods.filter { method in
                destinationForMethod(method) == .card && isMethodPayoutReady(method)
            }
        case .bank:
            return recipientMethods.filter { method in
                destinationForMethod(method) == .bank && isMethodPayoutReady(method)
            }
        default:
            return []
        }
    }

    private var amountValue: Double {
        let cleaned = amountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    private var normalizedFromCurrency: String {
        fromCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var normalizedToCurrency: String {
        toCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var destinationValidationError: String? {
        switch destinationType {
        case .wallet:
            return recipientUserId.trimmedNonEmpty == nil
                ? "Recipient user ID is required."
                : nil
        case .beneficiary:
            guard !selectedBeneficiaryId.isEmpty else { return "Select a beneficiary." }
            guard selectedBeneficiary != nil else { return "Selected beneficiary is unavailable." }
            return nil
        case .card, .bank:
            guard recipientUserId.trimmedNonEmpty != nil else {
                return "Recipient user ID is required."
            }
            guard recipientHasPayoutAccount else {
                return "Recipient has not completed payout setup."
            }
            guard !filteredRecipientMethods.isEmpty else {
                return destinationType == .card
                    ? "Recipient has no eligible card payout method."
                    : "Recipient has no eligible bank payout method."
            }
            guard selectedRecipientMethod != nil else {
                return "Select a recipient payout method."
            }
            return nil
        }
    }

    func refresh(uid: String) async {
        currentUserId = uid
        loadRecentRecipients(for: uid)
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let summaryTask = repository.fetchSummary(uid: uid)
            async let beneficiariesTask = repository.fetchBeneficiaries(uid: uid)
            async let transactionsTask = repository.fetchTransactions(uid: uid, limit: 6)
            async let linkedFundingMethodsTask = repository.fetchPaymentMethods(uid: uid, limit: 80)

            summary = try await summaryTask
            beneficiaries = try await beneficiariesTask
            recentTransactions = try await transactionsTask
            linkedFundingMethods = try await linkedFundingMethodsTask
            appUsers = (try? await chatRepository.fetchDirectoryUsers(currentUid: uid)) ?? []
            mergeRecentRecipientsFromTransactions()

            if selectedBeneficiaryId.isEmpty || selectedBeneficiary == nil {
                selectedBeneficiaryId = beneficiariesRecentFirst.first?.id ?? ""
            }
            if fromCurrency.uppercased() == "USD" && toCurrency.uppercased() == "USD" {
                fromCurrency = summary.currency
                toCurrency = summary.currency
            }
            ensureFundingMethodSelection(for: TransferFundingSource.wallet.rawValue)
            statusMessage = "Wallet ready. Balance \(summary.currency) \(String(format: "%.2f", summary.balance))."
            scheduleRecipientRoutingLookup()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func fetchQuote() async {
        let amount = amountValue
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        guard normalizedFromCurrency.count >= Constants.minCurrencyLength,
              normalizedToCurrency.count >= Constants.minCurrencyLength else {
            errorMessage = "Enter valid 3-letter currency codes."
            return
        }

        isFetchingQuote = true
        errorMessage = nil
        defer { isFetchingQuote = false }

        do {
            quote = try await repository.getQuote(
                amount: amount,
                fromCurrency: normalizedFromCurrency,
                toCurrency: normalizedToCurrency
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func submit(fundingSourceType: String = "wallet") async {
        let amount = amountValue
        let normalizedFundingSource = fundingSourceType
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fundingSource = TransferFundingSource(rawValue: normalizedFundingSource) ?? .wallet
        ensureFundingMethodSelection(for: normalizedFundingSource)

        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        if let destinationValidationError {
            errorMessage = destinationValidationError
            return
        }
        if fundingSource == .wallet && isWalletInsufficient {
            errorMessage = "Insufficient wallet balance."
            return
        }
        if destinationType != .beneficiary &&
            normalizedFromCurrency != normalizedToCurrency &&
            quote == nil {
            errorMessage = "Get quote before sending across currencies."
            return
        }

        isSubmitting = true
        errorMessage = nil
        statusMessage = nil
        defer { isSubmitting = false }

        do {
            let message: String
            let fundingMethod = try await resolveFundingMethod(for: fundingSource)
            switch destinationType {
            case .wallet:
                message = try await repository.sendToAppUser(
                    recipientUserId: recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                    amount: amount,
                    currency: normalizedFromCurrency,
                    note: note,
                    fundingSourceType: fundingSource.backendValue,
                    fundingPaymentMethod: fundingMethod
                )
            case .beneficiary:
                guard let beneficiary = selectedBeneficiary else {
                    errorMessage = "Selected beneficiary is unavailable."
                    return
                }
                message = try await repository.sendToBeneficiary(
                    beneficiary: beneficiary,
                    amount: amount,
                    currency: normalizedFromCurrency,
                    note: note,
                    fundingSourceType: fundingSource.backendValue,
                    fundingPaymentMethod: fundingMethod,
                    recipientUserId: recipientUserId.trimmedNonEmpty
                )
            case .card, .bank:
                guard let selectedMethod = selectedRecipientMethod else {
                    errorMessage = "Select a recipient payout method."
                    return
                }
                message = try await repository.sendToRecipientPayout(
                    recipientUserId: recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                    paymentMethod: selectedMethod,
                    destinationType: destinationType.backendDestinationType,
                    amount: amount,
                    currency: normalizedFromCurrency,
                    note: note,
                    fundingSourceType: fundingSource.backendValue,
                    fundingPaymentMethod: fundingMethod
                )
            }

            recordRecentRecipientUsage(for: destinationType)
            statusMessage = message
            amountText = ""
            note = ""
            quote = nil
            if let refreshedSummary = try? await repository.fetchSummary(uid: currentUserId) {
                summary = refreshedSummary
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func resolveFundingMethod(for source: TransferFundingSource) async throws -> PaymentMethodRecord? {
        guard source.requiresLinkedMethod else { return nil }
        guard !currentUserId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }

        let eligible = fundingMethods(for: source.rawValue)
        guard !eligible.isEmpty else {
            throw WalletTransferError.transferFailed(reason: source.missingMethodMessage)
        }
        if let selected = eligible.first(where: { recipientMethodIdentifier($0) == selectedFundingMethodId }) {
            return selected
        }
        if let defaultMethod = eligible.first(where: { $0.isDefault == true }) {
            return defaultMethod
        }
        return eligible.first
    }

    func fundingMethods(for sourceRawValue: String) -> [PaymentMethodRecord] {
        let source = TransferFundingSource(rawValue: sourceRawValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .wallet
        guard source.requiresLinkedMethod else { return [] }
        return linkedFundingMethods
            .filter { isEligibleFundingMethod($0, for: source) }
            .sorted { lhs, rhs in
                let lhsDefault = lhs.isDefault == true
                let rhsDefault = rhs.isDefault == true
                if lhsDefault != rhsDefault {
                    return lhsDefault && !rhsDefault
                }
                return fundingMethodLabel(lhs).localizedCaseInsensitiveCompare(fundingMethodLabel(rhs)) == .orderedAscending
            }
    }

    func ensureFundingMethodSelection(for sourceRawValue: String) {
        let source = TransferFundingSource(rawValue: sourceRawValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .wallet
        guard source.requiresLinkedMethod else {
            selectedFundingMethodId = ""
            return
        }

        let methods = fundingMethods(for: source.rawValue)
        guard !methods.isEmpty else {
            selectedFundingMethodId = ""
            return
        }

        if methods.contains(where: { recipientMethodIdentifier($0) == selectedFundingMethodId }) {
            return
        }
        if let defaultId = methods.first(where: { $0.isDefault == true }).map(recipientMethodIdentifier),
           !defaultId.isEmpty {
            selectedFundingMethodId = defaultId
            return
        }
        selectedFundingMethodId = recipientMethodIdentifier(methods[0])
    }

    func selectedFundingMethodLabel(for sourceRawValue: String) -> String? {
        let methods = fundingMethods(for: sourceRawValue)
        guard !methods.isEmpty else { return nil }
        let selected = methods.first(where: { recipientMethodIdentifier($0) == selectedFundingMethodId }) ?? methods.first
        guard let selected else { return nil }
        return fundingMethodLabel(selected)
    }

    func fundingMethodLabel(_ method: PaymentMethodRecord) -> String {
        if isMobileMoneyMethod(method) {
            let network = method.network?.trimmedNonEmpty ?? method.brand?.trimmedNonEmpty ?? "Mobile Money"
            let phone = method.phoneNumber?.trimmedNonEmpty ?? "No phone"
            return "\(network) - \(phone)"
        }
        let primary = (method.bankName?.trimmedNonEmpty ?? method.brand?.trimmedNonEmpty ?? normalizedMethodType(method)).capitalized
        let last4 = method.last4?.trimmedNonEmpty ?? "0000"
        return "\(primary) ...\(last4)"
    }

    func addBeneficiary(
        name: String,
        country: String,
        network: String,
        phone: String
    ) async {
        guard !currentUserId.isEmpty else {
            errorMessage = "You must be logged in."
            return
        }

        isCreatingBeneficiary = true
        errorMessage = nil
        statusMessage = nil
        defer { isCreatingBeneficiary = false }

        do {
            let created = try await repository.addBeneficiary(
                uid: currentUserId,
                name: name,
                country: country,
                network: network,
                phone: phone
            )

            beneficiaries = try await repository.fetchBeneficiaries(uid: currentUserId)
            if let createdId = created.id, !createdId.isEmpty {
                selectedBeneficiaryId = createdId
                markBeneficiaryAsRecent(createdId)
            } else {
                selectedBeneficiaryId = beneficiariesRecentFirst.first?.id ?? ""
            }
            destinationType = .beneficiary
            statusMessage = "\(created.name ?? "Beneficiary") added successfully."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private var selectedBeneficiary: BeneficiaryRecord? { selectedBeneficiaryRecord }

    private var selectedRecipientMethod: PaymentMethodRecord? {
        filteredRecipientMethods.first { recipientMethodIdentifier($0) == selectedRecipientMethodId }
    }

    private func scheduleRecipientRoutingLookup() {
        recipientLookupTask?.cancel()

        guard destinationType != .beneficiary else {
            clearRecipientRoutingState()
            return
        }
        guard let recipientId = recipientUserId.trimmedNonEmpty else {
            clearRecipientRoutingState()
            return
        }

        recipientLookupTask = Task { [weak self] in
            await self?.loadRecipientRouting(recipientUserId: recipientId)
        }
    }

    private func loadRecipientRouting(recipientUserId: String) async {
        let requestedRecipient = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestedRecipient.isEmpty else {
            clearRecipientRoutingState()
            return
        }

        isLoadingRecipientMethods = true
        defer { isLoadingRecipientMethods = false }

        do {
            async let payoutTask = repository.fetchRecipientHasPayoutAccount(recipientUserId: requestedRecipient)
            async let methodsTask = repository.fetchRecipientPaymentMethods(recipientUserId: requestedRecipient)
            let hasPayout = try await payoutTask
            let methods = try await methodsTask

            guard requestedRecipient == recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return
            }

            recipientHasPayoutAccount = hasPayout
            recipientMethods = methods

            if let selected = selectedRecipientMethod,
               filteredRecipientMethods.contains(where: { recipientMethodIdentifier($0) == recipientMethodIdentifier(selected) }) {
                // Keep current selection.
            } else {
                selectedRecipientMethodId = filteredRecipientMethods.first.map(recipientMethodIdentifier) ?? ""
            }
        } catch {
            guard requestedRecipient == recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return
            }
            recipientHasPayoutAccount = false
            recipientMethods = []
            selectedRecipientMethodId = ""
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func clearRecipientRoutingState() {
        recipientHasPayoutAccount = false
        recipientMethods = []
        selectedRecipientMethodId = ""
        isLoadingRecipientMethods = false
    }

    func recipientMethodIdentifier(_ method: PaymentMethodRecord) -> String {
        if let id = method.id?.trimmedNonEmpty {
            return id
        }
        if let external = method.externalAccountId?.trimmedNonEmpty {
            return external
        }
        return ""
    }

    private func destinationForMethod(_ method: PaymentMethodRecord) -> WalletDestinationType? {
        let type = (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let brand = (method.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        if type.contains("CARD") ||
            brand.contains("VISA") ||
            brand.contains("MASTERCARD") ||
            brand.contains("AMEX") {
            return .card
        }
        if type.contains("BANK") || type.contains("ACCOUNT") {
            return .bank
        }
        return nil
    }

    private func isMethodPayoutReady(_ method: PaymentMethodRecord) -> Bool {
        let status = (method.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status.contains("DISABLED") || status.contains("REVOKED") {
            return false
        }

        let hasIdentifier =
            method.id?.trimmedNonEmpty != nil ||
            method.externalAccountId?.trimmedNonEmpty != nil
        if !hasIdentifier {
            return false
        }

        if destinationForMethod(method) == .bank {
            if let achCreditEnabled = method.achCreditEnabled, achCreditEnabled == false {
                return false
            }
        }
        return true
    }

    private func normalizedMethodType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private func isCardMethod(_ method: PaymentMethodRecord) -> Bool {
        let normalizedType = normalizedMethodType(method)
        let brand = (method.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalizedType.contains("CARD")
            || brand.contains("VISA")
            || brand.contains("MASTERCARD")
            || brand.contains("AMEX")
    }

    private func isBankMethod(_ method: PaymentMethodRecord) -> Bool {
        let normalizedType = normalizedMethodType(method)
        return normalizedType.contains("BANK") || normalizedType.contains("ACCOUNT")
    }

    private func isMobileMoneyMethod(_ method: PaymentMethodRecord) -> Bool {
        let normalizedType = normalizedMethodType(method)
        if normalizedType.contains("MOBILE") || normalizedType.contains("MOMO") {
            return true
        }
        let hasPhone = method.phoneNumber?.trimmedNonEmpty != nil
        let hasNetwork = method.network?.trimmedNonEmpty != nil || method.brand?.trimmedNonEmpty != nil
        return hasPhone && hasNetwork && !isCardMethod(method) && !isBankMethod(method)
    }

    private func isMethodDisabled(_ method: PaymentMethodRecord) -> Bool {
        let status = (method.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return status.contains("DISABLED") || status.contains("REVOKED")
    }

    private func isAchDepositEnabled(_ method: PaymentMethodRecord) -> Bool {
        guard isBankMethod(method) else { return false }
        if method.achDebitEnabled == true {
            return true
        }
        if method.chargeSourceId?.trimmedNonEmpty != nil {
            return true
        }
        if method.externalAccountId?.trimmedNonEmpty != nil {
            let sourceStatus = (method.chargeSourceStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            return sourceStatus.isEmpty
                || sourceStatus.contains("VERIFIED")
                || sourceStatus.contains("ACTIVE")
                || sourceStatus.contains("READY")
                || sourceStatus.contains("ENABLED")
        }
        return false
    }

    private func isCardFundingReady(_ method: PaymentMethodRecord) -> Bool {
        if method.requiresRelinkForCharges == true {
            return false
        }
        let sourceStatus = (method.chargeSourceStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if sourceStatus.contains("DISABLED")
            || sourceStatus.contains("REVOKED")
            || sourceStatus.contains("FAIL")
            || sourceStatus.contains("BLOCK") {
            return false
        }
        return method.chargePaymentMethodId?.trimmedNonEmpty != nil
            || method.stripePaymentMethodId?.trimmedNonEmpty != nil
            || method.chargeSourceId?.trimmedNonEmpty != nil
    }

    private func normalizedVerificationStatus(_ method: PaymentMethodRecord) -> String {
        let status = (method.verificationStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if !status.isEmpty {
            return status
        }
        return method.phoneOwnershipVerified == true ? "VERIFIED" : "UNVERIFIED"
    }

    private func isMobileMoneyFundingReady(_ method: PaymentMethodRecord) -> Bool {
        let status = normalizedVerificationStatus(method)
        guard method.phoneOwnershipVerified == true else { return false }
        if status == "VERIFIED" {
            return true
        }
        return status.contains("ACTIVE")
            || status.contains("APPROVED")
            || status.contains("READY")
            || status.contains("COMPLETED")
    }

    private func isEligibleFundingMethod(_ method: PaymentMethodRecord, for source: TransferFundingSource) -> Bool {
        guard !recipientMethodIdentifier(method).isEmpty else { return false }
        guard !isMethodDisabled(method) else { return false }

        switch source {
        case .wallet:
            return false
        case .mobileMoney:
            return isMobileMoneyMethod(method) && isMobileMoneyFundingReady(method)
        case .card:
            return isCardMethod(method) && isCardFundingReady(method)
        case .bank:
            return isBankMethod(method) && isAchDepositEnabled(method)
        }
    }

    private func recordRecentRecipientUsage(for destination: WalletDestinationType) {
        switch destination {
        case .beneficiary:
            if let beneficiaryId = selectedBeneficiaryId.trimmedNonEmpty {
                markBeneficiaryAsRecent(beneficiaryId)
            }
        case .wallet, .card, .bank:
            if let recipientId = recipientUserId.trimmedNonEmpty {
                markAppUserAsRecent(recipientId)
            }
        }
    }

    private func recencyRank(forAppUserId id: String) -> Int {
        recentAppRecipientIds.firstIndex(of: id) ?? Int.max
    }

    private func recencyRank(forBeneficiaryId id: String?) -> Int {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return Int.max
        }
        return recentBeneficiaryIds.firstIndex(of: id) ?? Int.max
    }

    private func markAppUserAsRecent(_ id: String) {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return }
        recentAppRecipientIds.removeAll { $0 == cleanId }
        recentAppRecipientIds.insert(cleanId, at: 0)
        if recentAppRecipientIds.count > Constants.maxRecentRecipients {
            recentAppRecipientIds = Array(recentAppRecipientIds.prefix(Constants.maxRecentRecipients))
        }
        persistRecentRecipients()
    }

    private func markBeneficiaryAsRecent(_ id: String) {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return }
        recentBeneficiaryIds.removeAll { $0 == cleanId }
        recentBeneficiaryIds.insert(cleanId, at: 0)
        if recentBeneficiaryIds.count > Constants.maxRecentRecipients {
            recentBeneficiaryIds = Array(recentBeneficiaryIds.prefix(Constants.maxRecentRecipients))
        }
        persistRecentRecipients()
    }

    private func recentAppRecipientsKey(for uid: String) -> String {
        "wallet.recent.appRecipients.\(uid)"
    }

    private func recentBeneficiariesKey(for uid: String) -> String {
        "wallet.recent.beneficiaries.\(uid)"
    }

    private func loadRecentRecipients(for uid: String) {
        let defaults = UserDefaults.standard
        recentAppRecipientIds = defaults.stringArray(forKey: recentAppRecipientsKey(for: uid)) ?? []
        recentBeneficiaryIds = defaults.stringArray(forKey: recentBeneficiariesKey(for: uid)) ?? []
    }

    private func persistRecentRecipients() {
        guard !currentUserId.isEmpty else { return }
        let defaults = UserDefaults.standard
        defaults.set(recentAppRecipientIds, forKey: recentAppRecipientsKey(for: currentUserId))
        defaults.set(recentBeneficiaryIds, forKey: recentBeneficiariesKey(for: currentUserId))
    }

    private func mergeRecentRecipientsFromTransactions() {
        let sortedTransactions = recentTransactions.sorted {
            let lhs = $0.createdAt ?? .distantPast
            let rhs = $1.createdAt ?? .distantPast
            return lhs > rhs
        }

        var transactionAppRecipients: [String] = []
        var transactionBeneficiaries: [String] = []
        var transactionBeneficiaryPhones: [String] = []

        for tx in sortedTransactions {
            if let recipientId = tx.recipientUserId?.trimmedNonEmpty,
               !transactionAppRecipients.contains(recipientId) {
                transactionAppRecipients.append(recipientId)
            }

            if let beneficiaryId = tx.beneficiaryId?.trimmedNonEmpty,
               !transactionBeneficiaries.contains(beneficiaryId) {
                transactionBeneficiaries.append(beneficiaryId)
            }

            if let beneficiaryPhone = tx.beneficiaryPhone?.trimmedNonEmpty {
                let normalizedPhone = normalizePhone(beneficiaryPhone)
                if !normalizedPhone.isEmpty && !transactionBeneficiaryPhones.contains(normalizedPhone) {
                    transactionBeneficiaryPhones.append(normalizedPhone)
                }
            }
        }

        if !transactionBeneficiaryPhones.isEmpty {
            for beneficiary in beneficiaries {
                guard let beneficiaryId = beneficiary.id?.trimmedNonEmpty else { continue }
                let normalizedBeneficiaryPhone = normalizePhone(beneficiary.phone ?? "")
                if transactionBeneficiaryPhones.contains(normalizedBeneficiaryPhone),
                   !transactionBeneficiaries.contains(beneficiaryId) {
                    transactionBeneficiaries.append(beneficiaryId)
                }
            }
        }

        if !transactionAppRecipients.isEmpty {
            recentAppRecipientIds = mergeRecentIds(
                transactionAppRecipients,
                withExisting: recentAppRecipientIds
            )
        }
        if !transactionBeneficiaries.isEmpty {
            recentBeneficiaryIds = mergeRecentIds(
                transactionBeneficiaries,
                withExisting: recentBeneficiaryIds
            )
        }
        persistRecentRecipients()
    }

    private func mergeRecentIds(_ newestFirst: [String], withExisting existing: [String]) -> [String] {
        var merged: [String] = []
        for id in newestFirst + existing {
            guard !id.isEmpty else { continue }
            if !merged.contains(id) {
                merged.append(id)
            }
            if merged.count >= Constants.maxRecentRecipients {
                break
            }
        }
        return merged
    }

    private func normalizePhone(_ raw: String) -> String {
        raw.filter(\.isNumber)
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
