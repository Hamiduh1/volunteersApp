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

struct OwnerCountryRevenueTotal: Identifiable {
    var id: String { country }
    let country: String
    let total: Double
}

@MainActor
final class OwnerDashboardViewModel: ObservableObject {
    @Published private(set) var summary = OwnerRevenueSummaryRecord(
        totalCollected: 0,
        balance: 0,
        stripeForexEarnings: 0,
        stripeTransactionOwnerFees: 0,
        mobileMoneyHiddenFee: 0,
        remittanceTopUpRevenue: 0,
        walletExternalCurrencyChangeFee: 0,
        blindDateFees: 0,
        eventTicketOwnerFee: 0,
        agentAuthorizationFees: 0,
        agentCashoutOwnerShare: 0,
        agentCashoutAgentShareMirrored: 0,
        marketplacePlatinumFee: 0,
        garageSaleFee: 0,
        otherIncome: 0,
        stripeProcessorRevenue: 0,
        afriexProcessorRevenue: 0,
        dahabshiilProcessorRevenue: 0,
        otherProcessorRevenue: 0,
        transactionCount: 0,
        lastUpdate: nil
    )
    @Published private(set) var feeSettings = OwnerFeeSettingsRecord(
        blindDateFeeUsd: 0,
        agentAuthorizationFeeUsd: 1,
        adPostFeeUsd: 1,
        forexProfitMargin: 0.010,
        stripeForexDepositProfitMargin: 0.005,
        stripeTransactionOwnerFeeRate: 0.006,
        mobileMoneyHiddenFeeRate: 0,
        remittanceDefaultBankFeeUsd: 0,
        remittanceDefaultMobileMoneyFeeUsd: 0,
        remittanceDefaultSwiftProviderFeeUsd: 0,
        remittanceSwiftProviderFeeRate: 0.0025,
        remittanceDefaultBankTopUpUsd: 0,
        remittanceDefaultMobileMoneyTopUpUsd: 0,
        remittanceDefaultSwiftTopUpUsd: 0,
        remittanceSwiftTopUpRate: 0,
        remittanceSwiftFxMargin: 0,
        remittanceBankFeesByCountry: OwnerFeeSettingsRecord.defaultRemittanceBankFeesByCountry,
        remittanceMobileMoneyFeesByCountry: OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyFeesByCountry,
        remittanceBankTopUpByCountry: OwnerFeeSettingsRecord.defaultRemittanceBankTopUpByCountry,
        remittanceMobileMoneyTopUpByCountry: OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyTopUpByCountry,
        remittanceBankFxMarginsByCountry: OwnerFeeSettingsRecord.defaultRemittanceBankFxMarginsByCountry,
        remittanceMobileMoneyFxMarginsByCountry: OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyFxMarginsByCountry,
        eventTicketOwnerFeeRate: 0.05,
        marketplacePlatinumFeeRate: 0.02,
        garageSaleFeeRate: 0.02,
        agentCashoutAgentShareRate: 0.70,
        agentCashoutOwnerShareRate: 0.30,
        walletExternalCurrencyChangeFeeRate: 0.01
    )
    @Published private(set) var transactions: [OwnerRevenueTransactionRecord] = []
    @Published private(set) var countrySourceTotals: [String: [String: Double]] = [:]
    @Published private(set) var afriexBusinessWalletMirror: OwnerAfriexBusinessWalletMirrorRecord?
    @Published private(set) var stripePlatformSettlementMirror: OwnerStripePlatformSettlementMirrorRecord?
    @Published var activeWindow: OwnerRevenueWindow = .last30Days
    @Published var selectedCountry = ""
    @Published var isLoading = false
    @Published var isCountryAnalyticsLoading = false
    @Published var isCashingOut = false
    @Published var isSyncingAfriexMirror = false
    @Published var isSyncingStripeMirror = false
    @Published var isToppingUpAfriexMirror = false
    @Published var afriexTopUpAmountText = "500"
    @Published var afriexTopUpCurrency = "USD"
    @Published var adminGrantEmail = ""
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

    var displayedStripeRevenue: Double {
        displayedRevenue(forIdentifiers: ["STRIPE"], summaryValue: summary.stripeProcessorRevenue)
    }

    var displayedAfriexRevenue: Double {
        displayedRevenue(forIdentifiers: ["AFRIEX"], summaryValue: summary.afriexProcessorRevenue)
    }

    var displayedDahabshiilRevenue: Double {
        displayedRevenue(
            forIdentifiers: ["DAHABSHIIL", "DAHABSHIIL_CONNECT"],
            summaryValue: summary.dahabshiilProcessorRevenue
        )
    }

