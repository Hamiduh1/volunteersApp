import Foundation
import Combine

enum WalletFundingDirection: String {
    case deposit
    case withdraw
}

@MainActor
final class GlobalWalletHomeViewModel: ObservableObject {
    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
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
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = GlobalWalletRepository()
    private var currentUid = ""
    private var calculatorTask: Task<Void, Never>?
    private var mobileMoneyFundingQuoteTask: Task<Void, Never>?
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
    }

    var parsedFundingAmount: Double {
        let cleaned = fundingAmountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    var selectedFundingMethod: PaymentMethodRecord? {
        paymentMethods.first { methodIdentifier($0) == selectedFundingMethodId }
    }

    var mobileMoneyMethods: [PaymentMethodRecord] {
        paymentMethods.filter(isMobileMoneyMethod)
    }

    func fundingEligibleMethods(for direction: WalletFundingDirection) -> [PaymentMethodRecord] {
        paymentMethods.filter { method in
            let hasIdentifier = !methodIdentifier(method).isEmpty
            guard hasIdentifier else { return false }
            if isMobileMoneyMethod(method) { return true }
            if isCardMethod(method) {
                switch direction {
                case .deposit:
                    return isCardLinkedForDeposits(method)
                case .withdraw:
                    // Show cards linked for deposits even before Connect payout (externalAccountId) exists,
                    // so users see saved methods; submit still requires payout setup.
                    return isExternalPayoutReady(method) || isCardLinkedForDeposits(method)
                }
            }
            if isBankMethod(method) {
                switch direction {
                case .deposit:
                    // US-linked ACH (Stripe `us_bank_account`) settles in USD; non-USD wallets should use cards
                    // or switch wallet currency—see `depositReadinessHint`. Still list verified banks for transparency.
                    return isAchDepositEnabled(method)
                case .withdraw:
                    let hasBankChargeSource = method.chargeSourceId?.trimmedNonEmpty != nil
                    return isExternalPayoutReady(method)
                        || isAchDepositEnabled(method)
                        || hasBankChargeSource
                }
            }
            return false
        }
    }

    func refresh(uid: String) async {
        currentUid = uid
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let summaryTask = repository.fetchSummary(uid: uid)
            async let txTask = repository.fetchTransactions(uid: uid, limit: 20)
            async let pendingTask = repository.fetchPendingDepositCount(uid: uid)
            async let methodsTask = repository.fetchPaymentMethods(uid: uid, limit: 60)
            async let beneficiariesTask = repository.fetchBeneficiaries(uid: uid, limit: 80)
            summary = try await summaryTask
            transactions = try await txTask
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
            statusMessage = "Wallet loaded. \(transactions.count) recent transactions."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func submitFunding(_ direction: WalletFundingDirection) async {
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
            errorMessage = "Insufficient wallet balance."
            return
        }
        if direction == .deposit && isBankMethod(method) && !isAchDepositEnabled(method) {
            errorMessage = "This bank account is not enabled for ACH deposits."
            return
        }
        if direction == .deposit && isCardMethod(method) && !isCardLinkedForDeposits(method) {
            errorMessage =
                "This card needs to be re-linked before it can fund transfers. Open Payment Methods and re-add it."
            return
        }
        if direction == .withdraw && isCardMethod(method) && !isExternalPayoutReady(method) {
            errorMessage = "This card is not configured for wallet withdrawals yet. Use a payout-linked bank account or mobile money method."
            return
        }
        if direction == .withdraw && isBankMethod(method) && !isExternalPayoutReady(method) {
            errorMessage = "This bank account is not fully configured for withdrawals yet. Complete payout setup first."
            return
        }
        if direction == .withdraw && isMobileMoneyMethod(method) {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
                errorMessage = "This mobile money method must complete OTP ownership verification and provider verification first."
                return
            }
        }
        if direction == .deposit && isMobileMoneyMethod(method) {
            let verificationStatus = (method.verificationStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
                errorMessage = "This mobile money method must complete OTP ownership verification and provider verification first."
                return
            }
        }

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
                    mobileMoneyFundingQuote = nil
                    message = try await repository.depositWithMobileMoney(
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
                case .withdraw:
                    mobileMoneyFundingQuote = nil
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
                    let methodId = methodIdentifier(method)
                    message = try await repository.depositFromExternalSource(
                        uid: currentUid,
                        amount: amount,
                        paymentMethodId: methodId,
                        walletCurrency: summary.currency
                    )
                case .withdraw:
                    mobileMoneyFundingQuote = nil
                    let transferResult = try await repository.sendToPaymentMethod(
                        senderUserId: currentUid,
                        paymentMethod: method,
                        amount: amount,
                        currency: summary.currency,
                        note: "Wallet withdrawal"
                    )
                    if isCardMethod(method) || isBankMethod(method) {
                        message = "Withdrawal submitted. Card/bank payout is processing and may take time to settle."
                    } else {
                        message = transferResult.message
                    }
                }
            }

            fundingAmountText = ""
            statusMessage = message
            try await refreshWalletSnapshot()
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
    }

    /// Shown on deposit UI when a listed method cannot complete without extra steps (e.g. USD-only ACH).
    func depositReadinessHint(for method: PaymentMethodRecord) -> String? {
        let walletCurrency = summary.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if isBankMethod(method), isAchDepositEnabled(method), walletCurrency != "USD" {
            return "Linked bank uses US ACH (USD). Switch wallet to USD for this deposit, or use a card—card charges settle in \(walletCurrency)."
        }
        if isCardMethod(method), !isCardLinkedForDeposits(method) {
            return "Complete or re-link this card in Payment Methods to deposit."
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

    /// Shown on withdraw UI when a listed method still needs verification or Connect payout setup.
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
        if isCardMethod(method) || isBankMethod(method) {
            if isExternalPayoutReady(method) { return nil }
            return "Complete payout setup in Payment Methods to withdraw to this account."
        }
        return nil
    }

    func scheduleMobileMoneyFundingQuoteIfNeeded() {
        mobileMoneyFundingQuoteTask?.cancel()
        mobileMoneyFundingQuote = nil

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

    private func mobileMoneyLocalCurrencyCode(for method: PaymentMethodRecord) -> String {
        (method.currency ?? "")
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

    func authorizeAgent() async {
        errorMessage = nil
        statusMessage = nil
        do {
            statusMessage = try await repository.authorizeAgent()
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
        async let summaryTask = repository.fetchSummary(uid: currentUid)
        async let txTask = repository.fetchTransactions(uid: currentUid, limit: 20)
        async let pendingTask = repository.fetchPendingDepositCount(uid: currentUid)
        summary = try await summaryTask
        transactions = try await txTask
        pendingDepositCount = try await pendingTask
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
        let amount = Double(
            calculatorAmount
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
        ) ?? 0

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

        let methodCountry = paymentMethods
            .compactMap { canonicalSnapshotCountry(from: $0.country) }
            .first

        let beneficiaryCountry = beneficiaries
            .compactMap { canonicalSnapshotCountry(from: $0.country) }
            .first

        let fallbackCountry = canonicalSnapshotCountry(from: calculatorToCountry) ?? "United States"
        let currentIsValid = snapshotCountryCurrencyMap[preferredCountry] != nil

        preferredCountry = methodCountry
            ?? beneficiaryCountry
            ?? (currentIsValid ? preferredCountry : fallbackCountry)

        preferredCurrencyCode = snapshotCountryCurrencyMap[preferredCountry] ?? "USD"
        preferredCurrencySymbol = currencySymbol(for: preferredCurrencyCode)
    }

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

    /// Android `TransactViewModel.isChargeReadyCard` / `TransactScreen.canFundWithCard`.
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
