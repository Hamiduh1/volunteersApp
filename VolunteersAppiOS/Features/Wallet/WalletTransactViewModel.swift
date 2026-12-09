 import Foundation
import Combine
import FirebaseFirestore
import FirebaseFunctions

enum WalletDestinationType: String, CaseIterable, Identifiable {
    case wallet
    case card
    case bank
    case beneficiary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wallet: return "Receive Route"
        case .card: return "Linked Card"
        case .bank: return "Bank Route"
        case .beneficiary: return "Mobile Money"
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

/// The customer-facing Send Money loops are independent. A pending payout only
/// pauses the same loop, never another delivery route.
private enum WalletTransferLane: String {
    case appUser = "APP_USER"
    case mobileMoney = "MOBILE_MONEY"
    case bankAccount = "BANK_ACCOUNT"
}

struct AppUserReceiveOption: Identifiable, Hashable {
    let id: String
    let destinationType: WalletDestinationType
    let paymentMethodId: String?
    let title: String
    let routeKindLabel: String
    let isMobileMoneyRoute: Bool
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
    /// Set when Afriex fails during `createBeneficiaryVerification` pre-check (no payout doc yet).
    let beneficiaryVerificationId: String?
    let backendReason: String?
}

@MainActor
final class WalletTransactViewModel: ObservableObject {
    private enum Constants {
        static let minCurrencyLength = 3
        static let usdReferenceRateMaxAgeSeconds: TimeInterval = 600
    }

    private enum FundingKind {
        case card
        case bank
        case mobileMoney
        case other
    }

    private static let walletFundingId = "wallet_balance"
    private static var initialFundingSelectionId: String {
        WalletProductReleasePolicy.allowsStoredBalance ? walletFundingId : ""
    }
    private static let quoteTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    @Published var destinationType: WalletDestinationType = .wallet {
        didSet {
            guard !isDeferringReactiveUpdates else { return }
            applyDestinationTypeSideEffects()
        }
    }

