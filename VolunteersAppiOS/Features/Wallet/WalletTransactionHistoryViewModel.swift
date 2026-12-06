import Foundation
import Combine

enum WalletTransactionFilter: String, CaseIterable, Identifiable {
    case all
    case deposit
    case withdrawals
    case appUserTransfers
    case mobileMoney
    case bankAccount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return "All"
        case .deposit:
            return "Top-ups"
        case .withdrawals:
            return "Cash-outs"
        case .appUserTransfers:
            return "Transfers"
        case .mobileMoney:
            return "Mobile Money"
        case .bankAccount:
            return "Bank Account"
        }
    }
}

@MainActor
final class WalletTransactionHistoryViewModel: ObservableObject {
    @Published private(set) var items: [WalletTransactionRecord] = []
    @Published private(set) var beneficiaries: [BeneficiaryRecord] = []
    @Published var filter: WalletTransactionFilter = .all
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = GlobalWalletRepository()

    var filteredItems: [WalletTransactionRecord] {
        switch filter {
        case .all:
            return items
        case .deposit:
            return items.filter(isDeposit)
        case .withdrawals:
            return items.filter(isWithdrawal)
        case .appUserTransfers:
            return items.filter(isAppUserTransfer)
        case .mobileMoney:
            return items.filter(isMobileMoney)
        case .bankAccount:
            return items.filter(isBankAccount)
        }
    }

    func refresh(uid: String) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let transactionsTask = repository.fetchTransactions(uid: uid, limit: 180)
            async let beneficiariesTask = repository.fetchBeneficiaries(uid: uid, limit: 120)
            let transactions = try await transactionsTask
            let savedBeneficiaries = (try? await beneficiariesTask) ?? []
            items = transactions
            beneficiaries = savedBeneficiaries
            statusMessage = items.isEmpty ? "No transactions found." : "Loaded \(items.count) transactions."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isDeposit(_ transaction: WalletTransactionRecord) -> Bool {
        if isMobileMoney(transaction) || isBankAccount(transaction) { return false }
        let normalizedTitle = transaction.title.lowercased()
        let normalizedType = transaction.type.lowercased()
        let normalizedSource = (transaction.source ?? "").lowercased()
        return normalizedTitle.contains("deposit")
            || normalizedType.contains("credit")
            || normalizedType.contains("deposit")
            || normalizedType.contains("receive")
            || normalizedType.contains("refund")
            || normalizedSource.contains("deposit")
    }

    func isWithdrawal(_ transaction: WalletTransactionRecord) -> Bool {
        if isMobileMoney(transaction) || isBankAccount(transaction) { return false }
        let normalizedTitle = transaction.title.lowercased()
        let normalizedType = transaction.type.lowercased()
        let normalizedSource = (transaction.source ?? "").lowercased()
        return normalizedTitle.contains("withdraw")
            || normalizedTitle.contains("cash-out")
            || normalizedTitle.contains("cash out")
            || normalizedType.contains("debit")
            || normalizedType.contains("withdraw")
            || normalizedType.contains("cashout")
            || normalizedType.contains("sent")
            || normalizedSource.contains("withdraw")
    }

    func isMobileMoney(_ transaction: WalletTransactionRecord) -> Bool {
        if transaction.recipientUserId?.trimmedNonEmpty != nil || transaction.isTransferFundingActivity {
            return false
        }
        // Delivery destination wins over funding copy ("Transfer (bank funding)").
        if isExplicitMobileMoneyDelivery(transaction) {
            return true
        }
        if transactionLinksToBankBeneficiary(transaction) {
            return false
        }
        let normalizedTitle = transaction.title.lowercased()
        let normalizedType = transaction.type.lowercased()
        let normalizedSource = (transaction.source ?? "").lowercased()
        let normalizedNote = (transaction.note ?? "").lowercased()
        let normalizedRoute = normalizedDestinationRoute(transaction)
        if isBankRoute(normalizedRoute) || hasBankAccountTextSignal(transaction) {
            return false
        }
        return normalizedSource.contains("mobile")
            || normalizedSource.contains("beneficiary")
            || normalizedSource.contains("recipient")
            || isMobileMoneyRoute(normalizedRoute)
            || normalizedTitle.contains("mobile money")
            || normalizedType.contains("mobile")
            || normalizedNote.contains("mobile money")
            || transaction.beneficiaryId?.trimmedNonEmpty != nil
            || transaction.beneficiaryPhone?.trimmedNonEmpty != nil
    }

