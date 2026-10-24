import Foundation
import Combine

@MainActor
final class OwnerFeeSettingsViewModel: ObservableObject {
    static let remittanceBankCountries = OwnerFeeSettingsRecord.remittanceBankCountries
    static let remittanceMobileMoneyCountries = OwnerFeeSettingsRecord.remittanceMobileMoneyCountries
    static let defaultRemittanceBankFeesByCountry = OwnerFeeSettingsRecord.defaultRemittanceBankFeesByCountry
    static let defaultRemittanceMobileMoneyFeesByCountry = OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyFeesByCountry
    static let defaultRemittanceBankTopUpByCountry = OwnerFeeSettingsRecord.defaultRemittanceBankTopUpByCountry
    static let defaultRemittanceMobileMoneyTopUpByCountry = OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyTopUpByCountry
    static let defaultRemittanceBankFxMarginsByCountry = OwnerFeeSettingsRecord.defaultRemittanceBankFxMarginsByCountry
    static let defaultRemittanceMobileMoneyFxMarginsByCountry = OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyFxMarginsByCountry

    @Published var blindDateFeeUsd = "0.0"
    @Published var agentAuthorizationFeeUsd = "1.0"
    @Published var adPostFeeUsd = "0.0"
    @Published var forexProfitMargin = "0.010"
    @Published var stripeForexDepositProfitMargin = "0.005"
    @Published var stripeTransactionOwnerFeeRate = "0.006"
    @Published var mobileMoneyHiddenFeeRate = "0.0"
    @Published var remittanceDefaultBankFeeUsd = "0.0"
    @Published var remittanceDefaultMobileMoneyFeeUsd = "0.0"
    @Published var remittanceDefaultSwiftProviderFeeUsd = "0.0"
    @Published var remittanceSwiftProviderFeeRate = "0.0025"
    @Published var remittanceDefaultBankTopUpUsd = "0.0"
    @Published var remittanceDefaultMobileMoneyTopUpUsd = "0.0"
    @Published var remittanceDefaultSwiftTopUpUsd = "0.0"
    @Published var remittanceSwiftTopUpRate = "0.0"
    @Published var remittanceSwiftFxMargin = "0.0"
    @Published var remittancePreviewAmountUsd = "100.0"
    @Published var eventTicketOwnerFeeRate = "0.05"
    @Published var marketplacePlatinumFeeRate = "0.02"
    @Published var garageSaleFeeRate = "0.02"
    @Published var agentCashoutAgentShareRate = "0.70"
    @Published var agentCashoutOwnerShareRate = "0.30"
    @Published var walletExternalCurrencyChangeFeeRate = "0.01"
    @Published private(set) var remittanceBankFeeTexts: [String: String] = [:]
    @Published private(set) var remittanceMobileMoneyFeeTexts: [String: String] = [:]
    @Published private(set) var remittanceBankTopUpTexts: [String: String] = [:]
    @Published private(set) var remittanceMobileMoneyTopUpTexts: [String: String] = [:]
    @Published private(set) var remittanceBankFxMarginTexts: [String: String] = [:]
    @Published private(set) var remittanceMobileMoneyFxMarginTexts: [String: String] = [:]

    @Published var isLoading = false
    @Published var isSaving = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var missingFieldLabels: [String] = []

