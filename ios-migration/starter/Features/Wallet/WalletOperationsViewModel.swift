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

    @Published private(set) var summary = WalletSummary(balance: 0, currency: "USD")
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

    private let repository = GlobalWalletRepository()
    private let chatRepository = ChatRepository()
    private var currentUserId = ""
    private var mobileMoneyFundingQuoteTask: Task<Void, Never>?

    init(initialTab: WalletOperationsTab = .mobileMoney) {
        selectedTab = initialTab
    }

    deinit {
        mobileMoneyFundingQuoteTask?.cancel()
    }

    var mobileMoneyMethods: [PaymentMethodRecord] {
        allMethods.filter(isMobileMoneyMethod)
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

    var currentAgentFeePreview: AgentCashOutFeeRecord? {
        let amount = parsedAgentAmount
        guard amount > 0 else { return nil }
        return repository.calculateAgentCashOutFee(amount: amount)
    }

    var canSubmitMobileMoney: Bool {
        parsedMobileAmount > 0 && selectedMobileMethod != nil && !isWorking
    }

    var canGenerateCode: Bool {
        parsedAgentAmount > 0 && !isWorking
    }

    var selectedAgentCashInRecipient: DirectoryUserRecord? {
        agentRecipients.first { $0.uid == selectedAgentCashInRecipientId }
    }

    var canSubmitAgentCashIn: Bool {
        parsedAgentCashInAmount > 0 &&
            selectedAgentCashInRecipient != nil &&
            !isWorking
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
            async let summaryTask = repository.fetchSummary(uid: user.uid)
            async let methodsTask = repository.fetchPaymentMethods(uid: user.uid)
            summary = try await summaryTask
            allMethods = try await methodsTask
            if user.role == .agent {
                agentRecipients = try await chatRepository.fetchDirectoryUsers(currentUid: user.uid, limit: 300)
            } else {
                agentRecipients = []
            }

            if selectedMobileMethod == nil || !mobileMoneyMethods.contains(where: { methodIdentifier($0) == selectedMobileMethodId }) {
                selectedMobileMethodId = mobileMoneyMethods.first.map(methodIdentifier) ?? ""
            }
            if selectedAgentCashInRecipient == nil {
                selectedAgentCashInRecipientId = agentRecipients.first?.uid ?? ""
            }
            statusMessage = "Wallet operations loaded."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func submitMobileMoney() async {
        guard let method = selectedMobileMethod else {
            errorMessage = "Select a mobile money method."
            return
        }

        let amount = parsedMobileAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }

        if mobileMoneyFlow == .cashOut && summary.balance < amount {
            errorMessage = "Insufficient balance."
            return
        }
        let verificationStatus = (method.verificationStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if method.phoneOwnershipVerified == false || verificationStatus != "VERIFIED" {
            errorMessage = "This mobile money method must complete OTP ownership verification and provider verification first."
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
            let message: String
            switch mobileMoneyFlow {
            case .cashIn:
                mobileMoneyFundingQuote = nil
                message = try await repository.depositWithMobileMoney(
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
            case .cashOut:
                mobileMoneyFundingQuote = nil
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

            statusMessage = message
            mobileAmountText = ""
            summary = try await repository.fetchSummary(uid: currentUserId)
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
        guard let recipient = selectedAgentCashInRecipient else {
            errorMessage = "Select the user receiving the cash-in."
            return
        }
        let amount = parsedAgentCashInAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid cash-in amount."
            return
        }
        guard summary.balance >= amount else {
            errorMessage = "Insufficient wallet balance."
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
            summary = try await repository.fetchSummary(uid: currentUserId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func generateWithdrawalCode() async {
        let amount = parsedAgentAmount
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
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
                currentBalance: summary.balance
            )
            statusMessage = "Code generated. Funds are reserved for 15 minutes."
            summary = try await repository.fetchSummary(uid: currentUserId)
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
            summary = try await repository.fetchSummary(uid: currentUserId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func cashOutAgentEarnings() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            statusMessage = try await repository.cashOutAgentEarnings()
            summary = try await repository.fetchSummary(uid: currentUserId)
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

    private func mobileMoneyLocalCurrencyCode(for method: PaymentMethodRecord) -> String {
        (method.currency ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