    @Published var recipientUserId = "" {
        didSet {
            quote = nil
            conversionError = nil
            selectedAppUserRecipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
            scheduleRecipientRoutingLookup()
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var appUserSearchQuery = ""

    @Published var selectedBeneficiaryId = "" {
        didSet {
            quote = nil
            conversionError = nil
            // While the recipient browser is open, only clear the quote. The
            // heavy funding rebuild runs after dismiss so the sheet Close /
            // selection gesture cannot stall on syncFundingSelection.
            guard !isBeneficiaryPickerPresented else { return }
            scheduleBeneficiarySelectionSideEffects()
        }
    }

    @Published var selectedRecipientMethodId = "" {
        didSet {
            quote = nil
            conversionError = nil
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var selectedFundingMethodId = WalletTransactViewModel.initialFundingSelectionId {
        didSet {
            guard !isDeferringReactiveUpdates else { return }
            quote = nil
            conversionError = nil
            syncFundingSelection()
            rebuildAppUserFundingOptions()
            resyncLocalReferenceIfCurrencyChanged()
            scheduleConversionQuoteRefresh()
        }
    }

    @Published var selectedRecentActivityId = ""
    @Published var selectedBankActivityId = ""
    @Published var selectedAppUserActivityId = ""
    @Published var selectedAppUserRecipientId = ""

    @Published var amountText = "" {
        didSet {
            guard !isDeferringReactiveUpdates else { return }
            // Keep each Send Money route's draft independent. Switching from
            // Mobile Money to Bank Account must never reuse the old amount.
            amountTextByTransferLane[currentTransferLane] = amountText
            if !isApplyingLocalReferenceConversion, oldValue != amountText {
                syncLocalReferenceFromUsd()
            }
            quote = nil
            rebuildAppUserFundingOptions()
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
        didSet {
            if oldValue != toCurrency {
                quote = nil
            }
        }
    }

    @Published var selectedToCountry = CountryDirectory.defaultGlobalCountry {
        didSet {
            quote = nil
            scheduleConversionQuoteRefresh()
        }
    }

    /// Optional local-currency reference; converted (debounced) into a proposed USD principal.
    @Published var localReferenceText = "" {
        didSet {
            guard !isDeferringReactiveUpdates else { return }
            localReferenceTextByTransferLane[currentTransferLane] = localReferenceText
            scheduleLocalReferenceConversion()
        }
    }
    /// Sender-chosen local currency; nil follows profile/funding/device.
    @Published var localCurrencyOverride: String? = nil {
        didSet {
            guard oldValue != localCurrencyOverride else { return }
            resyncLocalReferenceAfterCurrencyChange()
        }
    }
    @Published private(set) var isConvertingLocalReference = false
    @Published private(set) var localReferenceError: String?
    private var localReferenceTextByTransferLane: [WalletTransferLane: String] = [:]
    private var localReferenceTask: Task<Void, Never>?
    private var isApplyingLocalReferenceConversion = false
    private var lastResolvedLocalCurrency: String?
    /// Units of each currency per 1 USD, used for informative estimates only.
    @Published private var usdReferenceRates: [String: Double] = [:]
    private var usdReferenceRateFetchedAt: [String: Date] = [:]

    @Published var note = ""

    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
    @Published private(set) var usesProviderHostedWallet = false
    @Published private(set) var providerDisplayTitle = WalletProviderKind.afriex.displayTitle
    @Published private(set) var beneficiaries: [BeneficiaryRecord] = []
    @Published private(set) var appUserRecipients: [AppUserRecipientOption] = []
    @Published private(set) var savedDirectoryUsers: [DirectoryUserRecord] = []
    @Published private(set) var directoryUsers: [DirectoryUserRecord] = []
    @Published private(set) var recipientMethods: [PaymentMethodRecord] = []
    @Published private(set) var fundingMethods: [PaymentMethodRecord] = []
    @Published private(set) var recentMobileMoneyActivity: [WalletTransactionRecord] = []
    @Published private(set) var recentBankAccountActivity: [WalletTransactionRecord] = []
    @Published private(set) var recentAppUserActivity: [WalletTransactionRecord] = []
    @Published private(set) var recipientHasPayoutAccount = false
    @Published private(set) var isLoadingRecipientMethods = false
    @Published private(set) var quote: WalletQuoteRecord?
    @Published private(set) var lastSubmittedQuote: WalletQuoteRecord?
    /// Idempotency key for the send currently being attempted. Retries of the same
    /// send (same recipient, amount and funding) must reuse it so the server returns
    /// the original transfer instead of paying out twice after a lost response.
    private var pendingTransferRequest: (fingerprint: String, id: String)?
    /// When the sender enters a local currency (e.g. UGX), this holds the entry→wallet ledger FX used to price the debit.
    @Published private(set) var amountEntryConversionQuote: WalletQuoteRecord?
    @Published var isLoading = false
    /// Send Money must not build a delivery lane until its first wallet snapshot
    /// has loaded. Entering a lane while funding methods and recipients were
    /// being replaced could leave the full-screen cover unresponsive.
    @Published private(set) var hasLoadedTransferData = false
    @Published var isFetchingQuote = false
    @Published var isSubmitting = false
    @Published var isCreatingBeneficiary = false
    @Published var isVerifyingMobileRecipient = false
    @Published var isVerifyingBankRecipient = false
    @Published var statusMessage: String? {
        didSet {
            if let statusMessage {
                let neutral = AppErrorMapper.neutralizingPartnerNames(statusMessage)
                if neutral != statusMessage { self.statusMessage = neutral }
            }
        }
    }
    @Published private(set) var lastSubmittedPayoutRequestId: String?
    @Published private(set) var activeTransferPayoutRequestId: String?
    @Published private(set) var activeTransferReceipt: WalletTransferReceiptRecord?
    @Published var errorMessage: String? {
        didSet {
            if let errorMessage {
                let neutral = AppErrorMapper.neutralizingPartnerNames(errorMessage)
                if neutral != errorMessage { self.errorMessage = neutral }
            }
        }
    }
    @Published private(set) var conversionError: String?
    @Published private(set) var isSendingReceiptDelivery = false
    @Published private(set) var receiptDeliveryMessage: String?
    @Published private(set) var receiptDeliveryIsError = false
    @Published private(set) var supportedCountries: [String] = []
    @Published private(set) var recipientAutoCountry: String?
    @Published private(set) var beneficiaryLastTransferById: [String: Date] = [:]
    @Published private(set) var beneficiaryLastTransferByPhone: [String: Date] = [:]
    @Published private(set) var transferSupportContext: TransferSupportContext?
    @Published private(set) var hostedWalletProvisioningReadiness: HostedWalletProvisioningReadiness?

    private let repository = GlobalWalletRepository()
    private let chatRepository = ChatRepository()
    private var currentUserId = ""
    private var isRefreshing = false
    private var queuedRefreshUserId: String?
    private var currentTransferLane: WalletTransferLane = .appUser
    private var amountTextByTransferLane: [WalletTransferLane: String] = [:]
    private var latestTransferTransactions: [WalletTransactionRecord] = []
    private var recipientLookupTask: Task<Void, Never>?
    private var recipientLookupGeneration = 0
    private var conversionTask: Task<Void, Never>?
    /// Quote updates are paused while the recipient browser is visible so the
    /// sheet stays responsive while its parent Send Money view changes state.
    private var isBeneficiaryPickerPresented = false
    private var isSyncingFundingSelection = false
    private var isResyncingLocalReference = false
    private var isDeferringReactiveUpdates = false
    @Published private(set) var appUserFundingOptions: [WalletFundingOption] = []
    @Published private(set) var appUserReceiveOptions: [AppUserReceiveOption] = []
    @Published var selectedAppUserReceiveOptionId = "" {
        didSet {
            guard !isDeferringReactiveUpdates else { return }
            guard !selectedAppUserReceiveOptionId.isEmpty else { return }
            applyAppUserReceiveOptionId(selectedAppUserReceiveOptionId)
        }
    }
    private var countryCurrencyMap: [String: String] = [:]
    private let supportEmail = "support@softsolutionstech.com"
    private static let minimumTransferAmount = 1.0
    private var cancellables = Set<AnyCancellable>()
    private var beneficiariesListener: ListenerRegistration?
    private var beneficiariesListenerUserId = ""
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
        beneficiariesListener?.remove()
    }

    var isProviderHostedWalletMode: Bool {
        usesProviderHostedWallet || WalletProductReleasePolicy.presentsAsPassThroughTransfers
    }

    var isDirectTransferReady: Bool {
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            // Send Money is a pass-through flow: users fund each individual
            // transfer and the payment partner delivers it. A legacy hosted-wallet
            // customer record must not lock the route picker before the normal
            // recipient and funding-method checks can run.
            return true
        }
        return usesProviderHostedWallet
    }

    /// Route tiles are tappable immediately. Pass-through Send Money does not
    /// need the Firestore snapshot before the customer can pick App User /
    /// Mobile Money / Bank — only the lane form waits for that snapshot.
    var isReadyForTransferRouteSelection: Bool {
        isDirectTransferReady
    }

    /// Core recipients + funding methods finished loading.
    /// Recent activity / directory / receipts load in the background and must not
    /// gate route entry (that made Send Money look frozen on "Preparing transfer").
    var hasTransferSnapshotReady: Bool {
        hasLoadedTransferData
    }

    /// Waits for the first Send Money snapshot when a route was tapped early.
    /// Returns false if the load failed or the wait was cancelled/timed out.
    @MainActor
    func waitForTransferSnapshotIfNeeded(timeoutSeconds: TimeInterval = 12) async -> Bool {
        if hasTransferSnapshotReady { return true }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !hasTransferSnapshotReady {
            if Task.isCancelled { return false }
            if Date() >= deadline { return hasTransferSnapshotReady }
            // A finished core refresh that never marked the snapshot ready is a
            // failed/empty load — stop waiting so the customer can retry.
            if !isRefreshing && !hasLoadedTransferData { return false }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return true
    }

    private var supportsStoredBalanceFunding: Bool {
        WalletProductReleasePolicy.allowsStoredBalance
    }

    private func applySummary(_ newSummary: WalletSummary) {
        summary = newSummary
        usesProviderHostedWallet = newSummary.isFullyActivatedHostedWallet
        providerDisplayTitle = newSummary.provider.displayTitle
        rebuildAppUserFundingOptions()
        resyncLocalReferenceIfCurrencyChanged()
    }

    private func publishFinancialStateChange() {
        WalletFinancialStateNotifications.postDidChange(uid: currentUserId)
    }

    var spendableBalance: Double {
        if let availableBalanceCents = summary.availableBalanceCents {
            return max(0, Double(availableBalanceCents) / 100.0)
        }
        let pendingDebit = Double(summary.pendingDebitCents ?? 0) / 100.0
        return max(0, summary.balance - pendingDebit)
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
        hasMinimumTransferAmount &&
            !normalizedFromCurrency.isEmpty &&
            !normalizedToCurrency.isEmpty &&
            !isFetchingQuote
    }

    var hasMinimumTransferAmount: Bool {
        if usesLocalAmountEntry {
            if let walletAmount = resolvedWalletDebitAmount {
                return walletAmount >= Self.minimumTransferAmount
            }
            return amountValue > 0
        }
        return amountValue >= Self.minimumTransferAmount
    }

    var transferMinimumMessage: String {
        if usesLocalAmountEntry {
            return "Minimum transfer: about \(walletLedgerCurrency) \(String(format: "%.2f", Self.minimumTransferAmount)) (entered in \(amountEntryCurrency)). Some delivery routes may require more."
        }
        return "Minimum transfer: \(walletLedgerCurrency) \(String(format: "%.2f", Self.minimumTransferAmount)). Some delivery routes may require more."
    }

    var canSubmit: Bool {
        transferContinueBlockingMessage == nil &&
            !isSubmitting &&
            !isFetchingQuote &&
            !isQuoteStaleForSubmission
    }

    var canStartConfirmation: Bool {
        transferContinueBlockingMessage == nil &&
            !isSubmitting &&
            !isFetchingQuote
    }

    var reviewActionTitle: String {
        amountValue > 0 ? "Review \(transferTotalDebitBreakdownLabel)" : "Review transfer"
    }

    var isQuoteStaleForSubmission: Bool {
        guard needsLiveConversionQuote else { return false }
        guard let quote = currentConversionQuote else { return true }
        if requiresRemittancePricingGuide, !quoteIncludesRemittancePricing(quote) {
            return true
        }
        return !isQuoteFresh(quote)
    }

    /// Routes to the correct send loop validation (app user vs mobile money beneficiary).
    var transferContinueBlockingMessage: String? {
        if let activeTransferBlockingMessage {
            return activeTransferBlockingMessage
        }
        return destinationType == .beneficiary ?
            mobileMoneyContinueBlockingMessage :
            appUserContinueBlockingMessage
    }

    var hasActiveTransfer: Bool {
        activeTransferPayoutRequestId?.trimmedNonEmpty != nil
    }

    /// Informational only — a prior in-flight send must not hard-block a new live transfer.
    var activeTransferBlockingMessage: String? {
        nil
    }

    var activeTransferStatusHint: String? {
        guard hasActiveTransfer else { return nil }
        return "A transfer is still in progress. You can follow it below or in Recent activity while starting another send."
    }

    /// Mobile money beneficiary send loop.
    var mobileMoneyContinueBlockingMessage: String? {
        if let activeTransferBlockingMessage {
            return activeTransferBlockingMessage
        }
        guard isDirectTransferReady else {
            return hostedWalletActivationRequiredMessage
        }
        if hasAfriexProviderBlock {
            return "This transfer needs review before you send again."
        }
        if selectedBeneficiaryId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedBeneficiary == nil {
            return currentTransferLane == .bankAccount ?
                "Select a saved bank recipient to continue." :
                "Select a saved mobile money recipient to continue."
        }
        if let beneficiary = selectedBeneficiary,
           !beneficiary.hasServerVerifiedStatus {
            if currentTransferLane == .bankAccount {
                return "This bank recipient needs verification. Review and verify the account before requesting a quote or sending money."
            }
            if beneficiary.isProviderRouteVerificationPending {
                return "This mobile money recipient is saved as pending until the provider can confirm the number. Quote and Send stay locked — tap Check again to re-check."
            }
            return "This mobile money recipient needs verification. Review and verify the number and network before requesting a quote or sending money."
        }
        if !hasMinimumTransferAmount {
            return transferMinimumMessage
        }
        if let fundingValidationError {
            return fundingValidationError
        }
        if let conversionValidationError {
            return conversionValidationError
        }
        if isTransferBlockedByInsufficientBalance {
            return fundingValidationError ?? "Insufficient available balance."
        }
        if let remittancePricingValidationError {
            return remittancePricingValidationError
        }
        return nil
    }

    /// App-user send loop (recipient user id + payout route).
    var appUserContinueBlockingMessage: String? {
        if let activeTransferBlockingMessage {
            return activeTransferBlockingMessage
        }
        guard isDirectTransferReady else {
            return hostedWalletActivationRequiredMessage
        }
        if hasAfriexProviderBlock {
            return "This transfer needs review before you send again."
        }
        if recipientUserId.trimmedNonEmpty == nil {
            return "Select a recipient to continue."
        }
        if isLoadingRecipientMethods {
            return "Loading recipient payment methods..."
        }
        if let destinationValidationError {
            return destinationValidationError
        }
        if !hasMinimumTransferAmount {
            return transferMinimumMessage
        }
        if let fundingValidationError {
            return fundingValidationError
        }
        if let conversionValidationError {
            return conversionValidationError
        }
        if isTransferBlockedByInsufficientBalance {
            return fundingValidationError ?? "Insufficient available balance."
        }
        return nil
    }

    private var isTransferBlockedByInsufficientBalance: Bool {
        guard isWalletInsufficient else { return false }
        guard selectedFundingMethodId != Self.walletFundingId else { return true }
        return selectedFundingOption.unavailableReason != nil
    }

    /// Whether the user can pick bank or mobile money to fund the transfer (not only wallet balance).
    private var supportsExternalFundingSelection: Bool {
        if isProviderHostedWalletMode {
            return true
        }
        return destinationType == .beneficiary
    }

    var hasAfriexProviderBlock: Bool {
        transferSupportContext != nil
    }

    var afriexProviderBlockMessage: String {
        if let backendReason = sanitizedAfriexProviderBlockReason(transferSupportContext?.backendReason) {
            return backendReason
        }
        return "This transfer is paused for review. Try again later or contact support if it keeps happening."
    }

    /// Secondary guidance when the backend/Afriex error looks like a provider rejection (not raw user validation).
    var afriexApiApprovalGuidance: String? {
        guard let raw = transferSupportContext?.backendReason else { return nil }
        let reason = raw.lowercased()
        if reason.isEmpty { return nil }
        // Afriex's own copy often says "complete API approval" — do not treat the substring "api approval" as our onboarding heuristic.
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
            return transferSupportContext?.beneficiaryVerificationId != nil ?
                "Pre-check failed. Contact support." :
                "Payout setup blocked this transfer. Contact support."
        }
        let looksLikeDashboardOnboarding =
            reason.contains("aoi") ||
            reason.contains("afriex dashboard") ||
            (reason.contains("pending") && reason.contains("approval") && reason.contains("afriex")) ||
            (reason.contains("not approved") && reason.contains("afriex") && !looksLikeAfriexApiAccessBanner)
        guard looksLikeDashboardOnboarding else { return nil }
        return "Account approval still pending. Contact support."
    }

    private func sanitizedAfriexProviderBlockReason(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed.lowercased()
        if normalized == "failed-precondition" || normalized == "internal" {
            return nil
        }

        return AppErrorMapper.neutralizingPartnerNames(trimmed)
    }

    var isWalletInsufficient: Bool {
        guard supportsStoredBalanceFunding else { return false }
        guard selectedFundingMethodId == Self.walletFundingId else { return false }
        return requiredCollectionAmount > spendableBalance
    }

    var requiredCollectionAmount: Double {
        resolvedTotalDebitAmount(for: activeConversionQuote)
            ?? resolvedWalletDebitAmount
            ?? amountValue
    }

    var recipientDestinationHelpText: String? {
        if isProviderHostedWalletMode, destinationType != .beneficiary {
            if recipientUserId.trimmedNonEmpty == nil {
                return "Choose an app user recipient first."
            }
            if isLoadingRecipientMethods {
                return "Loading recipient receive options..."
            }
            switch destinationType {
            case .wallet:
                if providerHostedRecipientMethods.isEmpty {
                    return "Recipient needs a verified bank account or mobile money number in Payment Methods. Business payout setup is not required for this route."
                }
                if let selectedMethod = selectedProviderHostedRecipientMethod {
                    return "Delivers to \(providerHostedRecipientMethodLabel(selectedMethod))."
                }
                return "Uses the recipient's saved route."
            case .card:
                if !canSelectCardDestination {
                    return "Cards cannot receive Send Money. Recipient needs a verified bank or mobile money route."
                }
                return "Cards cannot receive Send Money. Choose their mobile money or bank route instead."
            case .bank:
                if !canSelectBankDestination {
                    return "Recipient must link a bank account in Payment Methods."
                }
                if filteredRecipientMethods.isEmpty {
                    return "No eligible recipient bank accounts found."
                }
                return "Pays out to their linked bank account."
            case .beneficiary:
                break
            }
        }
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
        guard !query.isEmpty else { return [] }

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

    var sortedMobileMoneyBeneficiariesByRecency: [BeneficiaryRecord] {
        sortedBeneficiariesByRecency.filter { !isBankBeneficiary($0) }
    }

    var sortedBankBeneficiariesByRecency: [BeneficiaryRecord] {
        sortedBeneficiariesByRecency.filter(isBankBeneficiary)
    }

    func isBankBeneficiary(_ beneficiary: BeneficiaryRecord) -> Bool {
        let type = normalizedBeneficiaryRouteType(beneficiary.type)
        if type.contains("BANK") { return true }
        let providerChannel = normalizedBeneficiaryRouteType(beneficiary.providerChannel ?? beneficiary.afriexProviderChannel)
        if providerChannel == "BANK_ACCOUNT" || providerChannel == "SWIFT" || providerChannel == "WIRE" {
            return true
        }
        let routeHint = normalizedBeneficiaryRouteType(beneficiary.network)
        if routeHint == "BANK_ACCOUNT" || routeHint == "BANK" || routeHint == "SWIFT" || routeHint == "WIRE" {
            return true
        }
        let isExplicitMobileMoney =
            type.contains("MOBILE") ||
            type == "MOMO" ||
            providerChannel.contains("MOBILE") ||
            providerChannel == "MOMO" ||
            routeHint.contains("MOBILE") ||
            routeHint == "MOMO" ||
            beneficiary.mobileMoneyInstitutionCode?.trimmedNonEmpty != nil
        if isExplicitMobileMoney { return false }
        return beneficiary.accountNumber?.trimmedNonEmpty != nil ||
            beneficiary.bankName?.trimmedNonEmpty != nil ||
            beneficiary.institutionName?.trimmedNonEmpty != nil ||
            beneficiary.swiftBic?.trimmedNonEmpty != nil ||
            beneficiary.providerInstitutionCode?.trimmedNonEmpty != nil ||
            beneficiary.afriexInstitutionCode?.trimmedNonEmpty != nil ||
            beneficiary.institutionCode?.trimmedNonEmpty != nil
    }

    func beneficiaryAccountDisplay(_ beneficiary: BeneficiaryRecord) -> String {
        if isBankBeneficiary(beneficiary) {
            let bankName = beneficiary.bankName?.trimmedNonEmpty
                ?? beneficiary.institutionName?.trimmedNonEmpty
                ?? beneficiary.network?.trimmedNonEmpty
                ?? "Bank account"
            let last4 = beneficiary.accountLast4?.trimmedNonEmpty
                ?? beneficiary.accountNumber?.trimmedNonEmpty.map { String($0.suffix(4)) }
            if let last4, !last4.isEmpty {
                return AppErrorMapper.neutralizingPartnerNames("\(bankName) ending in \(last4)")
            }
            return AppErrorMapper.neutralizingPartnerNames(bankName)
        }
        let network = beneficiary.network?.trimmedNonEmpty ?? "Mobile money"
        if let phone = beneficiary.phone?.trimmedNonEmpty {
            return AppErrorMapper.neutralizingPartnerNames("\(network) • \(phone)")
        }
        return AppErrorMapper.neutralizingPartnerNames(network)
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

    private var allRecipientWalletRouteMethods: [PaymentMethodRecord] {
        guard isProviderHostedWalletMode else { return [] }
        return recipientMethods.filter(isProviderHostedRecipientMethodReady)
    }

    var providerHostedRecipientMethods: [PaymentMethodRecord] {
        guard isProviderHostedWalletMode, destinationType == .wallet else { return [] }
        return allRecipientWalletRouteMethods
    }

    var selectedProviderHostedRecipientMethod: PaymentMethodRecord? {
        providerHostedRecipientMethods.first { recipientMethodIdentifier($0) == selectedRecipientMethodId }
    }

    var providerHostedRecipientRouteSummary: String? {
        guard isProviderHostedWalletMode, destinationType == .wallet else { return nil }
        if let selectedMethod = selectedProviderHostedRecipientMethod {
            return providerHostedRecipientMethodLabel(selectedMethod)
        }
        if let firstMethod = providerHostedRecipientMethods.first {
            return "Best route: \(providerHostedRecipientMethodLabel(firstMethod))"
        }
        if recipientUserId.trimmedNonEmpty != nil {
            return "Recipient destination setup required"
        }
        return nil
    }

    var canSelectCardDestination: Bool {
        recipientHasPayoutAccount && !eligibleCardRecipientMethods.isEmpty
    }

    var canSelectBankDestination: Bool {
        recipientHasPayoutAccount && !eligibleBankRecipientMethods.isEmpty
    }

    /// Afriex bank / mobile-money route (hosted wallet send path).
    var canSelectHostedAfriexRouteDestination: Bool {
        guard isProviderHostedWalletMode else { return destinationType == .wallet }
        return !allRecipientWalletRouteMethods.isEmpty
    }

    var selectedAppUserReceiveOption: AppUserReceiveOption? {
        appUserReceiveOptions.first { $0.id == selectedAppUserReceiveOptionId }
    }

    var targetCountryDisplay: String {
        if isProviderHostedWalletMode, destinationType != .beneficiary {
            return resolvedTargetCountryName() ?? (destinationType == .wallet ? "Recipient route" : "Recipient payout")
        }
        if destinationType == .beneficiary {
            return resolvedTargetCountryName() ?? "Recipient country"
        }
        return "Wallet"
    }

    var targetCurrencyDisplay: String {
        resolvedTargetCurrencyCode()
    }

    /// Sender's country from profile (then funding method), never the device region or a hard-coded US fallback.
    var senderCountryDisplay: String {
        let localCurrency = senderLocalCurrency
        // Short-circuit: do not eagerly run phone/country inference for every
        // candidate on each SwiftUI pass (recipient select used to freeze here).
        let ordered: [() -> String?] = [
            {
                guard let method = self.selectedFundingMethodExact,
                      self.fundingKind(for: method) == .mobileMoney else { return nil }
                return self.remittanceCountryName(from: method.country)
            },
            { self.remittanceCountryName(from: self.summary.country) },
            { self.remittanceCountryName(from: self.hostedWalletProvisioningReadiness?.country) },
            { self.inferredCountryFromPhone(self.hostedWalletProvisioningReadiness?.phoneNumber) },
            { self.remittanceCountryName(from: self.selectedFundingMethodExact?.cardCountry) },
            { self.remittanceCountryName(from: self.selectedFundingMethodExact?.country) }
        ]
        var resolved: [String] = []
        resolved.reserveCapacity(ordered.count)
        for resolve in ordered {
            guard let country = resolve() else { continue }
            if currencyCode(forCountry: country) == localCurrency {
                return country
            }
            resolved.append(country)
        }
        if let inferred = CountryDirectory.canonicalGlobalCountry(from: localCurrency) {
            return inferred
        }
        return resolved.first ?? "Your country"
    }

    /// Local → USD → recipient only when the sender's currency differs from the USD principal.
    var showsThreeStepTransferRoute: Bool {
        showsLocalReferenceEntry
    }

    var transferRouteLocalAmountLabel: String? {
        localEquivalentBreakdownLabel
    }

    var transferRouteUsdAmountLabel: String? {
        amountValue > 0 ? youSendAmountLabel : nil
    }

    /// Do not read `@Published quote` from corridor SwiftUI getters — that
    /// re-entered AttributeGraph and crashed at `guard let quote`. Format the
    /// already-resolved quote in the view via `recipientAmountLabel(from:)`.
    var transferRouteRecipientAmountLabel: String? { nil }

    /// Safe recipient-amount label from a quote the caller already holds.
    /// Never reads the ViewModel's stored `quote` property.
    func recipientAmountLabel(from quote: WalletQuoteRecord?) -> String? {
        guard let quote else { return nil }
        guard !quote.isExpired() else { return nil }
        return recipientGetsLabel(for: quote)
    }

    /// Fee / FX / total lines derived from an already-fetched quote. Use these
    /// from SwiftUI instead of getters that re-enter `activeConversionQuote`.
    func recipientGetsLabel(forDisplayQuote quote: WalletQuoteRecord) -> String {
        recipientGetsLabel(for: quote)
    }

    func transferFxRateBreakdownLabel(forDisplayQuote quote: WalletQuoteRecord) -> String? {
        transferFxRateBreakdownLabel(using: quote)
    }

    func transferCorridorFeeBreakdown(forDisplayQuote quote: WalletQuoteRecord) -> (label: String, value: String)? {
        transferCorridorFeeBreakdown(using: quote)
    }

    func transferTotalDebitBreakdownLabel(forDisplayQuote quote: WalletQuoteRecord) -> String {
        transferTotalDebitBreakdownLabel(using: quote)
    }

    func fundingEstimateLabel(forDisplayQuote quote: WalletQuoteRecord) -> String? {
        fundingEstimateLabel(using: quote)
    }
 
    
    /// "United Kingdom (GBP) → USD → Uganda (UGX)".
    var transferCorridorRouteSummary: String {
        let recipient = "\(targetCountryDisplay) (\(targetCurrencyDisplay))"
        guard showsThreeStepTransferRoute else {
            return "\(senderCountryDisplay) (\(walletLedgerCurrency)) → \(recipient)"
        }
        return "\(senderCountryDisplay) (\(senderLocalCurrency)) → \(walletLedgerCurrency) → \(recipient)"
    }

    /// The amount field is always the USD principal; local currency is an informative reference.
    var amountEntryCurrency: String {
        walletLedgerCurrency
    }

    /// Sender's local reference currency (override, then profile, then device).
    /// It must not depend on funding-picker state, which can call back into it.
    var senderLocalCurrency: String {
        localeGateLocalCurrency
    }

    /// Profile / override currency used by the funding locale gate and the local-amount box.
    /// Looks up the selected funding method by id only (no picker fallback).
    private var localeGateLocalCurrency: String {
        if let override = canonicalIsoCurrencyCode(localCurrencyOverride) {
            return override
        }
        if let method = selectedFundingMethodExact, fundingKind(for: method) == .mobileMoney {
            if let code = canonicalIsoCurrencyCode(method.currency) {
                return code
            }
            if let country = remittanceCountryName(from: method.country),
               let code = currencyCode(forCountry: country) {
                return code
            }
        }
        if let profileCountry = remittanceCountryName(from: summary.country)
            ?? remittanceCountryName(from: hostedWalletProvisioningReadiness?.country),
           let code = currencyCode(forCountry: profileCountry) {
            return code
        }
        if let phone = hostedWalletProvisioningReadiness?.phoneNumber?.trimmedNonEmpty,
           let phoneCountry = inferredCountryFromPhone(phone),
           let code = currencyCode(forCountry: phoneCountry) {
            return code
        }
        if let method = selectedFundingMethodExact, fundingKind(for: method) != .bank {
            if let country = remittanceCountryName(from: method.cardCountry)
                ?? remittanceCountryName(from: method.country),
               let code = currencyCode(forCountry: country) {
                return code
            }
            if let code = canonicalIsoCurrencyCode(method.currency) {
                return code
            }
        }
        if let deviceCurrency = canonicalIsoCurrencyCode(
            (Locale.current as NSLocale).object(forKey: .currencyCode) as? String
        ) {
            return deviceCurrency
        }
        return walletLedgerCurrency
    }

    /// Currencies the sender can pick for the local-amount box.
    /// Keep this bounded to corridor currencies — never rebuild the full ISO
    /// catalog on every SwiftUI pass (that froze Send Money after recipient select).
    var localCurrencyOptions: [String] {
        var codes = Set(countryCurrencyMap.values.compactMap { canonicalIsoCurrencyCode($0) })
        codes.insert(walletLedgerCurrency)
        codes.insert(senderLocalCurrency)
        if let override = canonicalIsoCurrencyCode(localCurrencyOverride) {
            codes.insert(override)
        }
        return codes.sorted()
    }

    func selectLocalCurrency(_ code: String) {
        // didSet → resyncLocalReferenceAfterCurrencyChange rebuilds funding + quote.
        localCurrencyOverride = canonicalIsoCurrencyCode(code)
    }

    /// Local amount shown on review/receipt: "GBP 100.00".
    var localEquivalentBreakdownLabel: String? {
        guard showsLocalReferenceEntry,
              let text = localReferenceText.trimmedNonEmpty,
              case let value = WalletAmountParser.parse(text),
              value > 0 else { return nil }
        return "\(senderLocalCurrency) \(String(format: "%.2f", value))"
    }

    var usesLocalAmountEntry: Bool {
        amountEntryCurrency != walletLedgerCurrency
    }

    var showsLocalReferenceEntry: Bool {
        senderLocalCurrency != walletLedgerCurrency
    }

    var localReferenceHint: String? {
        if let localReferenceError { return localReferenceError }
        if isConvertingLocalReference { return "Converting…" }
        guard showsLocalReferenceEntry else { return nil }
        if let rate = usdReferenceRates[senderLocalCurrency], rate > 0 {
            return "1 \(walletLedgerCurrency) ≈ \(String(format: "%.4f", rate)) \(senderLocalCurrency). Estimate only—the \(walletLedgerCurrency) amount and live quote set the final price."
        }
        return "Enter your \(senderLocalCurrency) amount and we'll convert it to \(walletLedgerCurrency)."
    }

    /// Funding-specific estimate: card statement total, US ACH local equivalent, or MM exact collection.
    var fundingEstimateLabel: String? {
        guard let quote = activeConversionQuote else { return nil }
        return fundingEstimateLabel(using: quote)
    }

    private func fundingEstimateLabel(using quote: WalletQuoteRecord) -> String? {
        guard let method = selectedFundingMethodExact else { return nil }
        let totalDebitUsd = resolvedTotalDebitAmount(for: quote) ?? quote.sourceAmount
        switch fundingKind(for: method) {
        case .mobileMoney:
            guard let amount = quote.fundingCollectionAmount,
                  let currency = quote.fundingCollectionCurrency?.trimmedNonEmpty?.uppercased()
                    ?? canonicalIsoCurrencyCode(method.currency) else { return nil }
            return "Mobile money will collect exactly \(currency) \(String(format: "%.2f", amount))."
        case .card:
            let currency = cardBillingCurrency(for: method)
            guard currency != walletLedgerCurrency, let rate = usdReferenceRates[currency] else { return nil }
            return "Estimated card statement: ≈ \(currency) \(String(format: "%.2f", totalDebitUsd * rate)). Your card issuer sets the final rate."
        case .bank:
            let currency = localeGateLocalCurrency
            guard currency != walletLedgerCurrency, let rate = usdReferenceRates[currency] else {
                return "Your US bank is debited \(walletLedgerCurrency) \(String(format: "%.2f", totalDebitUsd)) by ACH."
            }
            return "Your US bank is debited \(walletLedgerCurrency) \(String(format: "%.2f", totalDebitUsd)) by ACH (≈ \(currency) \(String(format: "%.2f", totalDebitUsd * rate)))."
        case .other:
            return nil
        }
    }

    private func cardBillingCurrency(for method: PaymentMethodRecord) -> String {
        if let code = canonicalIsoCurrencyCode(method.currency) { return code }
        if let country = remittanceCountryName(from: method.cardCountry) ?? remittanceCountryName(from: method.country),
           let code = currencyCode(forCountry: country) {
            return code
        }
        return walletLedgerCurrency
    }

    private func refreshFundingEstimateRateIfNeeded() {
        guard let method = selectedFundingMethod else { return }
        let currency: String
        switch fundingKind(for: method) {
        case .card: currency = cardBillingCurrency(for: method)
        case .bank: currency = senderLocalCurrency
        case .mobileMoney, .other: return
        }
        guard currency != walletLedgerCurrency, freshUsdReferenceRate(for: currency) == nil else { return }
        Task { [weak self] in
            _ = await self?.fetchUsdReferenceRate(for: currency)
        }
    }

    private func freshUsdReferenceRate(for currency: String) -> Double? {
        guard let rate = usdReferenceRates[currency], rate > 0,
              let fetchedAt = usdReferenceRateFetchedAt[currency],
              Date().timeIntervalSince(fetchedAt) < Constants.usdReferenceRateMaxAgeSeconds else {
            return nil
        }
        return rate
    }

    /// Mirrors a hand-edited USD principal back into the local box using the live rate.
    private func syncLocalReferenceFromUsd() {
        localReferenceTask?.cancel()
        isConvertingLocalReference = false
        localReferenceError = nil
        let localCurrency = senderLocalCurrency
        let ledger = walletLedgerCurrency
        let usdAmount = amountValue
        guard localCurrency != ledger, usdAmount > 0 else {
            setLocalReferenceSilently("")
            return
        }
        if let rate = freshUsdReferenceRate(for: localCurrency) {
            setLocalReferenceSilently(String(format: "%.2f", usdAmount * rate))
            return
        }
        localReferenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled else { return }
            guard let rate = await self.fetchUsdReferenceRate(for: localCurrency),
                  !Task.isCancelled,
                  self.senderLocalCurrency == localCurrency,
                  abs(self.amountValue - usdAmount) <= 0.000_001 else { return }
            self.setLocalReferenceSilently(String(format: "%.2f", usdAmount * rate))
        }
    }

    /// Units of `currency` per 1 USD, cached.
    private func fetchUsdReferenceRate(for currency: String) async -> Double? {
        if let cached = freshUsdReferenceRate(for: currency) { return cached }
        guard let rate = try? await repository.getReferenceFxRate(
            fromCurrency: walletLedgerCurrency,
            toCurrency: currency
        ), rate > 0 else { return nil }
        usdReferenceRates[currency] = rate
        usdReferenceRateFetchedAt[currency] = Date()
        return rate
    }

    private func setLocalReferenceSilently(_ text: String) {
        let wasDeferring = isDeferringReactiveUpdates
        isDeferringReactiveUpdates = true
        localReferenceText = text
        isDeferringReactiveUpdates = wasDeferring
        localReferenceTextByTransferLane[currentTransferLane] = text
    }

    private func resyncLocalReferenceIfCurrencyChanged() {
        let current = senderLocalCurrency
        guard current != lastResolvedLocalCurrency else { return }
        lastResolvedLocalCurrency = current
        resyncLocalReferenceAfterCurrencyChange()
    }

    private func resyncLocalReferenceAfterCurrencyChange() {
        guard !isResyncingLocalReference else { return }
        isResyncingLocalReference = true
        defer { isResyncingLocalReference = false }

        lastResolvedLocalCurrency = localeGateLocalCurrency
        if amountValue > 0 {
            syncLocalReferenceFromUsd()
        } else {
            setLocalReferenceSilently("")
        }
        // Local currency drives the sender-locale funding gate; rebuild so a
        // cleared override (View sets nil directly) cannot leave a stale picker.
        rebuildAppUserFundingOptions()
        syncFundingSelection()
        scheduleConversionQuoteRefresh()
        if showsLocalReferenceEntry {
            Task { [weak self] in
                guard let self else { return }
                _ = await self.fetchUsdReferenceRate(for: self.localeGateLocalCurrency)
            }
        }
    }

    private func scheduleLocalReferenceConversion() {
        localReferenceTask?.cancel()
        localReferenceError = nil
        let localCurrency = senderLocalCurrency
        let ledger = walletLedgerCurrency
        let raw = localReferenceText
        guard localCurrency != ledger,
              case let localAmount = WalletAmountParser.parse(raw),
              localAmount > 0 else {
            isConvertingLocalReference = false
            if localCurrency != ledger, raw.trimmedNonEmpty == nil, !amountText.isEmpty {
                isApplyingLocalReferenceConversion = true
                amountText = ""
                isApplyingLocalReferenceConversion = false
            }
            return
        }
        isConvertingLocalReference = true
        localReferenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled else { return }
            defer { self.isConvertingLocalReference = false }
            guard let rate = await self.fetchUsdReferenceRate(for: localCurrency) else {
                guard !Task.isCancelled, self.localReferenceText == raw else { return }
                self.localReferenceError = "Couldn't convert \(localCurrency) right now. Enter the \(ledger) amount directly."
                return
            }
            guard !Task.isCancelled,
                  self.localReferenceText == raw,
                  self.senderLocalCurrency == localCurrency else { return }
            self.isApplyingLocalReferenceConversion = true
            self.amountText = String(format: "%.2f", localAmount / rate)
            self.isApplyingLocalReferenceConversion = false
        }
    }

    var amountEntryCurrencyPrefix: String {
        amountEntryCurrency == "USD" ? "$" : amountEntryCurrency
    }

    var amountEntryWalletEquivalentLabel: String? {
        guard usesLocalAmountEntry,
              amountValue > 0,
              let walletAmount = resolvedWalletDebitAmount else {
            return nil
        }
        return "≈ \(walletLedgerCurrency) \(String(format: "%.2f", walletAmount))"
    }

    var youSendAmountLabel: String {
        guard amountValue > 0 else { return "—" }
        return "\(amountEntryCurrency) \(String(format: "%.2f", amountValue))"
    }

    /// Expired quotes never surface their old amounts; the sender must refresh first.
    var activeConversionQuote: WalletQuoteRecord? {
        guard let quote = currentConversionQuote, isQuoteFresh(quote) else { return nil }
        return quote
    }

    var isDisplayedQuoteExpired: Bool {
        guard let quote = currentConversionQuote else { return false }
        return !isQuoteFresh(quote)
    }

    func refreshExpiredQuote() {
        quote = nil
        conversionError = nil
        scheduleConversionQuoteRefresh()
    }

    func setBeneficiaryPickerPresented(_ isPresented: Bool) {
        guard isBeneficiaryPickerPresented != isPresented else { return }
        isBeneficiaryPickerPresented = isPresented

        if isPresented {
            conversionTask?.cancel()
            return
        }

        // Selection may have changed while the sheet was open; apply funding +
        // quote refresh only after dismiss so the main thread stays responsive.
        scheduleBeneficiarySelectionSideEffects()
    }

    private func scheduleBeneficiarySelectionSideEffects() {
        let selectedId = selectedBeneficiaryId
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            guard self.selectedBeneficiaryId == selectedId else { return }
            guard !self.isBeneficiaryPickerPresented else { return }
            if self.destinationType == .beneficiary {
                // Rebuild the cached funding list for the new delivery rail first,
                // then sync selection against that cache (never against a live
                // fundingPickerOptions scan on the tap gesture).
                self.rebuildAppUserFundingOptions()
                self.syncFundingSelection()
            }
            self.scheduleConversionQuoteRefresh()
        }
    }

    var recipientRoutingPreview: String? {
        if isProviderHostedWalletMode, destinationType != .beneficiary {
            switch destinationType {
            case .wallet:
                return providerHostedRecipientRouteSummary
            case .card, .bank:
                if let method = selectedRecipientMethod {
                    let kind = destinationType == .card ? "Card" : "Bank"
                    return "\(kind) payout • \(fundingMethodTitle(method))"
                }
                return destinationType == .card ? "Recipient card payout" : "Recipient bank payout"
            case .beneficiary:
                break
            }
        }
        guard destinationType == .beneficiary else { return nil }
        guard let recipient = selectedRecipient else { return nil }
        let country = resolvedTargetCountryName() ?? "Unknown country"
        return "\(country) • \(beneficiaryAccountDisplay(recipient))"
    }

    var providerHostedFundingTitle: String {
        !WalletProductReleasePolicy.allowsStoredBalance ? "Saved funding methods" : "Available balance"
    }

    var appUserReceiveMethodTitle: String {
        if let option = selectedAppUserReceiveOption {
            return "\(option.routeKindLabel) via \(option.title)"
        }
        return {
            switch destinationType {
            case .wallet: return "Receive route"
            case .card: return "Linked card"
            case .bank: return "Bank route"
            case .beneficiary: return "—"
            }
        }()
    }

    var appUserReceivePickerInstructions: String {
        if transferFundingSourceType == "EXTERNAL_MOBILE_MONEY" {
            return "Mobile money funding is selected. Delivery is limited to this member's verified mobile money route."
        }
        return "Choose this member's verified delivery route."
    }

    var appUserRecipientReceiveSetupInstructions: String {
        if isProviderHostedWalletMode {
            return "Ask them to open Payment Methods and save a verified receiving route, such as mobile money or a bank account (local or SWIFT). Mobile money funding delivers only to mobile money; cards and verified US ACH can deliver to any verified route. Cards cannot receive Send Money. App-user transfers go to that saved route—nothing is stored as a member balance."
        }
        return "Ask them to open Payment Methods and save a verified receiving route, such as mobile money or a bank account (local or SWIFT). Cards cannot receive Send Money."
    }

    var isAppUserReceiveSelectionValid: Bool {
        guard isProviderHostedWalletMode, destinationType != .beneficiary else { return false }
        guard recipientUserId.trimmedNonEmpty != nil, !isLoadingRecipientMethods else { return false }
        guard let option = selectedAppUserReceiveOption else { return false }
        guard isAppUserReceiveOptionEnabled(option) else { return false }
        let methodId = (option.paymentMethodId ?? selectedRecipientMethodId).trimmedNonEmpty
        guard let methodId, !methodId.isEmpty else { return false }
        switch option.destinationType {
        case .wallet:
            return allRecipientWalletRouteMethods.contains { recipientMethodIdentifier($0) == methodId }
        case .card:
            // Cards cannot receive Afriex Send Money.
            return false
        case .bank:
            return eligibleBankRecipientMethods.contains { recipientMethodIdentifier($0) == methodId }
        case .beneficiary:
            return false
        }
    }

    /// Optional footnote under the step 2 picker (not the old wallet error banner).
    var appUserReceiveDestinationHint: String? {
        guard isProviderHostedWalletMode, destinationType != .beneficiary else { return nil }
        guard recipientUserId.trimmedNonEmpty != nil, !isLoadingRecipientMethods else { return nil }
        guard !appUserReceiveOptions.isEmpty else { return nil }
        switch destinationType {
        case .wallet:
            return "Money goes to the member's saved mobile money, local bank, or SWIFT payout route. The app does not hold funds in a member wallet balance."
        case .card:
            return "Cards cannot receive Send Money. Deliver to their mobile money, local bank, or SWIFT route."
        case .bank:
            return "Delivers to their linked bank account after payout setup is complete."
        case .beneficiary:
            return nil
        }
    }

    func prepareTransferReceiptDraft(
        lane: WalletTransferReceiptLane,
        user: AppSessionUser,
        from lockedQuote: WalletQuoteRecord? = nil
    ) -> WalletTransferReceiptRecord {
        let pricingQuote = lockedQuote ?? activeConversionQuote
        let now = Date()
        let recipientName: String = {
            switch lane {
            case .appUser:
                return selectedAppUserName
            case .mobileMoney, .bankAccount:
                return selectedRecipient?.name?.trimmedNonEmpty ?? "Recipient"
            }
        }()
        let recipientDetail: String? = {
            switch lane {
            case .appUser:
                return appUserReceiveRouteDetailSummary
            case .mobileMoney, .bankAccount:
                guard let selectedRecipient else { return nil }
                if isBankBeneficiary(selectedRecipient) {
                    return beneficiaryAccountDisplay(selectedRecipient)
                }
                return selectedRecipient.phone?.trimmedNonEmpty
                    ?? selectedRecipient.accountLast4?.trimmedNonEmpty
            }
        }()
        let recipientCountry: String? = {
            switch lane {
            case .appUser:
                return CountryDirectory.countryDisplayLabel(forCountryName: resolvedTargetCountryName())
            case .mobileMoney, .bankAccount:
                return CountryDirectory.countryDisplayLabel(forCountryName: selectedRecipient?.country)
            }
        }()
        let deliveryMethod: String = {
            switch lane {
            case .appUser:
                return selectedAppUserReceiveOption?.routeKindLabel ?? "Member transfer"
            case .mobileMoney:
                return "Mobile money"
            case .bankAccount:
                return "Bank deposit"
            }
        }()
        let deliveryRoute: String? = {
            switch lane {
            case .appUser:
                return appUserReceiveMethodTitle
            case .mobileMoney, .bankAccount:
                guard let selectedRecipient else { return nil }
                return isBankBeneficiary(selectedRecipient)
                    ? beneficiaryAccountDisplay(selectedRecipient)
                    : selectedRecipient.network?.trimmedNonEmpty
            }
        }()
        let recipientGets = pricingQuote.map {
            "\($0.targetCurrency) \(String(format: "%.2f", $0.recipientAmount))"
        }
        let resolvedTotalDebit = resolvedTotalDebitAmount(for: pricingQuote)
        let resolvedTotalDebitCurrency = pricingQuote?.totalDebitCurrency?.trimmedNonEmpty ?? walletLedgerCurrency
        let receiptAmount = pricingQuote?.sourceAmount ?? resolvedWalletDebitAmount ?? amountValue
        let receiptCurrency = pricingQuote?.sourceCurrency.trimmedNonEmpty ?? walletLedgerCurrency
        return WalletTransferReceiptRecord(
            id: UUID().uuidString,
            payoutRequestId: nil,
            lane: lane,
            progressState: .pending,
            amount: receiptAmount,
            currency: receiptCurrency,
            transferFeeAmount: pricingQuote?.corridorFeeAmount,
            transferFeeCurrency: pricingQuote?.corridorFeeCurrency,
            totalDebitAmount: resolvedTotalDebit,
            totalDebitCurrency: resolvedTotalDebitCurrency,
            localAmount: pricingQuote?.recipientAmount,
            localCurrency: pricingQuote?.targetCurrency,
            recipientName: recipientName,
            recipientDetail: recipientDetail,
            recipientCountry: recipientCountry,
            deliveryMethod: deliveryMethod,
            deliveryRoute: deliveryRoute,
            fundingMethod: selectedFundingOption.title,
            recipientGets: recipientGets,
            customerName: nil,
            customerEmail: user.email,
            customerPhone: nil,
            reference: nil,
            providerReference: nil,
            status: "PENDING_PROVIDER",
            providerStatus: "PENDING",
            statusMessage: "Transfer is being prepared.",
            createdAt: now,
            updatedAt: nil
        )
    }

    func finalizeSubmittedTransferReceipt(
        lane: WalletTransferReceiptLane,
        user: AppSessionUser,
        reviewedDraft: WalletTransferReceiptRecord? = nil
    ) async -> WalletTransferReceiptRecord? {
        if errorMessage != nil, lastSubmittedPayoutRequestId?.trimmedNonEmpty == nil {
            return nil
        }
        let draft = reviewedDraft ?? prepareTransferReceiptDraft(lane: lane, user: user, from: lastSubmittedQuote)
        return await finalizeTransferReceipt(from: draft)
    }

    func finalizeTransferReceipt(
        from draft: WalletTransferReceiptRecord
    ) async -> WalletTransferReceiptRecord? {
        if let payoutRequestId = lastSubmittedPayoutRequestId?.trimmedNonEmpty {
            do {
                let receipt = try await repository.fetchTransferReceipt(
                    payoutRequestId: payoutRequestId,
                    draft: draft
                )
                applyActiveTransferReceipt(receipt)
                return receipt
            } catch {
                let receipt = WalletTransferReceiptRecord(
                    id: draft.id,
                    payoutRequestId: payoutRequestId,
                    lane: draft.lane,
                    progressState: .pending,
                    amount: draft.amount,
                    currency: draft.currency,
                    transferFeeAmount: draft.transferFeeAmount,
                    transferFeeCurrency: draft.transferFeeCurrency,
                    totalDebitAmount: draft.totalDebitAmount,
                    totalDebitCurrency: draft.totalDebitCurrency,
                    localAmount: draft.localAmount,
                    localCurrency: draft.localCurrency,
                    recipientName: draft.recipientName,
                    recipientDetail: draft.recipientDetail,
                    recipientCountry: draft.recipientCountry,
                    deliveryMethod: draft.deliveryMethod,
                    deliveryRoute: draft.deliveryRoute,
                    fundingMethod: draft.fundingMethod,
                    recipientGets: draft.recipientGets,
                    customerName: draft.customerName,
                    customerEmail: draft.customerEmail,
                    customerPhone: draft.customerPhone,
                    reference: payoutRequestId,
                    providerReference: nil,
                    status: "PENDING_PROVIDER",
                    providerStatus: "PENDING",
                    statusMessage: statusMessage?.trimmedNonEmpty ?? "Transfer is processing.",
                    createdAt: draft.createdAt,
                    updatedAt: Date()
                )
                applyActiveTransferReceipt(receipt)
                return receipt
            }
        }

        let failureMessage = currentReceiptFailureMessage
        if let failureMessage {
            errorMessage = nil
            return WalletTransferReceiptRecord(
                id: draft.id,
                payoutRequestId: transferSupportContext?.payoutRequestId,
                lane: draft.lane,
                progressState: .failed,
                amount: draft.amount,
                currency: draft.currency,
                transferFeeAmount: draft.transferFeeAmount,
                transferFeeCurrency: draft.transferFeeCurrency,
                totalDebitAmount: draft.totalDebitAmount,
                totalDebitCurrency: draft.totalDebitCurrency,
                localAmount: draft.localAmount,
                localCurrency: draft.localCurrency,
                recipientName: draft.recipientName,
                recipientDetail: draft.recipientDetail,
                recipientCountry: draft.recipientCountry,
                deliveryMethod: draft.deliveryMethod,
                deliveryRoute: draft.deliveryRoute,
                fundingMethod: draft.fundingMethod,
                recipientGets: draft.recipientGets,
                customerName: draft.customerName,
                customerEmail: draft.customerEmail,
                customerPhone: draft.customerPhone,
                reference: transferSupportContext?.payoutRequestId,
                providerReference: transferSupportContext?.beneficiaryVerificationId,
                status: "FAILED",
                providerStatus: "FAILED",
                statusMessage: failureMessage,
                createdAt: draft.createdAt,
                updatedAt: Date()
            )
        }

        guard let successMessage = statusMessage?.trimmedNonEmpty else {
            return nil
        }
        return WalletTransferReceiptRecord(
            id: draft.id,
            payoutRequestId: nil,
            lane: draft.lane,
            progressState: .pending,
            amount: draft.amount,
            currency: draft.currency,
            transferFeeAmount: draft.transferFeeAmount,
            transferFeeCurrency: draft.transferFeeCurrency,
            totalDebitAmount: draft.totalDebitAmount,
            totalDebitCurrency: draft.totalDebitCurrency,
            localAmount: draft.localAmount,
            localCurrency: draft.localCurrency,
            recipientName: draft.recipientName,
            recipientDetail: draft.recipientDetail,
            recipientCountry: draft.recipientCountry,
            deliveryMethod: draft.deliveryMethod,
            deliveryRoute: draft.deliveryRoute,
            fundingMethod: draft.fundingMethod,
            recipientGets: draft.recipientGets,
            customerName: draft.customerName,
            customerEmail: draft.customerEmail,
            customerPhone: draft.customerPhone,
            reference: nil,
            providerReference: nil,
            status: "PENDING_PROVIDER",
            providerStatus: "PENDING",
            statusMessage: successMessage,
            createdAt: draft.createdAt,
            updatedAt: Date()
        )
    }

    func refreshTransferReceipt(_ receipt: WalletTransferReceiptRecord) async -> WalletTransferReceiptRecord {
        guard let payoutRequestId = receipt.payoutRequestId?.trimmedNonEmpty else {
            return receipt
        }
        do {
            let updated = try await repository.fetchTransferReceipt(
                payoutRequestId: payoutRequestId,
                draft: receipt
            )
            applyActiveTransferReceipt(updated)
            receiptDeliveryMessage = nil
            receiptDeliveryIsError = false

            let reachedTerminalState = updated.progressState != receipt.progressState
                && (updated.progressState == .delivered || updated.progressState == .failed)
            if reachedTerminalState {
                if let refreshedSummary = try? await repository.fetchSummary(uid: currentUserId) {
                    applySummary(refreshedSummary)
                }
                if let refreshedTransactions = try? await repository.fetchTransactions(uid: currentUserId, limit: 180) {
                    applyTransactionBuckets(refreshedTransactions)
                }
                publishFinancialStateChange()
            }
            return updated
        } catch {
            receiptDeliveryMessage = AppErrorMapper.message(from: error)
            receiptDeliveryIsError = true
            return receipt
        }
    }

    func refreshActiveTransferStatus() async {
        guard let payoutRequestId = activeTransferPayoutRequestId?.trimmedNonEmpty else { return }
        let lane = currentTransferLane

        do {
            let updated = try await repository.fetchTransferReceipt(
                payoutRequestId: payoutRequestId,
                draft: activeTransferReceipt
            )
            guard currentTransferLane == lane,
                  activeTransferPayoutRequestId == payoutRequestId else { return }
            applyActiveTransferReceipt(updated)

            if updated.progressState.isTerminal {
                if let refreshedSummary = try? await repository.fetchSummary(uid: currentUserId) {
                    applySummary(refreshedSummary)
                }
                if let refreshedTransactions = try? await repository.fetchTransactions(uid: currentUserId, limit: 180) {
                    applyTransactionBuckets(refreshedTransactions)
                }
                publishFinancialStateChange()
            }
        } catch {
            // Keep the send lock until the next successful provider-backed refresh.
        }
    }

    /// Opens progress even when the first receipt read is briefly unavailable.
    /// The receipt sheet will keep refreshing the provider-backed status.
    func activeTransferProgressReceipt() async -> WalletTransferReceiptRecord? {
        guard let payoutRequestId = activeTransferPayoutRequestId?.trimmedNonEmpty else { return nil }
        if let activeTransferReceipt {
            return activeTransferReceipt
        }

        do {
            let receipt = try await repository.fetchTransferReceipt(payoutRequestId: payoutRequestId)
            guard activeTransferPayoutRequestId == payoutRequestId else { return nil }
            applyActiveTransferReceipt(receipt)
            return receipt
        } catch {
            return pendingActiveTransferReceiptFallback(payoutRequestId: payoutRequestId)
        }
    }

    func sendTransferReceipt(
        _ receipt: WalletTransferReceiptRecord,
        channels: [String] = ["EMAIL", "SMS"]
    ) async {
        guard !isSendingReceiptDelivery else { return }
        isSendingReceiptDelivery = true
        receiptDeliveryMessage = nil
        receiptDeliveryIsError = false
        defer { isSendingReceiptDelivery = false }

        do {
            let result = try await repository.sendTransferReceipt(
                payoutRequestId: receipt.payoutRequestId,
                receipt: receipt,
                channels: channels
            )
            receiptDeliveryMessage = Self.receiptDeliveryBannerMessage(
                base: result.message,
                receipt: receipt
            )
            receiptDeliveryIsError = false
        } catch {
            receiptDeliveryMessage = AppErrorMapper.message(from: error)
            receiptDeliveryIsError = true
        }
    }

    private static func receiptDeliveryBannerMessage(
        base: String,
        receipt: WalletTransferReceiptRecord
    ) -> String {
        let name = receipt.recipientName.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = CountryDirectory.countryDisplayLabel(forCountryName: receipt.recipientCountry)
        let flag = CountryDirectory.flagEmoji(forCountryName: receipt.recipientCountry)
        var suffix = ""
        if !name.isEmpty {
            if let country, !country.isEmpty {
                suffix = " Sent to \(name) \(flag) \(country)."
            } else {
                suffix = " Sent to \(name)."
            }
        }
        let cleaned = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? suffix.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned + suffix
    }

    func updateBeneficiary(
        id: String,
        name: String,
        country: String,
        network: String,
        phone: String,
        approvedVerificationId: String? = nil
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
            let updated = try await repository.updateBeneficiary(
                uid: currentUserId,
                beneficiaryId: id,
                name: name,
                country: country,
                network: network,
                phone: phone,
                approvedVerificationId: approvedVerificationId
            )
            beneficiaries = try await repository.fetchBeneficiaries(uid: currentUserId)
            if let updatedId = updated.id, !updatedId.isEmpty {
                selectedBeneficiaryId = updatedId
            }
            let saved = beneficiaries.first(where: { $0.id == selectedBeneficiaryId }) ?? updated
            if saved.isProviderRouteVerificationPending || saved.accountRouteVerified == false {
                statusMessage = "\(saved.name ?? "Recipient") saved as pending until the provider can confirm the number. Quote and Send stay locked."
            } else {
                statusMessage = "\(saved.name ?? "Recipient") updated."
            }
            scheduleConversionQuoteRefresh()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Android parity: retry Afriex resolve for a saved MM/bank recipient in place.
    func refreshSavedBeneficiaryVerification(_ beneficiary: BeneficiaryRecord) async {
        guard !currentUserId.isEmpty else {
            errorMessage = "You must be logged in."
            return
        }
        isCreatingBeneficiary = true
        errorMessage = nil
        statusMessage = nil
        defer { isCreatingBeneficiary = false }

        do {
            let refreshed = try await repository.refreshSavedBeneficiaryVerification(
                uid: currentUserId,
                beneficiary: beneficiary
            )
            beneficiaries = try await repository.fetchBeneficiaries(uid: currentUserId)
            if let refreshedId = refreshed.id, !refreshedId.isEmpty {
                selectedBeneficiaryId = refreshedId
            }
            let latest = beneficiaries.first(where: { $0.id == refreshed.id }) ?? refreshed
            if latest.isResolveOutageCustomerConfirmed {
                statusMessage = "Recipient details confirmed. The number will be re-checked with the provider when you send."
            } else if latest.isProviderRouteVerificationPending {
                // Outside NG/GH the server may still leave a pending draft; keep Send locked.
                statusMessage = "The provider could not check this number right now. The recipient stays saved as pending. Try Confirm again later."
            } else {
                statusMessage = "\(latest.name ?? "Recipient") verified."
            }
            scheduleConversionQuoteRefresh()
        } catch {
            // Keep the pending-confirm wording intact — do not remap through the
            // hard "verification temporarily unavailable" Add-Recipient path.
            if let transferError = error as? WalletTransferError,
               let message = transferError.errorDescription?.trimmedNonEmpty {
                errorMessage = AppErrorMapper.neutralizingPartnerNames(message)
            } else {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    func updateBankBeneficiary(
        id: String,
        name: String,
        country: String,
        bankName: String,
        institutionCode: String?,
        accountNumber: String,
        recipientPhone: String? = nil,
        providerChannel: String? = nil,
        recipientEmail: String? = nil,
        recipientAddress: String? = nil,
        institutionAddress: String? = nil,
        approvedVerificationId: String? = nil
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
            let updated = try await repository.updateBankBeneficiary(
                uid: currentUserId,
                beneficiaryId: id,
                name: name,
                country: country,
                bankName: bankName,
                institutionCode: institutionCode,
                accountNumber: accountNumber,
                recipientPhone: recipientPhone,
                providerChannel: providerChannel,
                recipientEmail: recipientEmail,
                recipientAddress: recipientAddress,
                institutionAddress: institutionAddress,
                approvedVerificationId: approvedVerificationId
            )
            beneficiaries = try await repository.fetchBeneficiaries(uid: currentUserId)
            if let updatedId = updated.id, !updatedId.isEmpty {
                selectedBeneficiaryId = updatedId
            }
            statusMessage = "\(updated.name ?? "Recipient") updated."
            scheduleConversionQuoteRefresh()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    var fundingOptions: [WalletFundingOption] {
        var options: [WalletFundingOption] = []

        if supportsStoredBalanceFunding {
            let walletOption = WalletFundingOption(
                id: Self.walletFundingId,
                title: isProviderHostedWalletMode ? providerHostedFundingTitle : "Available Balance",
                subtitle: isProviderHostedWalletMode ?
                    "Use your available balance" :
                    "Default funding source"
            )
            options = [walletOption]
        }

        guard supportsExternalFundingSelection else {
            return options
        }

        let methods = isProviderHostedWalletMode
            ? eligibleSenderFundingMethods(forDelivery: true)
            : fundingMethods.filter { method in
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
        if isProviderHostedWalletMode {
            var options: [WalletFundingOption] = []
            if supportsStoredBalanceFunding {
                options.append(
                    WalletFundingOption(
                        id: Self.walletFundingId,
                        title: providerHostedFundingTitle,
                        subtitle: "Use your available balance"
                    )
                )
            }
            guard supportsExternalFundingSelection else {
                return options
            }
            var seenIds = Set(options.map(\.id))
            let externalOptions: [WalletFundingOption] = eligibleSenderFundingMethods(forDelivery: true).compactMap { method in
                let methodId = recipientMethodIdentifier(method)
                guard !methodId.isEmpty, !seenIds.contains(methodId) else { return nil }
                seenIds.insert(methodId)
                return WalletFundingOption(
                    id: methodId,
                    title: fundingMethodTitle(method),
                    subtitle: fundingMethodSubtitle(method),
                    isSelectable: true,
                    unavailableReason: nil
                )
            }
            options.append(contentsOf: externalOptions)
            if let localeMessage = fundingLocaleLockMessage, externalOptions.isEmpty {
                options.append(
                    WalletFundingOption(
                        id: "locale_locked",
                        title: "Funding locked for your country",
                        subtitle: localeMessage,
                        isSelectable: false,
                        unavailableReason: localeMessage
                    )
                )
            } else if supportsStoredBalanceFunding, isWalletInsufficient, !externalOptions.contains(where: { $0.isSelectable }) {
                options.append(
                        WalletFundingOption(
                            id: "add_money",
                            title: WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                                "Funding setup required" :
                                "Add money first",
                            subtitle: WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                                "Use saved funding methods" :
                                "Top up from Wallet home",
                            isSelectable: false,
                            unavailableReason: "Link and verify a card, bank, or mobile money method under Payment Methods before you continue."
                        )
                )
            }
            return options
        }
        var options: [WalletFundingOption] = []
        if supportsStoredBalanceFunding {
            options.append(
                WalletFundingOption(
                    id: Self.walletFundingId,
                    title: "Available Balance",
                    subtitle: "Default funding source"
                )
            )
        }

        let sortedMethods = fundingMethods.sorted(by: fundingMethodSortComparator)
        let externalOptions: [WalletFundingOption] = sortedMethods.compactMap { method in
            let methodId = recipientMethodIdentifier(method)
            guard !methodId.isEmpty else { return nil }
            guard fundingKind(for: method) != .other else { return nil }

            let title = fundingMethodTitle(method)
            let subtitle = fundingMethodSubtitle(method)

            if !supportsExternalFundingSelection {
                return WalletFundingOption(
                    id: methodId,
                    title: title,
                    subtitle: subtitle,
                    isSelectable: false,
                    unavailableReason: WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                        "Complete direct transfer setup to use card, bank, or mobile money funding." :
                        "Activate your hosted wallet to use card, bank, or mobile money funding."
                )
            }

            let reason = ineligibleFundingReasonForMobileTransfer(method)
            return WalletFundingOption(
                id: methodId,
                title: title,
                subtitle: subtitle,
                isSelectable: reason == nil,
                unavailableReason: reason
            )
        }
        options.append(contentsOf: externalOptions)
        return options
    }

    /// Cached app-user funding rows (rebuilt when methods or amount change).
    var allAppUserFundingOptions: [WalletFundingOption] {
        appUserFundingOptions
    }

    func configureForTransferLane(mobileMoney: Bool, bankAccount: Bool = false) {
        let nextLane: WalletTransferLane = mobileMoney
            ? (bankAccount ? .bankAccount : .mobileMoney)
            : .appUser
        amountTextByTransferLane[currentTransferLane] = amountText
        localReferenceTextByTransferLane[currentTransferLane] = localReferenceText
        conversionTask?.cancel()
        localReferenceTask?.cancel()
        isConvertingLocalReference = false
        localReferenceError = nil
        currentTransferLane = nextLane
        if nextLane != .appUser,
           let selected = beneficiaries.first(where: { $0.id == selectedBeneficiaryId }),
           !beneficiaryMatchesTransferLane(selected, nextLane) {
            // A recipient from the other beneficiary lane cannot be used for
            // quotes or sends in this lane.
            selectedBeneficiaryId = ""
        }
        // The visible progress card belongs to the selected Send Money loop.
        // A mobile-money payout must not pause Bank Account or App User sends.
        activeTransferPayoutRequestId = nil
        activeTransferReceipt = nil
        // Lane switches can tear down an open recipient sheet without onDismiss.
        isBeneficiaryPickerPresented = false
        isDeferringReactiveUpdates = true
        amountText = amountTextByTransferLane[nextLane] ?? ""
        localReferenceText = localReferenceTextByTransferLane[nextLane] ?? ""
        destinationType = mobileMoney ? .beneficiary : .wallet
        isDeferringReactiveUpdates = false
        applyDestinationTypeSideEffects()
        let lane = currentTransferLane
        Task { [weak self] in
            await self?.refreshActiveTransferState(
                from: self?.latestTransferTransactions ?? [],
                for: lane
            )
        }
    }

    private func applyDestinationTypeSideEffects() {
        statusMessage = nil
        quote = nil
        conversionError = nil
        errorMessage = nil

        if destinationType == .beneficiary {
            clearRecipientRoutingState()
        } else {
            enforceWalletFundingForAppUserFlows()
            scheduleRecipientRoutingLookup()
        }

        rebuildAppUserFundingOptions()
        rebuildAppUserReceiveOptions()
        syncAppUserReceiveSelection()
        syncFundingSelection()
        scheduleConversionQuoteRefresh()
    }

    func rebuildAppUserReceiveOptions() {
        guard isProviderHostedWalletMode, destinationType != .beneficiary else {
            appUserReceiveOptions = []
            return
        }
        guard recipientUserId.trimmedNonEmpty != nil else {
            appUserReceiveOptions = []
            return
        }

        var options: [AppUserReceiveOption] = []

        let walletRoutes = allRecipientWalletRouteMethods.sorted {
            providerHostedRecipientMethodLabel($0).lowercased()
                < providerHostedRecipientMethodLabel($1).lowercased()
        }
        for method in walletRoutes {
            let methodId = recipientMethodIdentifier(method)
            guard !methodId.isEmpty else { continue }
            let isMobileMoneyRoute = fundingKind(for: method) == .mobileMoney
            options.append(
                AppUserReceiveOption(
                    id: "wallet_route:\(methodId)",
                    destinationType: .wallet,
                    paymentMethodId: methodId,
                    title: providerHostedRecipientMethodLabel(method),
                    routeKindLabel: {
                        if isMobileMoneyRoute { return "Mobile money" }
                        if isSwiftBankMethod(method) { return "SWIFT payout" }
                        return "Local bank payout"
                    }(),
                    isMobileMoneyRoute: isMobileMoneyRoute
                )
            )
        }

        appUserReceiveOptions = options
    }

    private func syncAppUserReceiveSelection() {
        guard isProviderHostedWalletMode, destinationType != .beneficiary else { return }
        guard !appUserReceiveOptions.isEmpty else {
            selectedAppUserReceiveOptionId = ""
            return
        }

        if appUserReceiveOptions.contains(where: { $0.id == selectedAppUserReceiveOptionId }) {
            applyAppUserReceiveOptionId(selectedAppUserReceiveOptionId)
            return
        }

        let preferred =
            appUserReceiveOptions.first(where: { $0.destinationType == .wallet })
            ?? appUserReceiveOptions.first

        guard let preferred else { return }
        isDeferringReactiveUpdates = true
        selectedAppUserReceiveOptionId = preferred.id
        isDeferringReactiveUpdates = false
        applyAppUserReceiveOptionId(preferred.id)
    }

    private func applyAppUserReceiveOptionId(_ optionId: String) {
        guard let option = appUserReceiveOptions.first(where: { $0.id == optionId }) else { return }
        guard isAppUserReceiveOptionEnabled(option) else { return }
        isDeferringReactiveUpdates = true
        destinationType = option.destinationType
        switch option.destinationType {
        case .wallet:
            if let methodId = option.paymentMethodId?.trimmedNonEmpty,
               allRecipientWalletRouteMethods.contains(where: { recipientMethodIdentifier($0) == methodId }) {
                selectedRecipientMethodId = methodId
            } else {
                selectedRecipientMethodId =
                    allRecipientWalletRouteMethods.first.map(recipientMethodIdentifier) ?? ""
            }
        case .card:
            if let methodId = option.paymentMethodId?.trimmedNonEmpty,
               eligibleCardRecipientMethods.contains(where: { recipientMethodIdentifier($0) == methodId }) {
                selectedRecipientMethodId = methodId
            } else {
                selectedRecipientMethodId = eligibleCardRecipientMethods.first.map(recipientMethodIdentifier) ?? ""
            }
        case .bank:
            if let methodId = option.paymentMethodId?.trimmedNonEmpty,
               eligibleBankRecipientMethods.contains(where: { recipientMethodIdentifier($0) == methodId }) {
                selectedRecipientMethodId = methodId
            } else {
                selectedRecipientMethodId = eligibleBankRecipientMethods.first.map(recipientMethodIdentifier) ?? ""
            }
        case .beneficiary:
            break
        }
        isDeferringReactiveUpdates = false
        rebuildAppUserFundingOptions()
        // Mirror Android `resolveFundingForDelivery`: dropping a bank/SWIFT receive
        // route must clear mobile-money funding instead of leaving a stale selection.
        syncFundingSelection()
        scheduleConversionQuoteRefresh()
    }

    func isAppUserReceiveOptionEnabled(_ option: AppUserReceiveOption) -> Bool {
        transferFundingSourceType != "EXTERNAL_MOBILE_MONEY" || option.isMobileMoneyRoute
    }

    func appUserReceiveOptionUnavailableReason(_ option: AppUserReceiveOption) -> String? {
        guard !isAppUserReceiveOptionEnabled(option) else { return nil }
        return "Mobile money funding can deliver only to this member's verified mobile money route."
    }

    func rebuildAppUserFundingOptions() {
        guard isProviderHostedWalletMode else {
            appUserFundingOptions = fundingPickerOptions
            return
        }

        var options: [WalletFundingOption] = []
        if supportsStoredBalanceFunding {
            options.append(
                WalletFundingOption(
                    id: Self.walletFundingId,
                    title: providerHostedFundingTitle,
                    subtitle: "Use your available balance",
                    isSelectable: !isWalletInsufficient,
                    unavailableReason: isWalletInsufficient ?
                        "Insufficient balance for \(transferTotalDebitBreakdownLabel). Choose another funding method below." :
                        nil
                )
            )
        }

        // Match Android: only show verified, locale-compatible funding methods.
        // Incomplete or wrong-country methods stay hidden instead of greyed out.
        var seenIds = Set(options.map(\.id))
        for method in eligibleSenderFundingMethods(forDelivery: true) {
            let methodId = recipientMethodIdentifier(method)
            guard !methodId.isEmpty, !seenIds.contains(methodId) else { continue }
            seenIds.insert(methodId)
            options.append(
                WalletFundingOption(
                    id: methodId,
                    title: fundingMethodTitle(method),
                    subtitle: fundingMethodSubtitle(method),
                    isSelectable: true,
                    unavailableReason: nil
                )
            )
        }

        if let localeMessage = fundingLocaleLockMessage, options.filter({ $0.id != Self.walletFundingId }).isEmpty {
            options.append(
                WalletFundingOption(
                    id: "locale_locked",
                    title: "Funding locked for your country",
                    subtitle: localeMessage,
                    isSelectable: false,
                    unavailableReason: localeMessage
                )
            )
        } else if supportsStoredBalanceFunding, isWalletInsufficient, !options.contains(where: { $0.isSelectable && $0.id != Self.walletFundingId }) {
            options.append(
                WalletFundingOption(
                    id: "add_money",
                    title: WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                        "Funding setup required" :
                        "Add money first",
                    subtitle: WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                        "Use saved funding methods" :
                        "Top up from Wallet home",
                    isSelectable: false,
                    unavailableReason: "Link and verify a card, bank, or mobile money method under Payment Methods before you continue."
                )
            )
        }

        appUserFundingOptions = options
    }

    var appUserReceiveRouteDetailSummary: String? {
        guard isProviderHostedWalletMode, destinationType != .beneficiary else { return nil }
        switch destinationType {
        case .wallet:
            return providerHostedRecipientRouteSummary
        case .card, .bank:
            if let method = selectedRecipientMethod {
                return methodLabelForSummary(method)
            }
            if isLoadingRecipientMethods {
                return "Loading recipient payout methods..."
            }
            return recipientDestinationHelpText
        case .beneficiary:
            return nil
        }
    }

    private func methodLabelForSummary(_ method: PaymentMethodRecord) -> String {
        let primary = (method.bankName ?? method.brand ?? method.type ?? "Method").capitalized
        let last4 = method.last4 ?? "0000"
        return "\(primary) •••• \(last4)"
    }

    var selectedFundingOption: WalletFundingOption {
        let pickerOptions = activeFundingPickerOptions
        if let match = pickerOptions.first(where: { $0.id == selectedFundingMethodId }) {
            return match
        }
        if let match = fundingOptions.first(where: { $0.id == selectedFundingMethodId }) {
            return match
        }
        if let firstSelectable = pickerOptions.first(where: { $0.isSelectable }) ?? pickerOptions.first {
            return firstSelectable
        }
        return WalletFundingOption(
            id: Self.walletFundingId,
            title: "Funding method",
            subtitle: "Select a saved funding method"
        )
    }

    var fundingSelectionHint: String {
        if let localeMessage = fundingLocaleLockMessage {
            return localeMessage
        }
        if isProviderHostedWalletMode, destinationType != .beneficiary {
            if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
                return WalletProductReleasePolicy.transactionFundingHint
            }
            if isWalletInsufficient {
                return "Balance is low. Choose another funding method."
            }
            if containsExternalFundingOption(in: appUserFundingOptions) {
                return "You can use a charge-ready card, a verified US bank (ACH), or mobile money to fund this transfer. SWIFT cannot fund. This app does not hold funds."
            }
            return ""
        }
        if destinationType == .beneficiary, !selectedBeneficiaryIsBank {
            return "Fund this mobile money payout with a charge-ready card or verified mobile money. A verified US ACH bank can also be used where available; delivery always stays on the recipient's verified mobile money route."
        }
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            return WalletProductReleasePolicy.transactionFundingHint
        }
        if destinationType == .beneficiary, selectedFundingMethodId != Self.walletFundingId {
            return "Choose another funding method when your available balance is not enough."
        }
        // Do not call `fundingPickerOptions` here — that rebuilds the full
        // eligibility graph on every body pass and froze recipient selection.
        if destinationType == .beneficiary,
           containsMobileMoneyFundingOption(in: appUserFundingOptions) {
            return "Prefer a charge-ready card to fund mobile money payouts, or use verified mobile money / local bank."
        }
        return hostedWalletActivationRequiredMessage
    }

    var needsAddMoneyBeforeTransfer: Bool {
        supportsStoredBalanceFunding && isProviderHostedWalletMode && isWalletInsufficient
    }

    var isUsingBalanceFundingForTransfer: Bool {
        supportsStoredBalanceFunding && selectedFundingMethodId == Self.walletFundingId
    }

    var fundingSetupAssistMessage: String? {
        if isProviderHostedWalletMode {
            return nil
        }
        return "Live money movement stays on supported payout rails only."
    }

    var fundingValidationError: String? {
        if isProviderHostedWalletMode {
            guard isDirectTransferReady else {
                return hostedWalletActivationRequiredMessage
            }
            if let fresh = freshFundingEligibilityError() {
                return fresh
            }
            let pickerOptions = activeFundingPickerOptions
            if supportsStoredBalanceFunding && selectedFundingMethodId == Self.walletFundingId {
                return nil
            }
            if pickerOptions.isEmpty {
                return "Add and verify a supported funding method in Payment Methods first."
            }
            if !supportsStoredBalanceFunding && selectedFundingMethod == nil {
                return "Select a saved funding method before sending."
            }
            return selectedFundingOption.unavailableReason
        }
        return hostedWalletActivationRequiredMessage
    }

    /// Recomputes eligibility against the live corridor (not a stale picker cache).
    private func freshFundingEligibilityError() -> String? {
        if let localeMessage = fundingLocaleLockMessage {
            return localeMessage
        }
        if supportsStoredBalanceFunding && selectedFundingMethodId == Self.walletFundingId {
            return WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                WalletProductReleasePolicy.walletFundingUnavailableMessage : nil
        }
        guard let method = selectedFundingMethod else {
            return "Select a saved funding method before sending."
        }
        let methodId = recipientMethodIdentifier(method)
        let eligibleIds = Set(
            eligibleSenderFundingMethods(forDelivery: true).map(recipientMethodIdentifier)
        )
        guard !methodId.isEmpty, eligibleIds.contains(methodId) else {
            return "Selected funding method is not available for this corridor or your country. Choose another verified method."
        }
        if fundingKind(for: method) == .bank, isSwiftBankMethod(method) {
            return "SWIFT banks cannot fund Send Money. Use a charge-ready card, a verified US bank (ACH), or mobile money."
        }
        if fundingKind(for: method) == .mobileMoney, deliveryBlocksMobileMoneyFunding {
            return Self.mobileMoneyFundingBlockedForBankDeliveryMessage
        }
        return nil
    }

    var conversionValidationError: String? {
        if let remittancePricingValidationError {
            return remittancePricingValidationError
        }
        guard needsLiveConversionQuote else { return nil }
        if currentConversionQuote != nil {
            if requiresRemittancePricingGuide,
               let quote,
               !quoteIncludesRemittancePricing(quote) {
                return isFetchingQuote ?
                    "Fetching transfer pricing..." :
                    "Live transfer pricing is required before you review this send."
            }
            return nil
        }
        if isFetchingQuote {
            return "Fetching live conversion rate..."
        }
        if let conversionError, !conversionError.isEmpty {
            return conversionError
        }
        return destinationType == .beneficiary ?
            "Live transfer quote is required before sending to \(selectedBeneficiaryIsBank ? "this bank account" : "mobile money")." :
            "Live transfer quote is required before sending to this recipient."
    }

    var confirmationSummaryText: String {
        let sendLabel = transferAmountBreakdownLabel
        let source = selectedFundingOption.title
        let gets = activeConversionQuote.map {
            "\($0.targetCurrency) \(String(format: "%.2f", $0.recipientAmount))"
        }

        if isProviderHostedWalletMode {
            let receive = appUserReceiveMethodTitle
            switch destinationType {
            case .wallet, .card, .bank:
                if let gets {
                    return "Send \(sendLabel) to \(selectedAppUserName). Delivery: \(receive). Recipient gets: \(gets). Funding: \(source)."
                }
                return "Send \(sendLabel) to \(selectedAppUserName). Delivery: \(receive). Funding: \(source)."
            case .beneficiary:
                let target = gets ?? "amount confirmed at payout"
                let rail = selectedBeneficiaryIsBank ? "bank account" : "mobile money"
                if isUsingBalanceFundingForTransfer {
                    return "Send \(sendLabel) from your available balance. Recipient gets: \(target)."
                }
                return "Send \(sendLabel) to \(rail). Recipient gets: \(target). Funding: \(source)."
            }
        }

        switch destinationType {
        case .wallet:
            return "You are about to send \(sendLabel) to another app user using \(source). Standard transaction fees may apply."
        case .card:
            return "You are about to send \(sendLabel) to recipient card payout using \(source). Standard transaction fees may apply."
        case .bank:
            return "You are about to send \(sendLabel) to recipient bank payout using \(source). Standard transaction fees may apply."
        case .beneficiary:
            let target = gets ?? "recipient currency estimate unavailable"
            let rail = selectedBeneficiaryIsBank ? "bank account" : "mobile money"
            let feeSummary = selectedFundingMethodId == Self.walletFundingId
                ? "\(rail.capitalized) rail fees may apply."
                : "External funding and \(rail) rail fees may apply."
            return "You are sending \(sendLabel) to a \(rail) recipient. Recipient gets \(target). Funding source: \(source). \(feeSummary)"
        }
    }

    var transferAmountBreakdownLabel: String {
        if usesLocalAmountEntry, amountValue > 0 {
            if let walletAmount = resolvedWalletDebitAmount {
                return "\(amountEntryCurrency) \(String(format: "%.2f", amountValue)) (≈ \(walletLedgerCurrency) \(String(format: "%.2f", walletAmount)))"
            }
            return "\(amountEntryCurrency) \(String(format: "%.2f", amountValue))"
        }
        return "\(walletLedgerCurrency) \(String(format: "%.2f", amountValue))"
    }

    var transferCorridorFeeBreakdown: (label: String, value: String)? {
        guard let quote = activeConversionQuote else { return nil }
        return transferCorridorFeeBreakdown(using: quote)
    }

    private func transferCorridorFeeBreakdown(using quote: WalletQuoteRecord) -> (label: String, value: String)? {
        let transferOnly = quote.transferFeeAmount
        let fundingOnly = quote.fundingFeeAmount
        let showsSplit = (transferOnly ?? 0) > 0.000001 && (fundingOnly ?? 0) > 0.000001
        let resolvedFeeAmount: Double? = {
            // When funding top-up is present, show transfer-only on this row and
            // funding on a second row (important for US→US card/ACH recovery).
            if showsSplit { return transferOnly }
            if let corridor = quote.corridorFeeAmount { return corridor }
            if transferOnly != nil || fundingOnly != nil {
                return (transferOnly ?? 0) + (fundingOnly ?? 0)
            }
            guard let totalDebitAmount = quote.totalDebitAmount else { return nil }
            return max(0, totalDebitAmount - quote.sourceAmount)
        }()
        let hasPricingGuide = quote.corridorFeeAmount != nil ||
            quote.totalDebitAmount != nil ||
            transferOnly != nil ||
            fundingOnly != nil
        guard let feeAmount = resolvedFeeAmount, hasPricingGuide else { return nil }
        let currency = quote.corridorFeeCurrency?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .trimmedNonEmpty ??
            quote.totalDebitCurrency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().trimmedNonEmpty ??
            walletLedgerCurrency
        let raw = quote.corridorFeeLabel?.trimmedNonEmpty ?? "Transfer fee"
        let resolvedLabel = AppErrorMapper.neutralizingPartnerNames(raw) != raw ? "Transfer fee" : raw
        return (
            label: resolvedLabel,
            value: "\(currency) \(String(format: "%.2f", feeAmount))"
        )
    }

    /// Second fee line when quote includes a non-zero card/ACH funding top-up.
    var transferFundingFeeBreakdown: (label: String, value: String)? {
        guard let quote = activeConversionQuote else { return nil }
        return transferFundingFeeBreakdown(using: quote)
    }

    func transferFundingFeeBreakdown(forDisplayQuote quote: WalletQuoteRecord) -> (label: String, value: String)? {
        transferFundingFeeBreakdown(using: quote)
    }

    private func transferFundingFeeBreakdown(using quote: WalletQuoteRecord) -> (label: String, value: String)? {
        guard let fundingFee = quote.fundingFeeAmount, fundingFee > 0.000001 else { return nil }
        guard let transferFee = quote.transferFeeAmount, transferFee > 0.000001 else { return nil }
        let currency = quote.corridorFeeCurrency?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .trimmedNonEmpty ??
            quote.totalDebitCurrency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().trimmedNonEmpty ??
            walletLedgerCurrency
        return (
            label: "Funding fee",
            value: "\(currency) \(String(format: "%.2f", fundingFee))"
        )
    }

    var transferTotalDebitBreakdownLabel: String {
        guard let quote = activeConversionQuote else {
            if let walletAmount = resolvedWalletDebitAmount {
                return "\(walletLedgerCurrency) \(String(format: "%.2f", walletAmount))"
            }
            return transferAmountBreakdownLabel
        }
        return transferTotalDebitBreakdownLabel(using: quote)
    }

    private func transferTotalDebitBreakdownLabel(using quote: WalletQuoteRecord) -> String {
        let currency = quote.totalDebitCurrency?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .trimmedNonEmpty ??
            walletLedgerCurrency
        if let totalDebit = resolvedTotalDebitAmount(for: quote) {
            return "\(currency) \(String(format: "%.2f", totalDebit))"
        }
        return "\(walletLedgerCurrency) \(String(format: "%.2f", quote.sourceAmount))"
    }

    var transferFxRateBreakdownLabel: String? {
        guard let quote = activeConversionQuote else { return nil }
        return transferFxRateBreakdownLabel(using: quote)
    }

    private func transferFxRateBreakdownLabel(using quote: WalletQuoteRecord) -> String? {
        let target = quote.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let entry = amountEntryCurrency
        guard !target.isEmpty, !entry.isEmpty else { return nil }

        // Prefer sender-local ↔ recipient rate (e.g. 1 SEK = X UGX • 1 UGX = Y SEK).
        if amountValue > 0, quote.recipientAmount > 0 {
            if entry == target {
                let feeGap = abs(quote.recipientAmount - amountValue) > max(0.01, amountValue * 0.0001)
                if feeGap {
                    return "1 \(entry) ≈ \(String(format: "%.4f", quote.recipientAmount / amountValue)) \(target) after fees"
                }
                return "1 \(entry) = 1 \(target)"
            }
            let forward = quote.recipientAmount / amountValue
            let inverse = amountValue / quote.recipientAmount
            var line = "1 \(entry) = \(formatFxRate(forward)) \(target)  •  1 \(target) = \(formatFxRate(inverse)) \(entry)"
            let ledger = walletLedgerCurrency
            if entry != ledger,
               quote.sourceCurrency.uppercased() == ledger,
               quote.rate > 0 {
                line += "  •  1 \(ledger) = \(formatFxRate(quote.rate)) \(target)"
            }
            return line
        }

        if quote.sourceCurrency.uppercased() == target {
            return "1 \(quote.sourceCurrency) = 1 \(target)"
        }
        return "1 \(quote.sourceCurrency) = \(formatFxRate(quote.rate)) \(target)"
    }

    private func formatFxRate(_ value: Double) -> String {
        if value >= 100 {
            return String(format: "%.2f", value)
        }
        if value >= 1 {
            return String(format: "%.4f", value)
        }
        return String(format: "%.6f", value)
    }

    var transferYouSendBreakdownLabel: String {
        guard let local = localEquivalentBreakdownLabel, amountValue > 0 else { return youSendAmountLabel }
        return "\(youSendAmountLabel) (≈ \(local))"
    }

    var transferRecipientGetsBreakdownLabel: String? {
        guard let quote = activeConversionQuote else { return nil }
        return recipientGetsLabel(for: quote)
    }

    private func recipientGetsLabel(for quote: WalletQuoteRecord) -> String {
        let currency = quote.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let amount = quote.recipientAmount
        guard !currency.isEmpty, amount.isFinite, amount >= 0 else {
            return "—"
        }
        return "\(currency) \(String(format: "%.2f", amount))"
    }

    var transferQuoteUpdatedLabel: String? {
        guard let capturedAtMs = activeConversionQuote?.capturedAtMs else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(capturedAtMs) / 1000.0)
        return Self.quoteTimeFormatter.string(from: date)
    }

    var transferPricingDisclosure: String {
        if let disclosure = activeConversionQuote?.pricingDisclosure?.trimmedNonEmpty {
            return disclosure
        }
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            if let quote = activeConversionQuote {
                if quote.corridorFeeAmount != nil || quote.totalDebitAmount != nil {
                    return "The total debit shown here includes the transfer fee for the selected country and delivery route before you confirm."
                }
                return "This live quote does not include route pricing yet. Recheck the recipient country and delivery route if you expected a provider fee."
            }
            return "The app refreshes the live transfer quote before you send so the transfer fee and recipient amount stay current."
        }
        return "Pricing follows the saved funding route and the current transfer quote."
    }

    /// Receipts carry customer-safe copy only; provider/backend error text stays out of them.
    private var currentReceiptFailureMessage: String? {
        guard hasAfriexProviderBlock || errorMessage?.trimmedNonEmpty != nil else { return nil }
        return "This send was not completed. Check the payment status or contact support for help."
    }

    func refresh(uid: String) async {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }

        // The initial .task, notification listener, and pull-to-refresh can all
        // request a snapshot together. Keep one request in flight and perform
        // at most one trailing reload, which prevents main-actor/UI churn.
        guard !isRefreshing else {
            queuedRefreshUserId = cleanUid
            return
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            isLoading = false

            if let queuedUid = queuedRefreshUserId {
                queuedRefreshUserId = nil
                Task { [weak self] in
                    await self?.refresh(uid: queuedUid)
                }
            }
        }

        if !currentUserId.isEmpty, currentUserId != cleanUid {
            resetForAccountSwitch()
        }
        currentUserId = cleanUid
        startBeneficiariesListenerIfNeeded(uid: cleanUid)
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        conversionTask?.cancel()
        quote = nil
        conversionError = nil
        transferSupportContext = nil

        do {
            savedDirectoryUsers = []
            directoryUsers = []
            applySummary(try await ensuredProviderHostedSummary(uid: cleanUid))
            // Core path only: recipients + funding + corridors. Activity/directory/
            // receipt work continues after the route tiles are usable.
            async let recipientsTask = repository.fetchBeneficiaries(uid: cleanUid)
            async let methodsTask = repository.fetchPaymentMethods(uid: cleanUid, limit: 80)
            async let corridorCountriesTask = repository.fetchSupportedRemittanceCountries()
            async let depositCountriesTask = repository.fetchSupportedMobileMoneyDepositCountries()

            beneficiaries = try await recipientsTask
            fundingMethods = (try? await methodsTask) ?? []
            let liveCorridorCountries = (try? await corridorCountriesTask) ?? MobileMoneyCountryProfile.liveCorridorCountries
            _ = try? await depositCountriesTask

            initializeCountrySupportIfNeeded(liveCorridorCountries: liveCorridorCountries)

            isDeferringReactiveUpdates = true
            fromCurrency = Self.sendMoneyChargeCurrency

            if currentTransferLane != .appUser {
                let laneBeneficiaries = beneficiaries.filter {
                    beneficiaryMatchesTransferLane($0, currentTransferLane)
                }
                if selectedBeneficiaryId.isEmpty || selectedBeneficiary == nil {
                    selectedBeneficiaryId = laneBeneficiaries.first?.id ?? ""
                }
            }
            if supportedCountries.isEmpty == false,
               countryCurrencyMap[selectedToCountry] == nil {
                selectedToCountry = supportedCountries.first(where: { $0 == "United States" }) ?? supportedCountries.first ?? "United States"
            }
            recipientAutoCountry = nil
            toCurrency = resolvedTargetCurrencyCode()
            isDeferringReactiveUpdates = false

            rebuildAppUserFundingOptions()
            syncFundingSelection()
            statusMessage = WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
                "Transfer routes ready. Choose a bank or mobile money funding method—this app does not hold funds." :
                (isProviderHostedWalletMode ?
                    "Wallet ready. Available \(summary.currency) \(String(format: "%.2f", spendableBalance))." :
                    "Activate your wallet from Wallet home before sending money.")
            scheduleRecipientRoutingLookup()
            scheduleConversionQuoteRefresh()
            // Unlock route tiles before history/receipt network work finishes.
            hasLoadedTransferData = true
            isLoading = false

            await loadTransferActivitySnapshot(uid: cleanUid)
        } catch {
            hasLoadedTransferData = false
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Recent activity, directory users, and active-transfer receipt — never gates
    /// the first Send Money route mount.
    private func loadTransferActivitySnapshot(uid: String) async {
        async let transactionsTask = repository.fetchTransactions(uid: uid, limit: 180)
        async let directoryTask = chatRepository.fetchDirectoryUsers(currentUid: uid, limit: 300)

        let transactions = (try? await transactionsTask) ?? []
        savedDirectoryUsers = (try? await directoryTask) ?? []
        if directoryUsers.isEmpty {
            directoryUsers = savedDirectoryUsers
        }

        applyTransactionBuckets(transactions)
        selectedRecentActivityId = recentMobileMoneyActivity.first?.id ?? ""
        selectedBankActivityId = recentBankAccountActivity.first?.id ?? ""
        selectedAppUserActivityId = recentAppUserActivity.first?.id ?? ""
        rebuildBeneficiaryRecencyMap(from: recentMobileMoneyActivity + recentBankAccountActivity)
        rebuildAppUserRecipients(from: recentAppUserActivity, directoryUsers: savedDirectoryUsers)

        // Receipt fetch is optional and must not block UI; publish payout id first.
        let lane = currentTransferLane
        if let payoutRequestId = activeTransferPayoutRequestId(from: transactions, for: lane) {
            activeTransferPayoutRequestId = payoutRequestId
        }
        await refreshActiveTransferState(from: transactions, for: lane)
        if hasActiveTransfer {
            statusMessage = nil
        }
    }

    private func ensuredProviderHostedSummary(uid: String) async throws -> WalletSummary {
        let fetched = try await repository.fetchSummary(uid: uid)
        if fetched.isFullyActivatedHostedWallet {
            hostedWalletProvisioningReadiness = nil
            return fetched
        }
        let readiness = try await repository.fetchHostedWalletProvisioningReadiness(uid: uid)
        hostedWalletProvisioningReadiness = readiness
        guard readiness.isReady else {
            statusMessage = readiness.missingFieldsMessage
            errorMessage = nil
            return fetched
        }
        statusMessage = WalletProductReleasePolicy.presentsAsPassThroughTransfers ?
            "Transfer setup is almost ready. Add a funding method and a receive route in Payment Methods." :
            "Activate your wallet from Wallet home before sending money."
        errorMessage = nil
        return fetched
    }

    private func resetForAccountSwitch() {
        beneficiariesListener?.remove()
        beneficiariesListener = nil
        beneficiariesListenerUserId = ""
        recipientUserId = ""
        selectedAppUserRecipientId = ""
        selectedBeneficiaryId = ""
        selectedRecipientMethodId = ""
        selectedRecentActivityId = ""
        selectedBankActivityId = ""
        selectedAppUserActivityId = ""
        selectedAppUserReceiveOptionId = ""
        amountTextByTransferLane = [:]
        amountText = ""
        localReferenceTask?.cancel()
        localReferenceTextByTransferLane = [:]
        localReferenceText = ""
        isConvertingLocalReference = false
        localReferenceError = nil
        note = ""
        quote = nil
        amountEntryConversionQuote = nil
        conversionError = nil
        lastSubmittedQuote = nil
        activeTransferPayoutRequestId = nil
        activeTransferReceipt = nil
        currentTransferLane = .appUser
        latestTransferTransactions = []
        transferSupportContext = nil
        hostedWalletProvisioningReadiness = nil
        hasLoadedTransferData = false
        destinationType = .wallet
        selectedFundingMethodId = Self.initialFundingSelectionId
        clearRecipientRoutingState()
    }

    private func startBeneficiariesListenerIfNeeded(uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty, beneficiariesListenerUserId != cleanUid else { return }

        beneficiariesListener?.remove()
        beneficiariesListener = nil
        beneficiariesListenerUserId = cleanUid

        do {
            beneficiariesListener = try repository.observeBeneficiaries(uid: cleanUid) { [weak self] result in
                Task { @MainActor in
                    guard let self, self.currentUserId == cleanUid else { return }
                    switch result {
                    case .success(let beneficiaries):
                        self.applyObservedBeneficiaries(beneficiaries)
                    case .failure:
                        // A normal refresh still surfaces an actionable error.
                        // Do not interrupt a transfer while this optional
                        // cross-device listener reconnects.
                        break
                    }
                }
            }
        } catch {
            beneficiariesListenerUserId = ""
        }
    }

    private func applyObservedBeneficiaries(_ updatedBeneficiaries: [BeneficiaryRecord]) {
        beneficiaries = updatedBeneficiaries

        guard currentTransferLane != .appUser else { return }
        let laneBeneficiaries = updatedBeneficiaries.filter {
            beneficiaryMatchesTransferLane($0, currentTransferLane)
        }
        if !selectedBeneficiaryId.isEmpty,
           laneBeneficiaries.contains(where: { $0.id == selectedBeneficiaryId }) == false {
            selectedBeneficiaryId = ""
        }
        if selectedBeneficiaryId.isEmpty {
            selectedBeneficiaryId = laneBeneficiaries.first?.id ?? ""
        }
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
            statusMessage = "Direct transfer setup is still pending for this account. Supported transfers will unlock automatically once setup is complete."
            errorMessage = nil
            return true
        }

        return false
    }

    func fetchQuote() async {
        await performConversionQuoteFetch()
    }

    /// Refreshes the live quote when the review sheet opens so corridor fees stay aligned with admin pricing.
    func refreshQuoteForReview() async {
        guard hasMinimumTransferAmount else { return }
        guard needsLiveConversionQuote || requiresRemittancePricingGuide else { return }
        quote = nil
        await performConversionQuoteFetch(forceRefresh: true)
    }

    func prepareForConfirmation() async -> Bool {
        if let activeTransferBlockingMessage {
            errorMessage = activeTransferBlockingMessage
            return false
        }
        guard isDirectTransferReady else {
            errorMessage = hostedWalletActivationRequiredMessage
            return false
        }
        guard hasMinimumTransferAmount else {
            errorMessage = transferMinimumMessage
            return false
        }
        if let destinationValidationError {
            errorMessage = destinationValidationError
            return false
        }
        rebuildAppUserFundingOptions()
        _ = resolveFundingSelectionForTransfer()
        if let fundingError = freshFundingEligibilityError() ?? fundingValidationError {
            errorMessage = fundingError
            return false
        }
        if isTransferBlockedByInsufficientBalance {
            errorMessage = fundingValidationError ?? "Insufficient available balance."
            return false
        }
        guard await ensureFreshConversionQuoteIfNeeded(forceRefresh: false) else {
            return false
        }
        return true
    }

    func submit() async {
        guard !isSubmitting else { return }
        // Claim the submit lock immediately so concurrent review taps cannot
        // both pass the guard and both call initiateTransfer.
        isSubmitting = true
        errorMessage = nil
        statusMessage = nil
        receiptDeliveryMessage = nil
        receiptDeliveryIsError = false
        transferSupportContext = nil
        lastSubmittedPayoutRequestId = nil
        lastSubmittedQuote = nil
        defer { isSubmitting = false }

        if let activeTransferBlockingMessage {
            errorMessage = activeTransferBlockingMessage
            return
        }

        guard isDirectTransferReady else {
            errorMessage = hostedWalletActivationRequiredMessage
            return
        }

        guard hasMinimumTransferAmount else {
            errorMessage = transferMinimumMessage
            return
        }
        if let destinationValidationError {
            errorMessage = destinationValidationError
            return
        }
        // Never trust a stale funding picker: rebuild, then require the selected
        // method to still be in the verified + locale + delivery-compatible set.
        rebuildAppUserFundingOptions()
        let previousFundingId = selectedFundingMethodId
        _ = resolveFundingSelectionForTransfer()
        if selectedFundingMethodId != previousFundingId,
           let method = selectedFundingMethod {
            errorMessage = "Funding changed to \(fundingMethodTitle(method)). Review the quote, then send again."
            quote = nil
            scheduleConversionQuoteRefresh()
            return
        }
        if let fundingError = freshFundingEligibilityError() ?? fundingValidationError {
            errorMessage = fundingError
            return
        }
        if let reason = selectedFundingOption.unavailableReason, !selectedFundingOption.isSelectable {
            errorMessage = reason
            return
        }
        let fundingType = transferFundingSourceType
        guard fundingType.trimmedNonEmpty != nil else {
            errorMessage = "Select a saved funding method before sending."
            return
        }
        if fundingType == "EXTERNAL_BANK",
           let method = selectedFundingMethod,
           (isSwiftBankMethod(method) || !isUsAchFundingMethod(method)) {
            errorMessage = "Only a verified US ACH bank can fund Send Money. Use a charge-ready card or verified mobile money."
            return
        }
        if fundingType == "EXTERNAL_CARD",
           let method = selectedFundingMethod,
           !isChargeReadyCardFundingMethod(method) {
            errorMessage = cardFundingIneligibilityReason(method)
                ?? "Link this card for charges before funding Send Money."
            return
        }
        if fundingType == "EXTERNAL_MOBILE_MONEY",
           let method = selectedFundingMethod,
           !isProviderVerifiedMobileMoneyFundingMethod(method) || deliveryBlocksMobileMoneyFunding {
            errorMessage = mobileMoneyFundingIneligibilityReason(method)
                ?? Self.mobileMoneyFundingBlockedForBankDeliveryMessage
            return
        }
        if isTransferBlockedByInsufficientBalance {
            errorMessage = fundingValidationError ?? "Insufficient available balance."
            return
        }
        // Submit the exact quote the sender reviewed. An expired quote is refreshed
        // and the sender must review the new pricing before sending.
        if needsLiveConversionQuote, submissionConversionQuote == nil {
            let hadExpiredQuote = isDisplayedQuoteExpired
            guard await ensureFreshConversionQuoteIfNeeded(forceRefresh: true) else {
                return
            }
            errorMessage = hadExpiredQuote ?
                "The quote expired and has been refreshed. Review the updated pricing, then send." :
                "Pricing has been updated. Review the quote, then send."
            return
        }
        guard await ensureFreshConversionQuoteIfNeeded(forceRefresh: false) else {
            return
        }
        if let conversionValidationError {
            errorMessage = conversionValidationError
            return
        }
        if destinationType != .beneficiary, !isAppUserReceiveSelectionValid {
            errorMessage = "Recipient payment method changed. Reselect how they receive the money."
            scheduleRecipientRoutingLookup()
            return
        }

        do {
            let submittedTransferLane = transferLaneForCurrentDestination
            let result: WalletTransferSubmissionResult
            guard let fundingType = transferFundingSourceType.trimmedNonEmpty else {
                errorMessage = "Select a saved funding method before sending."
                return
            }
            let lockedQuote = submissionConversionQuote
            lastSubmittedQuote = lockedQuote
            guard let lockedQuote else {
                errorMessage = conversionError?.trimmedNonEmpty
                    ?? "Live transfer pricing expired. Review the transfer again to refresh pricing."
                return
            }
            // Always submit the USD principal from the locked quote. Reject a stale
            // non-USD quote so UK → USD → UG (and every other corridor) cannot send GBP.
            let submitAmount = lockedQuote.sourceAmount
            let submitCurrency = lockedQuote.sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard submitCurrency == Self.sendMoneyChargeCurrency else {
                errorMessage = "Send Money is charged in USD. Refresh the quote, then send again."
                quote = nil
                scheduleConversionQuoteRefresh()
                return
            }
            let clientRequestId = transferRequestId(fingerprint: [
                destinationType.rawValue,
                recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                selectedRecipientMethodId,
                selectedBeneficiaryId,
                amountText.trimmingCharacters(in: .whitespacesAndNewlines),
                submitCurrency,
                fundingType,
                selectedFundingMethodIdentifierForTransfer ?? ""
            ].joined(separator: "|"))
            switch destinationType {
            case .wallet:
                result = try await repository.sendToAppUser(
                    recipientUserId: recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                    recipientPaymentMethodId: selectedRecipientMethodId.trimmedNonEmpty,
                    amount: submitAmount,
                    currency: submitCurrency,
                    note: note,
                    fundingSourceType: fundingType,
                    fundingPaymentMethodId: selectedFundingMethodIdentifierForTransfer,
                    localQuote: lockedQuote,
                    clientRequestId: clientRequestId
                )
            case .beneficiary:
                guard let recipient = selectedRecipient else {
                    errorMessage = "Selected recipient is unavailable."
                    return
                }
                let fundingMethodId = selectedFundingMethodIdentifierForTransfer
                result = try await repository.sendToBeneficiary(
                    beneficiary: recipient,
                    amount: submitAmount,
                    currency: submitCurrency,
                    note: note,
                    fundingSourceType: fundingType,
                    fundingPaymentMethodId: fundingMethodId,
                    localQuote: lockedQuote,
                    clientRequestId: clientRequestId
                )
            case .card:
                errorMessage = "Cards cannot receive Send Money. Choose the member's mobile money, local bank, or SWIFT receive route."
                return
            case .bank:
                guard let selectedMethod = selectedRecipientMethod else {
                    errorMessage = "Select a recipient payout method."
                    return
                }
                result = try await repository.sendToRecipientPayout(
                    recipientUserId: recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines),
                    paymentMethod: selectedMethod,
                    destinationType: destinationType.backendDestinationType,
                    amount: submitAmount,
                    currency: submitCurrency,
                    note: note,
                    fundingSourceType: fundingType,
                    fundingPaymentMethodId: selectedFundingMethodIdentifierForTransfer,
                    localQuote: lockedQuote,
                    clientRequestId: clientRequestId
                )
            }

            pendingTransferRequest = nil
            statusMessage = result.message
            lastSubmittedPayoutRequestId = result.payoutRequestId
            currentTransferLane = submittedTransferLane
            activeTransferPayoutRequestId = result.payoutRequestId?.trimmedNonEmpty
            activeTransferReceipt = nil
            amountText = ""
            note = ""
            quote = nil
            amountEntryConversionQuote = nil
            conversionError = nil
            if destinationType == .beneficiary {
                selectedBeneficiaryId = ""
            }
            // Do not hold the customer on the review screen while these reads finish.
            // The receipt sheet opens immediately with the server-authoritative payout id.
            Task { [weak self] in
                await self?.refreshAfterSubmittedTransfer()
            }
        } catch is CancellationError {
            // Keep committed payout id + quote so the receipt sheet can still open.
            if lastSubmittedPayoutRequestId == nil {
                lastSubmittedQuote = nil
            }
            return
        } catch let transferError as WalletTransferError {
            lastSubmittedQuote = nil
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
                if invalidateQuoteForRateError(errorMessage) { return }
                await refreshActiveTransferStateIfBlocked(errorMessage)
            }
        } catch {
            let mapped = AppErrorMapper.message(from: error)
            if invalidateQuoteForRateError(mapped) { return }
            if mapped.localizedCaseInsensitiveContains("already in progress"),
               let activePayoutRequestId = extractPayoutRequestId(from: mapped) {
                // The server rejected this tap before charging again and returned
                // the original transfer. Open its provider-backed progress view
                // instead of dropping the customer back to Send Money.
                lastSubmittedPayoutRequestId = activePayoutRequestId
                activeTransferPayoutRequestId = activePayoutRequestId
                statusMessage = "Your existing transfer is still being processed."
                errorMessage = nil
                return
            }
            if isTransferOutcomeUnknown(error) {
                // The request may have reached the server and paid out even though no
                // response arrived. Never invite a blind retry here.
                lastSubmittedQuote = nil
                errorMessage = "We couldn't confirm whether this transfer went through. Check Activity for its status before sending again."
                Task { [weak self] in
                    await self?.refreshAfterSubmittedTransfer()
                }
                return
            }
            errorMessage = mapped
            await refreshActiveTransferStateIfBlocked(mapped)
        }
    }

    private func invalidateQuoteForRateError(_ message: String?) -> Bool {
        guard let message else { return false }
        let text = message.lowercased()
        let rateChanged = (text.contains("rate") || text.contains("exchange")) &&
            ["changed", "change", "unavailable", "cannot", "could not", "unable", "check", "verify", "expired"].contains(where: text.contains)
        let paymentDetailsChanged = text.contains("funding or recipient details changed") ||
            text.contains("bank recipient details changed")
        guard (rateChanged || paymentDetailsChanged),
              !text.contains("reconcil"), !text.contains("do not retry") else { return false }
        quote = nil
        amountEntryConversionQuote = nil
        pendingTransferRequest = nil
        errorMessage = paymentDetailsChanged ?
            "The funding or recipient details changed. Refresh the quote and review it before sending." :
            "The exchange rate changed or could not be checked. Refresh the quote and review it before sending."
        return true
    }

    private func transferRequestId(fingerprint: String) -> String {
        if let pending = pendingTransferRequest, pending.fingerprint == fingerprint {
            return pending.id
        }
        let id = UUID().uuidString
        pendingTransferRequest = (fingerprint, id)
        return id
    }

    private func isTransferOutcomeUnknown(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == FunctionsErrorDomain,
           let code = FunctionsErrorCode(rawValue: nsError.code) {
            return code == .deadlineExceeded || code == .unavailable
        }
        return nsError.domain == NSURLErrorDomain
    }

    private func refreshActiveTransferStateIfBlocked(_ message: String?) async {
        guard let message,
              message.localizedCaseInsensitiveContains("already in progress") else {
            return
        }
        // When the server cannot yet identify the active payout (for example,
        // a short-lived submission lock), keep the review sheet stable so its
        // error remains visible instead of being cleared by a full refresh.
        guard activeTransferPayoutRequestId?.trimmedNonEmpty != nil else {
            return
        }
        await refreshAfterSubmittedTransfer()
    }

    func addBeneficiary(
        name: String,
        country: String,
        network: String,
        phone: String,
        approvedVerificationId: String? = nil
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
                phone: phone,
                approvedVerificationId: approvedVerificationId
            )

            beneficiaries = try await repository.fetchBeneficiaries(uid: currentUserId)
            let createdDigits = phone.filter(\.isNumber)
            if let createdId = created.id, !createdId.isEmpty,
               beneficiaries.contains(where: { $0.id == createdId }) {
                selectedBeneficiaryId = createdId
            } else if let samePhone = beneficiaries.first(where: { $0.mobileMoneyPhoneDigits == createdDigits }),
                      let samePhoneId = samePhone.id {
                selectedBeneficiaryId = samePhoneId
            } else {
                selectedBeneficiaryId = created.id ?? beneficiaries.first?.id ?? ""
            }
            destinationType = .beneficiary
            let saved = beneficiaries.first(where: { $0.id == selectedBeneficiaryId }) ?? created
            if saved.isProviderRouteVerificationPending || saved.accountRouteVerified == false {
                statusMessage = "\(saved.name ?? "Recipient") saved as pending until the provider can confirm the number. Quote and Send stay locked."
            } else {
                statusMessage = "\(saved.name ?? "Recipient") saved."
            }
            scheduleConversionQuoteRefresh()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func verifyMobileMoneyRecipient(
        name: String,
        country: String,
        network: String,
        phone: String
    ) async -> MobileMoneyRecipientVerification? {
        guard !currentUserId.isEmpty else {
            errorMessage = "You must be logged in."
            return nil
        }

        isVerifyingMobileRecipient = true
        errorMessage = nil
        statusMessage = nil
        defer { isVerifyingMobileRecipient = false }

        do {
            let verification = try await repository.verifyMobileMoneyRecipient(
                uid: currentUserId,
                name: name,
                country: country,
                network: network,
                phone: phone
            )
            // Successful pending registration is not an Add-Recipient failure.
            if verification.canProceed {
                errorMessage = nil
                if verification.isPendingProviderRoute {
                    statusMessage = "Number saved as pending until the provider can confirm it. You can save this recipient now; Quote and Send stay locked."
                }
            }
            return verification
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    func verifyBankRecipient(
        name: String,
        country: String,
        institutionCode: String,
        accountNumber: String,
        providerChannel: String?,
        recipientPhone: String,
        recipientEmail: String? = nil,
        recipientAddress: String? = nil,
        institutionAddress: String? = nil,
        correspondentBankName: String? = nil,
        correspondentBankAccountNumber: String? = nil
    ) async -> BankRecipientVerification? {
        guard !currentUserId.isEmpty else {
            errorMessage = "You must be logged in."
            return nil
        }

        isVerifyingBankRecipient = true
        errorMessage = nil
        statusMessage = nil
        defer { isVerifyingBankRecipient = false }

        do {
            return try await repository.verifyBankRecipient(
                uid: currentUserId,
                name: name,
                country: country,
                institutionCode: institutionCode,
                accountNumber: accountNumber,
                providerChannel: providerChannel,
                recipientPhone: recipientPhone,
                recipientEmail: recipientEmail,
                recipientAddress: recipientAddress,
                institutionAddress: institutionAddress,
                correspondentBankName: correspondentBankName,
                correspondentBankAccountNumber: correspondentBankAccountNumber
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    func addBankBeneficiary(
        name: String,
        country: String,
        bankName: String,
        institutionCode: String?,
        accountNumber: String,
        recipientPhone: String? = nil,
        providerChannel: String? = nil,
        recipientEmail: String? = nil,
        recipientAddress: String? = nil,
        institutionAddress: String? = nil,
        approvedVerificationId: String? = nil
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
            let created = try await repository.addBankBeneficiary(
                uid: currentUserId,
                name: name,
                country: country,
                bankName: bankName,
                institutionCode: institutionCode,
                accountNumber: accountNumber,
                recipientPhone: recipientPhone,
                providerChannel: providerChannel,
                recipientEmail: recipientEmail,
                recipientAddress: recipientAddress,
                institutionAddress: institutionAddress,
                approvedVerificationId: approvedVerificationId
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
        guard user.uid != currentUserId else {
            errorMessage = "You cannot send money to yourself."
            return
        }
        // Defer the published writes so the recipient tap/haptic can finish
        // before routing lookup + funding rebuild run on the main actor.
        let uid = user.uid
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.recipientUserId = uid
            self.selectedAppUserRecipientId = uid
            self.appUserSearchQuery = ""
        }
    }

    func selectAppUserRecipient(_ recipient: AppUserRecipientOption) {
        guard recipient.uid != currentUserId else {
            errorMessage = "You cannot send money to yourself."
            return
        }
        let uid = recipient.uid
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.recipientUserId = uid
            self.selectedAppUserRecipientId = uid
            self.appUserSearchQuery = ""
        }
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

    func providerHostedRecipientMethodDisplayLabel(_ method: PaymentMethodRecord) -> String {
        AppErrorMapper.neutralizingPartnerNames(providerHostedRecipientMethodLabel(method))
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
            "Transfer issue report",
            "Timestamp: \(timestamp)"
        ]
        if let payoutRequestId = context.payoutRequestId?.trimmedNonEmpty {
            details.append("Reference: \(payoutRequestId)")
        }
        if let verificationId = context.beneficiaryVerificationId?.trimmedNonEmpty, context.payoutRequestId?.trimmedNonEmpty == nil {
            details.append("Reference: \(verificationId)")
        }

        let subject = "Transfer Support Request"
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
        WalletAmountParser.parse(amountText)
    }

    /// Send Money is always charged and quoted in USD (same as Android `SEND_MONEY_CHARGE_CURRENCY`).
    /// Local currency is only a reference for the UK → USD → UG style corridor display.
    private static let sendMoneyChargeCurrency = "USD"

    private var walletLedgerCurrency: String {
        Self.sendMoneyChargeCurrency
    }

    private var normalizedFromCurrency: String {
        walletLedgerCurrency
    }

    private var normalizedToCurrency: String {
        canonicalIsoCurrencyCode(toCurrency) ?? normalizedFromCurrency
    }

    private var normalizedResolvedTargetCurrency: String {
        resolvedTargetCurrencyCode()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    /// Wallet-ledger amount corresponding to the amount the user typed.
    private var resolvedWalletDebitAmount: Double? {
        let entryAmount = amountValue
        guard entryAmount > 0 else { return nil }
        if !usesLocalAmountEntry {
            return entryAmount
        }
        guard let fx = amountEntryConversionQuote else { return nil }
        let entryCurrency = amountEntryCurrency
        let ledger = walletLedgerCurrency
        let fxSource = fx.sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let fxTarget = fx.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if fxSource == entryCurrency,
           fxTarget == ledger,
           abs(fx.sourceAmount - entryAmount) <= max(0.01, entryAmount * 0.0001) {
            return fx.recipientAmount
        }
        if fxSource == ledger,
           fxTarget == entryCurrency,
           fx.rate > 0 {
            return entryAmount / fx.rate
        }
        return nil
    }

    private var currentConversionQuote: WalletQuoteRecord? {
        guard let quote else { return nil }
        let currentAmount = amountValue
        guard currentAmount > 0 else { return nil }
        guard let walletAmount = resolvedWalletDebitAmount else { return nil }
        let quoteSource = quote.sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let quoteTarget = quote.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard quoteSource == walletLedgerCurrency,
              quoteTarget == normalizedResolvedTargetCurrency,
              abs(quote.sourceAmount - walletAmount) <= max(0.01, walletAmount * 0.0001) else {
            return nil
        }
        if requiresRemittancePricingGuide, !quoteIncludesRemittancePricing(quote) {
            return nil
        }
        return quote
    }

    /// Quote suitable for submit/receipt locking; rejects stale pricing.
    private var submissionConversionQuote: WalletQuoteRecord? {
        guard let quote = currentConversionQuote else { return nil }
        guard isQuoteFresh(quote) else { return nil }
        return quote
    }

    private var requiresRemittancePricingGuide: Bool {
        // A beneficiary route is not quoteable until the user selects one.
        // This prevents background refreshes from asking the server to price an
        // empty bank/mobile-money route while the recipient sheet is opening.
        if destinationType == .beneficiary, selectedBeneficiary == nil {
            return false
        }
        guard resolvedQuoteDestinationRoute()?.trimmedNonEmpty != nil else { return false }
        return resolvedTargetCountryName()?.trimmedNonEmpty != nil
    }

    private var remittancePricingValidationError: String? {
        guard resolvedQuoteDestinationRoute()?.trimmedNonEmpty != nil else { return nil }
        if destinationType == .beneficiary, selectedBeneficiary == nil {
            return nil
        }
        guard resolvedTargetCountryName()?.trimmedNonEmpty == nil else { return nil }
        return destinationType == .beneficiary ?
            "This recipient is missing a country. Edit the recipient and save their destination country before sending." :
            "This recipient's payout method is missing a country. Update it in Payment Methods before sending."
    }

    private func quoteIncludesRemittancePricing(_ quote: WalletQuoteRecord) -> Bool {
        quote.corridorFeeAmount != nil || quote.totalDebitAmount != nil
    }

    private func resolvedTotalDebitAmount(for quote: WalletQuoteRecord?) -> Double? {
        guard let quote else { return nil }
        if let totalDebitAmount = quote.totalDebitAmount {
            return totalDebitAmount
        }
        if let corridorFeeAmount = quote.corridorFeeAmount {
            return quote.sourceAmount + corridorFeeAmount
        }
        return nil
    }

    private func isQuoteFresh(_ quote: WalletQuoteRecord) -> Bool {
        !quote.isExpired()
    }

    private var needsLiveConversionQuote: Bool {
        guard amountValue > 0 else { return false }
        // Do not produce a quote error before a saved recipient is selected.
        // The normal send validation presents the clearer recipient-selection
        // message, and a selected verified bank recipient can quote immediately.
        if destinationType == .beneficiary, selectedBeneficiary == nil {
            return false
        }
        if usesLocalAmountEntry {
            return true
        }
        if walletLedgerCurrency != normalizedResolvedTargetCurrency {
            return true
        }
        return resolvedTargetCountryName()?.trimmedNonEmpty != nil || resolvedQuoteDestinationRoute() != nil
    }

    private func ensureFreshConversionQuoteIfNeeded(forceRefresh: Bool) async -> Bool {
        guard needsLiveConversionQuote else { return true }
        if let remittancePricingValidationError {
            errorMessage = remittancePricingValidationError
            return false
        }

        conversionTask?.cancel()

        let hasAcceptableQuote = {
            guard !forceRefresh, let quote = submissionConversionQuote else { return false }
            guard requiresRemittancePricingGuide else { return true }
            return quoteIncludesRemittancePricing(quote)
        }()
        if hasAcceptableQuote { return true }

        quote = nil
        await performConversionQuoteFetch(forceRefresh: true)

        if let quote = submissionConversionQuote {
            if requiresRemittancePricingGuide, !quoteIncludesRemittancePricing(quote) {
                errorMessage = conversionError?.trimmedNonEmpty
                    ?? "Transfer pricing is unavailable for this route. Confirm the recipient country and delivery route, then try again."
                return false
            }
            return true
        }
        errorMessage = conversionError?.trimmedNonEmpty
            ?? "Live conversion rate is unavailable. Check your connection or edit the amount to retry."
        return false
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

    private var selectedBeneficiaryCacheKey: String = ""
    private var selectedBeneficiaryCache: BeneficiaryRecord?

    private var selectedBeneficiary: BeneficiaryRecord? {
        // Memoize — currentConversionQuote / route labels hit this many times per
        // SwiftUI pass. Re-running lane + country matching each time overflowed
        // the stack around transferRouteRecipientAmountLabel after recipient select.
        let key = "\(selectedBeneficiaryId)|\(currentTransferLane.rawValue)|\(destinationType.rawValue)|\(beneficiaries.count)"
        if key == selectedBeneficiaryCacheKey {
            return selectedBeneficiaryCache
        }
        let resolved: BeneficiaryRecord? = {
            guard let beneficiary = beneficiaries.first(where: { $0.id == selectedBeneficiaryId }) else {
                return nil
            }
            guard destinationType != .beneficiary ||
                    beneficiaryMatchesTransferLane(beneficiary, currentTransferLane) else {
                return nil
            }
            return beneficiary
        }()
        selectedBeneficiaryCacheKey = key
        selectedBeneficiaryCache = resolved
        return resolved
    }

    private func beneficiaryMatchesTransferLane(
        _ beneficiary: BeneficiaryRecord,
        _ lane: WalletTransferLane
    ) -> Bool {
        switch lane {
        case .mobileMoney:
            guard !isBankBeneficiary(beneficiary) else { return false }
            guard let country = remittanceCountryName(from: beneficiary.country)
                ?? inferredCountryFromPhone(beneficiary.phone) else {
                return false
            }
            return isAfriexLiveMobileMoneyCountry(country)
        case .bankAccount:
            guard isBankBeneficiary(beneficiary) else { return false }
            guard let country = remittanceCountryName(from: beneficiary.country) else {
                return false
            }
            return isSupportedBankRecipientCountry(country, beneficiary: beneficiary)
        case .appUser:
            return true
        }
    }

    private var selectedRecipient: BeneficiaryRecord? {
        selectedBeneficiary
    }

    private var selectedBeneficiaryIsBank: Bool {
        guard let selectedBeneficiary else { return false }
        return isBankBeneficiary(selectedBeneficiary)
    }

    /// Cards never receive Send Money. Kept empty so legacy `.card` destination paths stay closed.
    private var eligibleCardRecipientMethods: [PaymentMethodRecord] {
        []
    }

    /// App User bank/SWIFT receive routes from `getRecipientPayoutMethods` only (verified + ready).
    private var eligibleBankRecipientMethods: [PaymentMethodRecord] {
        recipientMethods.filter { method in
            fundingKind(for: method) == .bank && isProviderHostedRecipientMethodReady(method)
        }
    }

    private var selectedRecipientMethod: PaymentMethodRecord? {
        filteredRecipientMethods.first { recipientMethodIdentifier($0) == selectedRecipientMethodId }
    }

    /// Exact id match only. Never falls back through funding pickers — that path
    /// reads `fundingLocaleLockMessage` → `senderLocalCurrency` → here (stack overflow).
    private var selectedFundingMethodExact: PaymentMethodRecord? {
        fundingMethods.first { recipientMethodIdentifier($0) == selectedFundingMethodId }
    }

    private var selectedFundingMethod: PaymentMethodRecord? {
        selectedFundingMethodExact
    }

    private var transferFundingSourceType: String {
        if isProviderHostedWalletMode {
            if supportsStoredBalanceFunding && selectedFundingMethodId == Self.walletFundingId {
                return "PROVIDER_HOSTED_WALLET"
            }
            guard let method = selectedFundingMethod else { return "" }
            switch fundingKind(for: method) {
            case .card: return "EXTERNAL_CARD"
            case .bank: return "EXTERNAL_BANK"
            case .mobileMoney: return "EXTERNAL_MOBILE_MONEY"
            case .other: return ""
            }
        }
        // Legacy non-hosted path: never imply a stored wallet balance while custody is off.
        if supportsStoredBalanceFunding && selectedFundingMethodId == Self.walletFundingId {
            return destinationType == .beneficiary ? "MOBILE_MONEY" : "WALLET"
        }
        guard let method = selectedFundingMethod else {
            return ""
        }

        switch fundingKind(for: method) {
        case .card:
            return "EXTERNAL_CARD"
        case .bank:
            return "EXTERNAL_BANK"
        case .mobileMoney:
            return "EXTERNAL_MOBILE_MONEY"
        case .other:
            return ""
        }
    }

    private var selectedFundingMethodIdentifierForTransfer: String? {
        guard !(supportsStoredBalanceFunding && selectedFundingMethodId == Self.walletFundingId) else { return nil }
        guard let selectedFundingMethod else { return nil }
        return recipientMethodIdentifier(selectedFundingMethod)
    }

    private func resolvedFundingMethodIdForTransfer() -> String? {
        func normalizedMethodId(_ raw: String?) -> String? {
            guard let id = raw?.trimmedNonEmpty,
                  id != Self.walletFundingId,
                  id != "add_money",
                  id != "locale_locked" else {
                return nil
            }
            return id
        }

        if let selectedId = normalizedMethodId(selectedFundingMethodId),
           fundingMethods.contains(where: { recipientMethodIdentifier($0) == selectedId }) {
            return selectedId
        }

        // Prefer the cached App User list first. Avoid `fundingPickerOptions` here —
        // that computed property walks the locale gate, which used to re-enter
        // selectedFundingMethod via this fallback and overflow the stack.
        let optionPools = [appUserFundingOptions, activeFundingPickerOptions]
        for options in optionPools {
            if let option = options.first(where: { $0.isSelectable }),
               let id = normalizedMethodId(option.id),
               fundingMethods.contains(where: { recipientMethodIdentifier($0) == id }) {
                return id
            }
        }

        return nil
    }

    @discardableResult
    private func resolveFundingSelectionForTransfer() -> Bool {
        let pickerOptions = activeFundingPickerOptions
        if pickerOptions.contains(where: { $0.id == selectedFundingMethodId && $0.isSelectable }) {
            return true
        }
        guard let firstSelectable = pickerOptions.first(where: { $0.isSelectable }) else {
            syncFundingSelection()
            return false
        }
        if selectedFundingMethodId != firstSelectable.id {
            selectedFundingMethodId = firstSelectable.id
        }
        return true
    }

    private var activeFundingPickerOptions: [WalletFundingOption] {
        // Always prefer the cached list in hosted mode. Rebuilding
        // `fundingPickerOptions` inside SwiftUI body froze recipient selection.
        if isProviderHostedWalletMode {
            return appUserFundingOptions
        }
        return fundingPickerOptions
    }

    /// Cached funding rows for the active Send Money lane (MM / bank / App User).
    var displayedFundingOptions: [WalletFundingOption] {
        activeFundingPickerOptions
    }

    private var destinationValidationError: String? {
        if destinationType != .beneficiary,
           let recipientId = recipientUserId.trimmedNonEmpty,
           recipientId == currentUserId.trimmingCharacters(in: .whitespacesAndNewlines) {
            return "You cannot send money to yourself."
        }

        switch destinationType {
        case .wallet:
            guard recipientUserId.trimmedNonEmpty != nil else {
                return "Recipient user ID is required."
            }
            if isLoadingRecipientMethods {
                return "Loading recipient payment methods..."
            }
            if isProviderHostedWalletMode && !canSelectHostedAfriexRouteDestination {
                return "Recipient has not set up a verified bank account or mobile money number to receive."
            }
            if isProviderHostedWalletMode {
                guard selectedRecipientMethodId.trimmedNonEmpty != nil else {
                    return "Select how the member receives the money."
                }
                guard allRecipientWalletRouteMethods.contains(where: {
                    recipientMethodIdentifier($0) == selectedRecipientMethodId
                }) else {
                    return "Selected recipient route is no longer available. Choose another payment method."
                }
            }
            return nil
        case .beneficiary:
            guard !selectedBeneficiaryId.isEmpty else { return "Select a recipient." }
            guard let recipient = selectedRecipient else { return "Selected recipient is unavailable." }
            guard recipient.hasServerVerifiedStatus else {
                return isBankBeneficiary(recipient) ?
                    "This bank recipient needs verification. Review and verify the account before sending money." :
                    "This mobile money recipient needs verification. Review and verify the number and network before sending money."
            }
            if isBankBeneficiary(recipient) {
                guard let country = remittanceCountryName(from: recipient.country),
                      isSupportedBankRecipientCountry(country, beneficiary: recipient) else {
                    return "Bank recipients are limited to supported Local and SWIFT countries."
                }
            } else {
                let country = remittanceCountryName(from: recipient.country)
                    ?? inferredCountryFromPhone(recipient.phone)
                guard let country, isAfriexLiveMobileMoneyCountry(country) else {
                    return "Mobile money recipients are limited to supported corridor countries."
                }
            }
            return nil
        case .card:
            return "Cards cannot receive Send Money. Ask the member to save mobile money, a local bank, or a SWIFT payout route."
        case .bank:
            guard recipientUserId.trimmedNonEmpty != nil else {
                return "Recipient user ID is required."
            }
            if isLoadingRecipientMethods {
                return "Loading recipient payment methods..."
            }
            guard recipientHasPayoutAccount else {
                return "Recipient has not completed commerce payout setup for card or bank payouts."
            }
            guard canSelectBankDestination else {
                return "Recipient has no eligible bank payout method."
            }
            guard let method = selectedRecipientMethod,
                  eligibleBankRecipientMethods.contains(where: { recipientMethodIdentifier($0) == recipientMethodIdentifier(method) }) else {
                return "Select a recipient payout method."
            }
            return nil
        }
    }

    private func scheduleRecipientRoutingLookup() {
        recipientLookupTask?.cancel()
        recipientLookupGeneration += 1
        let generation = recipientLookupGeneration

        guard destinationType != .beneficiary else {
            clearRecipientRoutingState()
            return
        }
        guard let recipientId = recipientUserId.trimmedNonEmpty else {
            clearRecipientRoutingState()
            return
        }

        recipientLookupTask = Task { [weak self] in
            await self?.loadRecipientRouting(recipientUserId: recipientId, generation: generation)
        }
    }

    private func loadRecipientRouting(recipientUserId: String, generation: Int) async {
        let requestedRecipient = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestedRecipient.isEmpty else {
            clearRecipientRoutingState()
            recipientAutoCountry = nil
            scheduleConversionQuoteRefresh()
            return
        }

        isLoadingRecipientMethods = true
        recipientHasPayoutAccount = false
        recipientMethods = []
        selectedRecipientMethodId = ""
        appUserReceiveOptions = []
        selectedAppUserReceiveOptionId = ""
        // Clear immediately so the corridor card cannot keep the previous
        // member's country/currency while the new receive routes load.
        recipientAutoCountry = nil
        defer {
            if generation == recipientLookupGeneration { isLoadingRecipientMethods = false }
        }

        do {
            let methods = try await repository.fetchRecipientPaymentMethods(recipientUserId: requestedRecipient)

            guard !Task.isCancelled, generation == recipientLookupGeneration,
                  requestedRecipient == recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return
            }

            recipientMethods = methods
            // Only verified bank / SWIFT / mobile money receive routes count as a payout account.
            recipientHasPayoutAccount = methods.contains(where: isProviderHostedRecipientMethodReady)

            if isProviderHostedWalletMode && destinationType != .beneficiary {
                rebuildAppUserReceiveOptions()
                syncAppUserReceiveSelection()
            } else if let selected = selectedRecipientMethod,
                      filteredRecipientMethods.contains(where: { recipientMethodIdentifier($0) == recipientMethodIdentifier(selected) }) {
                // Keep current selection.
            } else {
                selectedRecipientMethodId = filteredRecipientMethods.first.map(recipientMethodIdentifier) ?? ""
            }

            recipientAutoCountry = methods.compactMap { remittanceCountryName(from: $0.country) }.first
            scheduleConversionQuoteRefresh()
        } catch {
            guard !Task.isCancelled, generation == recipientLookupGeneration,
                  requestedRecipient == recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return
            }
            recipientHasPayoutAccount = false
            recipientMethods = []
            selectedRecipientMethodId = ""
            appUserReceiveOptions = []
            selectedAppUserReceiveOptionId = ""
            recipientAutoCountry = nil
            errorMessage = AppErrorMapper.message(from: error)
            scheduleConversionQuoteRefresh()
        }
    }

    private func clearRecipientRoutingState() {
        isLoadingRecipientMethods = false
        recipientHasPayoutAccount = false
        recipientMethods = []
        selectedRecipientMethodId = ""
        appUserReceiveOptions = []
        selectedAppUserReceiveOptionId = ""
        recipientAutoCountry = nil
    }

    private func syncFundingSelection() {
        guard !isSyncingFundingSelection else { return }
        isSyncingFundingSelection = true
        defer { isSyncingFundingSelection = false }

        let pickerOptions = activeFundingPickerOptions
        if pickerOptions.contains(where: { $0.id == selectedFundingMethodId && $0.isSelectable }) {
            return
        }
        if let firstSelectable = pickerOptions.first(where: { $0.isSelectable }),
           firstSelectable.id != selectedFundingMethodId {
            selectedFundingMethodId = firstSelectable.id
            return
        }
        // Never auto-select a non-selectable option (e.g. greyed card leftover).
        selectedFundingMethodId = supportsStoredBalanceFunding ? Self.walletFundingId : ""
    }

    private func enforceWalletFundingForAppUserFlows() {
        guard supportsStoredBalanceFunding else { return }
        guard !supportsExternalFundingSelection else { return }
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

    private func applyTransactionBuckets(_ transactions: [WalletTransactionRecord]) {
        latestTransferTransactions = transactions
        recentAppUserActivity = transactions.filter(isAppUserTransaction)
        recentBankAccountActivity = transactions.filter(isBankAccountTransaction)
        recentMobileMoneyActivity = transactions.filter(isMobileMoneyTransaction)
    }

    private func refreshAfterSubmittedTransfer() async {
        guard !currentUserId.isEmpty else { return }

        if let refreshedSummary = try? await repository.fetchSummary(uid: currentUserId) {
            applySummary(refreshedSummary)
        }
        if let refreshedTransactions = try? await repository.fetchTransactions(uid: currentUserId, limit: 180) {
            applyTransactionBuckets(refreshedTransactions)
            await refreshActiveTransferState(from: refreshedTransactions)
            selectedRecentActivityId = recentMobileMoneyActivity.first?.id ?? ""
            selectedBankActivityId = recentBankAccountActivity.first?.id ?? ""
            selectedAppUserActivityId = recentAppUserActivity.first?.id ?? ""
            rebuildBeneficiaryRecencyMap(from: recentMobileMoneyActivity + recentBankAccountActivity)
            rebuildAppUserRecipients(from: recentAppUserActivity, directoryUsers: directoryUsers)
        }
        publishFinancialStateChange()
        scheduleConversionQuoteRefresh()
    }

    private func refreshActiveTransferState(
        from transactions: [WalletTransactionRecord],
        for lane: WalletTransferLane? = nil
    ) async {
        let lane = lane ?? currentTransferLane
        guard lane == currentTransferLane else { return }

        guard let payoutRequestId = activeTransferPayoutRequestId(from: transactions, for: lane) else {
            activeTransferPayoutRequestId = nil
            activeTransferReceipt = nil
            return
        }

        activeTransferPayoutRequestId = payoutRequestId
        do {
            let receipt = try await repository.fetchTransferReceipt(payoutRequestId: payoutRequestId)
            guard currentTransferLane == lane,
                  activeTransferPayoutRequestId == payoutRequestId else { return }
            applyActiveTransferReceipt(receipt)
        } catch {
            // The activity record is enough to keep the send lock active while a
            // receipt refresh is temporarily unavailable.
            guard currentTransferLane == lane,
                  activeTransferPayoutRequestId == payoutRequestId else { return }
            activeTransferReceipt = nil
        }
    }

    private func activeTransferPayoutRequestId(
        from transactions: [WalletTransactionRecord],
        for lane: WalletTransferLane
    ) -> String? {
        let pending = transactions.filter {
            $0.isPendingStatus && $0.payoutRequestId?.trimmedNonEmpty != nil
        }

        if let fundingMatch = pending.first(where: { transaction in
            transaction.isTransferFundingActivity &&
                transferFundingLane(for: transaction) == lane
        }) {
            return fundingMatch.payoutRequestId?.trimmedNonEmpty
        }

        return pending
            .filter { activeTransferLane(for: $0) == lane }
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            .first?
            .payoutRequestId?
            .trimmedNonEmpty
    }

    private func transferFundingLane(for transaction: WalletTransactionRecord) -> WalletTransferLane? {
        guard transaction.isTransferFundingActivity else { return nil }
        // Funding method and delivery lane are independent. A card or bank
        // collection for an App User transfer must never be shown as, or lock,
        // the Bank Account loop. Prefer the route persisted with the transfer.
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return .appUser
        }

        let route = normalizedTransactionRoute(transaction)
        if isBankTransactionRoute(route) {
            return .bankAccount
        }
        if route == "MOBILE_MONEY" || route == "MOBILEMONEY" || route == "MM" {
            return .mobileMoney
        }

        if let beneficiaryId = transaction.beneficiaryId?.trimmedNonEmpty,
           let beneficiary = beneficiaries.first(where: { $0.id == beneficiaryId }) {
            return isBankBeneficiary(beneficiary) ? .bankAccount : .mobileMoney
        }
        if transaction.beneficiaryPhone?.trimmedNonEmpty != nil {
            return .mobileMoney
        }

        // Older pending activities may lack route metadata. Do not infer their
        // lane from the screen currently open, because that would cross-lock a
        // different send loop. The server remains the concurrency authority.
        return nil
    }

    private var transferLaneForCurrentDestination: WalletTransferLane {
        if destinationType == .beneficiary {
            return selectedBeneficiaryIsBank ? .bankAccount : .mobileMoney
        }
        return .appUser
    }

    private func activeTransferLane(for transaction: WalletTransactionRecord) -> WalletTransferLane? {
        if let fundingLane = transferFundingLane(for: transaction) {
            return fundingLane
        }
        // An app-user transfer remains in the app-user loop even when the
        // recipient's final delivery route is bank or mobile money.
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return .appUser
        }
        let route = normalizedTransactionRoute(transaction)
        if isBankTransactionRoute(route) {
            return .bankAccount
        }
        if route == "MOBILE_MONEY" || route == "MOBILEMONEY" || route == "MM" {
            return .mobileMoney
        }
        if isBankAccountTransaction(transaction) {
            return .bankAccount
        }
        if isMobileMoneyTransaction(transaction) {
            return .mobileMoney
        }
        if isAppUserTransaction(transaction) {
            return .appUser
        }
        return nil
    }

    private func applyActiveTransferReceipt(_ receipt: WalletTransferReceiptRecord) {
        let payoutRequestId = receipt.payoutRequestId?.trimmedNonEmpty
        if receipt.progressState.isTerminal {
            if activeTransferPayoutRequestId == payoutRequestId {
                activeTransferPayoutRequestId = nil
                activeTransferReceipt = nil
            }
            return
        }

        activeTransferPayoutRequestId = payoutRequestId
        activeTransferReceipt = receipt
    }

    private func pendingActiveTransferReceiptFallback(
        payoutRequestId: String
    ) -> WalletTransferReceiptRecord {
        let activity = latestTransferTransactions.first {
            $0.payoutRequestId?.trimmedNonEmpty == payoutRequestId
        }
        let lane: WalletTransferReceiptLane
        switch currentTransferLane {
        case .appUser: lane = .appUser
        case .mobileMoney: lane = .mobileMoney
        case .bankAccount: lane = .bankAccount
        }
        let deliveryMethod: String
        switch lane {
        case .appUser: deliveryMethod = "App user receive route"
        case .mobileMoney: deliveryMethod = "Mobile money"
        case .bankAccount: deliveryMethod = "Bank account"
        }

        return WalletTransferReceiptRecord(
            id: "pending_\(payoutRequestId)",
            payoutRequestId: payoutRequestId,
            lane: lane,
            progressState: .inProgress,
            amount: abs(activity?.amount ?? 0),
            currency: summary.currency,
            transferFeeAmount: nil,
            transferFeeCurrency: nil,
            totalDebitAmount: nil,
            totalDebitCurrency: nil,
            localAmount: nil,
            localCurrency: nil,
            recipientName: activity?.recipientName?.trimmedNonEmpty ?? "Recipient",
            recipientDetail: activity?.beneficiaryPhone?.trimmedNonEmpty,
            recipientCountry: activity?.recipientCountry,
            deliveryMethod: deliveryMethod,
            deliveryRoute: lane.rawValue,
            fundingMethod: "Saved funding method",
            recipientGets: nil,
            customerName: nil,
            customerEmail: nil,
            customerPhone: nil,
            reference: payoutRequestId,
            providerReference: nil,
            status: "PENDING_PROVIDER",
            providerStatus: "PENDING",
            statusMessage: "Transfer is in progress. We are refreshing the latest delivery status.",
            createdAt: activity?.createdAt ?? Date(),
            updatedAt: Date()
        )
    }

    private func isAppUserTransaction(_ transaction: WalletTransactionRecord) -> Bool {
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return true
        }
        if isBankAccountTransaction(transaction) || isMobileMoneyTransaction(transaction) {
            return false
        }
        let normalizedTitle = transaction.title.lowercased()
        let normalizedType = transaction.type.lowercased()
        let normalizedSource = (transaction.source ?? "").lowercased()
        let normalizedNote = (transaction.note ?? "").lowercased()
        return normalizedTitle.contains("send")
            || normalizedTitle.contains("transfer")
            || normalizedTitle.contains("payout")
            || normalizedType.contains("sent")
            || normalizedType.contains("transfer")
            || normalizedType.contains("payout")
            || normalizedSource.contains("wallet")
            || normalizedSource.contains("payout")
            || normalizedNote.contains("wallet withdrawal")
    }

    private func isMobileMoneyTransaction(_ transaction: WalletTransactionRecord) -> Bool {
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return false
        }
        if transaction.isTransferFundingActivity {
            return false
        }
        // Delivery lane wins over funding copy like "Transfer (bank funding)".
        if isExplicitMobileMoneyDelivery(transaction) {
            return true
        }
        if isBankAccountTransaction(transaction) {
            return false
        }
        let normalizedTitle = transaction.title.lowercased()
        let normalizedType = transaction.type.lowercased()
        let normalizedSource = (transaction.source ?? "").lowercased()
        let normalizedNote = (transaction.note ?? "").lowercased()
        let normalizedRoute = normalizedTransactionRoute(transaction)
        return normalizedSource.contains("mobile")
            || normalizedSource.contains("beneficiary")
            || normalizedSource.contains("recipient")
            || normalizedRoute == "MOBILE_MONEY"
            || normalizedTitle.contains("mobile money")
            || normalizedType.contains("mobile")
            || normalizedNote.contains("mobile money")
            || transaction.beneficiaryId?.trimmedNonEmpty != nil
            || transaction.beneficiaryPhone?.trimmedNonEmpty != nil
    }

    private func isBankAccountTransaction(_ transaction: WalletTransactionRecord) -> Bool {
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return false
        }
        // ACH/card funding for a mobile-money payout is still a mobile-money send.
        if isExplicitMobileMoneyDelivery(transaction) {
            return false
        }
        if transaction.isBankTransferFundingActivity {
            return true
        }
        if transaction.isTransferFundingActivity {
            return false
        }
        if let beneficiaryId = transaction.beneficiaryId?.trimmedNonEmpty,
           let beneficiary = beneficiaries.first(where: { $0.id == beneficiaryId }),
           isBankBeneficiary(beneficiary) {
            return true
        }
        let normalizedRoute = normalizedTransactionRoute(transaction)
        if isBankTransactionRoute(normalizedRoute) {
            return true
        }
        let combined = [
            transaction.title,
            transaction.type,
            transaction.source ?? "",
            transaction.note ?? ""
        ]
        .joined(separator: " ")
        .lowercased()
        return combined.contains("bank transfer")
            || combined.contains("bank payout")
            || combined.contains("bank account transfer")
            || combined.contains("bank account delivery")
            || combined.contains("bank deposit")
            || combined.contains("swift")
            || combined.contains("iban")
            || (combined.contains("beneficiary") && combined.contains("bank"))
            || (combined.contains("hosted-wallet transfer") && combined.contains("bank"))
    }

    /// True when server/source fields say the payout destination is mobile money,
    /// even if the title mentions bank/card funding.
    private func isExplicitMobileMoneyDelivery(_ transaction: WalletTransactionRecord) -> Bool {
        let route = normalizedTransactionRoute(transaction)
        if route == "MOBILE_MONEY" || route == "MOBILEMONEY" || route == "MM" {
            return true
        }
        let source = (transaction.source ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return source == "MOBILE_MONEY"
            || source == "EXTERNAL_MOBILE_MONEY"
            || source.contains("MOBILE_MONEY")
    }

    private func isBankTransactionRoute(_ route: String) -> Bool {
        route == "BANK" ||
            route == "BANK_ACCOUNT" ||
            route == "LOCAL_BANK" ||
            route == "SWIFT" ||
            route == "WIRE"
    }

    private func normalizedTransactionRoute(_ transaction: WalletTransactionRecord) -> String {
        transaction.destinationRoute?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_") ?? ""
    }

    /// `getRecipientPayoutMethods` returns only enabled, server-verified receive routes and
    /// omits phone numbers, holder names, and provider IDs. Both receive + route flags are
    /// required (same as Payment Methods readiness / server assertReadyAppUserReceiveRoute).
    private func isProviderHostedRecipientMethodReady(_ method: PaymentMethodRecord) -> Bool {
        let status = (method.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status == "DISABLED" || status == "REVOKED" {
            return false
        }
        switch fundingKind(for: method) {
        case .mobileMoney, .bank:
            guard method.appUserReceiveRouteVerified == true,
                  method.accountRouteVerified == true,
                  method.payoutReady != false,
                  let country = remittanceCountryName(from: method.country) else { return false }
            if fundingKind(for: method) == .mobileMoney {
                return isAfriexLiveMobileMoneyCountry(country)
            }
            return isSwiftBankMethod(method) ? isAfriexSwiftPayoutCountry(country) : isAfriexLocalBankPayoutCountry(country)
        case .card, .other:
            return false
        }
    }

    private func providerHostedRecipientMethodLabel(_ method: PaymentMethodRecord) -> String {
        switch fundingKind(for: method) {
        case .mobileMoney:
            let network = method.network?.trimmedNonEmpty
                ?? method.brand?.trimmedNonEmpty
                ?? "Mobile Money"
            let phone = method.phoneNumber?.trimmedNonEmpty
                ?? method.last4?.trimmedNonEmpty.map { "••••\($0)" }
                ?? "saved number"
            let country = canonicalCountryName(from: method.country) ?? "recipient route"
            return "\(network) • \(phone) • \(country)"
        case .bank:
            let bank = method.bankName?.trimmedNonEmpty
                ?? (isSwiftBankMethod(method) ? "SWIFT payout" : "Bank payout")
            let tail = method.last4?.trimmedNonEmpty
                ?? method.accountNumber?.suffix(4).description
                ?? "saved account"
            let country = canonicalCountryName(from: method.country) ?? "recipient route"
            return "\(bank) • ••••\(tail) • \(country)"
        case .card, .other:
            return fundingMethodTitle(method)
        }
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
        guard fundingKind(for: method) == .card else { return false }
        let hasStripePm =
            method.chargePaymentMethodId?.trimmedNonEmpty != nil
            || method.stripePaymentMethodId?.trimmedNonEmpty != nil
        guard hasStripePm else { return false }
        if method.requiresRelinkForCharges == true { return false }
        return true
    }

    private func cardFundingIneligibilityReason(_ method: PaymentMethodRecord) -> String? {
        if isChargeReadyCardFundingMethod(method) { return nil }
        if method.requiresRelinkForCharges == true {
            return "Re-link this card in Payment Methods before using it to fund Send Money."
        }
        return "Link this card for charges in Payment Methods to fund Send Money (including mobile money payouts)."
    }

    private func isAchVerifiedBankFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        guard method.requiresRelinkForCharges != true else { return false }
        let sourceStatus = (method.chargeSourceStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return method.chargeSourceId?.trimmedNonEmpty != nil && sourceStatus == "verified"
    }

    /// Bank funding is verified US ACH only and always debits USD. SWIFT is payout-only.
    private func isUsAchFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        guard fundingKind(for: method) == .bank else { return false }
        guard !isSwiftBankMethod(method) else { return false }
        guard GlobalWalletRepository.isUnitedStatesCountry(method.country) else { return false }
        return isAchVerifiedBankFundingMethod(method)
    }

    /// Mobile money collection cannot fund Local Bank or SWIFT delivery.
    private var deliveryBlocksMobileMoneyFunding: Bool {
        switch destinationType {
        case .beneficiary:
            return selectedBeneficiaryIsBank
        case .bank:
            return true
        case .wallet:
            guard let method = allRecipientWalletRouteMethods.first(where: {
                recipientMethodIdentifier($0) == selectedRecipientMethodId
            }) else { return false }
            return fundingKind(for: method) == .bank
        default:
            return false
        }
    }

    private static let mobileMoneyFundingBlockedForBankDeliveryMessage =
        "Mobile money funding is not available for bank or SWIFT delivery. Use a charge-ready card or a verified US bank (ACH)."

    private func normalizedPaymentMethodProviderChannel(_ method: PaymentMethodRecord) -> String {
        let raw = (method.providerChannel ?? method.afriexProviderChannel ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if raw == "SWIFT" || raw == "WIRE" { return "SWIFT" }
        if raw == "BANK_ACCOUNT" || raw == "BANK" { return "BANK_ACCOUNT" }
        return raw
    }

    /// SWIFT international wire — Afriex WITHDRAW/payout only (not deposit/funding).
    private func isSwiftBankMethod(_ method: PaymentMethodRecord) -> Bool {
        guard fundingKind(for: method) == .bank else { return false }
        let channel = normalizedPaymentMethodProviderChannel(method)
        if channel == "SWIFT" {
            return true
        }
        if channel == "BANK_ACCOUNT" { return false }
        guard let country = remittanceCountryName(from: method.country) else {
            return false
        }
        return isSwiftOnlyPayoutCountry(country)
    }

    private func isSwiftOnlyPayoutCountry(_ country: String) -> Bool {
        let canonical = remittanceCountryName(from: country) ?? country
        if MobileMoneyCountryProfile.swiftOnlyPayoutCountrySet.contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.swiftOnlyPayoutRegionCodeSet.contains(region)
    }

    private func isAfriexLocalBankPayoutCountry(_ country: String) -> Bool {
        let canonical = remittanceCountryName(from: country) ?? country
        if Set(MobileMoneyCountryProfile.bankPayoutCountries).contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.bankPayoutRegionCodeSet.contains(region)
    }

    private func isAfriexSwiftPayoutCountry(_ country: String) -> Bool {
        let canonical = remittanceCountryName(from: country) ?? country
        if MobileMoneyCountryProfile.swiftPayoutCountries.contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.swiftPayoutCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == region
        }
    }

    private func isSupportedBankRecipientCountry(_ country: String, beneficiary: BeneficiaryRecord) -> Bool {
        resolvedBankProviderChannel(for: beneficiary) == "SWIFT" ?
            isAfriexSwiftPayoutCountry(country) : isAfriexLocalBankPayoutCountry(country)
    }

    private func isAfriexLiveMobileMoneyCountry(_ country: String) -> Bool {
        let canonical = remittanceCountryName(from: country) ?? country
        if Set(MobileMoneyCountryProfile.liveCorridorCountries).contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.liveCorridorRegionCodeSet.contains(region)
    }

    private func mobileMoneyFundingCountry(for method: PaymentMethodRecord) -> String? {
        canonicalCountryName(from: method.country) ?? inferredCountryFromPhone(method.phoneNumber)
    }

    private func mobileMoneyFundingIneligibilityReason(_ method: PaymentMethodRecord) -> String? {
        if deliveryBlocksMobileMoneyFunding {
            return Self.mobileMoneyFundingBlockedForBankDeliveryMessage
        }
        guard method.phoneOwnershipVerified == true else {
            return "Complete mobile money verification in Payment Methods first."
        }
        guard normalizedVerificationStatus(method) == "VERIFIED" else {
            return "Mobile money verification is not complete yet."
        }
        guard let country = mobileMoneyFundingCountry(for: method) else {
            return "This mobile money method needs a supported collection country."
        }
        guard isMobileMoneyDepositCountry(country) else {
            return MobileMoneyCountryProfile.mobileMoneyDepositUnavailableMessage(for: country)
        }
        return nil
    }

    private func isMobileMoneyDepositCountry(_ country: String) -> Bool {
        MobileMoneyCountryProfile.supportsMobileMoneyDeposit(in: remittanceCountryName(from: country) ?? country)
    }

    private func bankFundingIneligibilityReason(_ method: PaymentMethodRecord) -> String? {
        if isSwiftBankMethod(method) {
            return "SWIFT banks cannot fund Send Money—SWIFT is payout-only. Fund with a charge-ready card, a verified US bank (ACH), or mobile money."
        }
        if isUsAchFundingMethod(method) { return nil }
        if method.country?.trimmedNonEmpty == nil {
            return "This bank needs a country before it can fund transfers."
        }
        if !GlobalWalletRepository.isUnitedStatesCountry(method.country) {
            return "Bank funding is available for verified US bank accounts (ACH) only. This bank can still receive payouts."
        }
        if method.appUserReceiveRouteVerified == true, method.chargeSourceId?.trimmedNonEmpty == nil {
            return "This bank is saved for receiving only. Use Link US bank in Payment Methods to pay by ACH."
        }
        return "Verify this US bank for ACH in Payment Methods before funding Send Money."
    }

    private func isProviderVerifiedMobileMoneyFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        mobileMoneyFundingIneligibilityReason(method) == nil
    }

    private func isFundingMethodEligibleForMobileTransfer(_ method: PaymentMethodRecord) -> Bool {
        let identifier = recipientMethodIdentifier(method)
        guard !identifier.isEmpty else { return false }

        switch fundingKind(for: method) {
        case .card:
            return isChargeReadyCardFundingMethod(method)
        case .bank:
            return isUsAchFundingMethod(method)
        case .mobileMoney:
            return isProviderVerifiedMobileMoneyFundingMethod(method)
        case .other:
            return false
        }
    }

    private func isHostedWalletExternalFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        switch fundingKind(for: method) {
        case .card:
            return isChargeReadyCardFundingMethod(method)
        case .bank:
            return isUsAchFundingMethod(method)
        case .mobileMoney:
            return isProviderVerifiedMobileMoneyFundingMethod(method)
        case .other:
            return false
        }
    }

    /// Verified funding methods for the sender, filtered like Android
    /// (`listEligibleFundingMethods` + locale gate + delivery compatibility).
    private func eligibleSenderFundingMethods(forDelivery: Bool) -> [PaymentMethodRecord] {
        // Locale lock + delivery block are loop-invariant. Computing them once
        // avoids re-entering phone/country inference on every sort comparison
        // when SwiftUI re-renders after recipient selection.
        guard fundingLocaleLockMessage == nil else { return [] }
        let blocksMobileMoneyFunding = deliveryBlocksMobileMoneyFunding
        let homeCountry = remittanceCountryName(from: summary.country)
            ?? remittanceCountryName(from: hostedWalletProvisioningReadiness?.country)
            ?? inferredCountryFromPhone(hostedWalletProvisioningReadiness?.phoneNumber)
        let localCurrency = localeGateLocalCurrency

        let decorated: [(method: PaymentMethodRecord, priority: Int, title: String, subtitle: String)] =
            fundingMethods.map { method in
                (
                    method,
                    fundingDisplayPriority(for: method),
                    fundingMethodTitle(method).lowercased(),
                    fundingMethodSubtitle(method).lowercased()
                )
            }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                if lhs.title != rhs.title { return lhs.title < rhs.title }
                return lhs.subtitle < rhs.subtitle
            }

        return decorated.compactMap { entry in
            let method = entry.method
            guard isHostedWalletExternalFundingMethod(method) else { return nil }
            guard fundingMethodMatchesSenderLocale(
                method,
                homeCountry: homeCountry,
                localCurrency: localCurrency,
                localeLocked: false
            ) else { return nil }
            if forDelivery {
                if fundingKind(for: method) == .mobileMoney, blocksMobileMoneyFunding {
                    return nil
                }
                if ineligibleFundingReasonForHostedWallet(method) != nil {
                    return nil
                }
            }
            return method
        }
    }

