import Foundation
import FirebaseFirestore

struct OwnerMindLoomCommentsBackfillBatchResult: Sendable {
    let examined: Int
    let updated: Int
    let skipped: Int
    let processedDocs: Int
    let nextPageToken: String?
    let done: Bool
}

final class OwnerAdminRepository {
    private let db = Firestore.firestore()

    func fetchRevenueSummary() async throws -> OwnerRevenueSummaryRecord {
        let snapshot = try await db.collection(FirestoreCollection.system.rawValue)
            .document("platform_revenue")
            .getDocument()
        let data = snapshot.data() ?? [:]
        let processorTotals = (data["processorTotals"] as? [String: Any]) ?? [:]
        let stripeProcessorRevenue =
            (processorTotals["STRIPE"] as? NSNumber)?.doubleValue
            ?? (processorTotals["stripe"] as? NSNumber)?.doubleValue
            ?? 0
        let afriexProcessorRevenue =
            (processorTotals["AFRIEX"] as? NSNumber)?.doubleValue
            ?? (processorTotals["afriex"] as? NSNumber)?.doubleValue
            ?? 0
        let dahabshiilProcessorRevenue =
            (processorTotals["DAHABSHIIL"] as? NSNumber)?.doubleValue
            ?? (processorTotals["dahabshiil"] as? NSNumber)?.doubleValue
            ?? (processorTotals["DAHABSHIIL_CONNECT"] as? NSNumber)?.doubleValue
            ?? (processorTotals["dahabshiil_connect"] as? NSNumber)?.doubleValue
            ?? 0
        let otherProcessorRevenue =
            (processorTotals["OTHER"] as? NSNumber)?.doubleValue
            ?? (processorTotals["other"] as? NSNumber)?.doubleValue
            ?? 0

        return OwnerRevenueSummaryRecord(
            totalCollected: data.double("totalCollected"),
            // Provider settlement is held outside the app. This is never a cashable admin balance.
            balance: 0,
            stripeForexEarnings: data.double("stripeForexEarnings"),
            stripeTransactionOwnerFees: data.double("stripeTransactionOwnerFees"),
            mobileMoneyHiddenFee: data.double("mobileMoneyHiddenFee"),
            remittanceTopUpRevenue: data.double("remittanceTopUpRevenue"),
            walletExternalCurrencyChangeFee: data.double("walletExternalCurrencyChangeFee"),
            blindDateFees: data.double("blindDateFees"),
            eventTicketOwnerFee: data.double("eventTicketOwnerFee"),
            agentAuthorizationFees: data.double("agentAuthorizationFees"),
            agentCashoutOwnerShare: data.double("agentCashoutOwnerShare"),
            agentCashoutAgentShareMirrored: data.double("agentCashoutAgentShareMirrored"),
            marketplacePlatinumFee: data.double("marketplacePlatinumFee"),
            garageSaleFee: data.double("garageSaleFee"),
            otherIncome: data.double("otherIncome"),
            stripeProcessorRevenue: stripeProcessorRevenue,
            afriexProcessorRevenue: afriexProcessorRevenue,
            dahabshiilProcessorRevenue: dahabshiilProcessorRevenue,
            otherProcessorRevenue: otherProcessorRevenue,
            transactionCount: Int(data.number("transactionCount")),
            lastUpdate: (data["lastUpdate"] as? Timestamp)?.dateValue()
        )
    }

    func fetchAfriexBusinessWalletMirror() async throws -> OwnerAfriexBusinessWalletMirrorRecord? {
        let snapshot = try await db.collection(FirestoreCollection.system.rawValue)
            .document("afriex_business_wallet")
            .getDocument()
        guard snapshot.exists else { return nil }
        return parseAfriexBusinessWalletMirror(snapshot.data() ?? [:])
    }

    func fetchStripePlatformSettlementMirror() async throws -> OwnerStripePlatformSettlementMirrorRecord? {
        let snapshot = try await db.collection(FirestoreCollection.system.rawValue)
            .document("stripe_platform_settlement_mirror")
            .getDocument()
        guard snapshot.exists else { return nil }
        return parseStripePlatformSettlementMirror(snapshot.data() ?? [:])
    }

