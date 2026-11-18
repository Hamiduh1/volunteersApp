import Foundation
import Combine

enum WalletFundingDirection: String {
    case deposit
    case withdraw
}

enum HostedWalletSetupState: Equatable {
    case active(provider: WalletProviderKind)
    case profileIncomplete(message: String)
    case providerActivationPending(provider: WalletProviderKind, detail: String?)
    case setupRequired(provider: WalletProviderKind, detail: String?)

    var provider: WalletProviderKind {
        switch self {
        case .active(let provider),
             .providerActivationPending(let provider, _),
             .setupRequired(let provider, _):
            return provider
        case .profileIncomplete:
            return .afriex
        }
    }

    var isReady: Bool {
        if case .active = self {
            return true
        }
        return false
    }

    var title: String {
        switch self {
        case .active:
            return "Wallet Active"
        case .profileIncomplete:
            return "Complete Your Profile"
        case .providerActivationPending:
            return "Activation Pending"
        case .setupRequired:
            return "Activate Wallet"
        }
    }

    var message: String {
        switch self {
        case .active:
            return "Your wallet is active."
        case .profileIncomplete(let message):
            return message
        case .providerActivationPending(_, let detail):
            if let detail = Self.displayableDetail(detail) {
                return AppErrorMapper.sanitizeUserFacingMessage(detail)
            }
            if HostedWalletSetupState.isCredentialIssue(detail) {
                return "Wallet activation is still unavailable for this account in the current environment."
            }
            return "Wallet access is still being prepared for this account."
        case .setupRequired(_, let detail):
            if let detail = Self.displayableDetail(detail) {
                return AppErrorMapper.sanitizeUserFacingMessage(detail)
            }
            if HostedWalletSetupState.isCredentialIssue(detail) {
                return "Wallet activation is not ready yet for this account."
            }
            return "Activate wallet to send money and use mobile money."
        }
    }

    var activationDetail: String? {
        switch self {
        case .profileIncomplete(let message):
            return message
        case .providerActivationPending(_, let detail),
             .setupRequired(_, let detail):
            return Self.displayableDetail(detail)
        case .active:
            return nil
        }
    }

    var detail: String? {
        activationDetail
    }

    var primaryActionTitle: String {
        switch self {
        case .active:
            return "Manage Wallet"
        case .profileIncomplete:
            return "Complete Profile"
        case .providerActivationPending:
            return "Check Activation Again"
        case .setupRequired:
            return "Activate Wallet"
        }
    }

    var badgeTitle: String {
        switch self {
        case .active:
            return "Live"
        case .profileIncomplete:
            return "Profile"
        case .providerActivationPending:
            return "Pending"
        case .setupRequired:
            return "Setup"
        }
    }

    fileprivate static func isCredentialIssue(_ detail: String?) -> Bool {
        let lower = detail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard !lower.isEmpty else { return false }
        return lower.contains("configured api credentials")
            || lower.contains("auth-header setup")
            || lower.contains("invalid authorization header")
            || lower.contains("authentication_error")
    }