    /// Profile country and local currency must agree before funding unlocks.
    /// Cards have no country; ACH banks are US-only; mobile money must match the home country.
    var fundingLocaleLockMessage: String? {
        // Use localeGateLocalCurrency (not senderLocalCurrency via pickers) so this
        // never re-enters fundingPickerOptions / eligibleSenderFundingMethods.
        let local = localeGateLocalCurrency
        let profileCountry = remittanceCountryName(from: summary.country)
            ?? remittanceCountryName(from: hostedWalletProvisioningReadiness?.country)
        let profileName = profileCountry ?? "your profile country"
        let profileCurrency = profileCountry.flatMap { currencyCode(forCountry: $0) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if let profileCurrency, local != profileCurrency {
            return "Funding is locked: your local currency (\(local)) doesn't match your profile country (\(profileName), \(profileCurrency)). Switch the local currency to \(profileCurrency) or update your profile country."
        }
        if let phone = hostedWalletProvisioningReadiness?.phoneNumber?.trimmedNonEmpty,
           let phoneCountry = inferredCountryFromPhone(phone),
           let phoneCurrency = currencyCode(forCountry: phoneCountry),
           local != phoneCurrency {
            return "Funding is locked: your local currency (\(local)) doesn't match the country of your profile phone number (\(phoneCountry), \(phoneCurrency)). Update your profile phone or country so they match."
        }
        return nil
    }

    private func fundingMethodMatchesSenderLocale(_ method: PaymentMethodRecord) -> Bool {
        fundingMethodMatchesSenderLocale(
            method,
            homeCountry: remittanceCountryName(from: summary.country)
                ?? remittanceCountryName(from: hostedWalletProvisioningReadiness?.country)
                ?? inferredCountryFromPhone(hostedWalletProvisioningReadiness?.phoneNumber),
            localCurrency: localeGateLocalCurrency,
            localeLocked: fundingLocaleLockMessage != nil
        )
    }

    private func fundingMethodMatchesSenderLocale(
        _ method: PaymentMethodRecord,
        homeCountry: String?,
        localCurrency: String,
        localeLocked: Bool
    ) -> Bool {
        guard !localeLocked else { return false }
        let local = localCurrency
        switch fundingKind(for: method) {
        case .card:
            return true
        case .mobileMoney:
            guard let methodCountry = mobileMoneyFundingCountry(for: method) else { return false }
            let methodCurrency = canonicalIsoCurrencyCode(method.currency)
                ?? currencyCode(forCountry: methodCountry)
            guard let homeCountry, remittanceCountryName(from: methodCountry) == homeCountry else {
                return false
            }
            return methodCurrency == local
        case .bank:
            // US ACH only — only a US-profile sender can fund with it.
            guard isUsAchFundingMethod(method) else { return false }
            guard let homeCountry, GlobalWalletRepository.isUnitedStatesCountry(homeCountry) else {
                return false
            }
            return local == "USD"
        case .other:
            return false
        }
    }

    private func isFundingCompatibleWithCurrentDelivery(_ method: PaymentMethodRecord) -> Bool {
        if ineligibleFundingReasonForHostedWallet(method) != nil {
            return false
        }
        if fundingKind(for: method) == .mobileMoney, deliveryBlocksMobileMoneyFunding {
            return false
        }
        return true
    }

    private func isHostedWalletCardFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        isChargeReadyCardFundingMethod(method)
    }