    func syncStripePlatformSettlementMirror() async throws -> OwnerStripePlatformSettlementMirrorRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .syncStripePlatformSettlementMirror,
            requiresAppCheck: true
        )
        let mirror = (map["mirror"] as? [String: Any]) ?? map
        let record = parseStripePlatformSettlementMirror(mirror)
        if record.lastSyncStatus != "ok" {
            let message = record.lastSyncMessage?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? "Stripe settlement mirror refresh failed."
            throw NSError(domain: "OwnerAdminRepository", code: 4, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return record
    }

    func enforceProviderSettlementReportingOnly() async throws {
        _ = try await FunctionsService.shared.callMap(
            function: .enforceProviderSettlementReportingOnly,
            requiresAppCheck: true
        )
    }

    func syncAfriexBusinessWalletMirror() async throws -> OwnerAfriexBusinessWalletMirrorRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .syncAfriexBusinessWalletMirror,
            requiresAppCheck: true
        )
        let mirror = (map["mirror"] as? [String: Any]) ?? map
        let record = parseAfriexBusinessWalletMirror(mirror)
        if record.lastSyncStatus != "ok" {
            let message = record.lastSyncMessage?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? "Afriex mirror refresh failed."
            throw NSError(domain: "OwnerAdminRepository", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return record
    }

    func topupAfriexSandboxBusinessWallet(amount: Double, currency: String = "USD") async throws -> OwnerAfriexBusinessWalletMirrorRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .topupAfriexSandboxBusinessWallet,
            data: [
                "amount": amount,
                "currency": currency,
            ],
            requiresAppCheck: true
        )
        if let topup = map["topup"] as? [String: Any],
           let ok = topup["ok"] as? Bool,
           !ok {
            let message = (topup["friendlyMessage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? "Sandbox top-up failed."
            throw NSError(domain: "OwnerAdminRepository", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let mirror = (map["mirror"] as? [String: Any]) ?? [:]
        if !mirror.isEmpty {
            return parseAfriexBusinessWalletMirror(mirror)
        }
        if let refreshed = try await fetchAfriexBusinessWalletMirror() {
            return refreshed
        }
        throw NSError(
            domain: "OwnerAdminRepository",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Top-up finished but the Afriex mirror did not refresh. Tap Refresh Afriex Mirror."]
        )
    }

    private func parseAfriexBusinessWalletMirror(_ data: [String: Any]) -> OwnerAfriexBusinessWalletMirrorRecord {
        let rawBalances = (data["balances"] as? [Any]) ?? []
        let balances: [OwnerAfriexBusinessWalletBalanceEntry] = rawBalances.compactMap { raw in
            guard let row = raw as? [String: Any] else { return nil }
            let currency = (row["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !currency.isEmpty else { return nil }
            let amount = (row["amount"] as? NSNumber)?.doubleValue
            return OwnerAfriexBusinessWalletBalanceEntry(currency: currency, amount: amount)
        }

        return OwnerAfriexBusinessWalletMirrorRecord(
            provider: (data["provider"] as? String) ?? "afriex",
            liveMode: (data["liveMode"] as? String) ?? "transaction_only",
            endCustomerCustody: data["endCustomerCustody"] as? Bool ?? false,
            isSandbox: data["isSandbox"] as? Bool ?? false,
            apiBaseUrl: (data["apiBaseUrl"] as? String) ?? "",
            inScopeCountryCode: (data["inScopeCountryCode"] as? String) ?? "UG",
            inScopeChannel: (data["inScopeChannel"] as? String) ?? "MOBILE_MONEY",
            inScopeCurrency: (data["inScopeCurrency"] as? String) ?? "UGX",
            balances: balances,
            lastSyncedAt: (data["lastSyncedAt"] as? Timestamp)?.dateValue()
                ?? data.dateFromMillis("lastSyncedAtMs"),
            lastSyncStatus: (data["lastSyncStatus"] as? String) ?? "unknown",
            lastSyncMessage: data["lastSyncMessage"] as? String,
            lastTopUpAt: (data["lastTopUpAt"] as? Timestamp)?.dateValue()
                ?? data.dateFromMillis("lastTopUpAtMs"),
            lastTopUpAmount: (data["lastTopUpAmount"] as? NSNumber)?.doubleValue,
            lastTopUpCurrency: data["lastTopUpCurrency"] as? String
        )
    }

    private func parseStripePlatformSettlementMirror(_ data: [String: Any]) -> OwnerStripePlatformSettlementMirrorRecord {
        func entries(_ key: String) -> [OwnerStripeSettlementBalanceEntry] {
            ((data[key] as? [[String: Any]]) ?? []).compactMap { row in
                guard let currency = (row["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !currency.isEmpty else { return nil }
                let amount = (row["amount"] as? NSNumber)?.doubleValue ?? 0
                return OwnerStripeSettlementBalanceEntry(currency: currency, amount: amount)
            }
        }

        return OwnerStripePlatformSettlementMirrorRecord(
            provider: (data["provider"] as? String) ?? "stripe",
            livemode: data["livemode"] as? Bool ?? false,
            endCustomerCustody: data["endCustomerCustody"] as? Bool ?? false,
            available: entries("available"),
            pending: entries("pending"),
            lastSyncedAt: (data["lastSyncedAt"] as? Timestamp)?.dateValue()
                ?? data.dateFromMillis("lastSyncedAtMs"),
            lastSyncStatus: (data["lastSyncStatus"] as? String) ?? "unknown",
            lastSyncMessage: data["lastSyncMessage"] as? String
        )
    }

    func fetchRevenueTransactions(limit: Int = 25) async throws -> [OwnerRevenueTransactionRecord] {
        let snapshot = try await db.collection(FirestoreCollection.system.rawValue)
            .document("platform_revenue")
            .collection(FirestoreSubcollection.transactions.rawValue)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.map { doc in
            let data = doc.data()
            let createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
                ?? (data["timestamp"] as? Timestamp)?.dateValue()
                ?? data.dateFromMillis("createdAtMs")
                ?? data.dateFromMillis("timestampMs")
            return OwnerRevenueTransactionRecord(
                id: doc.documentID,
                source: (data["source"] as? String) ?? "unknown",
                amount: data.double("amount"),
                note: data["note"] as? String,
                createdAt: createdAt,
                relatedUserId: data.string("relatedUserId")
                    ?? data.string("userId")
                    ?? data.string("senderId"),
                processor: data.string("processor") ?? inferRevenueProcessor(source: data.string("source")),
                provider: data.string("provider"),
                settlementCategory: data.string("settlementCategory")
            )
        }
        .sorted {
            let l = $0.createdAt ?? .distantPast
            let r = $1.createdAt ?? .distantPast
            return l > r
        }
    }

    func fetchUserCountries(userIds: [String]) async throws -> [String: String] {
        let normalized = Array(
            Set(
                userIds
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        )
        guard !normalized.isEmpty else { return [:] }

        var countriesByUserId: [String: String] = [:]
        for chunk in normalized.chunked(into: 30) {
            let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()
            for doc in snapshot.documents {
                let data = doc.data()
                countriesByUserId[doc.documentID] = normalizeCountry(
                    data.string("country")
                        ?? data.string("countryName")
                        ?? data.string("countryCode")
                )
            }
        }

        for userId in normalized where countriesByUserId[userId] == nil {
            countriesByUserId[userId] = "Unknown"
        }
        return countriesByUserId
    }

    func cashOutOwnerRevenue() async throws -> String {
        let map = try await FunctionsService.shared.callMap(
            function: .cashOutOwnerRevenue,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return (data["message"] as? String) ?? "Revenue settlement requested."
    }

    func listPayoutRequests(
        statuses: [String]?,
        limit: Int = 180,
        mobileMoneyOnly: Bool = false
    ) async throws -> [AdminPayoutRequestRecord] {
        var payload: [String: Any] = [
            "limit": limit,
            "mobileMoneyOnly": mobileMoneyOnly
        ]
        if let statuses, !statuses.isEmpty {
            payload["statuses"] = statuses
        }

        let map = try await FunctionsService.shared.callMap(
            function: .adminListPayoutRequests,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let rawItems = (data["items"] as? [Any]) ?? []

        return rawItems.compactMap { raw in
            guard let row = coerceStringMap(raw) else { return nil }
            guard let payoutId = row.string("payoutRequestId") else { return nil }
            let createdAt = row.dateFromEpochGuess("createdAtMs")
                ?? row.dateFromEpochGuess("timestampMs")
                ?? row.dateFromEpochGuess("createdAt")
                ?? row.dateFromEpochGuess("timestamp")
            let providerPendingAgeMinutes: Int? = {
                if let number = row["providerPendingAgeMinutes"] as? NSNumber {
                    return number.intValue
                }
                if let text = row.string("providerPendingAgeMinutes"),
                   let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    return value
                }
                return nil
            }()

            return AdminPayoutRequestRecord(
                id: payoutId,
                requesterId: row.string("senderId") ?? "",
                requesterName: row.string("recipientName") ?? row.string("senderName") ?? "User",
                amount: row.double("amount"),
                currency: (row.string("currency") ?? "USD").uppercased(),
                transferFeeAmount: row.optionalDouble("transferFeeAmount"),
                transferFeeCurrency: row.string("transferFeeCurrency")?.uppercased(),
                transferFeeProviderAmount: row.optionalDouble("transferFeeProviderAmount"),
                transferFeeTopUpAmount: row.optionalDouble("transferFeeTopUpAmount"),
                transferFeeProviderUsd: row.optionalDouble("transferFeeProviderUsd"),
                transferFeeTopUpUsd: row.optionalDouble("transferFeeTopUpUsd"),
                stripeTransactionOwnerFeeAmount: row.optionalDouble("stripeTransactionOwnerFeeAmount"),
                stripeTransactionOwnerFeeUsd: row.optionalDouble("stripeTransactionOwnerFeeUsd"),
                totalDebitAmount: row.optionalDouble("totalDebitAmount"),
                totalDebitCurrency: row.string("totalDebitCurrency")?.uppercased(),
                status: row.string("status") ?? "UNKNOWN",
                destinationLabel: row.string("recipientPhone")
                    ?? row.string("recipientNetwork")
                    ?? row.string("destinationType")
                    ?? row.string("fundingSourceType"),
                providerStatus: row.string("providerStatus"),
                processor: row.string("processor"),
                processorMode: row.string("processorMode"),
                settlementProvider: row.string("settlementProvider") ?? row.string("afriexPayoutProvider"),
                settlementCategory: row.string("settlementCategory"),
                afriexPreferredPayoutRoute: row.string("afriexPreferredPayoutRoute"),
                providerChannel: row.string("providerChannel") ?? row.string("afriexProviderChannel"),
                afriexSelectionRequired: row.bool(keys: ["afriexSelectionRequired"], fallback: false),
                detailMessage: row.string(keys: ["providerMessage", "errorMessage"]),
                refundProcessed: row.bool(keys: ["refundProcessed"], fallback: false),
                refundSkipped: row.bool(keys: ["refundSkipped"], fallback: false),
                refundActionRequired: row.bool(keys: ["refundActionRequired"], fallback: false),
                refundAmount: row.double("refundAmount"),
                refundSkipReason: row.string("refundSkipReason"),
                walletCreditSkipped: row.bool(keys: ["walletCreditSkipped"], fallback: false),
                walletCreditSkipReason: row.string("walletCreditSkipReason"),
                providerAttentionRequired: row.bool(keys: ["providerAttentionRequired"], fallback: false),
                providerAttentionMessage: row.string("providerAttentionMessage"),
                providerPendingAgeMinutes: providerPendingAgeMinutes,
                createdAt: createdAt
            )
        }
        .sorted {
            let l = $0.createdAt ?? .distantPast
            let r = $1.createdAt ?? .distantPast
            return l > r
        }
    }

    func listDepositRequests(
        statuses: [String]?,
        limit: Int = 180
    ) async throws -> [AdminDepositRequestRecord] {
        var payload: [String: Any] = ["limit": limit]
        if let statuses, !statuses.isEmpty {
            payload["statuses"] = statuses
        }

        let map = try await FunctionsService.shared.callMap(
            function: .adminListDepositRequests,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let rawItems = (data["items"] as? [Any]) ?? []

        return rawItems.compactMap { raw in
            guard let row = coerceStringMap(raw) else { return nil }
            guard let depositId = row.string("depositRequestId") else { return nil }
            let createdAt = row.dateFromEpochGuess("createdAtMs")
                ?? row.dateFromEpochGuess("timestampMs")
                ?? row.dateFromEpochGuess("createdAt")
                ?? row.dateFromEpochGuess("timestamp")
            let processedAt = row.dateFromEpochGuess("processedAtMs")
                ?? row.dateFromEpochGuess("lastStatusCheckAtMs")
                ?? row.dateFromEpochGuess("processedAt")
                ?? row.dateFromEpochGuess("lastStatusCheckAt")

            return AdminDepositRequestRecord(
                id: depositId,
                requesterId: row.string("userId") ?? "",
                requesterName: row.string("requesterName") ?? row.string("userName") ?? "User",
                paymentMethodId: row.string("paymentMethodId") ?? "",
                methodType: row.string("methodType") ?? row.string("fundingSourceType") ?? "UNKNOWN",
                sourceLabel: row.string("sourceLabel"),
                amount: row.double("amount"),
                currency: (row.string("currency") ?? "USD").uppercased(),
                status: row.string("status") ?? "UNKNOWN",
                walletCredited: row.bool(keys: ["walletCredited"], fallback: false),
                detailMessage: row.string(keys: ["errorMessage", "settlementMessage", "providerMessage"]),
                createdAt: createdAt,
                processedAt: processedAt
            )
        }
        .sorted {
            let l = $0.createdAt ?? .distantPast
            let r = $1.createdAt ?? .distantPast
            return l > r
        }
    }

    @discardableResult
    func reversePayoutRequests(
        ids: [String],
        reason: String,
        allowCompleted: Bool = false
    ) async throws -> [String: Any] {
        try await FunctionsService.shared.callMap(
            function: .adminReversePayoutRequestsCallable,
            data: [
                "payoutRequestIds": ids,
                "allowCompleted": allowCompleted,
                "reason": reason
            ],
            requiresAppCheck: true
        )
    }

    func listSupportUsers(query: String?, limit: Int = 120) async throws -> [SupportUserSummaryRecord] {
        var payload: [String: Any] = ["limit": limit]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["query"] = query
        }

        let map = try await FunctionsService.shared.callMap(
            function: .supportListUsers,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let rawItems = (data["items"] as? [Any]) ?? []

        let parsed: [SupportUserSummaryRecord] = rawItems.compactMap { raw in
            guard let row = coerceStringMap(raw) else { return nil }
            guard let userId = row.string("userId") else { return nil }
            return SupportUserSummaryRecord(
                id: userId,
                username: row.string("username") ?? "Unknown",
                email: row.string("email") ?? "",
                phone: row.string("phone") ?? "",
                role: row.string("role") ?? "volunteer",
                walletBalance: row.double("walletBalance"),
                walletCurrency: row.string("walletCurrency") ?? "USD"
            )
        }
        var deduped: [String: SupportUserSummaryRecord] = [:]
        for user in parsed {
            deduped[user.id] = user
        }

        return deduped.values.sorted { lhs, rhs in
            let l = lhs.username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let r = rhs.username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if l == r {
                return lhs.id.lowercased() < rhs.id.lowercased()
            }
            return l < r
        }
    }

    func getSupportAccountDetails(
        userId: String,
        verificationEmail: String?,
        verificationPhone: String?
    ) async throws -> SupportAccountDetailsRecord {
        var payload: [String: Any] = ["userId": userId]
        if let verificationEmail, !verificationEmail.isEmpty {
            payload["verificationEmail"] = verificationEmail
        }
        if let verificationPhone, !verificationPhone.isEmpty {
            payload["verificationPhone"] = verificationPhone
        }

        let map = try await FunctionsService.shared.callMap(
            function: .supportGetUserAccountDetails,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let user = (data["user"] as? [String: Any]) ?? [:]
        let complaintsRaw = (data["complaints"] as? [Any]) ?? []
        let txRaw = (data["transactions"] as? [Any]) ?? []

        let complaints = complaintsRaw.compactMap { raw -> SupportComplaintRecord? in
            guard let row = coerceStringMap(raw) else { return nil }
            guard let id = row.string("reportId") ?? row.string("id") else { return nil }
            return SupportComplaintRecord(
                id: id,
                reason: row.string("reasonForReport") ?? row.string("reason") ?? row.string("message") ?? "No reason provided.",
                eventName: row.string("eventName"),
                reportedEmail: row.string("reportedUserEmail") ?? row.string("reportedEmail"),
                reporterDisplayName: row.string("reportingUserDisplayName") ?? row.string("reporterName"),
                timestamp: row.dateFromEpochGuess("timestampMs")
                    ?? row.dateFromEpochGuess("createdAtMs")
                    ?? row.dateFromEpochGuess("timestamp")
                    ?? row.dateFromEpochGuess("createdAt")
            )
        }
        .sorted {
            let l = $0.timestamp ?? .distantPast
            let r = $1.timestamp ?? .distantPast
            return l > r
        }

        let transactions = txRaw.compactMap { raw -> SupportAccountTransactionRecord? in
            guard let row = coerceStringMap(raw) else { return nil }
            guard let id = row.string("transactionId") ?? row.string("id") else { return nil }
            return SupportAccountTransactionRecord(
                id: id,
                title: row.string("title") ?? row.string("description") ?? "Transaction",
                amount: row.double("amount"),
                type: row.string("type") ?? "UNKNOWN",
                status: row.string("status") ?? "UNKNOWN",
                source: row.string("source"),
                note: row.string("note"),
                timestamp: row.dateFromEpochGuess("timestampMs")
                    ?? row.dateFromEpochGuess("createdAtMs")
                    ?? row.dateFromEpochGuess("timestamp")
                    ?? row.dateFromEpochGuess("createdAt")
            )
        }
        .sorted {
            let l = $0.timestamp ?? .distantPast
            let r = $1.timestamp ?? .distantPast
            return l > r
        }

        return SupportAccountDetailsRecord(
            userId: user.string("userId") ?? userId,
            username: user.string("username") ?? "Unknown",
            email: user.string("email") ?? "",
            phone: user.string("phone") ?? "",
            role: user.string("role") ?? "volunteer",
            walletBalance: user.double("walletBalance"),
            walletCurrency: user.string("walletCurrency") ?? "USD",
            payoutsEnabled: user.bool("payoutsEnabled"),
            chargesEnabled: user.bool("chargesEnabled"),
            detailsSubmitted: user.bool("detailsSubmitted"),
            complaints: complaints,
            transactions: transactions
        )
    }

    func addSupportAssociate(email: String) async throws {
        _ = try await FunctionsService.shared.call(
            function: .adminAddSupportAssociate,
            data: ["associateEmail": email],
            requiresAppCheck: true
        )
    }

    func listStaffAccounts(query: String?, limit: Int = 120) async throws -> [StaffDirectoryUserRecord] {
        var payload: [String: Any] = ["limit": limit]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["query"] = query
        }

        let map = try await FunctionsService.shared.callMap(
            function: .adminListStaffAccounts,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let rawItems = (data["items"] as? [Any]) ?? []

        return rawItems.compactMap { raw in
            guard let row = coerceStringMap(raw) else { return nil }
            guard let userId = row.string("userId") else { return nil }
            return StaffDirectoryUserRecord(
                id: userId,
                username: row.string("username") ?? "Unknown",
                email: row.string("email") ?? "",
                phone: row.string("phone") ?? "",
                staffRole: row.string("staffRole") ?? "associate",
                currentRole: row.string("currentRole") ?? "volunteer",
                profileStatus: row.string("profileStatus") ?? "active",
                staffOnboardingStatus: row.string("staffOnboardingStatus") ?? "ACTIVE",
                supportAccess: row.bool(keys: ["supportAccess"], fallback: false),
                staffAccessScope: row.string("staffAccessScope") ?? "SUPPORT_CONSOLE",
                walletBalance: row.double("walletBalance"),
                walletCurrency: row.string("walletCurrency") ?? "USD",
                canManage: row.bool(keys: ["canManage"], fallback: false)
            )
        }
    }

    func updateStaffAccountStatus(userId: String, action: String) async throws -> String {
        let map = try await FunctionsService.shared.callMap(
            function: .adminUpdateStaffAccountStatus,
            data: [
                "userId": userId,
                "action": action
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Staff account updated."
        if !success {
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1005,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        return message
    }

    func grantAdminAccess(ownerId: String, email: String) async throws -> String {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanEmail.isEmpty else {
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "Admin email is required."]
            )
        }
        guard cleanEmail.contains("@") else {
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1003,
                userInfo: [NSLocalizedDescriptionKey: "Enter a valid email address."]
            )
        }

        let map = try await FunctionsService.shared.callMap(
            function: .ownerGrantAdminByEmail,
            data: [
                "targetEmail": cleanEmail,
                "email": cleanEmail,
                "ownerId": ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Admin access granted."
        if !success {
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1004,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        return message
    }

    func fetchUserReports(limit: Int = 250) async throws -> [OwnerUserReportRecord] {
        var loadedSnapshots: [(String, QuerySnapshot)] = []
        var lastError: Error?

        do {
            let snapshot = try await db.collection("user_reports")
                .limit(to: limit)
                .getDocuments()
            loadedSnapshots.append(("user_reports", snapshot))
        } catch {
            lastError = error
        }

        do {
            let snapshot = try await db.collection("userReports")
                .limit(to: limit)
                .getDocuments()
            loadedSnapshots.append(("userReports", snapshot))
        } catch {
            lastError = error
        }

        if loadedSnapshots.isEmpty, let lastError {
            throw lastError
        }

        var merged: [String: OwnerUserReportRecord] = [:]
        for (collectionName, snapshot) in loadedSnapshots {
            for doc in snapshot.documents {
                let data = doc.data()
                let timestamp = (data["timestamp"] as? Timestamp)?.dateValue()
                    ?? (data["createdAt"] as? Timestamp)?.dateValue()
                    ?? data.dateFromMillis("timestampMs")
                    ?? data.dateFromMillis("createdAtMs")
                let report = OwnerUserReportRecord(
                    id: "\(collectionName):\(doc.documentID)",
                    sourceCollection: collectionName,
                    reportedUserName: (data["reportedUserName"] as? String)
                        ?? (data["reportedName"] as? String)
                        ?? (data["reportedUsername"] as? String)
                        ?? "Unknown",
                    reportedUserEmail: data["reportedUserEmail"] as? String,
                    eventName: data["eventName"] as? String,
                    reason: (data["reasonForReport"] as? String)
                        ?? (data["reason"] as? String)
                        ?? (data["message"] as? String)
                        ?? "No reason provided",
                    reportingUserDisplayName: (data["reportingUserDisplayName"] as? String)
                        ?? (data["reporterName"] as? String),
                    reportingUserId: (data["reportingUserId"] as? String)
                        ?? (data["reporterId"] as? String),
                    timestamp: timestamp
                )
                merged[report.id] = report
            }
        }

        return merged.values.sorted {
            let l = $0.timestamp ?? .distantPast
            let r = $1.timestamp ?? .distantPast
            return l > r
        }
    }

    func fetchKycUsers(limit: Int = 250) async throws -> [OwnerKYCRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.map { doc in
            let data = doc.data()
            return OwnerKYCRecord(
                id: doc.documentID,
                name: (data["name"] as? String) ?? (data["username"] as? String) ?? "Unknown",
                email: (data["email"] as? String) ?? "",
                role: (data["role"] as? String) ?? "volunteer",
                emailVerified: (data["emailVerified"] as? Bool) ?? false,
                profileStatus: (data["profileStatus"] as? String) ?? "unknown",
                updatedAt: (data["updatedAt"] as? Timestamp)?.dateValue() ?? (data["createdAt"] as? Timestamp)?.dateValue()
            )
        }
        .sorted {
            let l = $0.updatedAt ?? .distantPast
            let r = $1.updatedAt ?? .distantPast
            return l > r
        }
    }

    func fetchFeeSettings() async throws -> OwnerFeeSettingsRecord {
        let snapshot = try await db.collection(FirestoreCollection.appConfig.rawValue)
            .document("fee_settings")
            .getDocument()
        let data = snapshot.data() ?? [:]
        let bankFeeMap = data["remittanceBankFeesByCountry"] as? [String: Any] ?? [:]
        let mobileMoneyFeeMap = data["remittanceMobileMoneyFeesByCountry"] as? [String: Any] ?? [:]
        let bankTopUpMap = data["remittanceBankTopUpByCountry"] as? [String: Any] ?? [:]
        let mobileMoneyTopUpMap = data["remittanceMobileMoneyTopUpByCountry"] as? [String: Any] ?? [:]
        let bankFxMarginMap = data["remittanceBankFxMarginsByCountry"] as? [String: Any] ?? [:]
        let mobileMoneyFxMarginMap = data["remittanceMobileMoneyFxMarginsByCountry"] as? [String: Any] ?? [:]
        var missingFieldKeys = [
            "blindDateFeeUsd",
            "agentAuthorizationFeeUsd",
            "adPostFeeUsd",
            "forexProfitMargin",
            "stripeForexDepositProfitMargin",
            "stripeTransactionOwnerFeeRate",
            "mobileMoneyHiddenFeeRate",
            "remittanceDefaultBankFeeUsd",
            "remittanceDefaultMobileMoneyFeeUsd",
            "remittanceDefaultSwiftProviderFeeUsd",
            "remittanceSwiftProviderFeeRate",
            "remittanceDefaultBankTopUpUsd",
            "remittanceDefaultMobileMoneyTopUpUsd",
            "remittanceDefaultSwiftTopUpUsd",
            "remittanceSwiftTopUpRate",
            "remittanceSwiftFxMargin",
            "remittanceBankFeesByCountry",
            "remittanceMobileMoneyFeesByCountry",
            "remittanceBankTopUpByCountry",
            "remittanceMobileMoneyTopUpByCountry",
            "remittanceBankFxMarginsByCountry",
            "remittanceMobileMoneyFxMarginsByCountry",
            "eventTicketOwnerFeeRate",
            "marketplacePlatinumFeeRate",
            "garageSaleFeeRate",
            "agentCashoutAgentShareRate",
            "agentCashoutOwnerShareRate",
            "walletExternalCurrencyChangeFeeRate"
        ].filter { !data.keys.contains($0) }
        if OwnerFeeSettingsRecord.remittanceBankCountries.contains(where: { bankFeeMap[$0] == nil }) {
            missingFieldKeys.append("remittanceBankFeesByCountry")
        }
        if OwnerFeeSettingsRecord.remittanceMobileMoneyCountries.contains(where: { mobileMoneyFeeMap[$0] == nil }) {
            missingFieldKeys.append("remittanceMobileMoneyFeesByCountry")
        }
        if !data.keys.contains("remittanceBankTopUpByCountry") && bankTopUpMap.isEmpty {
            missingFieldKeys.append("remittanceBankTopUpByCountry")
        }
        if !data.keys.contains("remittanceMobileMoneyTopUpByCountry") && mobileMoneyTopUpMap.isEmpty {
            missingFieldKeys.append("remittanceMobileMoneyTopUpByCountry")
        }
        if !data.keys.contains("remittanceBankFxMarginsByCountry") && bankFxMarginMap.isEmpty {
            missingFieldKeys.append("remittanceBankFxMarginsByCountry")
        }
        if !data.keys.contains("remittanceMobileMoneyFxMarginsByCountry") && mobileMoneyFxMarginMap.isEmpty {
            missingFieldKeys.append("remittanceMobileMoneyFxMarginsByCountry")
        }

        let adPostFeeUsd: Double = {
            if data.keys.contains("adPostFeeUsd") { return max(0, data.double("adPostFeeUsd", fallback: 0)) }
            if data.keys.contains("sponsoredAdFeeUsd") { return max(0, data.double("sponsoredAdFeeUsd", fallback: 0)) }
            return max(0, data.double("sponsored_ad_fee_usd", fallback: 0))
        }()

        return OwnerFeeSettingsRecord(
            blindDateFeeUsd: data.double("blindDateFeeUsd", fallback: 0.0),
            agentAuthorizationFeeUsd: data.double("agentAuthorizationFeeUsd", fallback: 1.0),
            adPostFeeUsd: adPostFeeUsd,
            forexProfitMargin: data.double("forexProfitMargin", fallback: 0.010),
            stripeForexDepositProfitMargin: data.double("stripeForexDepositProfitMargin", fallback: 0.005),
            stripeTransactionOwnerFeeRate: data.double("stripeTransactionOwnerFeeRate", fallback: 0.006),
            mobileMoneyHiddenFeeRate: data.double("mobileMoneyHiddenFeeRate", fallback: 0.0),
            remittanceDefaultBankFeeUsd: data.double("remittanceDefaultBankFeeUsd", fallback: 0.0),
            remittanceDefaultMobileMoneyFeeUsd: data.double("remittanceDefaultMobileMoneyFeeUsd", fallback: 0.0),
            remittanceDefaultSwiftProviderFeeUsd: data.double("remittanceDefaultSwiftProviderFeeUsd", fallback: 0.0),
            remittanceSwiftProviderFeeRate: data.double("remittanceSwiftProviderFeeRate", fallback: 0.0025),
            remittanceDefaultBankTopUpUsd: data.double("remittanceDefaultBankTopUpUsd", fallback: 0.0),
            remittanceDefaultMobileMoneyTopUpUsd: data.double("remittanceDefaultMobileMoneyTopUpUsd", fallback: 0.0),
            remittanceDefaultSwiftTopUpUsd: data.double("remittanceDefaultSwiftTopUpUsd", fallback: 0.0),
            remittanceSwiftTopUpRate: data.double("remittanceSwiftTopUpRate", fallback: 0.0),
            remittanceSwiftFxMargin: data.double("remittanceSwiftFxMargin", fallback: 0.0),
            remittanceBankFeesByCountry: doubleMap(
                data["remittanceBankFeesByCountry"],
                fallback: OwnerFeeSettingsRecord.defaultRemittanceBankFeesByCountry
            ),
            remittanceMobileMoneyFeesByCountry: doubleMap(
                data["remittanceMobileMoneyFeesByCountry"],
                fallback: OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyFeesByCountry
            ),
            remittanceBankTopUpByCountry: doubleMap(
                data["remittanceBankTopUpByCountry"],
                fallback: OwnerFeeSettingsRecord.defaultRemittanceBankTopUpByCountry
            ),
            remittanceMobileMoneyTopUpByCountry: doubleMap(
                data["remittanceMobileMoneyTopUpByCountry"],
                fallback: OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyTopUpByCountry
            ),
            remittanceBankFxMarginsByCountry: fractionMap(
                data["remittanceBankFxMarginsByCountry"],
                fallback: OwnerFeeSettingsRecord.defaultRemittanceBankFxMarginsByCountry
            ),
            remittanceMobileMoneyFxMarginsByCountry: fractionMap(
                data["remittanceMobileMoneyFxMarginsByCountry"],
                fallback: OwnerFeeSettingsRecord.defaultRemittanceMobileMoneyFxMarginsByCountry
            ),
            eventTicketOwnerFeeRate: data.double("eventTicketOwnerFeeRate", fallback: 0.05),
            marketplacePlatinumFeeRate: data.double("marketplacePlatinumFeeRate", fallback: 0.02),
            garageSaleFeeRate: data.double("garageSaleFeeRate", fallback: 0.02),
            agentCashoutAgentShareRate: data.double("agentCashoutAgentShareRate", fallback: 0.70),
            agentCashoutOwnerShareRate: data.double("agentCashoutOwnerShareRate", fallback: 0.30),
            walletExternalCurrencyChangeFeeRate: data.double("walletExternalCurrencyChangeFeeRate", fallback: 0.01),
            missingFieldKeys: missingFieldKeys
        )
    }

    func saveFeeSettings(_ settings: OwnerFeeSettingsRecord) async throws {
        let map = try await FunctionsService.shared.callMap(
            function: .ownerSaveFeeSettings,
            data: [
                "blindDateFeeUsd": settings.blindDateFeeUsd,
                "agentAuthorizationFeeUsd": settings.agentAuthorizationFeeUsd,
                "adPostFeeUsd": settings.adPostFeeUsd,
                "forexProfitMargin": settings.forexProfitMargin,
                "stripeForexDepositProfitMargin": settings.stripeForexDepositProfitMargin,
                "stripeTransactionOwnerFeeRate": settings.stripeTransactionOwnerFeeRate,
                "mobileMoneyHiddenFeeRate": settings.mobileMoneyHiddenFeeRate,
                "remittanceDefaultBankFeeUsd": settings.remittanceDefaultBankFeeUsd,
                "remittanceDefaultMobileMoneyFeeUsd": settings.remittanceDefaultMobileMoneyFeeUsd,
                "remittanceDefaultSwiftProviderFeeUsd": settings.remittanceDefaultSwiftProviderFeeUsd,
                "remittanceSwiftProviderFeeRate": settings.remittanceSwiftProviderFeeRate,
                "remittanceDefaultBankTopUpUsd": settings.remittanceDefaultBankTopUpUsd,
                "remittanceDefaultMobileMoneyTopUpUsd": settings.remittanceDefaultMobileMoneyTopUpUsd,
                "remittanceDefaultSwiftTopUpUsd": settings.remittanceDefaultSwiftTopUpUsd,
                "remittanceSwiftTopUpRate": settings.remittanceSwiftTopUpRate,
                "remittanceSwiftFxMargin": settings.remittanceSwiftFxMargin,
                "remittanceBankFeesByCountry": settings.remittanceBankFeesByCountry,
                "remittanceMobileMoneyFeesByCountry": settings.remittanceMobileMoneyFeesByCountry,
                "remittanceBankTopUpByCountry": settings.remittanceBankTopUpByCountry,
                "remittanceMobileMoneyTopUpByCountry": settings.remittanceMobileMoneyTopUpByCountry,
                "remittanceBankFxMarginsByCountry": settings.remittanceBankFxMarginsByCountry,
                "remittanceMobileMoneyFxMarginsByCountry": settings.remittanceMobileMoneyFxMarginsByCountry,
                "eventTicketOwnerFeeRate": settings.eventTicketOwnerFeeRate,
                "marketplacePlatinumFeeRate": settings.marketplacePlatinumFeeRate,
                "garageSaleFeeRate": settings.garageSaleFeeRate,
                "agentCashoutAgentShareRate": settings.agentCashoutAgentShareRate,
                "agentCashoutOwnerShareRate": settings.agentCashoutOwnerShareRate,
                "walletExternalCurrencyChangeFeeRate": settings.walletExternalCurrencyChangeFeeRate
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Fee settings saved."
        if !success {
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1201,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
    }

    private func normalizeCountry(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return "Unknown" }
        if let canonical = CountryDirectory.canonicalGlobalCountry(from: trimmed) {
            return canonical
        }
        if trimmed.count == 2 {
            let locale = Locale(identifier: "en_US")
            let code = trimmed.uppercased()
            if let regionName = locale.localizedString(forRegionCode: code), !regionName.isEmpty {
                return CountryDirectory.canonicalGlobalCountry(from: regionName) ?? regionName
            }
        }
        return trimmed
    }

    private func doubleMap(_ raw: Any?, fallback: [String: Double]) -> [String: Double] {
        guard let rawMap = raw as? [String: Any] else { return fallback }
        var normalized = fallback
        for (key, value) in rawMap {
            let country = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !country.isEmpty else { continue }
            if let number = value as? NSNumber {
                normalized[country] = max(0, number.doubleValue)
            } else if let value = value as? Double {
                normalized[country] = max(0, value)
            } else if let value = value as? Int {
                normalized[country] = max(0, Double(value))
            } else if let value = value as? String,
                      let parsed = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                normalized[country] = max(0, parsed)
            }
        }
        return normalized
    }

    private func fractionMap(_ raw: Any?, fallback: [String: Double]) -> [String: Double] {
        guard let rawMap = raw as? [String: Any] else { return fallback }
        var normalized = fallback
        for (key, value) in rawMap {
            let country = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !country.isEmpty else { continue }
            let parsed: Double?
            if let number = value as? NSNumber {
                parsed = number.doubleValue
            } else if let value = value as? Double {
                parsed = value
            } else if let value = value as? Int {
                parsed = Double(value)
            } else if let value = value as? String {
                parsed = Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                parsed = nil
            }
            guard let parsed, parsed >= 0, parsed <= 1 else { continue }
            normalized[country] = parsed
        }
        return normalized
    }

    private func inferRevenueProcessor(source: String?) -> String? {
        switch source?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "stripeForexEarnings",
             "stripeTransactionOwnerFees",
             "blindDateFees",
             "eventTicketOwnerFee",
             "agentAuthorizationFees",
             "marketplacePlatinumFee",
             "garageSaleFee":
            return "STRIPE"
        case "mobileMoneyHiddenFee",
             "remittanceTopUpRevenue",
             "walletExternalCurrencyChangeFee",
             "agentCashoutOwnerShare":
            return "AFRIEX"
        default:
            return nil
        }
    }

    func fetchSystemConfig() async throws -> OwnerSystemConfigRecord {
        let snapshot = try await db.collection(FirestoreCollection.appConfig.rawValue)
            .document("system_config")
            .getDocument()
        let data = snapshot.data() ?? [:]

        return OwnerSystemConfigRecord(
            maintenanceMode: data.bool("maintenanceMode"),
            allowNewSignups: (data["allowNewSignups"] as? Bool) ?? true,
            enableBlindDate: (data["enableBlindDate"] as? Bool) ?? true,
            enableLiveStreams: (data["enableLiveStreams"] as? Bool) ?? true,
            maxUploadMb: Int(data.number("maxUploadMb", fallback: 10))
        )
    }

    func saveSystemConfig(_ config: OwnerSystemConfigRecord) async throws {
        let map = try await FunctionsService.shared.callMap(
            function: .ownerSaveSystemConfig,
            data: [
                "maintenanceMode": config.maintenanceMode,
                "allowNewSignups": config.allowNewSignups,
                "enableBlindDate": config.enableBlindDate,
                "enableLiveStreams": config.enableLiveStreams,
                "maxUploadMb": config.maxUploadMb
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "System config saved."
        if !success {
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1202,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
    }

    func backfillMindLoomCommentsCount(limit: Int = 40, pageToken: String?) async throws -> OwnerMindLoomCommentsBackfillBatchResult {
        var payload: [String: Any] = ["limit": limit]
        let trimmedToken = pageToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedToken.isEmpty {
            payload["pageToken"] = trimmedToken
        }
        let map = try await FunctionsService.shared.callMap(
            function: .adminBackfillMindLoomCommentsCount,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        if !success {
            let message = data.string(keys: ["message", "error"]) ?? "MindLoom comment count backfill failed."
            throw NSError(
                domain: "OwnerAdminRepository",
                code: 1203,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        return OwnerMindLoomCommentsBackfillBatchResult(
            examined: Int(data.number("examined", fallback: 0)),
            updated: Int(data.number("updated", fallback: 0)),
            skipped: Int(data.number("skipped", fallback: 0)),
            processedDocs: Int(data.number("processedDocs", fallback: 0)),
            nextPageToken: data.string("nextPageToken"),
            done: data.bool("done")
        )
    }
}

private func coerceStringMap(_ value: Any) -> [String: Any]? {
    if let map = value as? [String: Any] {
        return map
    }
    if let map = value as? [AnyHashable: Any] {
        return map.reduce(into: [String: Any]()) { acc, kv in
            acc[String(describing: kv.key)] = kv.value
        }
    }
    return nil
}

private extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? {
        guard let raw = self[key] as? String else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    func string(keys: [String]) -> String? {
        for key in keys {
            if let value = string(key) {
                return value
            }
        }
        return nil
    }

    func number(_ key: String, fallback: Double = 0) -> Double {
        if let number = self[key] as? NSNumber {
            return number.doubleValue
        }
        if let value = self[key] as? Double {
            return value
        }
        if let value = self[key] as? Int {
            return Double(value)
        }
        if let text = self[key] as? String, let parsed = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return fallback
    }

    func double(_ key: String, fallback: Double = 0) -> Double {
        number(key, fallback: fallback)
    }

    func optionalDouble(_ key: String) -> Double? {
        guard self[key] != nil else { return nil }
        if let number = self[key] as? NSNumber {
            return number.doubleValue
        }
        if let value = self[key] as? Double {
            return value
        }
        if let value = self[key] as? Int {
            return Double(value)
        }
        if let text = self[key] as? String, let parsed = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return nil
    }

    func bool(_ key: String) -> Bool {
        if let value = self[key] as? Bool {
            return value
        }
        if let value = self[key] as? NSNumber {
            return value.intValue != 0
        }
        if let value = self[key] as? String {
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "true" || normalized == "1" || normalized == "yes"
        }
        return false
    }

    func bool(keys: [String], fallback: Bool = false) -> Bool {
        for key in keys {
            if self.keys.contains(key) {
                return bool(key)
            }
        }
        return fallback
    }


    func dateFromMillis(_ key: String) -> Date? {
        let ms = number(key)
        guard ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000.0)
    }

    func dateFromEpochGuess(_ key: String) -> Date? {
        let raw = number(key)
        guard raw > 0 else { return nil }
        if raw > 1_000_000_000_000 {
            return Date(timeIntervalSince1970: raw / 1000.0)
        }
        return Date(timeIntervalSince1970: raw)
    }
}

private extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var chunks: [[Element]] = []
        var index = 0
        while index < count {
            let end = Swift.min(index + size, count)
            chunks.append(Array(self[index..<end]))
            index += size
        }
        return chunks
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
