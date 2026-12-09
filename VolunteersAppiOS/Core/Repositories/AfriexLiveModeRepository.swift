import Foundation

struct AfriexInstitutionRecord: Identifiable, Sendable {
    var id: String { institutionCode ?? institutionName ?? UUID().uuidString }
    let institutionCode: String?
    let institutionName: String?
}

struct AfriexResolvedAccountRecord: Sendable {
    let recipientName: String?
    let institutionName: String?
    let institutionCode: String?
    let channel: String
    let countryCode: String
    let accountNumber: String?
}

struct AfriexInstitutionCodeResolutionRecord: Sendable {
    let bankName: String?
    let countryCode: String
    let codeType: String
    let searchTerm: String
}

struct AfriexRatesRecord: Sendable {
    let rates: [String: [String: String]]
    let updatedAtMs: Int64?
    let fromSymbols: String
    let toSymbols: String
    let quoteTtlSeconds: Int
}

struct AfriexCustomerEnsureResult: Sendable {
    let customerId: String
    let created: Bool
    let liveMode: String
}

final class AfriexLiveModeRepository {
    func ensureCustomer() async throws -> AfriexCustomerEnsureResult {
        let map = try await FunctionsService.shared.callMap(
            function: .ensureAfriexCustomer,
            requiresAppCheck: true
        )
        let customerId = (map["customerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !customerId.isEmpty else {
            throw NSError(
                domain: "AfriexLiveModeRepository",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Payment partner customer id was not returned."]
            )
        }
        return AfriexCustomerEnsureResult(
            customerId: customerId,
            created: map["created"] as? Bool ?? false,
            liveMode: (map["liveMode"] as? String) ?? "transaction_only"
        )
    }

    func getInstitutions(
        channel: String = "MOBILE_MONEY",
        countryCode: String = "UG",
        forceRefresh: Bool = false
    ) async throws -> [AfriexInstitutionRecord] {
        let map = try await FunctionsService.shared.callMap(
            function: .getAfriexInstitutions,
            data: [
                "channel": channel,
                "countryCode": countryCode,
                "forceRefresh": forceRefresh,
            ],
            requiresAppCheck: true
        )
        let rows = (map["institutions"] as? [Any]) ?? []
        return rows.compactMap { raw in
            guard let row = raw as? [String: Any] else { return nil }
            return AfriexInstitutionRecord(
                institutionCode: row["institutionCode"] as? String,
                institutionName: row["institutionName"] as? String
            )
        }
    }

    func resolveAccount(
        channel: String,
        countryCode: String,
        accountNumber: String,
        institutionCode: String?
    ) async throws -> AfriexResolvedAccountRecord {
        var payload: [String: Any] = [
            "channel": channel,
            "countryCode": countryCode,
            "accountNumber": accountNumber,
        ]
        if let institutionCode, !institutionCode.isEmpty {
            payload["institutionCode"] = institutionCode
        }
        let map = try await FunctionsService.shared.callMap(
            function: .resolveAfriexAccount,
            data: payload,
            requiresAppCheck: true
        )
        let resolved = (map["resolved"] as? [String: Any]) ?? map
        return AfriexResolvedAccountRecord(
            recipientName: resolved["recipientName"] as? String,
            institutionName: resolved["institutionName"] as? String,
            institutionCode: resolved["institutionCode"] as? String,
            channel: (resolved["channel"] as? String) ?? channel,
            countryCode: (resolved["countryCode"] as? String) ?? countryCode,
            accountNumber: resolved["accountNumber"] as? String
        )
    }

    func resolveInstitutionCode(
        searchTerm: String,
        countryCode: String,
        codeType: String
    ) async throws -> AfriexInstitutionCodeResolutionRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .resolveAfriexInstitutionCode,
            data: [
                "searchTerm": searchTerm,
                "countryCode": countryCode,
                "codeType": codeType,
            ],
            requiresAppCheck: true
        )
        let resolved = (map["resolved"] as? [String: Any]) ?? [:]
        return AfriexInstitutionCodeResolutionRecord(
            bankName: resolved["bankName"] as? String,
            countryCode: (resolved["countryCode"] as? String) ?? countryCode,
            codeType: (resolved["codeType"] as? String) ?? codeType,
            searchTerm: (resolved["searchTerm"] as? String) ?? searchTerm
        )
    }

    func getRates(fromSymbols: String = "USD", toSymbols: String = "UGX") async throws -> AfriexRatesRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .getAfriexRates,
            data: [
                "fromCurrency": fromSymbols,
                "toCurrency": toSymbols,
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let fromCurrency = (data["fromCurrency"] as? String) ?? fromSymbols
        let toCurrency = (data["toCurrency"] as? String) ?? toSymbols
        guard let rate = (data["rate"] as? NSNumber)?.doubleValue ?? data["rate"] as? Double,
              rate > 0 else {
            throw NSError(
                domain: "AfriexLiveModeRepository",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Live transfer pricing is unavailable."]
            )
        }
        let updatedAtMs: Int64?
        if let number = data["quotedAtMs"] as? NSNumber {
            updatedAtMs = number.int64Value
        } else {
            updatedAtMs = nil
        }
        return AfriexRatesRecord(
            rates: [fromCurrency: [toCurrency: String(rate)]],
            updatedAtMs: updatedAtMs,
            fromSymbols: fromCurrency,
            toSymbols: toCurrency,
            quoteTtlSeconds: (map["quoteTtlSeconds"] as? Int) ?? 60
        )
    }

    func createWithdrawPaymentMethod(
        accountName: String,
        accountNumber: String,
        institutionCode: String,
        institutionName: String? = nil,
        countryCode: String = "UG"
    ) async throws -> (customerId: String, paymentMethodId: String) {
        var payload: [String: Any] = [
            "accountName": accountName,
            "accountNumber": accountNumber,
            "institutionCode": institutionCode,
            "countryCode": countryCode,
        ]
        if let institutionName, !institutionName.isEmpty {
            payload["institutionName"] = institutionName
        }
        let map = try await FunctionsService.shared.callMap(
            function: .createAfriexWithdrawPaymentMethod,
            data: payload,
            requiresAppCheck: true
        )
        let customerId = (map["customerId"] as? String) ?? ""
        let paymentMethodId = (map["paymentMethodId"] as? String) ?? ""
        guard !customerId.isEmpty, !paymentMethodId.isEmpty else {
            throw NSError(
                domain: "AfriexLiveModeRepository",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Withdraw payment method was not created."]
            )
        }
        return (customerId, paymentMethodId)
    }

    func createWithdrawTransaction(
        destinationId: String,
        sourceAmount: Double,
        destinationAmount: Double? = nil,
        sourceCurrency: String = "USD",
        destinationCurrency: String = "UGX",
        recipientName: String,
        recipientPhone: String,
        institutionCode: String?,
        countryCode: String = "UG",
        forceFail: Bool = false
    ) async throws -> [String: Any] {
        var payload: [String: Any] = [
            "destinationId": destinationId,
            "sourceAmount": sourceAmount,
            "destinationAmount": destinationAmount ?? sourceAmount,
            "sourceCurrency": sourceCurrency,
            "destinationCurrency": destinationCurrency,
            "recipientName": recipientName,
            "recipientPhone": recipientPhone,
            "countryCode": countryCode,
            "forceFail": forceFail,
        ]
        if let institutionCode, !institutionCode.isEmpty {
            payload["institutionCode"] = institutionCode
        }
        return try await FunctionsService.shared.callMap(
            function: .createAfriexWithdrawTransaction,
            data: payload,
            requiresAppCheck: true
        )
    }

    func pollTransactionStatus(
        payoutRequestId: String,
        transactionId: String? = nil
    ) async throws -> [String: Any] {
        var payload: [String: Any] = [
            "payoutRequestId": payoutRequestId,
        ]
        if let transactionId, !transactionId.isEmpty {
            payload["transactionId"] = transactionId
        }
        return try await FunctionsService.shared.callMap(
            function: .pollAfriexTransactionStatus,
            data: payload,
            requiresAppCheck: true
        )
    }
}