    private func ineligibleFundingReasonForHostedWallet(_ method: PaymentMethodRecord) -> String? {
        switch fundingKind(for: method) {
        case .card:
            return cardFundingIneligibilityReason(method)
        case .bank:
            return bankFundingIneligibilityReason(method)
        case .mobileMoney:
            return mobileMoneyFundingIneligibilityReason(method)
        case .other:
            return "This method type is not supported for funding."
        }
    }

    private func ineligibleFundingReasonForMobileTransfer(_ method: PaymentMethodRecord) -> String? {
        if isProviderHostedWalletMode {
            return ineligibleFundingReasonForHostedWallet(method)
        }
        switch fundingKind(for: method) {
        case .card:
            return cardFundingIneligibilityReason(method)
        case .bank:
            return bankFundingIneligibilityReason(method)
        case .mobileMoney:
            return mobileMoneyFundingIneligibilityReason(method)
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
        return AppErrorMapper.neutralizingPartnerNames(base)
    }

    private func fundingMethodSubtitle(_ method: PaymentMethodRecord) -> String {
        switch fundingKind(for: method) {
        case .card:
            let tail = method.last4?.trimmedNonEmpty ?? "****"
            return "Card • ••••\(tail)"
        case .bank:
            let tail = method.last4?.trimmedNonEmpty ?? method.accountNumber?.suffix(4).description ?? "****"
            if isSwiftBankMethod(method) {
                return "SWIFT (payout only) • ••••\(tail)"
            }
            return "Local bank • ••••\(tail)"
        case .mobileMoney:
            let phone = method.phoneNumber?.trimmedNonEmpty ?? "Unknown number"
            return "Mobile Money • \(phone)"
        case .other:
            return (method.type ?? "Method").uppercased()
        }
    }

    private func fundingMethodSortComparator(_ lhs: PaymentMethodRecord, _ rhs: PaymentMethodRecord) -> Bool {
        let leftPriority = fundingDisplayPriority(for: lhs)
        let rightPriority = fundingDisplayPriority(for: rhs)
        if leftPriority != rightPriority {
            return leftPriority < rightPriority
        }

        let leftTitle = fundingMethodTitle(lhs).lowercased()
        let rightTitle = fundingMethodTitle(rhs).lowercased()
        if leftTitle != rightTitle {
            return leftTitle < rightTitle
        }
        return fundingMethodSubtitle(lhs).lowercased() < fundingMethodSubtitle(rhs).lowercased()
    }

    private func fundingDisplayPriority(for method: PaymentMethodRecord) -> Int {
        switch fundingKind(for: method) {
        case .card:
            // Stripe card charge is the preferred funding rail for mobile-money payouts.
            return isChargeReadyCardFundingMethod(method) ? 0 : 4
        case .mobileMoney:
            return isProviderVerifiedMobileMoneyFundingMethod(method) ? 1 : 5
        case .bank:
            return isUsAchFundingMethod(method) ? 2 : 6
        case .other:
            return 7
        }
    }

    private func containsMobileMoneyFundingOption(in options: [WalletFundingOption]) -> Bool {
        options.contains { option in
            guard option.id != Self.walletFundingId else { return false }
            return option.title.localizedCaseInsensitiveContains("mobile")
                || option.subtitle.localizedCaseInsensitiveContains("Mobile Money")
        }
    }

    private func containsExternalFundingOption(in options: [WalletFundingOption]) -> Bool {
        options.contains { option in
            option.id != Self.walletFundingId && option.id != "add_money"
        }
    }

    private func normalizedPhoneKey(_ value: String) -> String {
        value.filter(\.isNumber)
    }

    private func scheduleConversionQuoteRefresh() {
        guard !isBeneficiaryPickerPresented else { return }
        conversionTask?.cancel()
        conversionError = nil
        toCurrency = resolvedTargetCurrencyCode()

        // A route is only priceable after its own recipient is selected. This
        // keeps a lane switch from sending a stale Mobile Money draft to Bank.
        guard amountValue > 0, needsLiveConversionQuote || usesLocalAmountEntry else {
            quote = nil
            amountEntryConversionQuote = nil
            return
        }

        let requestedAmount = amountValue
        let requestedEntryCurrency = amountEntryCurrency
        let requestedFrom = walletLedgerCurrency
        let requestedTo = resolvedTargetCurrencyCode()
        let requestedLane = currentTransferLane
        conversionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            await self?.performConversionQuoteFetch(
                expectedAmount: requestedAmount,
                expectedEntryCurrency: requestedEntryCurrency,
                expectedFromCurrency: requestedFrom,
                expectedToCurrency: requestedTo,
                expectedTransferLane: requestedLane
            )
        }
    }