    func isBankAccount(_ transaction: WalletTransactionRecord) -> Bool {
        // An App User transfer stays in the App User history even when its
        // funding method is a bank account.
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return false
        }
        if isExplicitMobileMoneyDelivery(transaction) {
            return false
        }
        if transaction.isBankTransferFundingActivity {
            return true
        }
        if transaction.isTransferFundingActivity && !transaction.isBankTransferFundingActivity {
            return false
        }
        if transactionLinksToBankBeneficiary(transaction) {
            return true
        }
        let normalizedRoute = normalizedDestinationRoute(transaction)
        if isBankRoute(normalizedRoute) {
            return true
        }
        return hasBankAccountTextSignal(transaction)
    }

    private func isExplicitMobileMoneyDelivery(_ transaction: WalletTransactionRecord) -> Bool {
        let route = normalizedDestinationRoute(transaction)
        if isMobileMoneyRoute(route) {
            return true
        }
        let source = (transaction.source ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return source == "MOBILE_MONEY"
            || source == "EXTERNAL_MOBILE_MONEY"
            || source.contains("MOBILE_MONEY")
    }

    func isAppUserTransfer(_ transaction: WalletTransactionRecord) -> Bool {
        if transaction.recipientUserId?.trimmedNonEmpty != nil {
            return true
        }
        if transaction.isTransferFundingActivity ||
            transaction.beneficiaryId?.trimmedNonEmpty != nil ||
            transaction.beneficiaryPhone?.trimmedNonEmpty != nil ||
            isBankRoute(normalizedDestinationRoute(transaction)) ||
            isMobileMoneyRoute(normalizedDestinationRoute(transaction)) ||
            hasBankAccountTextSignal(transaction) {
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

    private func hasBankAccountTextSignal(_ transaction: WalletTransactionRecord) -> Bool {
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

    private func transactionLinksToBankBeneficiary(_ transaction: WalletTransactionRecord) -> Bool {
        if let beneficiaryId = transaction.beneficiaryId?.trimmedNonEmpty,
           let beneficiary = beneficiaries.first(where: { $0.id == beneficiaryId }),
           isBankBeneficiary(beneficiary) {
            return true
        }
        return false
    }

    private func isBankBeneficiary(_ beneficiary: BeneficiaryRecord) -> Bool {
        let fields = [
            beneficiary.type,
            beneficiary.network,
            beneficiary.providerChannel,
            beneficiary.afriexProviderChannel
        ]
        let routeText = fields
            .compactMap { $0?.trimmedNonEmpty }
            .joined(separator: " ")
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")

        if routeText.contains("BANK") || routeText.contains("SWIFT") {
            return true
        }
        if routeText.contains("MOBILE") ||
            routeText.contains("MOMO") ||
            beneficiary.mobileMoneyInstitutionCode?.trimmedNonEmpty != nil {
            return false
        }
        return beneficiary.accountNumber?.trimmedNonEmpty != nil ||
            beneficiary.bankName?.trimmedNonEmpty != nil ||
            beneficiary.institutionName?.trimmedNonEmpty != nil ||
            beneficiary.swiftBic?.trimmedNonEmpty != nil ||
            beneficiary.providerInstitutionCode?.trimmedNonEmpty != nil ||
            beneficiary.afriexInstitutionCode?.trimmedNonEmpty != nil ||
            beneficiary.institutionCode?.trimmedNonEmpty != nil
    }

    private func isBankRoute(_ route: String) -> Bool {
        route == "BANK" ||
            route == "BANK_ACCOUNT" ||
            route == "LOCAL_BANK" ||
            route == "SWIFT" ||
            route == "WIRE"
    }

    private func isMobileMoneyRoute(_ route: String) -> Bool {
        route == "MOBILE_MONEY" ||
            route == "MOBILEMONEY" ||
            route == "MM"
    }

    private func normalizedDestinationRoute(_ transaction: WalletTransactionRecord) -> String {
        transaction.destinationRoute?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_") ?? ""
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
