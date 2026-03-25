import Foundation
import Combine

enum OwnerRevenueWindow: String, CaseIterable, Identifiable {
    case last7Days
    case last30Days
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .last7Days: return "7D"
        case .last30Days: return "30D"
        case .all: return "All"
        }
    }
}

@MainActor
final class OwnerDashboardViewModel: ObservableObject {
    @Published private(set) var summary = OwnerRevenueSummaryRecord(
        totalCollected: 0,
        balance: 0,
        stripeForexEarnings: 0,
        mobileMoneyHiddenFee: 0,
        blindDateFees: 0,
        agentAuthorizationFees: 0,
        agentCashoutOwnerShare: 0,
        otherIncome: 0,
        transactionCount: 0,
        lastUpdate: nil
    )
    @Published private(set) var transactions: [OwnerRevenueTransactionRecord] = []
    @Published var activeWindow: OwnerRevenueWindow = .last30Days
    @Published var adminAccessEmail = ""
    @Published var isLoading = false
    @Published var isCashingOut = false
    @Published var isGrantingAdmin = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = OwnerAdminRepository()

    var filteredTransactions: [OwnerRevenueTransactionRecord] {
        switch activeWindow {
        case .all:
            return transactions
        case .last7Days:
            return filterTransactions(days: 7)
        case .last30Days:
            return filterTransactions(days: 30)
        }
    }

    var filteredNetRevenue: Double {
        filteredTransactions.reduce(0) { $0 + $1.amount }
    }

    var canGrantAdminAccess: Bool {
        adminAccessValidationMessage == nil && !isGrantingAdmin
    }

    var adminAccessValidationMessage: String? {
        let email = adminAccessEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty else { return "User email is required." }
        guard isValidEmail(email) else { return "Enter a valid email address." }
        return nil
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let summaryTask = repository.fetchRevenueSummary()
            async let txTask = repository.fetchRevenueTransactions()
            summary = try await summaryTask
            transactions = try await txTask
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func cashOut() async {
        isCashingOut = true
        errorMessage = nil
        defer { isCashingOut = false }

        do {
            statusMessage = try await repository.cashOutOwnerRevenue()
            await refresh()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func grantAdminAccess() async {
        if let validation = adminAccessValidationMessage {
            errorMessage = validation
            return
        }

        isGrantingAdmin = true
        errorMessage = nil
        defer { isGrantingAdmin = false }

        do {
            let message = try await repository.grantAdminAccess(email: adminAccessEmail)
            statusMessage = message
            adminAccessEmail = ""
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func filterTransactions(days: Int) -> [OwnerRevenueTransactionRecord] {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else {
            return transactions
        }
        return transactions.filter { tx in
            guard let createdAt = tx.createdAt else { return false }
            return createdAt >= cutoff
        }
    }

    private func isValidEmail(_ value: String) -> Bool {
        let pattern = "^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$"
        return value.range(of: pattern, options: .regularExpression) != nil
    }
}