    private func performConversionQuoteFetch(
        expectedAmount: Double? = nil,
        expectedEntryCurrency: String? = nil,
        expectedFromCurrency: String? = nil,
        expectedToCurrency: String? = nil,
        expectedTransferLane: WalletTransferLane? = nil,
        forceRefresh: Bool = false
    ) async {
        guard !isBeneficiaryPickerPresented else { return }
        let entryAmount = amountValue
        guard expectedTransferLane == nil || expectedTransferLane == currentTransferLane else {
            return
        }
        guard entryAmount > 0 else {
            quote = nil
            amountEntryConversionQuote = nil
            conversionError = nil
            return
        }
        guard needsLiveConversionQuote || usesLocalAmountEntry else {
            quote = nil
            amountEntryConversionQuote = nil
            conversionError = nil
            return
        }

        let transferLane = currentTransferLane
        let entryCurrency = amountEntryCurrency
        let from = walletLedgerCurrency
        let to = resolvedTargetCurrencyCode()
        let destinationCountry = resolvedTargetCountryName()
        let destinationRoute = resolvedQuoteDestinationRoute()
        let providerChannel = resolvedQuoteProviderChannel()
        let fundingSourceType = transferFundingSourceType.trimmedNonEmpty
        let recipientSelectionKey = quoteRecipientSelectionKey
        toCurrency = to
        if let expectedAmount, abs(expectedAmount - entryAmount) > 0.000_001 {
            return
        }
        if let expectedEntryCurrency, expectedEntryCurrency != entryCurrency {
            return
        }
        if let expectedFromCurrency, expectedFromCurrency != from {
            return
        }
        if let expectedToCurrency, expectedToCurrency != to {
            return
        }

        guard from.count >= Constants.minCurrencyLength,
              to.count >= Constants.minCurrencyLength else {
            quote = nil
            amountEntryConversionQuote = nil
            conversionError = "Destination currency is unavailable for this recipient."
            return
        }

        if destinationRoute?.trimmedNonEmpty != nil,
           destinationCountry?.trimmedNonEmpty == nil {
            quote = nil
            amountEntryConversionQuote = nil
            conversionError = destinationType == .beneficiary ?
                "This recipient is missing a country. Edit the recipient and save their destination country before sending." :
                "This recipient's payout method is missing a country. Update it in Payment Methods before sending."
            return
        }

        isFetchingQuote = true
        defer { isFetchingQuote = false }

        do {
            let walletAmount: Double
            if entryCurrency == from {
                amountEntryConversionQuote = nil
                walletAmount = entryAmount
            } else {
                let entryFx = try await repository.getQuote(
                    amount: entryAmount,
                    fromCurrency: entryCurrency,
                    toCurrency: from
                )
                guard !Task.isCancelled,
                      isCurrentQuoteRequest(
                        amount: entryAmount,
                        entryCurrency: entryCurrency,
                        fromCurrency: from,
                        toCurrency: to,
                        destinationCountry: destinationCountry,
                        destinationRoute: destinationRoute,
                        providerChannel: providerChannel,
                        fundingSourceType: fundingSourceType,
                        recipientSelectionKey: recipientSelectionKey,
                        transferLane: transferLane
                      ) else {
                    return
                }
                amountEntryConversionQuote = entryFx
                walletAmount = entryFx.recipientAmount
                guard walletAmount >= Self.minimumTransferAmount else {
                    quote = nil
                    conversionError = transferMinimumMessage
                    return
                }
            }

            guard hasMinimumTransferAmount || walletAmount >= Self.minimumTransferAmount else {
                quote = nil
                conversionError = nil
                return
            }

            // Every lane prices through getWalletTransferQuote once a verified route is selected.
            guard let quoteRoute = destinationRoute?.trimmedNonEmpty else {
                quote = nil
                conversionError = nil
                return
            }
            let fetchedQuote = try await repository.getTransferQuote(
                amount: walletAmount,
                fromCurrency: from,
                toCurrency: to,
                destinationCountry: destinationCountry,
                destinationRoute: quoteRequestRoute(forDisplayRoute: quoteRoute),
                providerChannel: providerChannel,
                fundingSourceType: fundingSourceType,
                fundingPaymentMethodId: resolvedFundingMethodIdForTransfer(),
                recipientContext: quoteRecipientContext(lane: transferLane)
            )
            guard !Task.isCancelled,
                  isCurrentQuoteRequest(
                    amount: entryAmount,
                    entryCurrency: entryCurrency,
                    fromCurrency: from,
                    toCurrency: to,
                    destinationCountry: destinationCountry,
                    destinationRoute: destinationRoute,
                    providerChannel: providerChannel,
                    fundingSourceType: fundingSourceType,
                    recipientSelectionKey: recipientSelectionKey,
                    transferLane: transferLane
                  ) else {
                return
            }
            quote = fetchedQuote
            conversionError = nil
            refreshFundingEstimateRateIfNeeded()
        } catch {
            guard !Task.isCancelled,
                  isCurrentQuoteRequest(
                    amount: entryAmount,
                    entryCurrency: entryCurrency,
                    fromCurrency: from,
                    toCurrency: to,
                    destinationCountry: destinationCountry,
                    destinationRoute: destinationRoute,
                    providerChannel: providerChannel,
                    fundingSourceType: fundingSourceType,
                    recipientSelectionKey: recipientSelectionKey,
                    transferLane: transferLane
                  ) else {
                return
            }
            quote = nil
            if usesLocalAmountEntry {
                amountEntryConversionQuote = nil
            }
            conversionError = AppErrorMapper.message(from: error)
        }
    }