    private let repository = OwnerAdminRepository()
    private let defaultRecord = OwnerFeeSettingsRecord(
        blindDateFeeUsd: 0.0,
        agentAuthorizationFeeUsd: 1.0,
        adPostFeeUsd: 0.0,
        forexProfitMargin: 0.010,
        stripeForexDepositProfitMargin: 0.005,
        stripeTransactionOwnerFeeRate: 0.006,
        mobileMoneyHiddenFeeRate: 0.0,
        remittanceDefaultBankFeeUsd: 0.0,
        remittanceDefaultMobileMoneyFeeUsd: 0.0,
        remittanceDefaultSwiftProviderFeeUsd: 0.0,
        remittanceSwiftProviderFeeRate: 0.0025,
        remittanceDefaultBankTopUpUsd: 0.0,
        remittanceDefaultMobileMoneyTopUpUsd: 0.0,
        remittanceDefaultSwiftTopUpUsd: 0.0,
        remittanceSwiftTopUpRate: 0.0,
        remittanceSwiftFxMargin: 0.0,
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
    private var loadedRecord: OwnerFeeSettingsRecord?

    var hasUnsavedChanges: Bool {
        guard let current = parseRecord() else { return false }
        guard let loadedRecord else { return true }
        return !recordsEqual(current, loadedRecord)
    }

    var canSave: Bool {
        !isLoading && !isSaving && validationMessage == nil && hasUnsavedChanges
    }

    var hasMissingFields: Bool {
        !missingFieldLabels.isEmpty
    }

    var canBackfillMissingFields: Bool {
        hasMissingFields && !isLoading && !isSaving && validationMessage == nil
    }

    var corridorFxMarginPlaceholder: String {
        let trimmed = forexProfitMargin.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Global" : "Global \(trimmed)"
    }

    var validationMessage: String? {
        guard let record = parseRecord() else {
            return "Enter valid numeric values for all fee fields."
        }

        guard record.blindDateFeeUsd >= 0,
              record.agentAuthorizationFeeUsd >= 0,
              record.adPostFeeUsd >= 0,
              record.remittanceDefaultBankFeeUsd >= 0,
              record.remittanceDefaultMobileMoneyFeeUsd >= 0,
              record.remittanceDefaultSwiftProviderFeeUsd >= 0,
              record.remittanceDefaultBankTopUpUsd >= 0,
              record.remittanceDefaultMobileMoneyTopUpUsd >= 0,
              record.remittanceDefaultSwiftTopUpUsd >= 0,
              record.remittanceBankFeesByCountry.values.allSatisfy({ $0 >= 0 }),
              record.remittanceMobileMoneyFeesByCountry.values.allSatisfy({ $0 >= 0 }),
              record.remittanceBankTopUpByCountry.values.allSatisfy({ $0 >= 0 }),
              record.remittanceMobileMoneyTopUpByCountry.values.allSatisfy({ $0 >= 0 }) else {
            return "USD fees cannot be negative."
        }
        guard (0...1).contains(record.forexProfitMargin),
              (0...1).contains(record.stripeForexDepositProfitMargin),
              (0...1).contains(record.stripeTransactionOwnerFeeRate),
              (0...1).contains(record.mobileMoneyHiddenFeeRate),
              (0...1).contains(record.remittanceSwiftProviderFeeRate),
              (0...1).contains(record.remittanceSwiftTopUpRate),
              (0...1).contains(record.remittanceSwiftFxMargin),
              record.remittanceBankFxMarginsByCountry.values.allSatisfy({ (0...1).contains($0) }),
              record.remittanceMobileMoneyFxMarginsByCountry.values.allSatisfy({ (0...1).contains($0) }),
              (0...1).contains(record.eventTicketOwnerFeeRate),
              (0...1).contains(record.marketplacePlatinumFeeRate),
              (0...1).contains(record.garageSaleFeeRate),
              (0...1).contains(record.agentCashoutAgentShareRate),
              (0...1).contains(record.agentCashoutOwnerShareRate),
              (0...1).contains(record.walletExternalCurrencyChangeFeeRate) else {
            return "Margin and fee-rate values must be between 0 and 1."
        }
        guard abs((record.agentCashoutAgentShareRate + record.agentCashoutOwnerShareRate) - 1) < 0.000001 else {
            return "Agent cash-out split must add up to 1.0."
        }
        return nil
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        missingFieldLabels = []
        defer { isLoading = false }

        do {
            let record = try await repository.fetchFeeSettings()
            loadedRecord = record
            apply(record)
            missingFieldLabels = Array(NSOrderedSet(array: record.missingFieldKeys.compactMap(label(forMissingKey:)))) as? [String] ?? []
            if !missingFieldLabels.isEmpty {
                statusMessage = "Loaded defaults for \(missingFieldLabels.count) missing fee setting(s). Save to backfill them."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func save() async {
        guard validationMessage == nil, let record = parseRecord() else {
            errorMessage = validationMessage ?? "Enter valid numeric values for all fee fields."
            return
        }

        isSaving = true
        errorMessage = nil
        statusMessage = nil
        defer { isSaving = false }

        do {
            try await repository.saveFeeSettings(record)
            let savedRecord = normalizedSavedRecord(from: record)
            loadedRecord = savedRecord
            apply(savedRecord)
            missingFieldLabels = []
            statusMessage = "Fee settings saved."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func restoreLastLoaded() {
        guard let loadedRecord else { return }
        errorMessage = nil
        statusMessage = nil
        apply(loadedRecord)
    }

    func applyDefaults() {
        errorMessage = nil
        statusMessage = nil
        apply(defaultRecord)
    }

    func backfillMissingFields() async {
        guard canBackfillMissingFields else { return }
        await save()
    }

    private func parseRecord() -> OwnerFeeSettingsRecord? {
        guard
            let blind = Double(blindDateFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let agent = Double(agentAuthorizationFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let adPost = Double(adPostFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let forex = Double(forexProfitMargin.trimmingCharacters(in: .whitespacesAndNewlines)),
            let stripe = Double(stripeForexDepositProfitMargin.trimmingCharacters(in: .whitespacesAndNewlines)),
            let stripeTransactionFee = Double(stripeTransactionOwnerFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let hidden = Double(mobileMoneyHiddenFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let remittanceDefaultBank = Double(remittanceDefaultBankFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let remittanceDefaultMobileMoney = Double(remittanceDefaultMobileMoneyFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let remittanceDefaultSwiftProvider = Double(remittanceDefaultSwiftProviderFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let swiftProviderFeeRate = Double(remittanceSwiftProviderFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let remittanceDefaultBankTopUp = Double(remittanceDefaultBankTopUpUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let remittanceDefaultMobileMoneyTopUp = Double(remittanceDefaultMobileMoneyTopUpUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let remittanceDefaultSwiftTopUp = Double(remittanceDefaultSwiftTopUpUsd.trimmingCharacters(in: .whitespacesAndNewlines)),
            let swiftTopUpRate = Double(remittanceSwiftTopUpRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let swiftFxMargin = Double(remittanceSwiftFxMargin.trimmingCharacters(in: .whitespacesAndNewlines)),
            let eventOwnerFee = Double(eventTicketOwnerFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let marketplaceFee = Double(marketplacePlatinumFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let garageSaleFee = Double(garageSaleFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let agentCashoutAgent = Double(agentCashoutAgentShareRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let agentCashoutOwner = Double(agentCashoutOwnerShareRate.trimmingCharacters(in: .whitespacesAndNewlines)),
            let walletExt = Double(walletExternalCurrencyChangeFeeRate.trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            return nil
        }

        guard
            let bankCountryFees = parseCountryFeeTexts(
                remittanceBankFeeTexts,
                countries: Self.remittanceBankCountries,
                defaults: Self.defaultRemittanceBankFeesByCountry
            ),
            let mobileMoneyCountryFees = parseCountryFeeTexts(
                remittanceMobileMoneyFeeTexts,
                countries: Self.remittanceMobileMoneyCountries,
                defaults: Self.defaultRemittanceMobileMoneyFeesByCountry
            ),
            let bankTopUpByCountry = parseCountryFeeTexts(
                remittanceBankTopUpTexts,
                countries: Self.remittanceBankCountries,
                defaults: Self.defaultRemittanceBankTopUpByCountry
            ),
            let mobileMoneyTopUpByCountry = parseCountryFeeTexts(
                remittanceMobileMoneyTopUpTexts,
                countries: Self.remittanceMobileMoneyCountries,
                defaults: Self.defaultRemittanceMobileMoneyTopUpByCountry
            ),
            let bankFxMargins = parseOptionalCountryRateTexts(
                remittanceBankFxMarginTexts,
                countries: Self.remittanceBankCountries
            ),
            let mobileMoneyFxMargins = parseOptionalCountryRateTexts(
                remittanceMobileMoneyFxMarginTexts,
                countries: Self.remittanceMobileMoneyCountries
            )
        else {
            return nil
        }

        return OwnerFeeSettingsRecord(
            blindDateFeeUsd: blind,
            agentAuthorizationFeeUsd: agent,
            adPostFeeUsd: adPost,
            forexProfitMargin: forex,
            stripeForexDepositProfitMargin: stripe,
            stripeTransactionOwnerFeeRate: stripeTransactionFee,
            mobileMoneyHiddenFeeRate: hidden,
            remittanceDefaultBankFeeUsd: remittanceDefaultBank,
            remittanceDefaultMobileMoneyFeeUsd: remittanceDefaultMobileMoney,
            remittanceDefaultSwiftProviderFeeUsd: remittanceDefaultSwiftProvider,
            remittanceSwiftProviderFeeRate: swiftProviderFeeRate,
            remittanceDefaultBankTopUpUsd: remittanceDefaultBankTopUp,
            remittanceDefaultMobileMoneyTopUpUsd: remittanceDefaultMobileMoneyTopUp,
            remittanceDefaultSwiftTopUpUsd: remittanceDefaultSwiftTopUp,
            remittanceSwiftTopUpRate: swiftTopUpRate,
            remittanceSwiftFxMargin: swiftFxMargin,
            remittanceBankFeesByCountry: bankCountryFees,
            remittanceMobileMoneyFeesByCountry: mobileMoneyCountryFees,
            remittanceBankTopUpByCountry: bankTopUpByCountry,
            remittanceMobileMoneyTopUpByCountry: mobileMoneyTopUpByCountry,
            remittanceBankFxMarginsByCountry: bankFxMargins,
            remittanceMobileMoneyFxMarginsByCountry: mobileMoneyFxMargins,
            eventTicketOwnerFeeRate: eventOwnerFee,
            marketplacePlatinumFeeRate: marketplaceFee,
            garageSaleFeeRate: garageSaleFee,
            agentCashoutAgentShareRate: agentCashoutAgent,
            agentCashoutOwnerShareRate: agentCashoutOwner,
            walletExternalCurrencyChangeFeeRate: walletExt
        )
    }

    private func apply(_ record: OwnerFeeSettingsRecord) {
        blindDateFeeUsd = format(record.blindDateFeeUsd, maxFractionDigits: 2)
        agentAuthorizationFeeUsd = format(record.agentAuthorizationFeeUsd, maxFractionDigits: 2)
        adPostFeeUsd = format(record.adPostFeeUsd, maxFractionDigits: 2)
        forexProfitMargin = format(record.forexProfitMargin, maxFractionDigits: 4)
        stripeForexDepositProfitMargin = format(record.stripeForexDepositProfitMargin, maxFractionDigits: 4)
        stripeTransactionOwnerFeeRate = format(record.stripeTransactionOwnerFeeRate, maxFractionDigits: 4)
        mobileMoneyHiddenFeeRate = format(record.mobileMoneyHiddenFeeRate, maxFractionDigits: 4)
        remittanceDefaultBankFeeUsd = format(record.remittanceDefaultBankFeeUsd, maxFractionDigits: 2)
        remittanceDefaultMobileMoneyFeeUsd = format(record.remittanceDefaultMobileMoneyFeeUsd, maxFractionDigits: 2)
        remittanceDefaultSwiftProviderFeeUsd = format(record.remittanceDefaultSwiftProviderFeeUsd, maxFractionDigits: 2)
        remittanceSwiftProviderFeeRate = format(record.remittanceSwiftProviderFeeRate, maxFractionDigits: 4)
        remittanceDefaultBankTopUpUsd = format(record.remittanceDefaultBankTopUpUsd, maxFractionDigits: 2)
        remittanceDefaultMobileMoneyTopUpUsd = format(record.remittanceDefaultMobileMoneyTopUpUsd, maxFractionDigits: 2)
        remittanceDefaultSwiftTopUpUsd = format(record.remittanceDefaultSwiftTopUpUsd, maxFractionDigits: 2)
        remittanceSwiftTopUpRate = format(record.remittanceSwiftTopUpRate, maxFractionDigits: 4)
        remittanceSwiftFxMargin = format(record.remittanceSwiftFxMargin, maxFractionDigits: 4)
        eventTicketOwnerFeeRate = format(record.eventTicketOwnerFeeRate, maxFractionDigits: 4)
        marketplacePlatinumFeeRate = format(record.marketplacePlatinumFeeRate, maxFractionDigits: 4)
        garageSaleFeeRate = format(record.garageSaleFeeRate, maxFractionDigits: 4)
        agentCashoutAgentShareRate = format(record.agentCashoutAgentShareRate, maxFractionDigits: 4)
        agentCashoutOwnerShareRate = format(record.agentCashoutOwnerShareRate, maxFractionDigits: 4)
        walletExternalCurrencyChangeFeeRate = format(record.walletExternalCurrencyChangeFeeRate, maxFractionDigits: 4)
        remittanceBankFeeTexts = Self.remittanceBankCountries.reduce(into: [:]) { partial, country in
            let value = record.remittanceBankFeesByCountry[country]
                ?? Self.defaultRemittanceBankFeesByCountry[country]
                ?? 0
            partial[country] = format(value, maxFractionDigits: 2)
        }
        remittanceMobileMoneyFeeTexts = Self.remittanceMobileMoneyCountries.reduce(into: [:]) { partial, country in
            let value = record.remittanceMobileMoneyFeesByCountry[country]
                ?? Self.defaultRemittanceMobileMoneyFeesByCountry[country]
                ?? 0
            partial[country] = format(value, maxFractionDigits: 2)
        }
        remittanceBankTopUpTexts = Self.remittanceBankCountries.reduce(into: [:]) { partial, country in
            let value = record.remittanceBankTopUpByCountry[country]
                ?? Self.defaultRemittanceBankTopUpByCountry[country]
                ?? 0
            partial[country] = format(value, maxFractionDigits: 2)
        }
        remittanceMobileMoneyTopUpTexts = Self.remittanceMobileMoneyCountries.reduce(into: [:]) { partial, country in
            let value = record.remittanceMobileMoneyTopUpByCountry[country]
                ?? Self.defaultRemittanceMobileMoneyTopUpByCountry[country]
                ?? 0
            partial[country] = format(value, maxFractionDigits: 2)
        }
        remittanceBankFxMarginTexts = Self.remittanceBankCountries.reduce(into: [:]) { partial, country in
            if let value = record.remittanceBankFxMarginsByCountry[country] {
                partial[country] = format(value, maxFractionDigits: 4)
            } else {
                partial[country] = ""
            }
        }
        remittanceMobileMoneyFxMarginTexts = Self.remittanceMobileMoneyCountries.reduce(into: [:]) { partial, country in
            if let value = record.remittanceMobileMoneyFxMarginsByCountry[country] {
                partial[country] = format(value, maxFractionDigits: 4)
            } else {
                partial[country] = ""
            }
        }
    }

    private func normalizedSavedRecord(from record: OwnerFeeSettingsRecord) -> OwnerFeeSettingsRecord {
        OwnerFeeSettingsRecord(
            blindDateFeeUsd: record.blindDateFeeUsd,
            agentAuthorizationFeeUsd: record.agentAuthorizationFeeUsd,
            adPostFeeUsd: record.adPostFeeUsd,
            forexProfitMargin: record.forexProfitMargin,
            stripeForexDepositProfitMargin: record.stripeForexDepositProfitMargin,
            stripeTransactionOwnerFeeRate: record.stripeTransactionOwnerFeeRate,
            mobileMoneyHiddenFeeRate: record.mobileMoneyHiddenFeeRate,
            remittanceDefaultBankFeeUsd: record.remittanceDefaultBankFeeUsd,
            remittanceDefaultMobileMoneyFeeUsd: record.remittanceDefaultMobileMoneyFeeUsd,
            remittanceDefaultSwiftProviderFeeUsd: record.remittanceDefaultSwiftProviderFeeUsd,
            remittanceSwiftProviderFeeRate: record.remittanceSwiftProviderFeeRate,
            remittanceDefaultBankTopUpUsd: record.remittanceDefaultBankTopUpUsd,
            remittanceDefaultMobileMoneyTopUpUsd: record.remittanceDefaultMobileMoneyTopUpUsd,
            remittanceDefaultSwiftTopUpUsd: record.remittanceDefaultSwiftTopUpUsd,
            remittanceSwiftTopUpRate: record.remittanceSwiftTopUpRate,
            remittanceSwiftFxMargin: record.remittanceSwiftFxMargin,
            remittanceBankFeesByCountry: record.remittanceBankFeesByCountry,
            remittanceMobileMoneyFeesByCountry: record.remittanceMobileMoneyFeesByCountry,
            remittanceBankTopUpByCountry: record.remittanceBankTopUpByCountry,
            remittanceMobileMoneyTopUpByCountry: record.remittanceMobileMoneyTopUpByCountry,
            remittanceBankFxMarginsByCountry: record.remittanceBankFxMarginsByCountry,
            remittanceMobileMoneyFxMarginsByCountry: record.remittanceMobileMoneyFxMarginsByCountry,
            eventTicketOwnerFeeRate: record.eventTicketOwnerFeeRate,
            marketplacePlatinumFeeRate: record.marketplacePlatinumFeeRate,
            garageSaleFeeRate: record.garageSaleFeeRate,
            agentCashoutAgentShareRate: record.agentCashoutAgentShareRate,
            agentCashoutOwnerShareRate: record.agentCashoutOwnerShareRate,
            walletExternalCurrencyChangeFeeRate: record.walletExternalCurrencyChangeFeeRate,
            missingFieldKeys: []
        )
    }

    private func label(forMissingKey key: String) -> String? {
        switch key {
        case "blindDateFeeUsd": return "Blind date fee"
        case "agentAuthorizationFeeUsd": return "Agent authorization fee"
        case "adPostFeeUsd": return "Sponsored ad listing fee"
        case "forexProfitMargin": return "Forex profit margin"
        case "stripeForexDepositProfitMargin": return "Legacy Stripe top-up FX margin"
        case "stripeTransactionOwnerFeeRate": return "Stripe card transaction fee"
        case "mobileMoneyHiddenFeeRate": return "Mobile money hidden fee rate"
        case "remittanceDefaultBankFeeUsd": return "Default bank provider fee"
        case "remittanceDefaultMobileMoneyFeeUsd": return "Default mobile money provider fee"
        case "remittanceDefaultSwiftProviderFeeUsd": return "Default SWIFT provider fee"
        case "remittanceSwiftProviderFeeRate": return "SWIFT provider fee rate"
        case "remittanceDefaultBankTopUpUsd": return "Default bank top-up"
        case "remittanceDefaultMobileMoneyTopUpUsd": return "Default mobile money top-up"
        case "remittanceDefaultSwiftTopUpUsd": return "Default SWIFT fixed top-up"
        case "remittanceSwiftTopUpRate": return "SWIFT top-up rate"
        case "remittanceSwiftFxMargin": return "SWIFT FX margin"
        case "remittanceBankFeesByCountry": return "Bank provider fees"
        case "remittanceMobileMoneyFeesByCountry": return "Mobile money provider fees"
        case "remittanceBankTopUpByCountry": return "Bank route top-ups"
        case "remittanceMobileMoneyTopUpByCountry": return "Mobile money route top-ups"
        case "remittanceBankFxMarginsByCountry": return "Bank remittance FX margins"
        case "remittanceMobileMoneyFxMarginsByCountry": return "Mobile money remittance FX margins"
        case "eventTicketOwnerFeeRate": return "Event ticket owner fee rate"
        case "marketplacePlatinumFeeRate": return "Marketplace platinum fee rate"
        case "garageSaleFeeRate": return "Garage sale fee rate"
        case "agentCashoutAgentShareRate": return "Agent cash-out agent share"
        case "agentCashoutOwnerShareRate": return "Agent cash-out owner share"
        case "walletExternalCurrencyChangeFeeRate": return "Wallet external currency change rate"
        default: return nil
        }
    }

    private func format(_ value: Double, maxFractionDigits: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = maxFractionDigits
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private func recordsEqual(_ lhs: OwnerFeeSettingsRecord, _ rhs: OwnerFeeSettingsRecord) -> Bool {
        approx(lhs.blindDateFeeUsd, rhs.blindDateFeeUsd)
            && approx(lhs.agentAuthorizationFeeUsd, rhs.agentAuthorizationFeeUsd)
            && approx(lhs.adPostFeeUsd, rhs.adPostFeeUsd)
            && approx(lhs.forexProfitMargin, rhs.forexProfitMargin)
            && approx(lhs.stripeForexDepositProfitMargin, rhs.stripeForexDepositProfitMargin)
            && approx(lhs.stripeTransactionOwnerFeeRate, rhs.stripeTransactionOwnerFeeRate)
            && approx(lhs.mobileMoneyHiddenFeeRate, rhs.mobileMoneyHiddenFeeRate)
            && approx(lhs.remittanceDefaultBankFeeUsd, rhs.remittanceDefaultBankFeeUsd)
            && approx(lhs.remittanceDefaultMobileMoneyFeeUsd, rhs.remittanceDefaultMobileMoneyFeeUsd)
            && approx(lhs.remittanceDefaultSwiftProviderFeeUsd, rhs.remittanceDefaultSwiftProviderFeeUsd)
            && approx(lhs.remittanceSwiftProviderFeeRate, rhs.remittanceSwiftProviderFeeRate)
            && approx(lhs.remittanceDefaultBankTopUpUsd, rhs.remittanceDefaultBankTopUpUsd)
            && approx(lhs.remittanceDefaultMobileMoneyTopUpUsd, rhs.remittanceDefaultMobileMoneyTopUpUsd)
            && approx(lhs.remittanceDefaultSwiftTopUpUsd, rhs.remittanceDefaultSwiftTopUpUsd)
            && approx(lhs.remittanceSwiftTopUpRate, rhs.remittanceSwiftTopUpRate)
            && approx(lhs.remittanceSwiftFxMargin, rhs.remittanceSwiftFxMargin)
            && countryFeeMapsEqual(
                lhs.remittanceBankFeesByCountry,
                rhs.remittanceBankFeesByCountry,
                countries: Self.remittanceBankCountries
            )
            && countryFeeMapsEqual(
                lhs.remittanceMobileMoneyFeesByCountry,
                rhs.remittanceMobileMoneyFeesByCountry,
                countries: Self.remittanceMobileMoneyCountries
            )
            && countryFeeMapsEqual(
                lhs.remittanceBankTopUpByCountry,
                rhs.remittanceBankTopUpByCountry,
                countries: Self.remittanceBankCountries
            )
            && countryFeeMapsEqual(
                lhs.remittanceMobileMoneyTopUpByCountry,
                rhs.remittanceMobileMoneyTopUpByCountry,
                countries: Self.remittanceMobileMoneyCountries
            )
            && optionalCountryRateMapsEqual(
                lhs.remittanceBankFxMarginsByCountry,
                rhs.remittanceBankFxMarginsByCountry,
                countries: Self.remittanceBankCountries
            )
            && optionalCountryRateMapsEqual(
                lhs.remittanceMobileMoneyFxMarginsByCountry,
                rhs.remittanceMobileMoneyFxMarginsByCountry,
                countries: Self.remittanceMobileMoneyCountries
            )
            && approx(lhs.eventTicketOwnerFeeRate, rhs.eventTicketOwnerFeeRate)
            && approx(lhs.marketplacePlatinumFeeRate, rhs.marketplacePlatinumFeeRate)
            && approx(lhs.garageSaleFeeRate, rhs.garageSaleFeeRate)
            && approx(lhs.agentCashoutAgentShareRate, rhs.agentCashoutAgentShareRate)
            && approx(lhs.agentCashoutOwnerShareRate, rhs.agentCashoutOwnerShareRate)
            && approx(lhs.walletExternalCurrencyChangeFeeRate, rhs.walletExternalCurrencyChangeFeeRate)
    }

    private func approx(_ lhs: Double, _ rhs: Double, epsilon: Double = 0.000001) -> Bool {
        abs(lhs - rhs) < epsilon
    }

    func bankFeeText(for country: String) -> String {
        remittanceBankFeeTexts[country]
            ?? format(Self.defaultRemittanceBankFeesByCountry[country] ?? 0, maxFractionDigits: 2)
    }

    func mobileMoneyFeeText(for country: String) -> String {
        remittanceMobileMoneyFeeTexts[country]
            ?? format(Self.defaultRemittanceMobileMoneyFeesByCountry[country] ?? 0, maxFractionDigits: 2)
    }

    func setBankFeeText(_ text: String, for country: String) {
        remittanceBankFeeTexts[country] = text
    }

    func setMobileMoneyFeeText(_ text: String, for country: String) {
        remittanceMobileMoneyFeeTexts[country] = text
    }

    func bankTopUpText(for country: String) -> String {
        remittanceBankTopUpTexts[country]
            ?? format(Self.defaultRemittanceBankTopUpByCountry[country] ?? 0, maxFractionDigits: 2)
    }

    func mobileMoneyTopUpText(for country: String) -> String {
        remittanceMobileMoneyTopUpTexts[country]
            ?? format(Self.defaultRemittanceMobileMoneyTopUpByCountry[country] ?? 0, maxFractionDigits: 2)
    }

    func setBankTopUpText(_ text: String, for country: String) {
        remittanceBankTopUpTexts[country] = text
    }

    func setMobileMoneyTopUpText(_ text: String, for country: String) {
        remittanceMobileMoneyTopUpTexts[country] = text
    }

    func bankFxMarginText(for country: String) -> String {
        remittanceBankFxMarginTexts[country] ?? ""
    }

    func mobileMoneyFxMarginText(for country: String) -> String {
        remittanceMobileMoneyFxMarginTexts[country] ?? ""
    }

    func setBankFxMarginText(_ text: String, for country: String) {
        remittanceBankFxMarginTexts[country] = text
    }

    func setMobileMoneyFxMarginText(_ text: String, for country: String) {
        remittanceMobileMoneyFxMarginTexts[country] = text
    }

    func remittanceGuidePreview(
        amountText: String,
        country: String,
        usesMobileMoney: Bool,
        usesSwift: Bool = false
    ) -> RemittanceGuidePreview? {
        guard let record = parseRecord() else { return nil }
        let trimmedAmount = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amountUsd = Double(trimmedAmount), amountUsd > 0 else { return nil }
        let fixedProviderFeeUsd: Double
        let providerRateFeeUsd: Double
        let providerFeeUsd: Double
        let fixedTopUpFeeUsd: Double
        let rateTopUpFeeUsd: Double
        let topUpFeeUsd: Double
        let topUpRate: Double
        let fxMarginRate: Double
        let usesCorridorSpecificFxMargin: Bool
        let isSwiftRoute = usesSwift
        if usesSwift {
            fixedProviderFeeUsd = record.remittanceBankFeesByCountry[country] ?? record.remittanceDefaultSwiftProviderFeeUsd
            let providerRate = record.remittanceBankFeesByCountry[country] == nil ? record.remittanceSwiftProviderFeeRate : 0
            providerRateFeeUsd = amountUsd * providerRate
            providerFeeUsd = fixedProviderFeeUsd + providerRateFeeUsd
            fixedTopUpFeeUsd = record.remittanceBankTopUpByCountry[country] ?? record.remittanceDefaultSwiftTopUpUsd
            topUpRate = record.remittanceSwiftTopUpRate
            rateTopUpFeeUsd = amountUsd * topUpRate
            topUpFeeUsd = fixedTopUpFeeUsd + rateTopUpFeeUsd
            fxMarginRate = record.remittanceBankFxMarginsByCountry[country] ?? record.remittanceSwiftFxMargin
            usesCorridorSpecificFxMargin = record.remittanceBankFxMarginsByCountry[country] != nil
        } else if usesMobileMoney {
            providerFeeUsd = record.remittanceMobileMoneyFeesByCountry[country] ?? record.remittanceDefaultMobileMoneyFeeUsd
            fixedProviderFeeUsd = providerFeeUsd
            providerRateFeeUsd = 0
            fixedTopUpFeeUsd = record.remittanceMobileMoneyTopUpByCountry[country] ?? record.remittanceDefaultMobileMoneyTopUpUsd
            topUpRate = 0
            rateTopUpFeeUsd = 0
            topUpFeeUsd = fixedTopUpFeeUsd
            fxMarginRate = record.remittanceMobileMoneyFxMarginsByCountry[country] ?? record.forexProfitMargin
            usesCorridorSpecificFxMargin = record.remittanceMobileMoneyFxMarginsByCountry[country] != nil
        } else {
            providerFeeUsd = record.remittanceBankFeesByCountry[country] ?? record.remittanceDefaultBankFeeUsd
            fixedProviderFeeUsd = providerFeeUsd
            providerRateFeeUsd = 0
            fixedTopUpFeeUsd = record.remittanceBankTopUpByCountry[country] ?? record.remittanceDefaultBankTopUpUsd
            topUpRate = 0
            rateTopUpFeeUsd = 0
            topUpFeeUsd = fixedTopUpFeeUsd
            fxMarginRate = record.remittanceBankFxMarginsByCountry[country] ?? record.forexProfitMargin
            usesCorridorSpecificFxMargin = record.remittanceBankFxMarginsByCountry[country] != nil
        }
        let fxMarginAmountUsd = amountUsd * fxMarginRate
        let totalTransferFeeUsd = providerFeeUsd + topUpFeeUsd
        return RemittanceGuidePreview(
            amountUsd: amountUsd,
            fxMarginRate: fxMarginRate,
            fxMarginAmountUsd: fxMarginAmountUsd,
            usesCorridorSpecificFxMargin: usesCorridorSpecificFxMargin,
            providerFeeUsd: providerFeeUsd,
            fixedProviderFeeUsd: fixedProviderFeeUsd,
            providerRateFeeUsd: providerRateFeeUsd,
            fixedTopUpFeeUsd: fixedTopUpFeeUsd,
            rateTopUpFeeUsd: rateTopUpFeeUsd,
            topUpRate: topUpRate,
            topUpFeeUsd: topUpFeeUsd,
            totalTransferFeeUsd: totalTransferFeeUsd,
            totalDebitUsd: amountUsd + totalTransferFeeUsd,
            totalEstimatedPlatformTakeUsd: fxMarginAmountUsd + topUpFeeUsd,
            isSwiftRoute: isSwiftRoute
        )
    }

    private func parseCountryFeeTexts(
        _ values: [String: String],
        countries: [String],
        defaults: [String: Double]
    ) -> [String: Double]? {
        var parsed: [String: Double] = [:]
        for country in countries {
            let raw = (values[country] ?? format(defaults[country] ?? 0, maxFractionDigits: 2))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let fee = Double(raw) else { return nil }
            parsed[country] = fee
        }
        return parsed
    }

    private func parseOptionalCountryRateTexts(
        _ values: [String: String],
        countries: [String]
    ) -> [String: Double]? {
        var parsed: [String: Double] = [:]
        for country in countries {
            let raw = (values[country] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            guard let rate = Double(raw) else { return nil }
            parsed[country] = rate
        }
        return parsed
    }

    private func countryFeeMapsEqual(
        _ lhs: [String: Double],
        _ rhs: [String: Double],
        countries: [String]
    ) -> Bool {
        countries.allSatisfy { country in
            approx(lhs[country] ?? 0, rhs[country] ?? 0)
        }
    }

    private func optionalCountryRateMapsEqual(
        _ lhs: [String: Double],
        _ rhs: [String: Double],
        countries: [String]
    ) -> Bool {
        countries.allSatisfy { country in
            let left = lhs[country]
            let right = rhs[country]
            switch (left, right) {
            case (nil, nil):
                return true
            case let (l?, r?):
                return approx(l, r)
            default:
                return false
            }
        }
    }
}

struct RemittanceGuidePreview {
    let amountUsd: Double
    let fxMarginRate: Double
    let fxMarginAmountUsd: Double
    let usesCorridorSpecificFxMargin: Bool
    let providerFeeUsd: Double
    let fixedProviderFeeUsd: Double
    let providerRateFeeUsd: Double
    let fixedTopUpFeeUsd: Double
    let rateTopUpFeeUsd: Double
    let topUpRate: Double
    let topUpFeeUsd: Double
    let totalTransferFeeUsd: Double
    let totalDebitUsd: Double
    let totalEstimatedPlatformTakeUsd: Double
    let isSwiftRoute: Bool
}