    var displayedOtherRevenue: Double {
        displayedRevenue(forIdentifiers: ["OTHER"], summaryValue: summary.otherProcessorRevenue)
    }

    var totalCollectedRevenue: Double {
        if summary.totalCollected > 0 { return summary.totalCollected }
        return [
            summary.stripeForexEarnings,
            summary.stripeTransactionOwnerFees,
            summary.mobileMoneyHiddenFee,
            summary.remittanceTopUpRevenue,
            summary.walletExternalCurrencyChangeFee,
            summary.blindDateFees,
            summary.eventTicketOwnerFee,
            summary.agentAuthorizationFees,
            summary.agentCashoutOwnerShare,
            summary.marketplacePlatinumFee,
            summary.garageSaleFee,
            summary.otherIncome
        ].reduce(0, +)
    }

    var settlementReportSummary: String {
        "Accounting-only mirror for provider settlement and platform revenue. This is not an owner wallet and does not store customer funds."
    }

    var settlementExportLine: String {
        "Use exports for reconciliation only. Stripe and provider business settlements should complete outside the app."
    }

    var partnerFloatRowsCount: Int {
        afriexBusinessWalletMirror?.balances.count ?? 0
    }

    var availableCountries: [String] {
        var countries = CountryDirectory.globalCountries
        if !countries.contains("Unknown") {
            countries.append("Unknown")
        }
        return countries
    }

    var countriesWithRevenueCount: Int {
        countrySourceTotals.reduce(into: 0) { count, entry in
            if entry.value.values.reduce(0, +) > 0 {
                count += 1
            }
        }
    }

    func countryHasRevenue(_ country: String) -> Bool {
        (countrySourceTotals[country]?.values.reduce(0, +) ?? 0) > 0
    }

    var selectedCountryTotal: Double {
        (countrySourceTotals[selectedCountry] ?? [:]).values.reduce(0, +)
    }