    /// A late quote result for a previously selected recipient must never replace
    /// the current recipient's verified route or display an outdated error.
    private func isCurrentQuoteRequest(
        amount: Double,
        entryCurrency: String,
        fromCurrency: String,
        toCurrency: String,
        destinationCountry: String?,
        destinationRoute: String?,
        providerChannel: String?,
        fundingSourceType: String?,
        recipientSelectionKey: String,
        transferLane: WalletTransferLane
    ) -> Bool {
        !isBeneficiaryPickerPresented &&
            currentTransferLane == transferLane &&
            abs(amountValue - amount) <= 0.000_001 &&
            amountEntryCurrency == entryCurrency &&
            walletLedgerCurrency == fromCurrency &&
            resolvedTargetCurrencyCode() == toCurrency &&
            resolvedTargetCountryName() == destinationCountry &&
            resolvedQuoteDestinationRoute() == destinationRoute &&
            resolvedQuoteProviderChannel() == providerChannel &&
            transferFundingSourceType.trimmedNonEmpty == fundingSourceType &&
            quoteRecipientSelectionKey == recipientSelectionKey
    }

    private func quoteRecipientContext(lane: WalletTransferLane) -> [String: Any] {
        var context: [String: Any] = [
            "transferLane": lane.rawValue
        ]
        // getWalletTransferQuote loads the saved recipient or member route from `recipientId`
        // and stores it on the quote; initiateTransfer rejects a quote whose recipient differs.
        switch destinationType {
        case .beneficiary:
            if let beneficiaryId = selectedBeneficiaryId.trimmedNonEmpty {
                context["beneficiaryId"] = beneficiaryId
                context["recipientId"] = beneficiaryId
            }
        case .wallet, .bank, .card:
            if let recipientId = recipientUserId.trimmedNonEmpty {
                context["recipientUserId"] = recipientId
                context["recipientId"] = recipientId
            }
            if let methodId = selectedRecipientMethodId.trimmedNonEmpty {
                context["recipientPaymentMethodId"] = methodId
            }
        }
        return context
    }

