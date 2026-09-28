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
        case .beneficiary: return "Recipient Mobile Money"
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

struct WalletFundingOption: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let isSelectable: Bool
    let unavailableReason: String?

    init(
        id: String,
        title: String,
        subtitle: String,
        isSelectable: Bool = true,
        unavailableReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.isSelectable = isSelectable
        self.unavailableReason = unavailableReason
    }
}

struct AppUserRecipientOption: Identifiable, Hashable {
    let id: String
    let uid: String
    let name: String
    let phoneNumber: String?
    let lastTransferAt: Date?
}

struct TransferSupportContext {
    let userId: String
    let timestamp: Date
    let payoutRequestId: String?
    let beneficiaryVerificationId: String?
    let backendReason: String?
}

@MainActor
final class WalletTransactViewModel: ObservableObject {
    private enum Constants {
        static let minCurrencyLength = 3
    }

    private enum FundingKind {
        case card
        case bank
        case mobileMoney
        case other
    }

    private static let walletFundingId = "wallet_balance"

    @Published var destinationType: WalletDestinationType = .wallet {
        didSet {
            statusMessage = nil
            quote = nil
            errorMessage = nil

            if destinationType == .beneficiary {
                clearRecipientRoutingState()
            } else {
                enforceWalletFundingForAppUserFlows()
                scheduleRecipientRoutingLookup()
            }

            syncFundingSelection()
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var recipientUserId = "" {
        didSet {
            quote = nil
            selectedAppUserRecipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
            scheduleRecipientRoutingLookup()
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var appUserSearchQuery = ""

    @Published var selectedBeneficiaryId = "" {
        didSet {
            quote = nil
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var selectedRecipientMethodId = "" {
        didSet { quote = nil }
    }

    @Published var selectedFundingMethodId = WalletTransactViewModel.walletFundingId {
        didSet {
            quote = nil
            if destinationType != .beneficiary && selectedFundingMethodId != Self.walletFundingId {
                selectedFundingMethodId = Self.walletFundingId
                return
            }
            syncFundingSelection()
        }
    }

    @Published var selectedRecentActivityId = ""
    @Published var selectedAppUserActivityId = ""
    @Published var selectedAppUserRecipientId = ""

    @Published var amountText = "" {
        didSet {
            quote = nil
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var fromCurrency = "USD" {
        didSet {
            quote = nil
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var toCurrency = "USD" {
        didSet { quote = nil }
    }

    @Published var selectedToCountry = CountryDirectory.defaultGlobalCountry {
        didSet {
            quote = nil
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var note = ""

    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
    @Published private(set) var beneficiaries: [BeneficiaryRecord] = []
    @Published private(set) var appUserRecipients: [AppUserRecipientOption] = []
    @Published private(set) var savedDirectoryUsers: [DirectoryUserRecord] = []
    @Published private(set) var directoryUsers: [DirectoryUserRecord] = []
    @Published private(set) var recipientMethods: [PaymentMethodRecord] = []
    @Published private(set) var fundingMethods: [PaymentMethodRecord] = []
    @Published private(set) var recentMobileMoneyActivity: [WalletTransactionRecord] = []
    @Published private(set) var recentAppUserActivity: [WalletTransactionRecord] = []
    @Published private(set) var recipientHasPayoutAccount = false
    @Published private(set) var isLoadingRecipientMethods = false
    @Published private(set) var quote: WalletQuoteRecord?
    @Published var isLoading = false
    @Published var isFetchingQuote = false
    @Published var isSubmitting = false
    @Published var isCreatingBeneficiary = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var conversionError: String?
    @Published private(set) var supportedCountries: [String] = []
    @Published private(set) var recipientAutoCountry: String?
    @Published private(set) var beneficiaryLastTransferById: [String: Date] = [:]
    @Published private(set) var beneficiaryLastTransferByPhone: [String: Date] = [:]
    @Published private(set) var transferSupportContext: TransferSupportContext?

    private let repository = GlobalWalletRepository()
    private let chatRepository = ChatRepository()
    private var currentUserId = ""
    private var recipientLookupTask: Task<Void, Never>?
    private var conversionTask: Task<Void, Never>?
    private var countryCurrencyMap: [String: String] = [:]
    private let supportEmail = "support@softsolutionstech.com"
    private var cancellables = Set<AnyCancellable>()
    private var appUserSearchGeneration = 0

    init() {
        $appUserSearchQuery
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .removeDuplicates()
            .sink { [weak self] raw in
                guard let self else { return }
                Task { await self.refreshAppUserDirectorySearch(for: raw) }
            }
            .store(in: &cancellables)
    }

    deinit {
        recipientLookupTask?.cancel()
        conversionTask?.cancel()
    }

    private func refreshAppUserDirectorySearch(for raw: String) async {
        appUserSearchGeneration += 1
        let generation = appUserSearchGeneration
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, !currentUserId.isEmpty else {
            directoryUsers = []
            return
        }
        let results = await chatRepository.searchUsersForWalletRecipient(currentUid: currentUserId, query: trimmed)
        guard generation == appUserSearchGeneration else { return }
        directoryUsers = results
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
            fundingValidationError == nil &&
            !isWalletInsufficient &&
            !isSubmitting
    }

    var hasAfriexProviderBlock: Bool {
        transferSupportContext != nil
    }

    var afriexProviderBlockMessage: String {
        if let reason = transferSupportContext?.backendReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty {
            return "Afriex payout blocked: \(reason)"
        }
        return "Afriex payout blocked for this transfer. Use the details below and contact support if it persists."
    }

    /// Secondary guidance when the backend/Afriex error looks like a provider rejection (not raw user validation).
    var afriexApiApprovalGuidance: String? {
        guard let raw = transferSupportContext?.backendReason else { return nil }
        let reason = raw.lowercased()
        if reason.isEmpty { return nil }
        let looksLikeAfriexApiAccessBanner =
            reason.contains("api access is not approved") ||
            (reason.contains("complete api approval") && reason.contains("afriex"))
        let looksLikeBusinessApiRejection =
            looksLikeAfriexApiAccessBanner ||
            reason.contains("invalid_business_api_request") ||
            reason.contains("invalid business api request") ||
            reason.contains("invalid business api") ||
            reason.contains("this is an afriex business api rejection")
        if looksLikeBusinessApiRejection {
            let preface = transferSupportContext?.beneficiaryVerificationId != nil ?
                "This failed during beneficiary pre-check (before a payout was queued). " :
                ""
            return preface + "Afriex returned a Business API error from the server. That often mismatches what account managers see (e.g. wrong live API key/base URL, or which API product is enabled). Share the full server message—including any HTTP method/path/status suffix—with Afriex support."
        }
        let looksLikeDashboardOnboarding =
            reason.contains("aoi") ||
            reason.contains("afriex dashboard") ||
            (reason.contains("pending") && reason.contains("approval") && reason.contains("afriex")) ||
            (reason.contains("not approved") && reason.contains("afriex") && !looksLikeAfriexApiAccessBanner)
        guard looksLikeDashboardOnboarding else { return nil }
        return "Afriex may still require API onboarding in the business dashboard for your account. An org admin should check the Afriex business dashboard for any pending API or compliance steps and confirm production credentials are configured in the backend. End users cannot clear this from the app."
    }

    var isWalletInsufficient: Bool {
        // External funding options are only available for mobile money flow.
        // In that case wallet balance should not block submission.
        guard selectedFundingMethodId == Self.walletFundingId else { return false }
        return amountValue > summary.balance
    }

    var recipientDestinationHelpText: String? {
        switch destinationType {
        case .wallet:
            return nil
        case .card:
            if recipientUserId.trimmedNonEmpty == nil {
                return "Card destination selected. Choose an app user recipient first."
            }
            if !recipientHasPayoutAccount {
                return "Card destination selected. To enable: 1) Recipient opens Wallet > Manage Payment Methods. 2) Recipient enables payout setup. 3) Recipient adds a card payout method."
            }
            if filteredRecipientMethods.isEmpty {
                return "Card destination selected. Recipient payout setup is present, but no eligible card payout method is available yet."
            }
            return "Card destination selected. Choose the recipient card payout method below to continue."
        case .bank:
            if recipientUserId.trimmedNonEmpty == nil {
                return "Bank destination selected. Choose an app user recipient first."
            }
            if !recipientHasPayoutAccount {
                return "Bank destination selected. To enable: 1) Recipient opens Wallet > Manage Payment Methods. 2) Recipient enables payout setup. 3) Recipient adds a bank payout method."
            }
            if filteredRecipientMethods.isEmpty {
                return "Bank destination selected. Recipient payout setup is present, but no eligible bank payout method is available yet."
            }
            return "Bank destination selected. Choose the recipient bank payout method below to continue."
        case .beneficiary:
            return "Use saved recipients for mobile money routing."
        }
    }

    var appUserRecipientDirectoryUsers: [DirectoryUserRecord] {
        var byUid: [String: DirectoryUserRecord] = [:]
        for user in savedDirectoryUsers where !user.uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && user.uid != currentUserId {
            byUid[user.uid] = user
        }
        for user in directoryUsers where !user.uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && user.uid != currentUserId {
            byUid[user.uid] = user
        }
        for opt in appUserRecipients {
            guard byUid[opt.uid] == nil else { continue }
            byUid[opt.uid] = DirectoryUserRecord(
                id: opt.uid,
                uid: opt.uid,
                name: opt.name,
                email: "",
                username: "",
                phoneNumber: opt.phoneNumber ?? "",
                profileImageUrl: nil
            )
        }
        return byUid.values.sorted { lhs, rhs in
            let lname = lhs.name.lowercased()
            let rname = rhs.name.lowercased()
            if lname != rname { return lname < rname }
            return lhs.email.lowercased() < rhs.email.lowercased()
        }
    }

    var selectedAppUserName: String {
        guard let user = selectedDirectoryUser else { return "Select app user recipient" }
        return user.name
    }

    var selectedAppUserSubtitle: String {
        guard let user = selectedDirectoryUser else { return "Search by name, phone, or email" }
        let phone = user.phoneNumber.trimmedNonEmpty ?? "No phone"
        let email = user.email.trimmedNonEmpty ?? "No email"
        return "\(phone) • \(email)"
    }

    var filteredAppUserSearchResults: [DirectoryUserRecord] {
        let query = appUserSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = appUserRecipientDirectoryUsers.filter { $0.uid != currentUserId }
        guard query.count >= 2 else { return [] }

        return base.filter { user in
            user.name.lowercased().contains(query)
                || user.phoneNumber.lowercased().contains(query)
                || user.email.lowercased().contains(query)
        }
    }

    var sortedBeneficiariesByRecency: [BeneficiaryRecord] {
        beneficiaries.sorted { lhs, rhs in
            let l = lastTransferDate(for: lhs) ?? .distantPast
            let r = lastTransferDate(for: rhs) ?? .distantPast
            if l != r { return l > r }
            let lname = (lhs.name ?? "").lowercased()
            let rname = (rhs.name ?? "").lowercased()
            return lname < rname
        }
    }

    var filteredRecipientMethods: [PaymentMethodRecord] {
        switch destinationType {
        case .card:
            return eligibleCardRecipientMethods
        case .bank:
            return eligibleBankRecipientMethods
        default:
            return []
        }
    }

    var canSelectCardDestination: Bool {
        recipientHasPayoutAccount && !eligibleCardRecipientMethods.isEmpty
    }

    var canSelectBankDestination: Bool {
        recipientHasPayoutAccount && !eligibleBankRecipientMethods.isEmpty
    }

    var targetCountryDisplay: String {
        if destinationType == .beneficiary {
            return resolvedTargetCountryName() ?? "Recipient country"
        }
        return recipientAutoCountry ?? "United States"
    }

    var targetCurrencyDisplay: String {
        resolvedTargetCurrencyCode()
    }

    var recipientRoutingPreview: String? {
        guard destinationType == .beneficiary else { return nil }
        guard let recipient = selectedRecipient else { return nil }
        let country = resolvedTargetCountryName() ?? "Unknown country"
        let phone = recipient.phone?.trimmedNonEmpty ?? recipient.accountLast4?.trimmedNonEmpty ?? "N/A"
        return "\(country) • \(phone)"
    }

    var fundingOptions: [WalletFundingOption] {
        var options: [WalletFundingOption] = [
            WalletFundingOption(
                id: Self.walletFundingId,
                title: "Wallet Balance",
                subtitle: "Default funding source"
            )
        ]

        guard destinationType == .beneficiary else {
            return options
        }

        let methods = fundingMethods.filter { method in
            let methodId = recipientMethodIdentifier(method)
            return !methodId.isEmpty && fundingKind(for: method) != .other
        }
        options.append(contentsOf: methods.map { method in
            WalletFundingOption(
                id: recipientMethodIdentifier(method),
                title: fundingMethodTitle(method),
                subtitle: fundingMethodSubtitle(method)
            )
        })
        return options
    }

    var fundingPickerOptions: [WalletFundingOption] {
        var options: [WalletFundingOption] = [
            WalletFundingOption(
                id: Self.walletFundingId,
                title: "Wallet Balance",
                subtitle: "Default funding source"
            )
        ]

        let externalOptions: [WalletFundingOption] = fundingMethods.compactMap { method in
            let methodId = recipientMethodIdentifier(method)
            guard !methodId.isEmpty else { return nil }
            guard fundingKind(for: method) != .other else { return nil }

            let title = fundingMethodTitle(method)
            let subtitle = fundingMethodSubtitle(method)

            if destinationType != .beneficiary {
                return WalletFundingOption(
                    id: methodId,
                    title: title,
                    subtitle: subtitle,
                    isSelectable: false,
                    unavailableReason: "External funding is only available for mobile money recipients."
                )
            }

            let reason = ineligibleFundingReasonForMobileTransfer(method)
            return WalletFundingOption(
                id: methodId,
                title: title,
                subtitle: subtitle,
                isSelectable: true,
                unavailableReason: reason
            )
        }

        let sortedExternal = externalOptions.sorted {
            let left = $0.title.lowercased()
            let right = $1.title.lowercased()
            if left != right { return left < right }
            return $0.subtitle.lowercased() < $1.subtitle.lowercased()
        }

        options.append(contentsOf: sortedExternal)
        return options
    }

    var selectedFundingOption: WalletFundingOption {
        fundingOptions.first(where: { $0.id == selectedFundingMethodId }) ?? fundingOptions.first!
    }

    var fundingSelectionHint: String {
        if destinationType != .beneficiary {
            return "App user transfers use wallet funding only. Debit/credit/bank funding is available only for Mobile Money recipients."
        }
        if fundingOptions.count <= 1 {
            return "External funding methods are not available yet. Add a card or bank method in Payment Methods."
        }
        if selectedFundingMethodId == Self.walletFundingId {
            return "Wallet funding is active."
        }
        return "External funding is selected for this mobile money transfer."
    }

    var fundingSetupAssistMessage: String? {
        if destinationType != .beneficiary {
            return nil
        }

        let cardMethods = fundingMethods.filter { fundingKind(for: $0) == .card }
        guard !cardMethods.isEmpty else { return nil }
        guard !cardMethods.contains(where: isChargeReadyCardFundingMethod) else { return nil }

        if cardMethods.contains(where: { $0.requiresRelinkForCharges == true }) {
            return "Your saved card needs re-linking before it can fund transfers."
        }
        return "Your saved card is not charge-ready yet. Complete card setup in Payment Methods."
    }

    var fundingValidationError: String? {
        if destinationType != .beneficiary && selectedFundingMethodId != Self.walletFundingId {
            return "External funding is only supported for mobile money recipients."
        }

        if destinationType == .beneficiary,
           selectedFundingMethodId != Self.walletFundingId,
           selectedFundingMethod == nil {
            return "Selected funding method is unavailable."
        }

        return nil
    }

    var confirmationSummaryText: String {
        let amount = amountValue
        let amountText = String(format: "%.2f", amount)
        let source = selectedFundingOption.title

        switch destinationType {
        case .wallet:
            return "You are about to send \(summary.currency) \(amountText) to an app user wallet using \(source). Standard transaction fees may apply."
        case .card:
            return "You are about to send \(summary.currency) \(amountText) to recipient card payout using \(source). Standard transaction fees may apply."
        case .bank:
            return "You are about to send \(summary.currency) \(amountText) to recipient bank payout using \(source). Standard transaction fees may apply."
        case .beneficiary:
            let target = quote.map { "\($0.targetCurrency) \(String(format: "%.2f", $0.recipientAmount))" } ?? "recipient currency estimate unavailable"
            let feeSummary = selectedFundingMethodId == Self.walletFundingId
                ? "Mobile money provider fees may apply."
                : "External funding and mobile money provider fees may apply."
            return "You are sending \(summary.currency) \(amountText) to a mobile money recipient. Recipient gets \(target). Funding source: \(source). \(feeSummary)"
        }
    }

    func refresh(uid: String) async {
        currentUserId = uid
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        transferSupportContext = nil
        defer { isLoading = false }

        do {
            savedDirectoryUsers = []
            directoryUsers = []
            async let summaryTask = repository.fetchSummary(uid: uid)
            async let recipientsTask = repository.fetchBeneficiaries(uid: uid)
            async let methodsTask = repository.fetchPaymentMethods(uid: uid, limit: 80)
            async let transactionsTask = repository.fetchTransactions(uid: uid, limit: 180)
            async let directoryTask = chatRepository.fetchDirectoryUsers(currentUid: uid, limit: 300)

            summary = try await summaryTask
            beneficiaries = try await recipientsTask
            fundingMethods = (try? await methodsTask) ?? []
            let transactions = (try? await transactionsTask) ?? []
            savedDirectoryUsers = (try? await directoryTask) ?? []

            initializeCountrySupportIfNeeded()
            let walletCode = summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            fromCurrency = walletCode.isEmpty ? "USD" : walletCode

            recentMobileMoneyActivity = transactions.filter(isMobileMoneyTransaction)
            recentAppUserActivity = transactions.filter(isAppUserTransaction)
            selectedRecentActivityId = recentMobileMoneyActivity.first?.id ?? ""
            selectedAppUserActivityId = recentAppUserActivity.first?.id ?? ""

            rebuildBeneficiaryRecencyMap(from: recentMobileMoneyActivity)
            rebuildAppUserRecipients(from: recentAppUserActivity, directoryUsers: savedDirectoryUsers)

            if selectedBeneficiaryId.isEmpty || selectedBeneficiary == nil {
                selectedBeneficiaryId = beneficiaries.first?.id ?? ""
            }
            syncFundingSelection()
            if supportedCountries.isEmpty == false,
               countryCurrencyMap[selectedToCountry] == nil {
                selectedToCountry = supportedCountries.first(where: { $0 == "United States" }) ?? supportedCountries.first ?? "United States"
            }
            recipientAutoCountry = nil
            toCurrency = resolvedTargetCurrencyCode()
            statusMessage = "Wallet ready. Balance \(summary.currency) \(String(format: "%.2f", summary.balance))."
            scheduleRecipientRoutingLookup()
            scheduleConversionQuoteRefresh()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func fetchQuote() async {
        await performConversionQuoteFetch()
    }

    func submit() async {
        guard !isSubmitting else { return }

        let amount = amountValue
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        if let destinationValidationError {
            errorMessage = destinationValidationError
            return
        }
        if let fundingValidationError {
            errorMessage = fundingValidationError
            return
        }
        if isWalletInsufficient {
            errorMessage = "Insufficient wallet balance."
            return
        }
        if normalizedFromCurrency != normalizedToCurrency && quote == nil {
            errorMessage = conversionError ?? "Conversion is unavailable for this destination."
            return
        }

        isSubmitting = true
        errorMessage = nil
        statusMessage = nil
        transferSupportContext = nil
        defer { isSubmitting = false }

        do {
            let result: WalletTransferSubmissionResult
            switch destinationType {
            case .wallet:
                result = try await repository.sendToAppUser(
                    recipientUserId: recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                    amount: amount,
                    currency: normalizedFromCurrency,
                    note: note
                )
            case .beneficiary:
                guard let recipient = selectedRecipient else {
                    errorMessage = "Selected recipient is unavailable."
                    return
                }
                let fundingType = transferFundingSourceType
                let fundingMethodId = selectedFundingMethodIdentifierForTransfer
                result = try await repository.sendToBeneficiary(
                    beneficiary: recipient,
                    amount: amount,
                    currency: normalizedFromCurrency,
                    note: note,
                    fundingSourceType: fundingType,
                    fundingPaymentMethodId: fundingMethodId
                )
            case .card, .bank:
                guard let selectedMethod = selectedRecipientMethod else {
                    errorMessage = "Select a recipient payout method."
                    return
                }
                result = try await repository.sendToRecipientPayout(
                    recipientUserId: recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                    paymentMethod: selectedMethod,
                    destinationType: destinationType.backendDestinationType,
                    amount: amount,
                    currency: normalizedFromCurrency,
                    note: note
                )
            }

            statusMessage = result.message
            amountText = ""
            note = ""
            quote = nil
            conversionError = nil
            if destinationType == .beneficiary {
                selectedBeneficiaryId = ""
            }
            if let refreshedSummary = try? await repository.fetchSummary(uid: currentUserId) {
                summary = refreshedSummary
            }
            if let refreshedTransactions = try? await repository.fetchTransactions(uid: currentUserId, limit: 180) {
                recentMobileMoneyActivity = refreshedTransactions.filter(isMobileMoneyTransaction)
                recentAppUserActivity = refreshedTransactions.filter(isAppUserTransaction)
                selectedRecentActivityId = recentMobileMoneyActivity.first?.id ?? ""
                selectedAppUserActivityId = recentAppUserActivity.first?.id ?? ""
                rebuildBeneficiaryRecencyMap(from: recentMobileMoneyActivity)
                rebuildAppUserRecipients(from: recentAppUserActivity, directoryUsers: directoryUsers)
            }
            scheduleConversionQuoteRefresh()
        } catch let transferError as WalletTransferError {
            switch transferError {
            case .afriexPayoutsBlocked(let backendReason, let beneficiaryVerificationId):
                let extractedPayoutRequestId = extractPayoutRequestId(from: backendReason)
                transferSupportContext = TransferSupportContext(
                    userId: currentUserId,
                    timestamp: Date(),
                    payoutRequestId: extractedPayoutRequestId,
                    beneficiaryVerificationId: beneficiaryVerificationId,
                    backendReason: backendReason
                )
                errorMessage = nil
                statusMessage = nil
            default:
                errorMessage = transferError.errorDescription ?? AppErrorMapper.message(from: transferError)
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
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
            } else {
                selectedBeneficiaryId = beneficiaries.first?.id ?? ""
            }
            destinationType = .beneficiary
            statusMessage = "\(created.name ?? "Recipient") added successfully."
            scheduleConversionQuoteRefresh()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func selectAppUser(_ user: DirectoryUserRecord) {
        recipientUserId = user.uid
        selectedAppUserRecipientId = user.uid
        appUserSearchQuery = ""
    }

    func selectAppUserRecipient(_ recipient: AppUserRecipientOption) {
        recipientUserId = recipient.uid
        selectedAppUserRecipientId = recipient.uid
        appUserSearchQuery = ""
    }

    func countryCodeLabel(_ country: String) -> String {
        countryCurrencyMap[country] ?? "USD"
    }

    func setSelectedToCountry(_ country: String) {
        guard let canonical = canonicalCountryName(from: country) else { return }
        selectedToCountry = canonical
    }

    func lastTransferDate(for beneficiary: BeneficiaryRecord) -> Date? {
        if let id = beneficiary.id?.trimmedNonEmpty,
           let byId = beneficiaryLastTransferById[id] {
            return byId
        }
        if let phone = beneficiary.phone?.trimmedNonEmpty,
           let byPhone = beneficiaryLastTransferByPhone[normalizedPhoneKey(phone)] {
            return byPhone
        }
        return nil
    }

    func clearTransferSupportContext() {
        transferSupportContext = nil
    }

    func supportContactEmailURL() -> URL? {
        guard let context = transferSupportContext else { return nil }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let timestamp = formatter.string(from: context.timestamp)

        var details: [String] = [
            "Afriex payout issue report",
            "User ID: \(context.userId.isEmpty ? "unknown" : context.userId)",
            "Timestamp: \(timestamp)"
        ]
        if let payoutRequestId = context.payoutRequestId?.trimmedNonEmpty {
            details.append("Payout Request ID: \(payoutRequestId)")
        }
        if let verificationId = context.beneficiaryVerificationId?.trimmedNonEmpty {
            details.append("Beneficiary verification doc (Firestore): \(verificationId)")
        }
        if let backendReason = context.backendReason?.trimmedNonEmpty {
            details.append("Backend reason: \(backendReason)")
        }

        let subject = "Afriex Payout Support Request"
        let body = details.joined(separator: "\n")

        guard
            let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
            let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else {
            return nil
        }

        return URL(string: "mailto:\(supportEmail)?subject=\(encodedSubject)&body=\(encodedBody)")
    }

    private func extractPayoutRequestId(from message: String?) -> String? {
        guard let message = message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else {
            return nil
        }

        let pattern = #"payout(?:\s*request)?\s*id[:=\s]+([A-Za-z0-9_-]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(message.startIndex..<message.endIndex, in: message)
        guard let match = regex.firstMatch(in: message, options: [], range: range),
              match.numberOfRanges > 1,
              let idRange = Range(match.range(at: 1), in: message) else {
            return nil
        }
        return String(message[idRange]).trimmingCharacters(in: .whitespacesAndNewlines)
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

    private var selectedDirectoryUser: DirectoryUserRecord? {
        let rid = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rid.isEmpty else { return nil }
        if let byId = appUserRecipientDirectoryUsers.first(where: { $0.uid == rid }) {
            return byId
        }
        let normalized = rid.lowercased()
        if let byCase = appUserRecipientDirectoryUsers.first(where: { $0.uid.lowercased() == normalized }) {
            return byCase
        }
        if let recent = appUserRecipients.first(where: { $0.uid == rid }) {
            return DirectoryUserRecord(
                id: recent.uid,
                uid: recent.uid,
                name: recent.name,
                email: "",
                username: "",
                phoneNumber: recent.phoneNumber ?? "",
                profileImageUrl: nil
            )
        }
        return nil
    }

    private var selectedBeneficiary: BeneficiaryRecord? {
        beneficiaries.first { $0.id == selectedBeneficiaryId }
    }

    private var selectedRecipient: BeneficiaryRecord? {
        selectedBeneficiary
    }

    private var eligibleCardRecipientMethods: [PaymentMethodRecord] {
        recipientMethods.filter { method in
            destinationForMethod(method) == .card && isMethodPayoutReady(method)
        }
    }

    private var eligibleBankRecipientMethods: [PaymentMethodRecord] {
        recipientMethods.filter { method in
            destinationForMethod(method) == .bank && isMethodPayoutReady(method)
        }
    }

    private var selectedRecipientMethod: PaymentMethodRecord? {
        filteredRecipientMethods.first { recipientMethodIdentifier($0) == selectedRecipientMethodId }
    }

    private var selectedFundingMethod: PaymentMethodRecord? {
        fundingMethods.first { recipientMethodIdentifier($0) == selectedFundingMethodId }
    }

    private var transferFundingSourceType: String {
        guard destinationType == .beneficiary else {
            return "WALLET"
        }

        if selectedFundingMethodId == Self.walletFundingId {
            return "MOBILE_MONEY"
        }
        guard let method = selectedFundingMethod else {
            return "MOBILE_MONEY"
        }

        switch fundingKind(for: method) {
        case .card:
            return "EXTERNAL_CARD"
        case .bank:
            return "EXTERNAL_BANK"
        case .mobileMoney:
            return "EXTERNAL_MOBILE_MONEY"
        case .other:
            return "MOBILE_MONEY"
        }
    }

    private var selectedFundingMethodIdentifierForTransfer: String? {
        guard selectedFundingMethodId != Self.walletFundingId else { return nil }
        return selectedFundingMethodId
    }

    private var destinationValidationError: String? {
        switch destinationType {
        case .wallet:
            return recipientUserId.trimmedNonEmpty == nil
                ? "Recipient user ID is required."
                : nil
        case .beneficiary:
            guard !selectedBeneficiaryId.isEmpty else { return "Select a recipient." }
            guard selectedRecipient != nil else { return "Selected recipient is unavailable." }
            return nil
        case .card:
            guard recipientUserId.trimmedNonEmpty != nil else {
                return "Recipient user ID is required."
            }
            guard recipientHasPayoutAccount else {
                return "Recipient has not completed payout setup."
            }
            guard canSelectCardDestination else {
                return "Recipient has no eligible card payout method."
            }
            guard selectedRecipientMethod != nil else {
                return "Select a recipient payout method."
            }
            return nil
        case .bank:
            guard recipientUserId.trimmedNonEmpty != nil else {
                return "Recipient user ID is required."
            }
            guard recipientHasPayoutAccount else {
                return "Recipient has not completed payout setup."
            }
            guard canSelectBankDestination else {
                return "Recipient has no eligible bank payout method."
            }
            guard selectedRecipientMethod != nil else {
                return "Select a recipient payout method."
            }
            return nil
        }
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
            recipientAutoCountry = nil
            scheduleConversionQuoteRefresh()
            return
        }

        isLoadingRecipientMethods = true
        defer { isLoadingRecipientMethods = false }

        do {
            async let payoutTask = repository.fetchRecipientHasPayoutAccount(recipientUserId: requestedRecipient)
            async let methodsTask = repository.fetchRecipientPaymentMethods(recipientUserId: requestedRecipient)
            async let localeTask = repository.fetchRecipientLocaleHint(recipientUserId: requestedRecipient)
            let hasPayout = try await payoutTask
            let methods = try await methodsTask
            let locale = try await localeTask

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

            let resolvedCountry =
                canonicalCountryName(from: locale.country)
                ?? inferredCountryFromPhone(locale.phone)
                ?? methods.compactMap { canonicalCountryName(from: $0.country) }.first
                ?? methods.compactMap { inferredCountryFromPhone($0.phoneNumber) }.first
            recipientAutoCountry = resolvedCountry
            scheduleConversionQuoteRefresh()
        } catch {
            guard requestedRecipient == recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return
            }
            recipientHasPayoutAccount = false
            recipientMethods = []
            selectedRecipientMethodId = ""
            recipientAutoCountry = nil
            errorMessage = AppErrorMapper.message(from: error)
            scheduleConversionQuoteRefresh()
        }
    }

    private func clearRecipientRoutingState() {
        recipientHasPayoutAccount = false
        recipientMethods = []
        selectedRecipientMethodId = ""
        isLoadingRecipientMethods = false
        recipientAutoCountry = nil
    }

    private func syncFundingSelection() {
        let options = fundingOptions
        if options.contains(where: { $0.id == selectedFundingMethodId }) {
            return
        }
        selectedFundingMethodId = options.first?.id ?? Self.walletFundingId
    }

    private func enforceWalletFundingForAppUserFlows() {
        if selectedFundingMethodId != Self.walletFundingId {
            selectedFundingMethodId = Self.walletFundingId
        }
    }

    private func rebuildAppUserRecipients(from history: [WalletTransactionRecord], directoryUsers: [DirectoryUserRecord]) {
        var latestByUid: [String: WalletTransactionRecord] = [:]
        for tx in history {
            guard let uid = tx.recipientUserId?.trimmedNonEmpty else { continue }
            let current = latestByUid[uid]
            let currentDate = current?.createdAt ?? .distantPast
            let txDate = tx.createdAt ?? .distantPast
            if txDate >= currentDate {
                latestByUid[uid] = tx
            }
        }

        var result: [AppUserRecipientOption] = []
        for (uid, tx) in latestByUid {
            let directory = directoryUsers.first(where: { $0.uid == uid })
            let name = tx.recipientName?.trimmedNonEmpty
                ?? directory?.name
                ?? uid
            let phone = directory?.phoneNumber.trimmedNonEmpty
            result.append(
                AppUserRecipientOption(
                    id: uid,
                    uid: uid,
                    name: name,
                    phoneNumber: phone,
                    lastTransferAt: tx.createdAt
                )
            )
        }

        result.sort { lhs, rhs in
            let l = lhs.lastTransferAt ?? .distantPast
            let r = rhs.lastTransferAt ?? .distantPast
            if l != r { return l > r }
            return lhs.name.lowercased() < rhs.name.lowercased()
        }

        appUserRecipients = result
    }

    private func rebuildBeneficiaryRecencyMap(from history: [WalletTransactionRecord]) {
        var byId: [String: Date] = [:]
        var byPhone: [String: Date] = [:]

        for tx in history {
            let txDate = tx.createdAt ?? .distantPast
            if let beneficiaryId = tx.beneficiaryId?.trimmedNonEmpty {
                let current = byId[beneficiaryId] ?? .distantPast
                if txDate > current { byId[beneficiaryId] = txDate }
            }
            if let phone = tx.beneficiaryPhone?.trimmedNonEmpty {
                let key = normalizedPhoneKey(phone)
                let current = byPhone[key] ?? .distantPast
                if txDate > current { byPhone[key] = txDate }
            }
        }

        beneficiaryLastTransferById = byId
        beneficiaryLastTransferByPhone = byPhone
    }

    private func isAppUserTransaction(_ transaction: WalletTransactionRecord) -> Bool {
        !isMobileMoneyTransaction(transaction)
    }

    private func isMobileMoneyTransaction(_ transaction: WalletTransactionRecord) -> Bool {
        let normalizedTitle = transaction.title.lowercased()
        let normalizedType = transaction.type.lowercased()
        let normalizedSource = (transaction.source ?? "").lowercased()
        let normalizedNote = (transaction.note ?? "").lowercased()
        return normalizedSource.contains("mobile")
            || normalizedSource.contains("beneficiary")
            || normalizedSource.contains("recipient")
            || normalizedTitle.contains("mobile money")
            || normalizedType.contains("mobile")
            || normalizedNote.contains("mobile money")
            || transaction.beneficiaryId?.trimmedNonEmpty != nil
            || transaction.beneficiaryPhone?.trimmedNonEmpty != nil
    }

    private func fundingKind(for method: PaymentMethodRecord) -> FundingKind {
        let type = (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let brand = (method.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if type.contains("CARD") || brand.contains("VISA") || brand.contains("MASTERCARD") || brand.contains("AMEX") {
            return .card
        }
        if type.contains("BANK") || type.contains("ACCOUNT") {
            return .bank
        }
        if type.contains("MOBILE") || type.contains("MOBILE_MONEY") {
            return .mobileMoney
        }
        return .other
    }

    private func normalizedVerificationStatus(_ method: PaymentMethodRecord) -> String {
        (method.verificationStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func isChargeReadyCardFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        let hasChargeMethodId =
            method.chargePaymentMethodId?.trimmedNonEmpty != nil ||
            method.stripePaymentMethodId?.trimmedNonEmpty != nil
        return hasChargeMethodId && method.requiresRelinkForCharges != true
    }

    private func isAchVerifiedBankFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        let sourceStatus = (method.chargeSourceStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return method.chargeSourceId?.trimmedNonEmpty != nil && sourceStatus == "verified"
    }

    private func isProviderVerifiedMobileMoneyFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        method.phoneOwnershipVerified == true && normalizedVerificationStatus(method) == "VERIFIED"
    }

    private func isFundingMethodEligibleForMobileTransfer(_ method: PaymentMethodRecord) -> Bool {
        let identifier = recipientMethodIdentifier(method)
        guard !identifier.isEmpty else { return false }

        switch fundingKind(for: method) {
        case .card:
            return isChargeReadyCardFundingMethod(method)
        case .bank:
            return isAchVerifiedBankFundingMethod(method)
        case .mobileMoney:
            return isProviderVerifiedMobileMoneyFundingMethod(method)
        case .other:
            return false
        }
    }

    private func ineligibleFundingReasonForMobileTransfer(_ method: PaymentMethodRecord) -> String? {
        switch fundingKind(for: method) {
        case .card:
            if isChargeReadyCardFundingMethod(method) { return nil }
            if method.requiresRelinkForCharges == true {
                return "Card needs re-linking before it can fund transfers."
            }
            return "Card is not charge-ready yet."
        case .bank:
            if isAchVerifiedBankFundingMethod(method) { return nil }
            if method.chargeSourceId?.trimmedNonEmpty == nil {
                return "Bank ACH charge source is missing. Re-link bank account."
            }
            let sourceStatus = (method.chargeSourceStatus ?? "missing").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "Bank ACH status is '\(sourceStatus)'. It must be verified."
        case .mobileMoney:
            if isProviderVerifiedMobileMoneyFundingMethod(method) { return nil }
            if method.phoneOwnershipVerified != true {
                return "Mobile money number is not ownership-verified yet."
            }
            if normalizedVerificationStatus(method) != "VERIFIED" {
                return "Mobile money is not provider-verified yet."
            }
            return "Mobile money method is not ready."
        case .other:
            return "This method type is not supported for external funding."
        }
    }

    private func fundingMethodTitle(_ method: PaymentMethodRecord) -> String {
        let base = (method.label?.trimmedNonEmpty
                    ?? method.brand?.trimmedNonEmpty
                    ?? method.bankName?.trimmedNonEmpty
                    ?? method.network?.trimmedNonEmpty
                    ?? method.type?.trimmedNonEmpty
                    ?? "Funding Method")
        return base
    }

    private func fundingMethodSubtitle(_ method: PaymentMethodRecord) -> String {
        switch fundingKind(for: method) {
        case .card:
            let tail = method.last4?.trimmedNonEmpty ?? "****"
            return "Card • ••••\(tail)"
        case .bank:
            let tail = method.last4?.trimmedNonEmpty ?? method.accountNumber?.suffix(4).description ?? "****"
            return "Bank • ••••\(tail)"
        case .mobileMoney:
            let phone = method.phoneNumber?.trimmedNonEmpty ?? "Unknown number"
            return "Mobile Money • \(phone)"
        case .other:
            return (method.type ?? "Method").uppercased()
        }
    }

    private func normalizedPhoneKey(_ value: String) -> String {
        value.filter(\.isNumber)
    }

    private func scheduleConversionQuoteRefresh() {
        conversionTask?.cancel()
        conversionError = nil
        toCurrency = resolvedTargetCurrencyCode()

        guard amountValue > 0 else {
            quote = nil
            return
        }

        conversionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            await self?.performConversionQuoteFetch()
        }
    }

    private func performConversionQuoteFetch() async {
        let amount = amountValue
        guard amount > 0 else {
            quote = nil
            conversionError = nil
            return
        }

        let from = normalizedFromCurrency
        let to = resolvedTargetCurrencyCode()
        toCurrency = to

        guard from.count >= Constants.minCurrencyLength,
              to.count >= Constants.minCurrencyLength else {
            quote = nil
            conversionError = "Destination currency is unavailable for this recipient."
            return
        }

        if from == to {
            quote = WalletQuoteRecord(
                rate: 1,
                recipientAmount: amount,
                sourceAmount: amount,
                sourceCurrency: from,
                targetCurrency: to
            )
            conversionError = nil
            return
        }

        isFetchingQuote = true
        defer { isFetchingQuote = false }

        do {
            quote = try await repository.getQuote(
                amount: amount,
                fromCurrency: from,
                toCurrency: to
            )
            conversionError = nil
        } catch {
            quote = nil
            conversionError = AppErrorMapper.message(from: error)
        }
    }

    private func resolvedTargetCountryName() -> String? {
        if destinationType == .beneficiary {
            if let beneficiaryCountry = canonicalCountryName(from: selectedBeneficiary?.country) {
                return beneficiaryCountry
            }
            return inferredCountryFromPhone(selectedBeneficiary?.phone)
        }
        return canonicalCountryName(from: recipientAutoCountry)
            ?? canonicalCountryName(from: selectedToCountry)
    }

    private func resolvedTargetCurrencyCode() -> String {
        guard let country = resolvedTargetCountryName() else {
            return normalizedFromCurrency
        }
        if let code = countryCurrencyMap[country], code.count >= Constants.minCurrencyLength {
            return code
        }
        if let profile = MobileMoneyCountryProfile.profile(for: country),
           profile.currency.count >= Constants.minCurrencyLength {
            return profile.currency
        }
        return normalizedFromCurrency
    }

    private func initializeCountrySupportIfNeeded() {
        if countryCurrencyMap.isEmpty {
            countryCurrencyMap = CountryDirectory.countryCurrencyMap
            if countryCurrencyMap["United States"] == nil {
                countryCurrencyMap["United States"] = "USD"
            }
        }
        MobileMoneyCountryProfile.mergeSupportedCurrencies(into: &countryCurrencyMap)
        supportedCountries = countryCurrencyMap.keys.sorted()
    }

    private func canonicalCountryName(from rawCountry: String?) -> String? {
        guard let raw = rawCountry?.trimmedNonEmpty else { return nil }
        if countryCurrencyMap[raw] != nil {
            return raw
        }
        if let canonical = CountryDirectory.canonicalGlobalCountry(from: raw),
           countryCurrencyMap[canonical] != nil {
            return canonical
        }
        return nil
    }

    private func inferredCountryFromPhone(_ phone: String?) -> String? {
        guard let raw = phone?.trimmedNonEmpty else { return nil }
        let digits = raw.filter(\.isNumber)
        if let inferred = MobileMoneyCountryProfile.inferCountry(fromPhoneDigits: digits) {
            return inferred
        }
        if digits.hasPrefix("1") { return "United States" }
        return nil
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

        guard destinationForMethod(method) != nil else {
            return false
        }
        guard method.externalAccountId?.trimmedNonEmpty != nil else {
            return false
        }

        if destinationForMethod(method) == .bank {
            if let achCreditEnabled = method.achCreditEnabled, achCreditEnabled == false {
                return false
            }
        }
        return true
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