    var selectedCountrySourceBreakdown: [(source: String, amount: Double)] {
        (countrySourceTotals[selectedCountry] ?? [:])
            .map { (source: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }
    }

    var topCountries: [OwnerCountryRevenueTotal] {
        countrySourceTotals.map { country, sources in
            OwnerCountryRevenueTotal(country: country, total: sources.values.reduce(0, +))
        }
        .sorted { lhs, rhs in
            if lhs.total == rhs.total {
                return lhs.country.localizedCaseInsensitiveCompare(rhs.country) == .orderedAscending
            }
            return lhs.total > rhs.total
        }
        .prefix(8)
        .map { $0 }
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            // Clears legacy balance snapshots without touching the revenue audit ledger.
            try? await repository.enforceProviderSettlementReportingOnly()
            async let summaryTask = repository.fetchRevenueSummary()
            async let txTask = repository.fetchRevenueTransactions(limit: 250)
            async let feeTask = repository.fetchFeeSettings()
            async let afriexMirrorTask = repository.fetchAfriexBusinessWalletMirror()
            async let stripeMirrorTask = repository.fetchStripePlatformSettlementMirror()
            summary = try await summaryTask
            let loadedTransactions = try await txTask
            feeSettings = try await feeTask
            transactions = loadedTransactions
            afriexBusinessWalletMirror = try await afriexMirrorTask
            stripePlatformSettlementMirror = try await stripeMirrorTask
            await rebuildCountryAnalytics(from: loadedTransactions)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func syncAfriexBusinessWalletMirror() async {
        isSyncingAfriexMirror = true
        errorMessage = nil
        defer { isSyncingAfriexMirror = false }

        do {
            afriexBusinessWalletMirror = try await repository.syncAfriexBusinessWalletMirror()
            statusMessage = "Afriex business wallet mirror refreshed."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func syncStripePlatformSettlementMirror() async {
        isSyncingStripeMirror = true
        errorMessage = nil
        defer { isSyncingStripeMirror = false }

        do {
            stripePlatformSettlementMirror = try await repository.syncStripePlatformSettlementMirror()
            statusMessage = "Stripe settlement mirror refreshed."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func topupAfriexSandboxBusinessWallet() async {
        let amount = Double(afriexTopUpAmountText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")) ?? 0
        guard amount > 0 else {
            errorMessage = "Enter a positive top-up amount."
            return
        }

        isToppingUpAfriexMirror = true
        errorMessage = nil
        defer { isToppingUpAfriexMirror = false }

        do {
            afriexBusinessWalletMirror = try await repository.topupAfriexSandboxBusinessWallet(
                amount: amount,
                currency: afriexTopUpCurrency
            )
            statusMessage = "Afriex sandbox business wallet topped up."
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

    func settlementSummaryShareText() -> String {
        let generatedAt = Date()
        var lines: [String] = [
            "SoftSolutions Owner Settlement Report",
            "Generated: \(settlementTimestamp(generatedAt))",
            "Window: \(activeWindow.label)",
            "",
            settlementReportSummary,
            "",
            "Platform Revenue",
            "- Total collected: \(currency(totalCollectedRevenue))",
            "- \(activeWindow.label) net revenue: \(currency(filteredNetRevenue))",
            "- Provider-held settlement only. No in-app balance is maintained.",
            "- Revenue ledger entries in window: \(filteredTransactions.count)",
            "- Total revenue entries tracked: \(summary.transactionCount)",
            ""
        ]

        lines.append("Provider Revenue Mix (\(activeWindow.label))")
        for item in settlementProviderMixRows {
            lines.append("- \(item.label): \(currency(item.amount))")
        }
        lines.append("")

        lines.append("Revenue Source Buckets (all-time)")
        for item in revenueSourceRows {
            lines.append("- \(item.label): \(currency(item.amount))")
        }

        if !partnerFloatRows.isEmpty {
            lines.append("")
            lines.append("Partner Float Mirror")
            lines.append("- Provider float shown below is mirrored operational data, not platform revenue.")
            for row in partnerFloatRows {
                lines.append("- Afriex \(row.currency): \(currency(row.amount, code: row.currency))")
            }
        }

        if let stripeMirror = stripePlatformSettlementMirror {
            lines.append("")
            lines.append("Stripe Provider Settlement Mirror")
            lines.append("- Status: \(stripeMirror.lastSyncStatus.capitalized) \(stripeMirror.livemode ? "(Production)" : "(Sandbox)")")
            for row in stripeMirror.available {
                lines.append("- Stripe available \(row.currency): \(currency(row.amount, code: row.currency))")
            }
            for row in stripeMirror.pending {
                lines.append("- Stripe pending \(row.currency): \(currency(row.amount, code: row.currency))")
            }
        }

        if let updatedAt = summary.lastUpdate {
            lines.append("")
            lines.append("Last revenue update: \(settlementTimestamp(updatedAt))")
        }

        return lines.joined(separator: "\n")
    }

    func settlementExportFileURL() -> URL? {
        do {
            return try makeSettlementExportFile()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    func grantAdminAccess(ownerId: String) async {
        let cleanEmail = adminGrantEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanEmail.isEmpty else {
            errorMessage = "Admin email is required."
            return
        }
        guard cleanEmail.contains("@") else {
            errorMessage = "Enter a valid email address."
            return
        }

        isGrantingAdmin = true
        errorMessage = nil
        defer { isGrantingAdmin = false }

        do {
            statusMessage = try await repository.grantAdminAccess(ownerId: ownerId, email: cleanEmail)
            adminGrantEmail = ""
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func selectCountry(_ country: String) {
        selectedCountry = country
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

    private func displayedRevenue(forIdentifiers identifiers: [String], summaryValue: Double) -> Double {
        if activeWindow == .all && hasSummaryProcessorTotals {
            return summaryValue
        }
        let normalizedIdentifiers = Set(identifiers.map { $0.uppercased() })
        return filteredTransactions.reduce(0) { partial, tx in
            let normalized = normalizedRevenueIdentifier(for: tx)
            if let normalized, normalizedIdentifiers.contains(normalized) {
                return partial + tx.amount
            }
            if normalizedIdentifiers.contains("OTHER"), normalized == nil {
                return partial + tx.amount
            }
            return partial
        }
    }

    private var hasSummaryProcessorTotals: Bool {
        summary.stripeProcessorRevenue != 0 ||
        summary.afriexProcessorRevenue != 0 ||
        summary.dahabshiilProcessorRevenue != 0 ||
        summary.otherProcessorRevenue != 0
    }

    func revenueNetworkLabel(for transaction: OwnerRevenueTransactionRecord) -> String? {
        normalizedRevenueIdentifier(for: transaction).map(displayLabel(forRevenueIdentifier:))
    }

    private func normalizedRevenueIdentifier(for transaction: OwnerRevenueTransactionRecord) -> String? {
        let candidate = transaction.provider?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? transaction.processor?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return candidate?.uppercased()
    }

    private func displayLabel(forRevenueIdentifier identifier: String) -> String {
        switch identifier {
        case "STRIPE":
            return "Stripe"
        case "AFRIEX":
            return "Afriex"
        case "DAHABSHIIL", "DAHABSHIIL_CONNECT":
            return "Dahabshiil"
        case "OTHER":
            return "Other"
        default:
            return identifier.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func rebuildCountryAnalytics(from transactions: [OwnerRevenueTransactionRecord]) async {
        isCountryAnalyticsLoading = true
        defer { isCountryAnalyticsLoading = false }

        let relatedUserIds = transactions.compactMap { tx in
            tx.relatedUserId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        var countriesByUserId: [String: String] = [:]

        if !relatedUserIds.isEmpty {
            do {
                countriesByUserId = try await repository.fetchUserCountries(userIds: relatedUserIds)
            } catch {
                countriesByUserId = [:]
            }
        }

        var grouped: [String: [String: Double]] = [:]
        for tx in transactions {
            let source = tx.source.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "otherIncome"
            let country: String
            if let userId = tx.relatedUserId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
                let rawCountry = countriesByUserId[userId] ?? "Unknown"
                country = CountryDirectory.canonicalGlobalCountry(from: rawCountry) ?? rawCountry
            } else {
                country = "Unknown"
            }

            var sourceTotals = grouped[country] ?? [:]
            sourceTotals[source, default: 0] += tx.amount
            grouped[country] = sourceTotals
        }

        countrySourceTotals = grouped

        let currentSelection = selectedCountry.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentSelection.isEmpty || !availableCountries.contains(currentSelection) {
            if let first = topCountries.first?.country {
                selectedCountry = first
            } else {
                selectedCountry = CountryDirectory.defaultGlobalCountry
            }
        }
    }

    private var settlementProviderMixRows: [(label: String, amount: Double)] {
        [
            ("Stripe", displayedStripeRevenue),
            ("Afriex", displayedAfriexRevenue),
            ("Dahabshiil", displayedDahabshiilRevenue),
            ("Other", displayedOtherRevenue)
        ]
    }

    private var revenueSourceRows: [(label: String, amount: Double)] {
        [
            ("Stripe FX", summary.stripeForexEarnings),
            ("Stripe Card Transaction Fee", summary.stripeTransactionOwnerFees),
            ("Mobile Hidden Fee", summary.mobileMoneyHiddenFee),
            ("Remittance Top-Up", summary.remittanceTopUpRevenue),
            ("External Payout FX Fee", summary.walletExternalCurrencyChangeFee),
            ("Blind Date Fees", summary.blindDateFees),
            ("Event Ticket Owner Fee", summary.eventTicketOwnerFee),
            ("Agent Authorization", summary.agentAuthorizationFees),
            ("Agent Cash-Out Owner Share", summary.agentCashoutOwnerShare),
            ("Marketplace Commission", summary.marketplacePlatinumFee),
            ("Garage Sale Fee", summary.garageSaleFee),
            ("Other Income", summary.otherIncome)
        ]
    }

    private var partnerFloatRows: [(currency: String, amount: Double)] {
        (afriexBusinessWalletMirror?.balances ?? [])
            .compactMap { row in
                guard let amount = row.amount else { return nil }
                return (currency: row.currency, amount: amount)
            }
    }

    private func makeSettlementExportFile() throws -> URL {
        let generatedAt = Date()
        let csv = settlementExportCSV(generatedAt: generatedAt)
        let fileDate = settlementFileStamp(generatedAt)
        let filename = "owner-settlement-report-\(fileDate).csv"
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try csv.write(to: destination, atomically: true, encoding: .utf8)
        return destination
    }

    private func settlementExportCSV(generatedAt: Date) -> String {
        var rows: [[String]] = []
        rows.append(["section", "metric", "value", "currency", "scope", "notes"])

        rows.append([
            "meta",
            "generatedAt",
            settlementTimestamp(generatedAt),
            "",
            activeWindow.label,
            "Accounting-only settlement export"
        ])
        rows.append([
            "meta",
            "reportSummary",
            settlementReportSummary,
            "",
            activeWindow.label,
            "No customer or owner wallet custody"
        ])

        rows.append([
            "summary",
            "totalCollectedRevenue",
            decimal(totalCollectedRevenue),
            "USD",
            "all",
            "Platform revenue summary"
        ])
        rows.append([
            "summary",
            "filteredNetRevenue",
            decimal(filteredNetRevenue),
            "USD",
            activeWindow.label,
            "Revenue in selected window"
        ])
        rows.append([
            "summary",
            "providerSettlementOnly",
            "0",
            "",
            "all",
            "No SoftSolutions-held balance; reconcile with Stripe and Afriex provider mirrors"
        ])
        rows.append([
            "summary",
            "filteredTransactionCount",
            "\(filteredTransactions.count)",
            "",
            activeWindow.label,
            "Revenue ledger entries loaded in selected window"
        ])
        rows.append([
            "summary",
            "trackedTransactionCount",
            "\(summary.transactionCount)",
            "",
            "all",
            "All-time summary count from platform_revenue"
        ])

        for item in settlementProviderMixRows {
            rows.append([
                "providerMix",
                item.label,
                decimal(item.amount),
                "USD",
                activeWindow.label,
                "Revenue mix by processor"
            ])
        }

        for item in revenueSourceRows {
            rows.append([
                "revenueSource",
                item.label,
                decimal(item.amount),
                "USD",
                "all",
                "Source bucket from system/platform_revenue"
            ])
        }

        for row in partnerFloatRows {
            rows.append([
                "partnerFloat",
                "Afriex \(row.currency)",
                decimal(row.amount),
                row.currency,
                "liveMirror",
                "Partner payout float mirror only, not platform revenue"
            ])
        }

        if let stripeMirror = stripePlatformSettlementMirror {
            for row in stripeMirror.available {
                rows.append([
                    "providerSettlement",
                    "Stripe available \(row.currency)",
                    decimal(row.amount),
                    row.currency,
                    stripeMirror.livemode ? "productionMirror" : "sandboxMirror",
                    "Stripe-held settlement mirror only, not platform revenue or a customer balance"
                ])
            }
            for row in stripeMirror.pending {
                rows.append([
                    "providerSettlement",
                    "Stripe pending \(row.currency)",
                    decimal(row.amount),
                    row.currency,
                    stripeMirror.livemode ? "productionMirror" : "sandboxMirror",
                    "Stripe-held settlement mirror only, not platform revenue or a customer balance"
                ])
            }
        }

        for tx in filteredTransactions {
            rows.append([
                "revenueTransaction",
                revenueSourceLabel(tx.source),
                decimal(tx.amount),
                "USD",
                activeWindow.label,
                revenueTransactionNotes(tx)
            ])
            rows.append([
                "revenueTransactionDetail",
                tx.id,
                settlementTimestamp(tx.createdAt),
                tx.processor ?? "",
                tx.provider ?? "",
                tx.settlementCategory ?? ""
            ])
        }

        return rows
            .map { $0.map(csvEscaped).joined(separator: ",") }
            .joined(separator: "\n")
    }

    private func revenueTransactionNotes(_ transaction: OwnerRevenueTransactionRecord) -> String {
        var parts: [String] = []
        if let note = transaction.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            parts.append(note)
        }
        if let relatedUserId = transaction.relatedUserId?.trimmingCharacters(in: .whitespacesAndNewlines), !relatedUserId.isEmpty {
            parts.append("userId=\(relatedUserId)")
        }
        if let processor = transaction.processor?.trimmingCharacters(in: .whitespacesAndNewlines), !processor.isEmpty {
            parts.append("processor=\(processor)")
        }
        if let provider = transaction.provider?.trimmingCharacters(in: .whitespacesAndNewlines), !provider.isEmpty {
            parts.append("provider=\(provider)")
        }
        if let settlementCategory = transaction.settlementCategory?.trimmingCharacters(in: .whitespacesAndNewlines), !settlementCategory.isEmpty {
            parts.append("flow=\(settlementCategory)")
        }
        return parts.joined(separator: " | ")
    }

    private func revenueSourceLabel(_ source: String) -> String {
        switch source {
        case "stripeForexEarnings":
            return "Stripe FX"
        case "stripeTransactionOwnerFees":
            return "Stripe Card Transaction Fee"
        case "mobileMoneyHiddenFee":
            return "Mobile Hidden Fee"
        case "remittanceTopUpRevenue":
            return "Remittance Top-Up"
        case "walletExternalCurrencyChangeFee":
            return "External Payout FX Fee"
        case "blindDateFees":
            return "Blind Date Fees"
        case "agentAuthorizationFees":
            return "Agent Authorization"
        case "agentCashoutOwnerShare":
            return "Agent Cash-Out Owner Share"
        case "eventTicketOwnerFee":
            return "Event Ticket Owner Fee"
        case "advertisementFees", "adPostFee":
            return "Sponsored Ad Fee"
        case "marketplacePlatinumFee":
            return "Marketplace Commission"
        case "garageSaleFee":
            return "Garage Sale Fee"
        case "otherIncome":
            return "Other Income"
        default:
            return source.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func decimal(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func currency(_ value: Double, code: String = "USD") -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return formatter.string(from: NSNumber(value: value)) ?? "\(code) \(decimal(value))"
    }

    private func settlementTimestamp(_ date: Date?) -> String {
        guard let date else { return "--" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func settlementFileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private func csvEscaped(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