    /// Member sends are submitted as APP_USER (the server resolves the receive rail from
    /// `recipientPaymentMethodId`), so their quote must be priced on the same route.
    private func quoteRequestRoute(forDisplayRoute route: String) -> String {
        destinationType == .beneficiary ? route : "APP_USER"
    }

    private var quoteRecipientSelectionKey: String {
        let fundingKey = resolvedFundingMethodIdForTransfer() ?? ""
        return "\(quoteRecipientRouteKey):funding:\(fundingKey)"
    }

    private var quoteRecipientRouteKey: String {
        let lanePrefix = currentTransferLane.rawValue
        switch destinationType {
        case .beneficiary:
            return "\(lanePrefix):beneficiary:\(selectedBeneficiaryId.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .wallet:
            return "\(lanePrefix):app-user:\(recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)):\(selectedRecipientMethodId.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .card:
            return "\(lanePrefix):card:\(recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)):\(selectedRecipientMethodId.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .bank:
            return "\(lanePrefix):bank:\(recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)):\(selectedRecipientMethodId.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    private func resolvedQuoteDestinationRoute() -> String? {
        if destinationType == .beneficiary {
            // Quotes are tied to a server-verified delivery route. Do not price
            // an old or edited recipient before its current route is confirmed.
            guard let beneficiary = selectedBeneficiary,
                  beneficiary.hasServerVerifiedStatus else {
                return nil
            }
            guard isBankBeneficiary(beneficiary) else { return "MOBILE_MONEY" }
            return resolvedBankProviderChannel(for: beneficiary)
        }
        guard isProviderHostedWalletMode else { return nil }
        switch destinationType {
        case .wallet:
            guard let selectedMethod = selectedProviderHostedRecipientMethod else { return nil }
            switch fundingKind(for: selectedMethod) {
            case .bank:
                return "BANK_ACCOUNT"
            case .mobileMoney:
                return "MOBILE_MONEY"
            case .card, .other:
                return nil
            }
        case .bank:
            return "BANK_ACCOUNT"
        case .card:
            return nil
        case .beneficiary:
            return selectedBeneficiaryIsBank ? "BANK_ACCOUNT" : "MOBILE_MONEY"
        }
    }

    private func resolvedQuoteProviderChannel() -> String? {
        if destinationType == .beneficiary {
            guard selectedBeneficiaryIsBank else { return nil }
            guard let beneficiary = selectedBeneficiary else { return nil }
            return resolvedBankProviderChannel(for: beneficiary)
        }
        guard isProviderHostedWalletMode, destinationType == .wallet || destinationType == .bank else {
            return nil
        }
        let method = destinationType == .wallet ? selectedProviderHostedRecipientMethod : selectedRecipientMethod
        guard let method, fundingKind(for: method) == .bank else { return nil }
        return isSwiftBankMethod(method) ? "SWIFT" : "BANK_ACCOUNT"
    }

    private func resolvedBankProviderChannel(for beneficiary: BeneficiaryRecord) -> String {
        // Server-saved SWIFT recipients carry type SWIFT_BANK but no providerChannel.
        if beneficiary.type?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "SWIFT_BANK" {
            return "SWIFT"
        }
        let savedChannel = normalizedBeneficiaryRouteType(
            beneficiary.providerChannel ?? beneficiary.afriexProviderChannel
        )
        guard savedChannel == "SWIFT", isLocalBankCountry(beneficiary.country) else {
            return savedChannel == "SWIFT" ? "SWIFT" : "BANK_ACCOUNT"
        }

        let hasSwiftDetails = [
            beneficiary.swiftBic,
            beneficiary.recipientEmail,
            beneficiary.recipientAddress,
            beneficiary.institutionAddress
        ].contains { $0?.trimmedNonEmpty != nil }
        return hasSwiftDetails ? "SWIFT" : "BANK_ACCOUNT"
    }

    private func isLocalBankCountry(_ country: String?) -> Bool {
        guard let regionCode = CountryDirectory.regionCode(forCountryName: country) else {
            return false
        }
        return MobileMoneyCountryProfile.bankInstitutionListCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0) == regionCode
        }
    }