    fileprivate static func displayableDetail(_ detail: String?) -> String? {
        let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

@MainActor
final class GlobalWalletHomeViewModel: ObservableObject {
    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
    @Published private(set) var usesProviderHostedWallet = false
    @Published private(set) var transactions: [WalletTransactionRecord] = []
    @Published private(set) var pendingDepositCount: Int = 0
    @Published private(set) var paymentMethods: [PaymentMethodRecord] = []
    @Published private(set) var beneficiaries: [BeneficiaryRecord] = []
    @Published private(set) var supportedCountries: [String] = []

    @Published var selectedFundingMethodId = ""
    @Published var fundingAmountText = ""
    @Published var isSubmittingFunding = false
    /// USD → method local currency (Option A); used for both mobile-money deposit and withdraw previews.
    @Published private(set) var mobileMoneyFundingQuote: WalletQuoteRecord?
    @Published private(set) var isMobileMoneyFundingQuoteLoading = false
    /// Wallet currency -> preferred local currency estimate for card/bank deposits.
    @Published private(set) var depositLocalFundingQuote: WalletQuoteRecord?
    @Published private(set) var isDepositLocalFundingQuoteLoading = false

    @Published var calculatorAmount = "10"
    @Published var calculatorFromCountry = CountryDirectory.defaultGlobalCountry
    @Published var calculatorToCountry = "Ghana"
    @Published var calculatorResult: Double = 10
    @Published var calculatorRate: Double = 1
    @Published var calculatorError: String?
    @Published var isCalculating = false

    @Published private(set) var usdEquivalent: Double = 0
    @Published private(set) var preferredCountry: String = CountryDirectory.defaultGlobalCountry
    @Published private(set) var preferredCurrencyCode: String = "USD"
    @Published private(set) var preferredCurrencySymbol: String = "$"
    @Published private(set) var snapshotCountryOptions: [String] = []
    @Published private(set) var localEquivalentAmount: Double?
    @Published private(set) var localEquivalentRate: Double?
    @Published private(set) var localEquivalentAsOf: Date?
    @Published private(set) var isLocalEquivalentLoading = false

    @Published var isLoading = false
    @Published var statusMessage: String? {
        didSet {
            if let statusMessage {
                let neutral = AppErrorMapper.neutralizingPartnerNames(statusMessage)
                if neutral != statusMessage { self.statusMessage = neutral }
            }
        }
    }
    @Published var errorMessage: String? {
        didSet {
            if let errorMessage {
                let neutral = AppErrorMapper.neutralizingPartnerNames(errorMessage)
                if neutral != errorMessage { self.errorMessage = neutral }
            }
        }
    }
    @Published private(set) var hostedWalletSetupState: HostedWalletSetupState = .setupRequired(provider: .afriex, detail: nil)
    @Published private(set) var isActivatingHostedWallet = false
    @Published private(set) var hostedWalletSetupNote: String?
    @Published private(set) var walletProfileReadiness: HostedWalletProvisioningReadiness?

    var isProviderHostedWalletMode: Bool {
        usesProviderHostedWallet
    }

    private func applySummary(_ newSummary: WalletSummary) {
        summary = newSummary
        usesProviderHostedWallet = newSummary.isFullyActivatedHostedWallet
    }

    private func publishFinancialStateChange() {
        WalletFinancialStateNotifications.postDidChange(uid: currentUid)
    }

    var legacyWalletActionsDisabledReason: String? {
        hostedWalletSetupState.message
    }

    var shouldShowHostedWalletSetupCard: Bool {
        !hostedWalletSetupState.isReady
    }

    private let repository = GlobalWalletRepository()
    private var currentUid = ""
    private var calculatorTask: Task<Void, Never>?
    private var mobileMoneyFundingQuoteTask: Task<Void, Never>?
    private var depositLocalFundingQuoteTask: Task<Void, Never>?
    private var hasUserSelectedSnapshotCountry = false
    private var snapshotCountryCurrencyMap: [String: String] = [:]

    init() {
        snapshotCountryCurrencyMap = Self.buildSnapshotCountryCurrencyMap()
        supportedCountries = snapshotCountryCurrencyMap.keys.sorted()
        snapshotCountryOptions = snapshotCountryCurrencyMap.keys.sorted()

        if let defaultCountry = snapshotCountryOptions.first(where: { $0 == "United States" }) ?? snapshotCountryOptions.first {
            preferredCountry = defaultCountry
        }
        preferredCurrencyCode = snapshotCountryCurrencyMap[preferredCountry] ?? "USD"
        preferredCurrencySymbol = currencySymbol(for: preferredCurrencyCode)
    }

    deinit {
        calculatorTask?.cancel()
        mobileMoneyFundingQuoteTask?.cancel()
        depositLocalFundingQuoteTask?.cancel()
    }

    var parsedFundingAmount: Double {
        WalletAmountParser.parse(fundingAmountText)
    }

    var selectedFundingMethod: PaymentMethodRecord? {
        paymentMethods.first { methodIdentifier($0) == selectedFundingMethodId }
    }

    var mobileMoneyMethods: [PaymentMethodRecord] {
        paymentMethods.filter(isMobileMoneyMethod)
    }

    func fundingSubmitBlocker(for direction: WalletFundingDirection) -> String? {
        if WalletProductReleasePolicy.isTransactionOnlyRelease {
            return WalletProductReleasePolicy.walletFundingUnavailableMessage
        }
        guard isProviderHostedWalletMode else {
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                WalletProductReleasePolicy.futureMoneyToolsSetupMessage :
                "Activate your wallet first."
        }
        let amount = parsedFundingAmount
        guard amount > 0 else {
            return "Enter a valid amount."
        }
        guard let method = selectedFundingMethod else {
            return "Select a payment method."
        }

        switch direction {
        case .deposit:
            if let readiness = depositReadinessHint(for: method) {
                return readiness
            }
            return depositQuoteBlocker(for: method)
        case .withdraw:
            if amount > summary.balance {
                return "Insufficient available balance."
            }
            return withdrawReadinessHint(for: method)
        }
    }

    func activeMobileMoneyFundingQuote(for direction: WalletFundingDirection) -> WalletQuoteRecord? {
        guard direction == .deposit || direction == .withdraw else { return nil }
        guard let method = selectedFundingMethod, isMobileMoneyMethod(method) else { return nil }

        let targetCurrency = mobileMoneyLocalCurrencyCode(for: method)
        guard !targetCurrency.isEmpty, targetCurrency != "USD" else { return nil }

        return currentQuote(
            mobileMoneyFundingQuote,
            amount: parsedFundingAmount,
            sourceCurrency: "USD",
            targetCurrency: targetCurrency
        )
    }

    func activeDepositLocalFundingQuote() -> WalletQuoteRecord? {
        guard let method = selectedFundingMethod, !isMobileMoneyMethod(method) else { return nil }
        let sourceCurrency = summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let targetCurrency = preferredCurrencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !sourceCurrency.isEmpty, !targetCurrency.isEmpty, sourceCurrency != targetCurrency else { return nil }

        return currentQuote(
            depositLocalFundingQuote,
            amount: parsedFundingAmount,
            sourceCurrency: sourceCurrency,
            targetCurrency: targetCurrency
        )
    }

    func fundingLocalCurrencyCode(for method: PaymentMethodRecord) -> String {
        mobileMoneyLocalCurrencyCode(for: method)
    }

    func fundingEligibleMethods(for direction: WalletFundingDirection) -> [PaymentMethodRecord] {
        paymentMethods.filter { method in
            let hasIdentifier = !methodIdentifier(method).isEmpty
            guard hasIdentifier else { return false }
            if isMobileMoneyMethod(method) {
                let verificationStatus = (method.verificationStatus ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased()
                return method.phoneOwnershipVerified == true && verificationStatus == "VERIFIED"
            }
            if isCardMethod(method) {
                switch direction {
                case .deposit:
                    // Product rule: no card deposits.
                    return false
                case .withdraw:
                    return isExternalPayoutReady(method) && isStripeSupportedCardWithdrawCountry(method)
                }
            }
            if isBankMethod(method) {
                switch direction {
                case .deposit:
                    // Afriex SWIFT is WITHDRAW/payout only — local banks may fund where supported.
                    return isAfriexReadyLocalBankMethod(method)
                case .withdraw:
                    // Local bank + SWIFT payouts both use Afriex WITHDRAW.
                    return isAfriexReadyBankMethod(method)
                }
            }
            return false
        }
    }

    func refresh(uid: String) async {
        if currentUid != uid {
            resetForAccountSwitch()
        }
        currentUid = uid
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        // Recent activity must load even before wallet setup or if the summary call fails.
        if let loaded = try? await repository.fetchTransactions(uid: uid, limit: 120) {
            transactions = loaded
        }

        do {
            applySummary(try await ensuredProviderHostedSummary(uid: uid, autoActivate: false))
            await refreshWalletProfileReadiness(uid: uid)
            if summary.isFullyActivatedHostedWallet {
                hostedWalletSetupState = .active(provider: summary.provider)
                hostedWalletSetupNote = nil
            }
            async let pendingTask = repository.fetchPendingDepositCount(uid: uid)
            async let methodsTask = repository.fetchPaymentMethods(uid: uid, limit: 60)
            async let beneficiariesTask = repository.fetchBeneficiaries(uid: uid, limit: 80)
            pendingDepositCount = try await pendingTask
            paymentMethods = try await methodsTask
            beneficiaries = try await beneficiariesTask

            let eligible = fundingEligibleMethods(for: .deposit)
            if selectedFundingMethod == nil || !eligible.contains(where: { methodIdentifier($0) == selectedFundingMethodId }) {
                selectedFundingMethodId = eligible.first.map(methodIdentifier) ?? ""
            }

            refreshPreferredCurrencyContext()
            await refreshLocalCurrencySnapshot()
            await recalculateCalculator(forceInstant: true)
            statusMessage = isProviderHostedWalletMode
                ? "Wallet ready. \(transactions.count) recent transactions loaded."
                : "Wallet loaded. Finish setup to activate live balance movement."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func resetForAccountSwitch() {
        summary = WalletSummary(balance: 0, currency: "USD")
        usesProviderHostedWallet = false
        transactions = []
        pendingDepositCount = 0
        paymentMethods = []
        beneficiaries = []
        selectedFundingMethodId = ""
        fundingAmountText = ""
        mobileMoneyFundingQuote = nil
        depositLocalFundingQuote = nil
        hostedWalletSetupState = .setupRequired(provider: .afriex, detail: nil)
        hostedWalletSetupNote = nil
        isActivatingHostedWallet = false
        walletProfileReadiness = nil
        hasUserSelectedSnapshotCountry = false
    }

    private func refreshWalletProfileReadiness(uid: String) async {
        walletProfileReadiness = try? await repository.fetchHostedWalletProvisioningReadiness(uid: uid)
    }

    private func applyHostedWalletActivationFailure(from error: Error) {
        let raw = AppErrorMapper.rawBackendMessage(from: error) ?? AppErrorMapper.message(from: error)
        let userMessage = AppErrorMapper.sanitizeUserFacingMessage(AppErrorMapper.message(from: error))
        if let setupState = classifyHostedWalletSetupState(from: raw, userMessage: userMessage) {
            hostedWalletSetupState = setupState
            hostedWalletSetupNote = setupState.activationDetail ?? userMessage
            errorMessage = userMessage
        } else {
            hostedWalletSetupState = .setupRequired(provider: .afriex, detail: userMessage)
            hostedWalletSetupNote = userMessage
            errorMessage = userMessage
        }
    }

    func activateProviderWallet() async {
        guard !currentUid.isEmpty else {
            errorMessage = "User session unavailable."
            return
        }
        if WalletProductReleasePolicy.isTransactionOnlyRelease {
            errorMessage = WalletProductReleasePolicy.walletFundingUnavailableMessage
            hostedWalletSetupNote = WalletProductReleasePolicy.noHeldFundsDetail
            hostedWalletSetupState = .setupRequired(
                provider: .afriex,
                detail: WalletProductReleasePolicy.noHeldFundsMessage
            )
            return
        }
        isLoading = true
        isActivatingHostedWallet = true
        errorMessage = nil
        statusMessage = nil
        hostedWalletSetupNote = "Checking wallet activation status..."
        defer {
            isLoading = false
            isActivatingHostedWallet = false
        }

        do {
            let readiness = try await repository.fetchHostedWalletProvisioningReadiness(uid: currentUid)
            walletProfileReadiness = readiness
            guard readiness.isReady else {
                hostedWalletSetupState = .profileIncomplete(message: readiness.missingFieldsMessage)
                hostedWalletSetupNote = "Complete the missing profile details, then try activating the wallet again."
                return
            }
            applySummary(try await repository.initializeProviderHostedWallet(
                uid: currentUid,
                provider: .afriex,
                currency: summary.currency
            ))
            hostedWalletSetupState = .active(provider: summary.provider)
            statusMessage = "Wallet ready."
            hostedWalletSetupNote = nil
            errorMessage = nil
            await refresh(uid: currentUid)
        } catch {
            applyHostedWalletActivationFailure(from: error)
        }
    }

    func submitFunding(_ direction: WalletFundingDirection) async {
        if !WalletProductReleasePolicy.allowsStoredBalance {
            errorMessage = WalletProductReleasePolicy.walletFundingUnavailableMessage
            return
        }
        guard !currentUid.isEmpty else {
            errorMessage = "User session unavailable."
            return
        }
        let amount = parsedFundingAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        guard let method = selectedFundingMethod else {
            errorMessage = "Select a payment method."
            return
        }
        if direction == .withdraw && amount > summary.balance {
            errorMessage = "Insufficient available balance."
            return
        }
        if direction == .deposit && isCardMethod(method) {
            errorMessage = "Card deposits are not supported. Fund with mobile money or a verified bank account."
            return
        }
        if direction == .deposit && isBankMethod(method) && isSwiftBankMethod(method) {
            errorMessage = "SWIFT banks cannot deposit or fund—SWIFT is payout/withdraw only. Use mobile money where available, or a local bank. Cards are for withdrawals only."
            return
        }
        if direction == .deposit && isBankMethod(method) && !isAfriexReadyLocalBankMethod(method) {
            if let country = method.country?.trimmedNonEmpty, isSwiftOnlyPayoutCountry(country) {
                errorMessage = "Banks in \(country) are SWIFT payout-only. Fund with mobile money where available. Cards are for withdrawals only."
            } else {
                errorMessage = "This bank is not ready for local-bank funding. Activate the local bank route in Payment Methods first."
            }
            return
        }
        if direction == .withdraw && isCardMethod(method) && !isExternalPayoutReady(method) {
            errorMessage = "This card is not linked for withdrawals yet. Use mobile money or a verified bank account, or finish card payout setup."
            return
        }
        if direction == .withdraw && isBankMethod(method) && !isAfriexReadyBankMethod(method) {
            if let country = method.country?.trimmedNonEmpty, isSwiftOnlyPayoutCountry(country) {
                errorMessage = "Activate this SWIFT bank as a payout route in Payment Methods, or withdraw with a card or mobile money instead."
            } else {
                errorMessage = "This bank is not ready for withdrawals. Activate the bank route in Payment Methods first."
            }
            return
        }
        if direction == .withdraw && isMobileMoneyMethod(method) {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
                errorMessage = "This mobile money method must complete phone ownership and verification first."
                return
            }
        }
        if direction == .deposit && isMobileMoneyMethod(method) {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
                errorMessage = "This mobile money method must complete phone ownership and verification first."
                return
            }
        }

        if let blocker = fundingSubmitBlocker(for: direction) {
            errorMessage = blocker
            scheduleFundingQuotesIfNeeded(for: direction)
            return
        }

        let submittedMobileMoneyQuote = activeMobileMoneyFundingQuote(for: direction)
        let submittedDepositLocalQuote = activeDepositLocalFundingQuote()

        isSubmittingFunding = true
        errorMessage = nil
        statusMessage = nil
        defer { isSubmittingFunding = false }

        do {
            let message: String
            if isMobileMoneyMethod(method) {
                guard let methodId = method.id?.trimmedNonEmpty else {
                    errorMessage = "Select a saved mobile money method."
                    return
                }

                let phone = method.phoneNumber?.trimmedNonEmpty ?? ""
                let network = method.network?.trimmedNonEmpty ?? method.brand?.trimmedNonEmpty ?? ""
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

                switch direction {
                case .deposit:
                    message = try await repository.depositWithMobileMoney(
                        uid: currentUid,
                        amount: amount,
                        phone: phone,
                        network: network,
                        country: country,
                        dialCode: dialCode,
                        localCurrency: methodCurrency.isEmpty ? "USD" : methodCurrency,
                        paymentMethodId: methodId,
                        localAmount: submittedMobileMoneyQuote?.recipientAmount
                    )
                case .withdraw:
                    message = try await repository.withdrawToMobileMoney(
                        uid: currentUid,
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
            } else {
                switch direction {
                case .deposit:
                    if isCardMethod(method) {
            errorMessage = "Card deposits are not supported. Fund with mobile money or a verified bank account."
                        return
                    }
                    if isBankMethod(method) {
                        // No custodial wallet bank cash-in — pass-through funding only.
                        errorMessage = "This app does not hold funds. Use this bank inside Send Money to collect and pay out, or fund with mobile money."
                        return
                    }
                    let methodId = methodIdentifier(method)
                    message = try await repository.depositFromExternalSource(
                        uid: currentUid,
                        amount: amount,
                        paymentMethodId: methodId,
                        walletCurrency: summary.currency,
                        localQuote: submittedDepositLocalQuote
                    )
                case .withdraw:
                    mobileMoneyFundingQuote = nil
                    if isBankMethod(method) {
                        // Afriex bank cash-out via hosted transfer to the saved Afriex bank route.
                        let transferResult = try await repository.sendToRecipientPayout(
                            recipientUserId: currentUid,
                            paymentMethod: method,
                            destinationType: "BANK",
                            amount: amount,
                            currency: summary.currency,
                            note: "Wallet cash-out",
                            fundingSourceType: "PROVIDER_HOSTED_WALLET",
                            localQuote: nil
                        )
                        message = transferResult.message
                    } else {
                        let transferResult = try await repository.sendToPaymentMethod(
                            senderUserId: currentUid,
                            paymentMethod: method,
                            amount: amount,
                            currency: summary.currency,
                            note: "Wallet cash-out"
                        )
                        if isCardMethod(method) {
                            message = "Withdrawal submitted. Card payout is processing and may take time to settle."
                        } else {
                            message = transferResult.message
                        }
                    }
                }
            }

            guard !Task.isCancelled else { return }
            fundingAmountText = ""
            statusMessage = decorateDepositStatusMessage(
                baseMessage: message,
                direction: direction,
                method: method,
                mobileMoneyQuote: submittedMobileMoneyQuote,
                depositLocalQuote: submittedDepositLocalQuote
            )
            mobileMoneyFundingQuote = nil
            depositLocalFundingQuote = nil
            try Task.checkCancellation()
            try await refreshWalletSnapshot()
            publishFinancialStateChange()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func prepareFunding(for direction: WalletFundingDirection) {
        let eligible = fundingEligibleMethods(for: direction)
        if selectedFundingMethod == nil || !eligible.contains(where: { methodIdentifier($0) == selectedFundingMethodId }) {
            selectedFundingMethodId = eligible.first.map(methodIdentifier) ?? ""
        }
        fundingAmountText = ""
        statusMessage = nil
        errorMessage = nil
        mobileMoneyFundingQuote = nil
        depositLocalFundingQuote = nil
    }

    /// Shown on deposit UI when a listed method cannot complete without extra steps.
    func depositReadinessHint(for method: PaymentMethodRecord) -> String? {
        if isCardMethod(method) {
            return "Card deposits are not supported. Use mobile money or a verified local bank account."
        }
        if isBankMethod(method) {
            if isSwiftBankMethod(method) || (method.country?.trimmedNonEmpty).map(isSwiftOnlyPayoutCountry) == true {
                return "SWIFT banks cannot deposit—SWIFT is payout/withdraw only. Use mobile money where available. Cards are for withdrawals only."
            }
            if !isAfriexReadyLocalBankMethod(method) {
                return "Activate this local bank as a funding route in Payment Methods."
            }
            return "Local bank funding is collected where supported."
        }
        if isMobileMoneyMethod(method) {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
                return "Complete verification in Payment Methods before depositing with this number."
            }
        }
        return nil
    }

    /// Shown on withdraw UI when a listed method still needs verification or provider setup.
    func withdrawReadinessHint(for method: PaymentMethodRecord) -> String? {
        if isMobileMoneyMethod(method) {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
                return "Complete verification in Payment Methods before withdrawing to this number."
            }
            return nil
        }
        if isCardMethod(method) {
            if !isStripeSupportedCardWithdrawCountry(method) {
                return "Card withdrawals require a supported payout country. Update the card country or profile country."
            }
            if isExternalPayoutReady(method) { return nil }
            return "Link this card for withdrawals in Payment Methods before withdrawing to it."
        }
        if isBankMethod(method) {
            if isSwiftBankMethod(method) {
                if !isAfriexReadyBankMethod(method) {
                    return "Activate this SWIFT bank as a payout route in Payment Methods. Or withdraw with a card or mobile money."
                }
                return "SWIFT withdraw sends to this international bank."
            }
            if !isAfriexReadyBankMethod(method) {
                if let country = method.country?.trimmedNonEmpty, isSwiftOnlyPayoutCountry(country) {
                    return "This country is SWIFT payout-only. Save a SWIFT bank to withdraw, or use a card or mobile money."
                }
                if let country = method.country?.trimmedNonEmpty, !isAfriexBankRecipientCountry(country) {
                    return "Bank withdrawals are limited to supported Local and SWIFT countries."
                }
                return "Activate this bank as a payout route in Payment Methods before withdrawing to it."
            }
            return nil
        }
        return nil
    }

    func scheduleFundingQuotesIfNeeded(for direction: WalletFundingDirection) {
        scheduleMobileMoneyFundingQuoteIfNeeded(for: direction)
        scheduleDepositLocalFundingQuoteIfNeeded(for: direction)
    }

    private func scheduleMobileMoneyFundingQuoteIfNeeded(for direction: WalletFundingDirection) {
        mobileMoneyFundingQuoteTask?.cancel()
        mobileMoneyFundingQuote = nil

        guard direction == .deposit || direction == .withdraw else { return }
        guard let method = selectedFundingMethod, isMobileMoneyMethod(method) else { return }

        let localCurrency = mobileMoneyLocalCurrencyCode(for: method)
        guard !localCurrency.isEmpty, localCurrency != "USD" else { return }

        let amount = parsedFundingAmount
        guard amount > 0 else { return }

        isMobileMoneyFundingQuoteLoading = true

        mobileMoneyFundingQuoteTask = Task { [weak self] in
            guard let self else { return }
            // Small debounce while user is typing.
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

    private func scheduleDepositLocalFundingQuoteIfNeeded(for direction: WalletFundingDirection) {
        depositLocalFundingQuoteTask?.cancel()
        depositLocalFundingQuote = nil
        isDepositLocalFundingQuoteLoading = false

        guard direction == .deposit else { return }
        guard let method = selectedFundingMethod, !isMobileMoneyMethod(method) else { return }

        let amount = parsedFundingAmount
        guard amount > 0 else { return }

        let fromCurrency = summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let toCurrency = preferredCurrencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !fromCurrency.isEmpty, !toCurrency.isEmpty, fromCurrency != toCurrency else { return }

        isDepositLocalFundingQuoteLoading = true

        depositLocalFundingQuoteTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }

            do {
                let quote = try await self.repository.getQuote(
                    amount: amount,
                    fromCurrency: fromCurrency,
                    toCurrency: toCurrency
                )
                if Task.isCancelled { return }
                self.depositLocalFundingQuote = quote
                self.isDepositLocalFundingQuoteLoading = false
            } catch {
                if Task.isCancelled { return }
                self.depositLocalFundingQuote = nil
                self.isDepositLocalFundingQuoteLoading = false
            }
        }
    }

    private func decorateDepositStatusMessage(
        baseMessage: String,
        direction: WalletFundingDirection,
        method: PaymentMethodRecord,
        mobileMoneyQuote: WalletQuoteRecord?,
        depositLocalQuote: WalletQuoteRecord?
    ) -> String {
        guard direction == .deposit else { return baseMessage }

        let appendLocalEstimate: (WalletQuoteRecord) -> String = { quote in
            let amount = String(format: "%.2f", quote.recipientAmount)
            return "\(baseMessage) Local estimate: \(quote.targetCurrency) \(amount)."
        }

        if isMobileMoneyMethod(method), let quote = mobileMoneyQuote, quote.targetCurrency.uppercased() != "USD" {
            return appendLocalEstimate(quote)
        }

        if let quote = depositLocalQuote,
           quote.targetCurrency.uppercased() != summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            return appendLocalEstimate(quote)
        }

        return baseMessage
    }

    private func depositQuoteBlocker(for method: PaymentMethodRecord) -> String? {
        if isCardMethod(method) || isBankMethod(method) {
            // Cards are blocked; Afriex bank wallet cash-in is not quote-gated here.
            return nil
        }
        if isMobileMoneyMethod(method) {
            let targetCurrency = mobileMoneyLocalCurrencyCode(for: method)
            guard !targetCurrency.isEmpty, targetCurrency != "USD" else { return nil }
            if activeMobileMoneyFundingQuote(for: .deposit) != nil { return nil }
            if isMobileMoneyFundingQuoteLoading {
                return "Fetching the live local collection quote. Please wait before submitting."
            }
            return "Live local collection quote is required before deposit. Check your connection or edit the amount to retry."
        }
        return nil
    }

    private func currentQuote(
        _ quote: WalletQuoteRecord?,
        amount: Double,
        sourceCurrency: String,
        targetCurrency: String
    ) -> WalletQuoteRecord? {
        guard let quote else { return nil }
        guard amount > 0 else { return nil }

        let expectedSource = sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let expectedTarget = targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let actualSource = quote.sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let actualTarget = quote.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let tolerance = max(0.01, amount * 0.0001)

        guard actualSource == expectedSource,
              actualTarget == expectedTarget,
              abs(quote.sourceAmount - amount) <= tolerance else {
            return nil
        }
        return quote
    }

    private func mobileMoneyLocalCurrencyCode(for method: PaymentMethodRecord) -> String {
        let explicitCurrency = (method.currency ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if !explicitCurrency.isEmpty {
            return explicitCurrency
        }

        guard let country = canonicalSnapshotCountry(from: method.country) else {
            return ""
        }
        return (snapshotCountryCurrencyMap[country] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    func deleteBeneficiary(_ beneficiary: BeneficiaryRecord) async {
        guard !currentUid.isEmpty else { return }
        guard let beneficiaryId = beneficiary.id?.trimmedNonEmpty else {
            errorMessage = "Invalid beneficiary identifier."
            return
        }

        do {
            try await repository.deleteBeneficiary(uid: currentUid, beneficiaryId: beneficiaryId)
            beneficiaries.removeAll { $0.id == beneficiaryId }
            statusMessage = "\(beneficiary.name ?? "Beneficiary") removed."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func updateBeneficiary(
        _ beneficiary: BeneficiaryRecord,
        name: String,
        country: String,
        network: String,
        phone: String
    ) async -> Bool {
        guard !currentUid.isEmpty else {
            errorMessage = "You must be logged in."
            return false
        }
        guard let beneficiaryId = beneficiary.id?.trimmedNonEmpty else {
            errorMessage = "Invalid beneficiary identifier."
            return false
        }

        errorMessage = nil
        statusMessage = nil
        do {
            let updated = try await repository.updateBeneficiary(
                uid: currentUid,
                beneficiaryId: beneficiaryId,
                name: name,
                country: country,
                network: network,
                phone: phone
            )
            if let index = beneficiaries.firstIndex(where: { $0.id == beneficiaryId }) {
                beneficiaries[index] = updated
            } else {
                beneficiaries = try await repository.fetchBeneficiaries(uid: currentUid)
            }
            statusMessage = "\(updated.name ?? "Recipient") updated."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func updateBankBeneficiary(
        _ beneficiary: BeneficiaryRecord,
        name: String,
        country: String,
        bankName: String,
        institutionCode: String?,
        accountNumber: String,
        providerChannel: String?,
        recipientEmail: String?,
        recipientAddress: String?,
        institutionAddress: String?
    ) async -> Bool {
        guard !currentUid.isEmpty else {
            errorMessage = "You must be logged in."
            return false
        }
        guard let beneficiaryId = beneficiary.id?.trimmedNonEmpty else {
            errorMessage = "Invalid beneficiary identifier."
            return false
        }

        errorMessage = nil
        statusMessage = nil
        do {
            let updated = try await repository.updateBankBeneficiary(
                uid: currentUid,
                beneficiaryId: beneficiaryId,
                name: name,
                country: country,
                bankName: bankName,
                institutionCode: institutionCode,
                accountNumber: accountNumber,
                providerChannel: providerChannel,
                recipientEmail: recipientEmail,
                recipientAddress: recipientAddress,
                institutionAddress: institutionAddress
            )
            if let index = beneficiaries.firstIndex(where: { $0.id == beneficiaryId }) {
                beneficiaries[index] = updated
            } else {
                beneficiaries = try await repository.fetchBeneficiaries(uid: currentUid)
            }
            statusMessage = "\(updated.name ?? "Recipient") updated."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func authorizeAgent(
        fundingPreference: AgentAuthorizationFundingPreference = .stripeCard
    ) async {
        errorMessage = nil
        statusMessage = nil
        do {
            statusMessage = try await repository.authorizeAgent(
                fundingPreference: fundingPreference
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func onCalculatorInputsChanged(
        amount: String? = nil,
        fromCountry: String? = nil,
        toCountry: String? = nil
    ) {
        if let amount {
            calculatorAmount = amount
        }
        if let fromCountry, snapshotCountryCurrencyMap[fromCountry] != nil {
            calculatorFromCountry = fromCountry
        }
        if let toCountry, snapshotCountryCurrencyMap[toCountry] != nil {
            calculatorToCountry = toCountry
        }
        Task { await recalculateCalculator(forceInstant: false) }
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

    func methodLabel(_ method: PaymentMethodRecord) -> String {
        let type = normalizedMethodType(method)
        if isMobileMoneyMethod(method) {
            let network = method.network?.trimmedNonEmpty ?? method.brand?.trimmedNonEmpty ?? "Mobile Money"
            let phone = method.phoneNumber?.trimmedNonEmpty ?? "No phone"
            return "\(network) - \(phone)"
        }
        let primary = (method.bankName?.trimmedNonEmpty ?? method.brand?.trimmedNonEmpty ?? type).capitalized
        let last4 = method.last4?.trimmedNonEmpty ?? "0000"
        return "\(primary) ...\(last4)"
    }

    func countryCodeLabel(_ country: String) -> String {
        let code = snapshotCountryCurrencyMap[country] ?? ""
        return code.isEmpty ? country : code
    }

    func snapshotCurrencyCode(for country: String) -> String {
        snapshotCountryCurrencyMap[country] ?? "USD"
    }

    func selectSnapshotCountry(_ country: String) async {
        guard let canonical = canonicalSnapshotCountry(from: country) else { return }
        hasUserSelectedSnapshotCountry = true
        preferredCountry = canonical
        preferredCurrencyCode = snapshotCountryCurrencyMap[canonical] ?? "USD"
        preferredCurrencySymbol = currencySymbol(for: preferredCurrencyCode)
        await refreshLocalCurrencySnapshot()
    }

    private func refreshWalletSnapshot() async throws {
        try Task.checkCancellation()
        async let summaryTask = repository.fetchSummary(uid: currentUid)
        async let txTask = repository.fetchTransactions(uid: currentUid, limit: 120)
        async let pendingTask = repository.fetchPendingDepositCount(uid: currentUid)
        try Task.checkCancellation()
        applySummary(try await summaryTask)
        try Task.checkCancellation()
        transactions = try await txTask
        pendingDepositCount = try await pendingTask
        paymentMethods = try await repository.fetchPaymentMethods(uid: currentUid, limit: 60)
        try Task.checkCancellation()
        await refreshLocalCurrencySnapshot()
    }

    private func recalculateCalculator(forceInstant: Bool) async {
        calculatorTask?.cancel()

        let delayNanos: UInt64 = forceInstant ? 0 : 300_000_000
        calculatorTask = Task { [weak self] in
            guard let self else { return }
            if delayNanos > 0 {
                try? await Task.sleep(nanoseconds: delayNanos)
            }
            if Task.isCancelled { return }
            await self.computeCalculatorQuote()
        }
    }

    private func computeCalculatorQuote() async {
        let amount = WalletAmountParser.parse(calculatorAmount)

        guard amount > 0 else {
            calculatorResult = 0
            calculatorRate = 0
            calculatorError = "Enter a valid amount."
            isCalculating = false
            return
        }

        guard let fromCurrency = snapshotCountryCurrencyMap[calculatorFromCountry],
              let toCurrency = snapshotCountryCurrencyMap[calculatorToCountry] else {
            calculatorError = "Select valid countries."
            isCalculating = false
            return
        }

        calculatorError = nil
        isCalculating = true
        defer { isCalculating = false }

        if fromCurrency == toCurrency {
            calculatorRate = 1
            calculatorResult = amount
            return
        }

        do {
            let quote = try await repository.getQuote(
                amount: amount,
                fromCurrency: fromCurrency,
                toCurrency: toCurrency
            )
            calculatorRate = quote.rate
            calculatorResult = quote.recipientAmount
        } catch {
            calculatorError = AppErrorMapper.message(from: error)
        }
    }

    private func refreshPreferredCurrencyContext() {
        if hasUserSelectedSnapshotCountry,
           snapshotCountryCurrencyMap[preferredCountry] != nil {
            preferredCurrencyCode = snapshotCountryCurrencyMap[preferredCountry] ?? "USD"
            preferredCurrencySymbol = currencySymbol(for: preferredCurrencyCode)
            return
        }

        let profileCountry = canonicalSnapshotCountry(from: summary.country)

        let methodCountry = paymentMethods
            .compactMap { canonicalSnapshotCountry(from: $0.country) }
            .first

        let beneficiaryCountry = beneficiaries
            .compactMap { canonicalSnapshotCountry(from: $0.country) }
            .first

        let fallbackCountry = canonicalSnapshotCountry(from: calculatorToCountry) ?? "United States"
        let currentIsValid = snapshotCountryCurrencyMap[preferredCountry] != nil

        preferredCountry = profileCountry
            ?? methodCountry
            ?? beneficiaryCountry
            ?? (currentIsValid ? preferredCountry : fallbackCountry)

        preferredCurrencyCode = snapshotCountryCurrencyMap[preferredCountry] ?? "USD"
        preferredCurrencySymbol = currencySymbol(for: preferredCurrencyCode)
    }

    private func ensuredProviderHostedSummary(uid: String, autoActivate: Bool) async throws -> WalletSummary {
        let fetched = try await repository.fetchSummary(uid: uid)
        if WalletProductReleasePolicy.isTransactionOnlyRelease {
            // Never auto-provision provider wallet mirrors in transaction-only production.
            hostedWalletSetupState = .setupRequired(
                provider: .afriex,
                detail: WalletProductReleasePolicy.noHeldFundsMessage
            )
            hostedWalletSetupNote = WalletProductReleasePolicy.noHeldFundsDetail
            return fetched
        }
        if fetched.isFullyActivatedHostedWallet {
            hostedWalletSetupState = .active(provider: fetched.provider)
            hostedWalletSetupNote = nil
            return fetched
        }
        let readiness = try await repository.fetchHostedWalletProvisioningReadiness(uid: uid)
        walletProfileReadiness = readiness
        guard readiness.isReady else {
            hostedWalletSetupState = .profileIncomplete(message: readiness.missingFieldsMessage)
            return fetched
        }
        guard autoActivate else {
            hostedWalletSetupState = .setupRequired(provider: .afriex, detail: nil)
            hostedWalletSetupNote = nil
            return fetched
        }
        do {
            let initialized = try await repository.initializeProviderHostedWallet(
                uid: uid,
                provider: .afriex,
                currency: fetched.currency
            )
            hostedWalletSetupState = .active(provider: initialized.provider)
            hostedWalletSetupNote = nil
            return initialized
        } catch {
            applyHostedWalletActivationFailure(from: error)
            return fetched
        }
    }

    private func classifyHostedWalletSetupState(from raw: String, userMessage: String) -> HostedWalletSetupState? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        if lower.contains("complete your profile to activate the hosted wallet")
            || lower.contains("to activate your hosted wallet, complete your profile")
            || lower.contains("missing: full name")
            || lower.contains("missing: email")
            || lower.contains("missing: phone number")
            || lower.contains("missing: supported country") {
            return .profileIncomplete(message: userMessage)
        }

        if lower.contains("hosted wallet activation is not enabled")
            || lower.contains("business api access")
            || lower.contains("provider account yet")
            || lower.contains("contact support to enable") {
            return .providerActivationPending(provider: .afriex, detail: userMessage)
        }

        if lower.contains("configured api credentials")
            || lower.contains("auth-header setup")
            || lower.contains("invalid authorization header")
            || lower.contains("authentication_error") {
            return .providerActivationPending(provider: .afriex, detail: userMessage)
        }

        if lower.contains("could not activate")
            || lower.contains("hosted wallet")
            || lower.contains("provider setup")
            || lower.contains("activate the hosted wallet")
            || lower.contains("already exists")
            || lower.contains("already registered") {
            return .setupRequired(provider: .afriex, detail: userMessage)
        }

        return nil
    }

    func activationNote(for state: HostedWalletSetupState) -> String? {
        let timestamp = Self.hostedWalletCheckFormatter.string(from: Date())
        switch state {
        case .providerActivationPending:
            return "Checked at \(timestamp). Activation still pending."
        case .setupRequired:
            return "Checked at \(timestamp). Finish profile, then tap Activate Wallet."
        case .profileIncomplete:
            return "Update profile, then try again."
        case .active:
            return nil
        }
    }

    private static let hostedWalletCheckFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private func refreshLocalCurrencySnapshot() async {
        isLocalEquivalentLoading = true
        defer { isLocalEquivalentLoading = false }

        let walletCurrency = summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var resolvedUsdEquivalent = summary.balance

        if walletCurrency != "USD" {
            do {
                let usdQuote = try await repository.getQuote(
                    amount: summary.balance,
                    fromCurrency: walletCurrency,
                    toCurrency: "USD"
                )
                resolvedUsdEquivalent = usdQuote.recipientAmount
            } catch {
                // Keep a best-effort fallback while local conversion remains unavailable.
                resolvedUsdEquivalent = summary.balance
            }
        }

        usdEquivalent = resolvedUsdEquivalent

        guard preferredCurrencyCode.uppercased() != "USD" else {
            localEquivalentAmount = nil
            localEquivalentRate = nil
            localEquivalentAsOf = Date()
            return
        }

        do {
            let quoteAmount = max(resolvedUsdEquivalent, 1)
            let localQuote = try await repository.getQuote(
                amount: quoteAmount,
                fromCurrency: "USD",
                toCurrency: preferredCurrencyCode
            )

            localEquivalentRate = localQuote.rate
            localEquivalentAmount = resolvedUsdEquivalent * localQuote.rate
            localEquivalentAsOf = Date()
        } catch {
            localEquivalentAmount = nil
            localEquivalentRate = nil
            localEquivalentAsOf = nil
        }
    }

    private func currencySymbol(for code: String) -> String {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return "$" }

        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = normalized
        if let symbol = formatter.currencySymbol, !symbol.isEmpty {
            return symbol
        }
        return normalized
    }

    private func canonicalSnapshotCountry(from rawCountry: String?) -> String? {
        guard let raw = rawCountry?.trimmedNonEmpty else { return nil }
        if snapshotCountryCurrencyMap[raw] != nil {
            return raw
        }

        if let canonical = CountryDirectory.canonicalGlobalCountry(from: raw),
           snapshotCountryCurrencyMap[canonical] != nil {
            return canonical
        }

        return nil
    }

    private static func buildSnapshotCountryCurrencyMap() -> [String: String] {
        CountryDirectory.countryCurrencyMap
    }

    private func normalizedMethodType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private func isCardMethod(_ method: PaymentMethodRecord) -> Bool {
        let normalizedType = normalizedMethodType(method)
        let brand = (method.brand ?? "").uppercased()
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
        return normalizedType.contains("MOBILE")
    }

    private func isAchDepositEnabled(_ method: PaymentMethodRecord) -> Bool {
        guard isBankMethod(method) else { return false }
        let status = (method.chargeSourceStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return method.chargeSourceId?.trimmedNonEmpty != nil && status == "verified"
    }

    /// Afriex local bank ready for funding/deposit (not SWIFT).
    private func isAfriexReadyLocalBankMethod(_ method: PaymentMethodRecord) -> Bool {
        guard isBankMethod(method), !isSwiftBankMethod(method) else { return false }
        guard let country = method.country?.trimmedNonEmpty,
              isAfriexLocalBankPayoutCountry(country) else {
            return false
        }
        let hasHolderName =
            method.accountHolderName?.trimmedNonEmpty != nil ||
            method.registeredName?.trimmedNonEmpty != nil ||
            method.holderName?.trimmedNonEmpty != nil
        let hasProviderDestination =
            method.providerDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            method.afriexDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            method.destinationId?.trimmedNonEmpty != nil
        return hasHolderName && hasProviderDestination && method.providerDestinationVerified != false
    }

    /// Afriex local or SWIFT bank destination ready for withdraw/payout.
    private func isAfriexReadyBankMethod(_ method: PaymentMethodRecord) -> Bool {
        guard isBankMethod(method) else { return false }
        guard let country = method.country?.trimmedNonEmpty,
              isAfriexBankRecipientCountry(country) else {
            return false
        }
        let hasHolderName =
            method.accountHolderName?.trimmedNonEmpty != nil ||
            method.registeredName?.trimmedNonEmpty != nil ||
            method.holderName?.trimmedNonEmpty != nil
        let hasProviderDestination =
            method.providerDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            method.afriexDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            method.destinationId?.trimmedNonEmpty != nil
        return hasHolderName && hasProviderDestination && method.providerDestinationVerified != false
    }

    private func normalizedPaymentMethodProviderChannel(_ method: PaymentMethodRecord) -> String {
        let raw = (method.providerChannel ?? method.afriexProviderChannel ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if raw == "SWIFT" || raw == "WIRE" { return "SWIFT" }
        if raw == "BANK_ACCOUNT" || raw == "BANK" { return "BANK_ACCOUNT" }
        return raw
    }

    private func isSwiftBankMethod(_ method: PaymentMethodRecord) -> Bool {
        guard isBankMethod(method) else { return false }
        if normalizedPaymentMethodProviderChannel(method) == "SWIFT" {
            return true
        }
        guard let country = method.country?.trimmedNonEmpty else { return false }
        return isSwiftOnlyPayoutCountry(country)
    }

    private func isSwiftOnlyPayoutCountry(_ country: String) -> Bool {
        let canonical = CountryDirectory.canonicalGlobalCountry(from: country)
            ?? MobileMoneyCountryProfile.profile(for: country)?.country
            ?? country
        if MobileMoneyCountryProfile.swiftOnlyPayoutCountries.contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.swiftOnlyPayoutCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == region
        }
    }

    private func isAfriexLocalBankPayoutCountry(_ country: String) -> Bool {
        let canonical = CountryDirectory.canonicalGlobalCountry(from: country)
            ?? MobileMoneyCountryProfile.profile(for: country)?.country
            ?? country
        if MobileMoneyCountryProfile.bankPayoutCountries.contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.bankPayoutCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == region
        }
    }

    private func isAfriexBankRecipientCountry(_ country: String) -> Bool {
        let canonical = CountryDirectory.canonicalGlobalCountry(from: country)
            ?? MobileMoneyCountryProfile.profile(for: country)?.country
            ?? country
        if MobileMoneyCountryProfile.bankRecipientCountries.contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.bankRecipientCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == region
        }
    }

    private func isStripeSupportedCardWithdrawCountry(_ method: PaymentMethodRecord) -> Bool {
        if let country = method.cardCountry?.trimmedNonEmpty ?? method.country?.trimmedNonEmpty {
            return CountryDirectory.isStripeSupportedPayoutCountry(country)
        }
        if let profileCountry = summary.country?.trimmedNonEmpty {
            return CountryDirectory.isStripeSupportedPayoutCountry(profileCountry)
        }
        return false
    }

    /// Android `TransactViewModel.isChargeReadyCard` — retained for Stripe checkout linking only.
    private func isCardLinkedForDeposits(_ method: PaymentMethodRecord) -> Bool {
        let hasStripePm =
            method.chargePaymentMethodId?.trimmedNonEmpty != nil
            || method.stripePaymentMethodId?.trimmedNonEmpty != nil
        guard hasStripePm else { return false }
        if method.requiresRelinkForCharges == true { return false }
        return true
    }

    private func isExternalPayoutReady(_ method: PaymentMethodRecord) -> Bool {
        let status = (method.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status.contains("DISABLED") || status.contains("REVOKED") {
            return false
        }
        guard method.externalAccountId?.trimmedNonEmpty != nil else {
            return false
        }
        if isBankMethod(method), let achCreditEnabled = method.achCreditEnabled, achCreditEnabled == false {
            return false
        }
        return true
    }

    private func inferredDialCode(from phone: String) -> String {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("+") else { return "+1" }
        let digits = trimmed.dropFirst().prefix(3).filter(\.isNumber)
        guard !digits.isEmpty else { return "+1" }
        return "+\(digits)"
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