    private func resolvedTargetCountryName() -> String? {
        if destinationType == .beneficiary {
            if let beneficiaryCountry = remittanceCountryName(from: selectedBeneficiary?.country) {
                return beneficiaryCountry
            }
            if let inferred = inferredCountryFromPhone(selectedBeneficiary?.phone) {
                return inferred
            }
            return nil
        }
        if isProviderHostedWalletMode, destinationType != .beneficiary {
            // The selected verified receive route determines the corridor.
            let method = destinationType == .wallet ? selectedProviderHostedRecipientMethod : selectedRecipientMethod
            return remittanceCountryName(from: method?.country)
        }
        return nil
    }

    private func remittanceCountryName(from rawCountry: String?) -> String? {
        if let canonical = canonicalCountryName(from: rawCountry) {
            return canonical
        }
        guard let raw = rawCountry?.trimmedNonEmpty else { return nil }
        if let profile = MobileMoneyCountryProfile.profile(for: raw) {
            return profile.country
        }
        return CountryDirectory.canonicalGlobalCountry(from: raw)
    }

    private func normalizedBeneficiaryRouteType(_ raw: String?) -> String {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_") ?? ""
    }

    private func resolvedTargetCurrencyCode() -> String {
        // SWIFT payouts deliver USD; Local Bank uses the route currency; MM uses the corridor currency.
        if resolvedQuoteProviderChannel() == "SWIFT" {
            return "USD"
        }
        if destinationType == .beneficiary {
            if let code = canonicalIsoCurrencyCode(selectedBeneficiary?.currency) {
                return code
            }
        } else if isProviderHostedWalletMode {
            let method: PaymentMethodRecord? = {
                switch destinationType {
                case .wallet:
                    return selectedProviderHostedRecipientMethod
                case .card, .bank:
                    return selectedRecipientMethod
                case .beneficiary:
                    return nil
                }
            }()
            if let code = canonicalIsoCurrencyCode(method?.currency) {
                return code
            }
            if let country = remittanceCountryName(from: method?.country),
               let code = currencyCode(forCountry: country) {
                return code
            }
        }

        guard let country = resolvedTargetCountryName() else {
            return walletLedgerCurrency
        }
        if let code = currencyCode(forCountry: country) {
            return code
        }
        return walletLedgerCurrency
    }

    private func currencyCode(forCountry country: String) -> String? {
        if let code = canonicalIsoCurrencyCode(countryCurrencyMap[country]) {
            return code
        }
        if let profile = MobileMoneyCountryProfile.profile(for: country),
           let code = canonicalIsoCurrencyCode(profile.currency) {
            return code
        }
        return canonicalIsoCurrencyCode(CountryDirectory.currencyCode(forCountryName: country))
    }

    private func canonicalIsoCurrencyCode(_ rawValue: String?) -> String? {
        guard let rawValue = rawValue?.trimmedNonEmpty else { return nil }
        let code = rawValue.uppercased()
        guard code.count == Constants.minCurrencyLength,
              code.allSatisfy({ $0.isASCII && $0.isLetter && $0.isUppercase }) else {
            return nil
        }
        return code
    }

    private func initializeCountrySupportIfNeeded(liveCorridorCountries: [String]) {
        if countryCurrencyMap.isEmpty {
            countryCurrencyMap = CountryDirectory.countryCurrencyMap
            if countryCurrencyMap["United States"] == nil {
                countryCurrencyMap["United States"] = "USD"
            }
        }
        MobileMoneyCountryProfile.mergeSupportedCurrencies(into: &countryCurrencyMap)
        let canonicalLiveCountries = liveCorridorCountries.compactMap { country -> String? in
            if countryCurrencyMap[country] != nil {
                return country
            }
            if let canonical = CountryDirectory.canonicalGlobalCountry(from: country),
               countryCurrencyMap[canonical] != nil {
                return canonical
            }
            return nil
        }
        let effectiveCountries = canonicalLiveCountries.isEmpty ?
            MobileMoneyCountryProfile.liveCorridorCountries :
            Array(Set(canonicalLiveCountries)).sorted()
        supportedCountries = effectiveCountries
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

    private var hostedWalletActivationRequiredMessage: String {
        if WalletProductReleasePolicy.presentsAsPassThroughTransfers {
            if let readiness = hostedWalletProvisioningReadiness, !readiness.isReady {
                return readiness.missingFieldsMessage
            }
            return "Direct transfer setup is still pending for this account. Add and verify a funding method in Payment Methods, then try again."
        }
        return "Activate your wallet first. Finish your profile and complete wallet setup from Wallet home before sending money."
    }

}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
