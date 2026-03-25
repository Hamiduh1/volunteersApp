import Foundation
import FirebaseCore
import FirebaseFirestore

struct AgentWalletStatusSnapshot {
    let role: String
    let agentEarningsBalance: Double
    let canCashOutAgentEarnings: Bool
    let nextAgentEarningsCashoutAt: Date?
}

final class GlobalWalletRepository {
    private let db = Firestore.firestore()
    private let twoWeeksMs = 14.0 * 24.0 * 60.0 * 60.0 * 1000.0

    func fetchSummary(uid: String) async throws -> WalletSummary {
        let userSnap = try await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument()
        let data = userSnap.data() ?? [:]
        let wallet = data["wallet"] as? [String: Any] ?? [:]

        let balance = wallet.double(keys: ["balance", "availableBalance", "currentBalance"])
            ?? data.double(keys: ["walletBalance", "availableBalance", "balance"])
            ?? 0.0
        let currency = wallet.string(keys: ["currency"])
            ?? data.string(keys: ["walletCurrency", "currency"])
            ?? "USD"
        return WalletSummary(balance: balance, currency: currency)
    }

    func fetchPendingDepositCount(uid: String, limit: Int = 80) async throws -> Int {
        let collection = db.collection(FirestoreCollection.depositRequests.rawValue)
        let queries: [Query] = [
            collection.whereField("userId", isEqualTo: uid).limit(to: limit),
            collection.whereField("senderId", isEqualTo: uid).limit(to: limit)
        ]

        var docsByPath: [String: QueryDocumentSnapshot] = [:]
        for query in queries {
            do {
                let snapshot = try await query.getDocuments()
                for doc in snapshot.documents {
                    docsByPath[doc.reference.path] = doc
                }
            } catch {
                continue
            }
        }

        let pendingStatuses: Set<String> = ["PENDING", "PROCESSING", "QUEUED"]
        return docsByPath.values.filter { doc in
            let status = (doc.data().string(keys: ["status"]) ?? "").uppercased()
            return pendingStatuses.contains(status)
        }.count
    }

    func fetchTransactions(uid: String, limit: Int = 80) async throws -> [WalletTransactionRecord] {
        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.transactions.rawValue)

        let queries: [Query] = [
            collection.order(by: "timestamp", descending: true).limit(to: limit),
            collection.order(by: "createdAt", descending: true).limit(to: limit),
            collection.order(by: "lastUpdatedAt", descending: true).limit(to: limit),
            collection.limit(to: limit)
        ]

        var docsByPath: [String: QueryDocumentSnapshot] = [:]
        var lastError: Error?
        for query in queries {
            do {
                let snapshot = try await query.getDocuments()
                for doc in snapshot.documents {
                    docsByPath[doc.reference.path] = doc
                }
            } catch {
                lastError = error
            }
        }

        if docsByPath.isEmpty, let lastError {
            throw lastError
        }

        let transactions = docsByPath.values.map(parseTransaction)

        return transactions.sorted {
            let l = $0.createdAt ?? .distantPast
            let r = $1.createdAt ?? .distantPast
            return l > r
        }
        .prefix(limit)
        .map { $0 }
    }

    func fetchBeneficiaries(uid: String, limit: Int = 60) async throws -> [BeneficiaryRecord] {
        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)

        let queries: [Query] = [
            collection.order(by: "createdAt", descending: true).limit(to: limit),
            collection.limit(to: limit)
        ]

        var docsByPath: [String: QueryDocumentSnapshot] = [:]
        for query in queries {
            do {
                let snapshot = try await query.getDocuments()
                for doc in snapshot.documents {
                    docsByPath[doc.reference.path] = doc
                }
                if !docsByPath.isEmpty { break }
            } catch {
                continue
            }
        }

        return docsByPath.values
            .compactMap(parseBeneficiary)
            .sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
    }

    func addBeneficiary(
        uid: String,
        name: String,
        country: String,
        network: String,
        phone: String
    ) async throws -> BeneficiaryRecord {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanUid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }
        guard !cleanName.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary name is required.")
        }
        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary country is required.")
        }
        guard !cleanNetwork.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Network is required.")
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Phone number is required.")
        }

        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document()

        let payload: [String: Any] = [
            "name": cleanName,
            "country": cleanCountry,
            "network": cleanNetwork,
            "phone": cleanPhone,
            "accountLast4": String(cleanPhone.suffix(4)),
            "type": "MOBILE_MONEY",
            "verificationStatus": "UNVERIFIED",
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ]

        try await ref.setData(payload)

        return BeneficiaryRecord(
            id: ref.documentID,
            name: cleanName,
            country: cleanCountry,
            network: cleanNetwork,
            phone: cleanPhone,
            accountLast4: String(cleanPhone.suffix(4)),
            type: "MOBILE_MONEY",
            verificationStatus: "UNVERIFIED"
        )
    }

    func deleteBeneficiary(uid: String, beneficiaryId: String) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBeneficiaryId = beneficiaryId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty, !cleanBeneficiaryId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary identifier is required.")
        }

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document(cleanBeneficiaryId)
            .delete()
    }

    func fetchPaymentMethods(uid: String, limit: Int = 60) async throws -> [PaymentMethodRecord] {
        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)

        let queries: [Query] = [
            collection.order(by: "createdAt", descending: true).limit(to: limit),
            collection.order(by: "timestamp", descending: true).limit(to: limit),
            collection.limit(to: limit)
        ]

        var docsByPath: [String: QueryDocumentSnapshot] = [:]
        for query in queries {
            do {
                let snapshot = try await query.getDocuments()
                for doc in snapshot.documents {
                    docsByPath[doc.reference.path] = doc
                }
                if !docsByPath.isEmpty { break }
            } catch {
                continue
            }
        }

        return docsByPath.values
            .compactMap(parsePaymentMethod)
            .sorted { ($0.brand ?? $0.type ?? "").localizedCaseInsensitiveCompare($1.brand ?? $1.type ?? "") == .orderedAscending }
    }

    func fetchRecipientHasPayoutAccount(recipientUserId: String) async throws -> Bool {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else { return false }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(recipientId)
            .getDocument()
        let data = snapshot.data() ?? [:]
        let payoutAccount = data.string(keys: ["payoutAccountId", "stripeAccountId"])
        return payoutAccount?.isEmpty == false
    }

    func fetchRecipientPaymentMethods(recipientUserId: String, limit: Int = 60) async throws -> [PaymentMethodRecord] {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else { return [] }
        return try await fetchPaymentMethods(uid: recipientId, limit: limit)
    }

    func authorizeAgent() async throws -> String {
        let map = try await FunctionsService.shared.callMap(function: .payForAgentRole)
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? map.string(keys: ["message"]) ?? "Success! You are now an agent."
    }

    func fetchAgentWalletStatus(uid: String) async throws -> AgentWalletStatusSnapshot {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .getDocument()
        let data = snapshot.data() ?? [:]
        let role = data.string(keys: ["role", "userRole"]) ?? "volunteer"
        let agentEarnings = data["agentEarnings"] as? [String: Any] ?? [:]
        let agentBalance = agentEarnings.double(keys: ["balance", "availableBalance"]) ?? 0
        let lastCashoutDate = agentEarnings.date(keys: ["lastCashoutAt"])
        let canCashOut = canCashOutAgentEarnings(balance: agentBalance, lastCashout: lastCashoutDate)
        let nextCashoutAt = canCashOut ? nil : resolveNextAgentCashoutDate(lastCashout: lastCashoutDate)

        return AgentWalletStatusSnapshot(
            role: role,
            agentEarningsBalance: agentBalance,
            canCashOutAgentEarnings: canCashOut,
            nextAgentEarningsCashoutAt: nextCashoutAt
        )
    }

    func completeAgentCashOut(secretCode: String) async throws -> String {
        let cleanCode = secretCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Secret code is required.")
        }
        let map = try await FunctionsService.shared.callMap(
            function: .processAgentPayout,
            data: ["secretCode": cleanCode]
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Operation finished."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return message
    }

    func cashOutAgentEarnings() async throws -> String {
        let map = try await FunctionsService.shared.callMap(function: .cashOutAgentEarnings)
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? map.string(keys: ["message"]) ?? "Earnings cash-out completed."
    }

    func searchUsersForAgent(query: String, limit: Int = 5) async throws -> [DirectoryUserRecord] {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanQuery.count >= 3 else { return [] }

        var docsByPath: [String: QueryDocumentSnapshot] = [:]
        var didCompleteQuery = false
        var lastError: Error?

        var variants = [cleanQuery, cleanQuery.lowercased(), cleanQuery.uppercased()]
        let titleCase = cleanQuery.prefix(1).uppercased() + cleanQuery.dropFirst().lowercased()
        variants.append(titleCase)
        let phoneDigits = cleanQuery.filter(\.isNumber)
        if !phoneDigits.isEmpty {
            variants.append(phoneDigits)
            variants.append("+\(phoneDigits)")
        }
        variants = Array(Set(variants.filter { !$0.isEmpty }))

        let searchFields: [String] = [
            "name",
            "email",
            "phoneNumber",
            "phone",
            "mobileNumber"
        ]

        for field in searchFields {
            for variant in variants {
                do {
                    let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
                        .whereField(field, isGreaterThanOrEqualTo: variant)
                        .whereField(field, isLessThanOrEqualTo: "\(variant)\u{f8ff}")
                        .limit(to: limit)
                        .getDocuments()
                    didCompleteQuery = true
                    for doc in snapshot.documents {
                        docsByPath[doc.reference.path] = doc
                    }
                } catch {
                    lastError = error
                }
            }
        }

        if docsByPath.isEmpty, !didCompleteQuery, let lastError {
            throw lastError
        }

        let normalizedQuery = cleanQuery.lowercased()
        let users = docsByPath.values
            .compactMap(parseDirectoryUser)
            .sorted { lhs, rhs in
                let lhsScore = searchScore(for: lhs, query: normalizedQuery)
                let rhsScore = searchScore(for: rhs, query: normalizedQuery)
                if lhsScore != rhsScore {
                    return lhsScore > rhsScore
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

        return users.prefix(limit).map { $0 }
    }

    func agentDeposit(
        agentId: String,
        targetUser: DirectoryUserRecord,
        amount: Double,
        currency: String
    ) async throws -> String {
        let cleanAgentId = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAgentId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You are not logged in.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let userRef = db.collection(FirestoreCollection.users.rawValue).document(targetUser.uid)
        let agentRef = db.collection(FirestoreCollection.users.rawValue).document(cleanAgentId)

        _ = try await db.runTransaction { transaction, errorPointer in
            do {
                let agentSnapshot = try transaction.getDocument(agentRef)
                let agentData = agentSnapshot.data() ?? [:]
                let agentWallet = agentData["wallet"] as? [String: Any] ?? [:]
                let agentBalance = agentWallet.double(keys: ["balance", "availableBalance", "currentBalance"])
                    ?? agentData.double(keys: ["walletBalance", "balance"])
                    ?? 0
                if agentBalance < amount {
                    throw WalletTransferError.transferFailed(reason: "Insufficient balance.")
                }

                let now = FieldValue.serverTimestamp()
                let userTransactionRef = userRef.collection(FirestoreSubcollection.transactions.rawValue).document()
                let agentTransactionRef = agentRef.collection(FirestoreSubcollection.transactions.rawValue).document()

                let userTransactionData: [String: Any] = [
                    "title": "Agent Deposit",
                    "amount": amount,
                    "type": "CREDIT",
                    "status": "COMPLETED",
                    "note": "Cash-in from agent",
                    "source": "WALLET_AGENT",
                    "timestamp": now,
                    "createdAt": now,
                    "currency": currency
                ]

                let agentTransactionData: [String: Any] = [
                    "title": "Client Deposit",
                    "amount": -amount,
                    "type": "DEBIT",
                    "status": "COMPLETED",
                    "note": "Cash-in for \(targetUser.name)",
                    "source": "WALLET_AGENT",
                    "timestamp": now,
                    "createdAt": now,
                    "currency": currency
                ]

                transaction.setData(userTransactionData, forDocument: userTransactionRef)
                transaction.setData(agentTransactionData, forDocument: agentTransactionRef)
                transaction.updateData(["wallet.balance": FieldValue.increment(amount)], forDocument: userRef)
                transaction.updateData(["wallet.balance": FieldValue.increment(-amount)], forDocument: agentRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }

        return "Deposit successful for \(targetUser.name)."
    }

    func calculateAgentCashOutFee(amount: Double) -> AgentCashOutFeeRecord {
        let rate: Double
        switch amount {
        case ..<1: rate = 0.09
        case ..<2: rate = 0.09
        case ..<5: rate = 0.05
        case ..<20: rate = 0.026
        case ..<40: rate = 0.0164
        case ..<200: rate = 0.013
        case ..<600: rate = 0.008
        case ..<1200: rate = 0.00475
        default: rate = 0.00314
        }
        let fee = ((amount * rate) * 100).rounded() / 100
        let totalDebit = ((amount + fee) * 100).rounded() / 100
        return AgentCashOutFeeRecord(rate: rate, fee: fee, totalDebit: totalDebit)
    }

    func generateAgentWithdrawalCode(
        uid: String,
        amount: Double,
        currency: String,
        currentBalance: Double
    ) async throws -> AgentWithdrawalCodeRecord {
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let fee = calculateAgentCashOutFee(amount: amount)
        guard currentBalance >= fee.totalDebit else {
            throw WalletTransferError.transferFailed(reason: "Insufficient funds (including fee).")
        }

        let code = String(Int.random(in: 100000...999999))
        let expiresAt = Date(timeIntervalSinceNow: 15 * 60)

        let requestData: [String: Any] = [
            "senderId": uid,
            "amount": amount,
            "currency": currency,
            "secretCode": code,
            "status": "PENDING",
            "createdAt": FieldValue.serverTimestamp(),
            "expiresAt": expiresAt
        ]

        _ = try await db.collection(FirestoreCollection.payoutRequests.rawValue).addDocument(data: requestData)
        return AgentWithdrawalCodeRecord(code: code, expiresAt: expiresAt, fee: fee)
    }

    func depositWithMobileMoney(
        uid: String,
        amount: Double,
        currency: String,
        phone: String,
        network: String,
        country: String,
        dialCode: String,
        localCurrency: String,
        paymentMethodId: String?,
        localAmount: Double?
    ) async throws -> String {
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let requestData: [String: Any] = [
            "senderId": uid,
            "amount": amount,
            "currency": currency,
            "phone": phone,
            "network": network,
            "country": country,
            "dialCode": dialCode,
            "localCurrency": localCurrency,
            "localAmount": localAmount as Any,
            "paymentMethodId": paymentMethodId ?? "",
            "type": "CASH_IN",
            "status": "PENDING",
            "timestamp": FieldValue.serverTimestamp()
        ]

        _ = try await db.collection(FirestoreCollection.payoutRequests.rawValue).addDocument(data: requestData)
        return "Deposit request sent. Approve on your phone. Wallet credit posts in \(currency) after provider confirmation."
    }

    func withdrawToMobileMoney(
        uid: String,
        amount: Double,
        currency: String,
        phone: String,
        network: String,
        country: String,
        dialCode: String,
        localCurrency: String,
        paymentMethodId: String?,
        localAmount: Double?
    ) async throws -> String {
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let userRef = db.collection(FirestoreCollection.users.rawValue).document(uid)
        let requestRef = db.collection(FirestoreCollection.payoutRequests.rawValue).document()

        _ = try await db.runTransaction { transaction, errorPointer in
            do {
                let snapshot = try transaction.getDocument(userRef)
                let data = snapshot.data() ?? [:]
                let wallet = data["wallet"] as? [String: Any] ?? [:]
                let balance = wallet.double(keys: ["balance", "availableBalance", "currentBalance"])
                    ?? data.double(keys: ["walletBalance", "balance"])
                    ?? 0.0
                if balance < amount {
                    throw WalletTransferError.transferFailed(reason: "Insufficient balance.")
                }

                transaction.updateData(
                    ["wallet.balance": FieldValue.increment(-amount)],
                    forDocument: userRef
                )

                let requestData: [String: Any] = [
                    "senderId": uid,
                    "amount": amount,
                    "currency": currency,
                    "phone": phone,
                    "network": network,
                    "country": country,
                    "dialCode": dialCode,
                    "localCurrency": localCurrency,
                    "localAmount": localAmount as Any,
                    "paymentMethodId": paymentMethodId ?? "",
                    "type": "CASH_OUT",
                    "status": "PENDING",
                    "timestamp": FieldValue.serverTimestamp()
                ]
                transaction.setData(requestData, forDocument: requestRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }

        return "Withdrawal to your mobile money has been initiated."
    }

    func depositFromExternalSource(
        uid: String,
        amount: Double,
        paymentMethodId: String,
        walletCurrency: String
    ) async throws -> String {
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Deposit amount must be positive.")
        }

        let methodRef = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)
            .document(paymentMethodId)
        let methodSnap = try await methodRef.getDocument()
        guard methodSnap.exists else {
            throw WalletTransferError.transferFailed(reason: "Selected payment method was not found.")
        }

        let methodData = methodSnap.data() ?? [:]
        let methodType = (methodData.string(keys: ["type", "methodType"]) ?? "").uppercased()
        let isCard = methodType == "CARD"
        let isAchEnabledBank = methodType == "BANK" &&
            (methodData.bool(keys: ["achDebitEnabled"], fallback: false) ||
                (methodData.string(keys: ["chargeSourceId"])?.isEmpty == false))

        if !isCard && !isAchEnabledBank {
            throw WalletTransferError.transferFailed(
                reason: "This funding source is not enabled for deposits. Use a linked card or ACH-enabled bank account."
            )
        }
        if isAchEnabledBank && !walletCurrency.uppercased().elementsEqual("USD") {
            throw WalletTransferError.transferFailed(reason: "ACH deposits are currently available for USD wallets only.")
        }

        let depositRequest: [String: Any] = [
            "userId": uid,
            "amount": amount,
            "currency": walletCurrency,
            "paymentMethodId": paymentMethodId,
            "status": "PENDING",
            "type": "DEPOSIT",
            "createdAt": FieldValue.serverTimestamp()
        ]
        _ = try await db.collection(FirestoreCollection.depositRequests.rawValue).addDocument(data: depositRequest)

        if isCard {
            return "Deposit submitted from your card. It should reflect shortly."
        }
        return "ACH deposit initiated from your bank account. Settlement is pending and may take 1-3 business days."
    }

    func getQuote(
        amount: Double,
        fromCurrency: String,
        toCurrency: String
    ) async throws -> WalletQuoteRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .getSecureExchangeRate,
            data: [
                "amount": amount,
                "fromCurrency": fromCurrency,
                "toCurrency": toCurrency
            ]
        )
        let data = (map["data"] as? [String: Any]) ?? map

        let rate = data.double(keys: ["rate", "exchangeRate"]) ?? 1.0
        let recipientAmount = data.double(keys: ["recipientAmount", "convertedAmount", "targetAmount"]) ?? (amount * rate)
        let sourceAmount = data.double(keys: ["sourceAmount", "amount"]) ?? amount
        let sourceCurrency = data.string(keys: ["sourceCurrency", "fromCurrency"]) ?? fromCurrency
        let targetCurrency = data.string(keys: ["targetCurrency", "toCurrency"]) ?? toCurrency

        return WalletQuoteRecord(
            rate: rate,
            recipientAmount: recipientAmount,
            sourceAmount: sourceAmount,
            sourceCurrency: sourceCurrency,
            targetCurrency: targetCurrency
        )
    }

    func sendToAppUser(
        recipientUserId: String,
        amount: Double,
        currency: String,
        note: String,
        fundingSourceType: String = "WALLET",
        fundingPaymentMethod: PaymentMethodRecord? = nil
    ) async throws -> String {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else {
            throw WalletTransferError.invalidRecipient
        }

        let resolvedFunding = try resolveTransferFunding(
            requestedFundingSourceRaw: fundingSourceType,
            fundingPaymentMethod: fundingPaymentMethod
        )

        var basePayload: [String: Any] = [
            "recipientId": recipientId,
            "amount": amount,
            "destinationType": "WALLET"
        ]
        if let fundingPaymentMethodId = resolvedFunding.fundingPaymentMethodId {
            basePayload["fundingPaymentMethodId"] = fundingPaymentMethodId
            basePayload["prioritizeExternalFunding"] = true
        }
        if let transferNote = note.trimmedNonEmpty {
            basePayload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            basePayload["currency"] = currency.uppercased()
        }

        var lastTransferError: Error?
        for candidateFundingSource in transferFundingSourceCandidates(for: resolvedFunding.transferFundingSourceType) {
            var payload = basePayload
            payload["fundingSourceType"] = candidateFundingSource
            do {
                return try await submitTransfer(payload: payload, defaultMessage: "Transfer submitted.")
            } catch {
                if shouldRetryTransferContract(error: error) {
                    lastTransferError = error
                    continue
                }
                throw error
            }
        }
        if let lastTransferError {
            throw lastTransferError
        }
        throw WalletTransferError.transferFailed(reason: "Transfer could not be completed.")
    }

    func sendToBeneficiary(
        beneficiary: BeneficiaryRecord,
        amount: Double,
        currency: String,
        note: String,
        fundingSourceType: String = "WALLET",
        fundingPaymentMethod: PaymentMethodRecord? = nil,
        recipientUserId: String? = nil
    ) async throws -> String {
        let beneficiaryPayload = try buildBeneficiaryPayload(from: beneficiary)
        _ = currency
        _ = note
        _ = recipientUserId
        let resolvedFunding = try resolveBeneficiaryFunding(
            requestedFundingSourceRaw: fundingSourceType,
            fundingPaymentMethod: fundingPaymentMethod
        )

        // Android parity: verification payload stays minimal and lane-agnostic.
        let verificationPayload: [String: Any] = [
            "recipientBeneficiary": beneficiaryPayload,
            "amount": amount
        ]

        let verificationMap = try await FunctionsService.shared.callMap(
            function: .createBeneficiaryVerification,
            data: verificationPayload
        )
        let verificationData = (verificationMap["data"] as? [String: Any]) ?? verificationMap
        let canProceed = verificationData.bool(keys: ["canProceed", "verified"], fallback: true)
        if !canProceed {
            throw WalletTransferError.verificationFailed(
                reason: verificationData.string(keys: ["reasonMessage", "message"]) ?? "Beneficiary verification failed."
            )
        }
        guard let verificationId = verificationData.string(keys: ["verificationId"]), !verificationId.isEmpty else {
            throw WalletTransferError.verificationFailed(reason: "Verification ID was not returned.")
        }

        var basePayload: [String: Any] = [
            "recipientBeneficiary": beneficiaryPayload,
            "beneficiaryVerificationId": verificationId,
            "amount": amount,
            "destinationType": "WALLET"
        ]
        if let fundingPaymentMethodId = resolvedFunding.fundingPaymentMethodId {
            basePayload["fundingPaymentMethodId"] = fundingPaymentMethodId
            basePayload["prioritizeExternalFunding"] = true
        }

        let candidates = beneficiaryTransferContractCandidates(for: resolvedFunding)
        var lastTransferError: Error?
        for candidate in candidates {
            var payload = basePayload
            let contract = canonicalBeneficiaryContract(candidate: candidate, resolvedFunding: resolvedFunding)
            payload["fundingSourceType"] = contract.fundingSourceType
            payload["destinationType"] = contract.destinationType

            #if DEBUG
            print("[GlobalWalletRepository] initiateTransfer beneficiary fundingSourceType=\(contract.fundingSourceType), destinationType=\(contract.destinationType)")
            #endif

            do {
                return try await submitTransfer(payload: payload, defaultMessage: "Transfer submitted.")
            } catch {
                if shouldRetryBeneficiaryTransfer(error: error) {
                    lastTransferError = error
                    continue
                }
                throw error
            }
        }
        if let lastTransferError {
            throw lastTransferError
        }
        throw WalletTransferError.transferFailed(reason: "Transfer could not be completed.")
    }

    private func canonicalBeneficiaryContract(
        candidate: BeneficiaryTransferContractCandidate,
        resolvedFunding: BeneficiaryFundingResolution
    ) -> BeneficiaryTransferContractCandidate {
        // Guardrail: beneficiary wallet funding must never be sent as WALLET source.
        // The backend contract for this flow is MOBILE_MONEY -> WALLET.
        if resolvedFunding.fundingPaymentMethodId == nil {
            return BeneficiaryTransferContractCandidate(
                fundingSourceType: "MOBILE_MONEY",
                destinationType: "WALLET"
            )
        }

        // External beneficiary funding keeps destination routing pinned to WALLET.
        return BeneficiaryTransferContractCandidate(
            fundingSourceType: candidate.fundingSourceType,
            destinationType: "WALLET"
        )
    }

    func sendToPaymentMethod(
        senderUserId: String,
        paymentMethod: PaymentMethodRecord,
        amount: Double,
        currency: String,
        note: String
    ) async throws -> String {
        try await sendToRecipientPayout(
            recipientUserId: senderUserId,
            paymentMethod: paymentMethod,
            destinationType: nil,
            amount: amount,
            currency: currency,
            note: note
        )
    }

    func sendToRecipientPayout(
        recipientUserId: String,
        paymentMethod: PaymentMethodRecord,
        destinationType: String?,
        amount: Double,
        currency: String,
        note: String,
        fundingSourceType: String = "WALLET",
        fundingPaymentMethod: PaymentMethodRecord? = nil
    ) async throws -> String {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else {
            throw WalletTransferError.invalidRecipient
        }

        let resolvedFunding = try resolveTransferFunding(
            requestedFundingSourceRaw: fundingSourceType,
            fundingPaymentMethod: fundingPaymentMethod
        )

        let methodId = paymentMethod.id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let externalAccountId = paymentMethod.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipientMethodIdentifier = methodId?.isEmpty == false ? methodId! : (externalAccountId ?? "")
        guard !recipientMethodIdentifier.isEmpty else {
            throw WalletTransferError.invalidPaymentMethod
        }

        let resolvedDestinationType: String
        if let explicit = destinationType?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           !explicit.isEmpty {
            resolvedDestinationType = explicit
        } else if let inferred = payoutDestinationType(for: paymentMethod) {
            resolvedDestinationType = inferred
        } else {
            throw WalletTransferError.unsupportedPayoutMethod
        }

        var basePayload: [String: Any] = [
            "recipientId": recipientId,
            "recipientPaymentMethodId": recipientMethodIdentifier,
            "amount": amount,
            "destinationType": resolvedDestinationType
        ]
        if let externalAccountId, !externalAccountId.isEmpty {
            basePayload["recipientExternalAccountId"] = externalAccountId
        }
        if let fundingPaymentMethodId = resolvedFunding.fundingPaymentMethodId {
            basePayload["fundingPaymentMethodId"] = fundingPaymentMethodId
            basePayload["prioritizeExternalFunding"] = true
        }
        if let transferNote = note.trimmedNonEmpty {
            basePayload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            basePayload["currency"] = currency.uppercased()
        }

        var lastTransferError: Error?
        for candidateFundingSource in transferFundingSourceCandidates(for: resolvedFunding.transferFundingSourceType) {
            var payload = basePayload
            payload["fundingSourceType"] = candidateFundingSource
            do {
                return try await submitTransfer(payload: payload, defaultMessage: "Payout submitted.")
            } catch {
                if shouldRetryTransferContract(error: error) {
                    lastTransferError = error
                    continue
                }
                throw error
            }
        }
        if let lastTransferError {
            throw lastTransferError
        }
        throw WalletTransferError.transferFailed(reason: "Payout could not be completed.")
    }

    private func submitTransfer(payload: [String: Any], defaultMessage: String) async throws -> String {
        let map = try await FunctionsService.shared.callMap(
            function: .initiateTransfer,
            data: payload
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        if !success {
            let message = data.string(keys: ["message", "error"]) ?? "Transfer could not be completed."
            throw WalletTransferError.transferFailed(reason: message)
        }
        return data.string(keys: ["message"]) ?? map.string(keys: ["message"]) ?? defaultMessage
    }

    private func parseTransaction(_ doc: QueryDocumentSnapshot) -> WalletTransactionRecord {
        let data = doc.data()
        let amount = data.double(keys: ["amount", "transactionAmount", "value", "netAmount"]) ?? 0
        let localAmount = data.double(keys: ["localAmount", "senderLocalAmount", "recipientLocalAmount"])
        let localCurrency = data.string(keys: ["localCurrency", "senderLocalCurrency", "recipientLocalCurrency"])
        let status = data.string(keys: ["status", "state"]) ?? "unknown"
        let type = data.string(keys: ["type", "transactionType", "source"]) ?? "transaction"
        let source = data.string(keys: ["source", "fundingSourceType", "destinationType"])
        let note = data.string(keys: ["description", "note", "memo", "message", "reason"])
        let title = data.string(keys: ["title", "label", "name"]) ?? type
        let createdAt = data.date(keys: ["timestamp", "createdAt", "lastUpdatedAt", "processedAt", "updatedAt"])
        let recipientUserId = data.string(keys: [
            "recipientId",
            "recipientUserId",
            "toUserId",
            "receiverId",
            "targetUserId",
            "otherUserId"
        ])
        let beneficiaryPayload = data["recipientBeneficiary"] as? [String: Any]
        let beneficiaryId = data.string(keys: [
            "recipientBeneficiaryId",
            "beneficiaryId",
            "toBeneficiaryId"
        ]) ?? beneficiaryPayload?.string(keys: ["id"])
        let beneficiaryPhone = data.string(keys: [
            "recipientBeneficiaryPhone",
            "beneficiaryPhone",
            "mobileNumber",
            "accountNumber"
        ]) ?? beneficiaryPayload?.string(keys: ["phone", "mobileNumber", "accountNumber"])

        return WalletTransactionRecord(
            id: doc.documentID,
            title: title,  
            type: type,
            amount: amount,
            localAmount: localAmount,
            localCurrency: localCurrency, 
            status: status,
            source: source,
            createdAt: createdAt,
            note: note,
            recipientUserId: recipientUserId,
            beneficiaryId: beneficiaryId,
            beneficiaryPhone: beneficiaryPhone
        )
    }

    private func parseBeneficiary(_ doc: QueryDocumentSnapshot) -> BeneficiaryRecord? {
        if var decoded = try? doc.data(as: BeneficiaryRecord.self) {
            if decoded.id == nil || decoded.id?.isEmpty == true {
                decoded.id = doc.documentID
            }
            return decoded
        }

        let data = doc.data()
        return BeneficiaryRecord(
            id: doc.documentID,
            name: data.string(keys: ["name", "fullName", "recipientName"]),
            country: data.string(keys: ["country", "countryCode"]),
            network: data.string(keys: ["network", "provider"]),
            phone: data.string(keys: ["phone", "mobileNumber", "accountNumber"]),
            accountLast4: data.string(keys: ["accountLast4", "last4"]),
            type: data.string(keys: ["type"]),
            verificationStatus: data.string(keys: ["verificationStatus", "status"])
        )
    }

    private func parsePaymentMethod(_ doc: QueryDocumentSnapshot) -> PaymentMethodRecord? {
        if var decoded = try? doc.data(as: PaymentMethodRecord.self) {
            if decoded.id == nil || decoded.id?.isEmpty == true {
                decoded.id = doc.documentID
            }
            let data = doc.data()
            decoded.type = decoded.type ?? data.string(keys: ["type", "methodType", "method_type"])
            decoded.status = decoded.status ?? data.string(keys: ["status", "methodStatus", "method_status"])
            decoded.brand = decoded.brand ?? data.string(keys: ["brand", "network", "provider"])
            decoded.last4 = decoded.last4
                ?? data.string(keys: ["last4", "accountLast4", "maskedLast4", "masked_last4"])
                ?? extractLast4(from: data.string(keys: ["cardNumber", "card_number", "accountNumber", "account_number"]))
            decoded.network = decoded.network ?? data.string(keys: ["network", "provider"])
            decoded.phoneNumber = decoded.phoneNumber ?? data.string(keys: ["phoneNumber", "phone", "mobileNumber", "phone_number", "mobile_number"])
            decoded.verificationStatus = decoded.verificationStatus
                ?? data.string(keys: ["verificationStatus", "verification_status", "phoneVerificationStatus", "phone_verification_status"])
            decoded.externalAccountId = decoded.externalAccountId
                ?? data.string(keys: ["externalAccountId", "stripeExternalAccountId", "external_account_id", "stripe_external_account_id"])
            decoded.chargePaymentMethodId = decoded.chargePaymentMethodId
                ?? data.string(keys: ["chargePaymentMethodId", "paymentMethodId", "charge_payment_method_id", "payment_method_id"])
            decoded.stripePaymentMethodId = decoded.stripePaymentMethodId
                ?? data.string(keys: ["stripePaymentMethodId", "stripe_payment_method_id"])
            decoded.chargeSourceId = decoded.chargeSourceId
                ?? data.string(keys: ["chargeSourceId", "chargeSourceID", "sourceId", "charge_source_id", "source_id"])
            decoded.chargeSourceStatus = decoded.chargeSourceStatus
                ?? data.string(keys: ["chargeSourceStatus", "sourceStatus", "charge_source_status", "source_status"])
            decoded.achDebitEnabled = (decoded.achDebitEnabled == true) || data.bool(
                keys: ["achDebitEnabled", "achEnabled", "isAchEnabled", "ach_debit_enabled", "ach_enabled", "is_ach_enabled"],
                fallback: false
            )
            decoded.achCreditEnabled = (decoded.achCreditEnabled == true) || data.bool(
                keys: ["achCreditEnabled", "achPayoutEnabled", "isAchPayoutEnabled", "ach_credit_enabled", "ach_payout_enabled", "is_ach_payout_enabled"],
                fallback: false
            )
            decoded.requiresRelinkForCharges = (decoded.requiresRelinkForCharges == true) || data.bool(
                keys: ["requiresRelinkForCharges", "requiresRelink", "needsRelink", "requires_relink_for_charges", "requires_relink", "needs_relink"],
                fallback: false
            )
            decoded.phoneOwnershipVerified = (decoded.phoneOwnershipVerified == true) || data.bool(
                keys: ["phoneOwnershipVerified", "isPhoneVerified", "ownershipVerified", "phone_ownership_verified", "is_phone_verified", "ownership_verified"],
                fallback: false
            )
            return decoded
        }

        let data = doc.data()
        return PaymentMethodRecord(
            id: doc.documentID,
            type: data.string(keys: ["type", "methodType", "method_type"]),
            label: data.string(keys: ["label"]),
            isDefault: data.bool(keys: ["isDefault"], fallback: false),
            brand: data.string(keys: ["brand", "network", "provider"]),
            last4: data.string(keys: ["last4", "accountLast4", "maskedLast4", "masked_last4"])
                ?? extractLast4(from: data.string(keys: ["cardNumber", "card_number", "accountNumber", "account_number"])),
            holderName: data.string(keys: ["holderName", "accountHolderName", "name"]),
            cardHolderName: data.string(keys: ["cardHolderName", "holderName"]),
            cardNumber: data.string(keys: ["cardNumber"]),
            expiryDate: data.string(keys: ["expiryDate"]),
            status: data.string(keys: ["status", "methodStatus", "method_status"]),
            accountHolderName: data.string(keys: ["accountHolderName"]),
            bankName: data.string(keys: ["bankName", "bank", "institutionName"]),
            accountNumber: data.string(keys: ["accountNumber"]),
            routingNumber: data.string(keys: ["routingNumber"]),
            network: data.string(keys: ["network", "provider"]),
            country: data.string(keys: ["country", "countryCode"]),
            dialCode: data.string(keys: ["dialCode"]),
            currency: data.string(keys: ["currency"]),
            registeredName: data.string(keys: ["registeredName"]),
            phoneNumber: data.string(keys: ["phoneNumber", "phone", "mobileNumber", "phone_number", "mobile_number"]),
            verificationStatus: data.string(keys: ["verificationStatus", "verification_status", "phoneVerificationStatus", "phone_verification_status"]),
            verificationMethod: data.string(keys: ["verificationMethod"]),
            lastVerificationError: data.string(keys: ["lastVerificationError"]),
            externalAccountId: data.string(keys: ["externalAccountId", "stripeExternalAccountId", "external_account_id", "stripe_external_account_id"]),
            chargePaymentMethodId: data.string(keys: ["chargePaymentMethodId", "paymentMethodId", "charge_payment_method_id", "payment_method_id"]),
            stripePaymentMethodId: data.string(keys: ["stripePaymentMethodId", "stripe_payment_method_id"]),
            chargeSourceId: data.string(keys: ["chargeSourceId", "chargeSourceID", "sourceId", "charge_source_id", "source_id"]),
            chargeCustomerId: data.string(keys: ["chargeCustomerId"]),
            chargeSourceStatus: data.string(keys: ["chargeSourceStatus", "sourceStatus", "charge_source_status", "source_status"]),
            achDebitEnabled: data.bool(keys: ["achDebitEnabled", "achEnabled", "isAchEnabled", "ach_debit_enabled", "ach_enabled", "is_ach_enabled"], fallback: false),
            achCreditEnabled: data.bool(keys: ["achCreditEnabled", "achPayoutEnabled", "isAchPayoutEnabled", "ach_credit_enabled", "ach_payout_enabled", "is_ach_payout_enabled"], fallback: false),
            requiresRelinkForCharges: data.bool(keys: ["requiresRelinkForCharges", "requiresRelink", "needsRelink", "requires_relink_for_charges", "requires_relink", "needs_relink"], fallback: false),
            phoneOwnershipVerified: data.bool(keys: ["phoneOwnershipVerified", "isPhoneVerified", "ownershipVerified", "phone_ownership_verified", "is_phone_verified", "ownership_verified"], fallback: false)
        )
    }

    private func parseDirectoryUser(_ doc: QueryDocumentSnapshot) -> DirectoryUserRecord? {
        let data = doc.data()
        let uid = data.string(keys: ["uid", "userId"]) ?? doc.documentID
        let name = data.string(keys: ["name", "username", "displayName"]) ?? "User"
        let email = data.string(keys: ["email"]) ?? ""

        let username = data.string(keys: ["username", "name"]) ?? name
        let phone = data.string(keys: ["phoneNumber", "phone", "mobileNumber"]) ?? ""
        if email.isEmpty && phone.isEmpty && name == "User" {
            return nil
        }
        let profileImage = data.string(keys: ["profileImageUrl", "profilePicUrl", "photoUrl"])
        let country = data.string(keys: ["country"])
        let wallet = data["wallet"] as? [String: Any]
        let walletCurrency = wallet?.string(keys: ["currency"]) ?? data.string(keys: ["walletCurrency"])

        return DirectoryUserRecord(
            id: doc.documentID,
            uid: uid,
            name: name,
            email: email,
            username: username,
            phoneNumber: phone,
            profileImageUrl: profileImage,
            country: country,
            walletCurrency: walletCurrency
        )
    }

    private func extractLast4(from maskedValue: String?) -> String? {
        guard let maskedValue else { return nil }
        let digits = maskedValue.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        return String(digits.suffix(4))
    }

    private func searchScore(for user: DirectoryUserRecord, query: String) -> Int {
        var score = 0
        let name = user.name.lowercased()
        let email = user.email.lowercased()
        let phone = user.phoneNumber.lowercased()

        if name.hasPrefix(query) { score += 6 }
        else if name.contains(query) { score += 4 }

        if email.hasPrefix(query) { score += 5 }
        else if email.contains(query) { score += 3 }

        if phone.hasPrefix(query) { score += 5 }
        else if phone.contains(query) { score += 3 }

        return score
    }

    private func resolveNextAgentCashoutDate(lastCashout: Date?) -> Date? {
        guard let lastCashout else { return nil }
        return Date(timeIntervalSince1970: (lastCashout.timeIntervalSince1970 * 1000.0 + twoWeeksMs) / 1000.0)
    }

    private func canCashOutAgentEarnings(balance: Double, lastCashout: Date?) -> Bool {
        guard balance > 0 else { return false }
        guard let lastCashout else { return true }
        return Date().timeIntervalSince1970 * 1000.0 >= (lastCashout.timeIntervalSince1970 * 1000.0 + twoWeeksMs)
    }

    private func buildBeneficiaryPayload(from beneficiary: BeneficiaryRecord) throws -> [String: Any] {
        guard let name = beneficiary.name?.trimmedNonEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary name is missing.")
        }
        guard let country = beneficiary.country?.trimmedNonEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary country is missing.")
        }
        guard let phone = beneficiary.phone?.trimmedNonEmpty ?? beneficiary.accountLast4?.trimmedNonEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary account number or phone is missing.")
        }

        var payload: [String: Any] = [
            "name": name,
            "country": country,
            "accountNumber": phone,
            "mobileNumber": phone
        ]
        if let id = beneficiary.id?.trimmedNonEmpty { payload["id"] = id }
        if let network = beneficiary.network?.trimmedNonEmpty { payload["network"] = network }
        return payload
    }

    private func payoutDestinationType(for method: PaymentMethodRecord) -> String? {
        let normalizedType = (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedBrand = (method.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalizedType.contains("CARD") || normalizedBrand.contains("VISA") || normalizedBrand.contains("MASTERCARD") || normalizedBrand.contains("AMEX") {
            return "CARD"
        }
        if normalizedType.contains("BANK") || normalizedType.contains("ACCOUNT") {
            return "BANK"
        }
        return nil
    }

    private func canonicalFundingSourceType(_ rawValue: String) -> String {
        let normalized = rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch normalized {
        case "WALLET":
            return "WALLET"
        case "MOBILEMONEY", "MOBILE_MONEY", "MOMO":
            return "MOBILE_MONEY"
        case "CARD", "CREDIT_CARD", "DEBIT_CARD":
            return "CARD"
        case "BANK", "BANK_ACCOUNT", "ACH":
            return "BANK"
        case "EXTERNAL_CARD":
            return "EXTERNAL_CARD"
        case "EXTERNAL_MOBILE_MONEY", "EXTERNAL_MOBILEMONEY":
            return "EXTERNAL_MOBILE_MONEY"
        case "EXTERNAL_BANK", "EXTERNAL_BANK_ACCOUNT":
            return "EXTERNAL_BANK"
        default:
            return normalized.isEmpty ? "WALLET" : normalized
        }
    }

    private struct TransferFundingResolution {
        let transferFundingSourceType: String
        let fundingPaymentMethodId: String?
    }

    private struct BeneficiaryFundingResolution {
        let transferFundingSourceType: String
        let fundingPaymentMethodId: String?
    }

    private struct BeneficiaryTransferContractCandidate {
        let fundingSourceType: String
        let destinationType: String
    }

    private func resolveTransferFunding(
        requestedFundingSourceRaw: String,
        fundingPaymentMethod: PaymentMethodRecord?
    ) throws -> TransferFundingResolution {
        let requested = canonicalFundingSourceType(requestedFundingSourceRaw)

        switch requested {
        case "WALLET":
            return TransferFundingResolution(
                transferFundingSourceType: "WALLET",
                fundingPaymentMethodId: nil
            )
        case "CARD", "EXTERNAL_CARD":
            guard let fundingPaymentMethod else {
                throw WalletTransferError.transferFailed(reason: "Select a funding card.")
            }
            guard isCardFundingMethod(fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(reason: "Selected funding method is not a card.")
            }
            guard let fundingId = fundingPaymentMethodIdentifier(for: fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(reason: "Funding card identifier is missing. Re-link card in Payment Methods.")
            }
            return TransferFundingResolution(
                transferFundingSourceType: "EXTERNAL_CARD",
                fundingPaymentMethodId: fundingId
            )
        case "MOBILE_MONEY", "EXTERNAL_MOBILE_MONEY":
            guard let fundingPaymentMethod else {
                throw WalletTransferError.transferFailed(reason: "Select a verified mobile money funding source.")
            }
            guard isMobileMoneyFundingMethod(fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(reason: "Selected funding method is not mobile money.")
            }
            guard isVerifiedMobileMoneyFundingMethod(fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(
                    reason: "This mobile money account is not verified yet. Complete verification/deposit before using it."
                )
            }
            guard let fundingId = fundingPaymentMethod.id?.trimmedNonEmpty
                    ?? fundingPaymentMethodIdentifier(for: fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(reason: "Funding mobile money identifier is missing. Re-link in Payment Methods.")
            }
            return TransferFundingResolution(
                transferFundingSourceType: "EXTERNAL_MOBILE_MONEY",
                fundingPaymentMethodId: fundingId
            )
        case "BANK", "EXTERNAL_BANK":
            guard let fundingPaymentMethod else {
                throw WalletTransferError.transferFailed(reason: "Select an ACH-enabled bank funding source.")
            }
            guard isBankFundingMethod(fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(reason: "Selected funding method is not a bank account.")
            }
            guard isAchReadyBankFundingMethod(fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(
                    reason: "This bank account is not ACH-enabled for funding. Re-link in Payment Methods."
                )
            }
            guard let fundingId = fundingPaymentMethod.id?.trimmedNonEmpty
                    ?? fundingPaymentMethodIdentifier(for: fundingPaymentMethod) else {
                throw WalletTransferError.transferFailed(reason: "Funding bank identifier is missing. Re-link in Payment Methods.")
            }
            return TransferFundingResolution(
                transferFundingSourceType: "EXTERNAL_BANK",
                fundingPaymentMethodId: fundingId
            )
        default:
            throw WalletTransferError.transferFailed(reason: "Unsupported funding source selected.")
        }
    }

    private func resolveBeneficiaryFunding(
        requestedFundingSourceRaw: String,
        fundingPaymentMethod: PaymentMethodRecord?
    ) throws -> BeneficiaryFundingResolution {
        let resolved = try resolveTransferFunding(
            requestedFundingSourceRaw: requestedFundingSourceRaw,
            fundingPaymentMethod: fundingPaymentMethod
        )
        if resolved.transferFundingSourceType == "WALLET" {
            return BeneficiaryFundingResolution(
                transferFundingSourceType: "MOBILE_MONEY",
                fundingPaymentMethodId: nil
            )
        }
        return BeneficiaryFundingResolution(
            transferFundingSourceType: resolved.transferFundingSourceType,
            fundingPaymentMethodId: resolved.fundingPaymentMethodId
        )
    }

    private func transferFundingSourceCandidates(for sourceType: String) -> [String] {
        switch sourceType {
        case "EXTERNAL_CARD":
            return ["EXTERNAL_CARD", "CARD"]
        case "EXTERNAL_MOBILE_MONEY":
            return ["EXTERNAL_MOBILE_MONEY", "MOBILE_MONEY"]
        case "EXTERNAL_BANK":
            return ["EXTERNAL_BANK", "BANK"]
        default:
            return [sourceType]
        }
    }

    private func shouldRetryTransferContract(error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        if message == "internal" || message == "internal error" {
            return true
        }
        if message.contains("internal") {
            return true
        }
        if message.contains("invalid argument")
            || message.contains("invalid funding source")
            || message.contains("unsupported funding source") {
            return true
        }
        return false
    }

    private func beneficiaryTransferContractCandidates(
        for resolvedFunding: BeneficiaryFundingResolution
    ) -> [BeneficiaryTransferContractCandidate] {
        // Android parity: wallet-funded beneficiary transfers use
        // fundingSourceType=MOBILE_MONEY with destinationType=WALLET.
        if resolvedFunding.transferFundingSourceType == "MOBILE_MONEY",
           resolvedFunding.fundingPaymentMethodId == nil {
            return [
                BeneficiaryTransferContractCandidate(
                    fundingSourceType: "MOBILE_MONEY",
                    destinationType: "WALLET"
                )
            ]
        }

        // External beneficiary funding keeps destinationType WALLET.
        var candidates: [BeneficiaryTransferContractCandidate] = [
            BeneficiaryTransferContractCandidate(
                fundingSourceType: resolvedFunding.transferFundingSourceType,
                destinationType: "WALLET"
            )
        ]

        return candidates
    }

    private func shouldRetryBeneficiaryTransfer(error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        if message == "internal" || message == "internal error" {
            return true
        }
        if message.contains("internal") {
            return true
        }
        if message.contains("beneficiary verification does not match current transfer details") {
            return true
        }
        if message.contains("invalid argument") {
            return true
        }
        return false
    }

    private func fundingPaymentMethodIdentifier(for method: PaymentMethodRecord) -> String? {
        method.id?.trimmedNonEmpty
            ?? method.externalAccountId?.trimmedNonEmpty
            ?? method.chargePaymentMethodId?.trimmedNonEmpty
            ?? method.stripePaymentMethodId?.trimmedNonEmpty
            ?? method.chargeSourceId?.trimmedNonEmpty
    }

    private func isCardFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        let type = (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let brand = (method.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return type.contains("CARD")
            || brand.contains("VISA")
            || brand.contains("MASTERCARD")
            || brand.contains("AMEX")
    }

    private func isBankFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        let type = (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return type.contains("BANK") || type.contains("ACCOUNT")
    }

    private func isMobileMoneyFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        let type = (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if type.contains("MOBILE") || type.contains("MOMO") {
            return true
        }
        let hasPhone = method.phoneNumber?.trimmedNonEmpty != nil
        let hasNetwork = method.network?.trimmedNonEmpty != nil || method.brand?.trimmedNonEmpty != nil
        return hasPhone && hasNetwork && !isCardFundingMethod(method) && !isBankFundingMethod(method)
    }

    private func isAchReadyBankFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        if method.achDebitEnabled == true {
            return true
        }
        if method.chargeSourceId?.trimmedNonEmpty != nil {
            return true
        }
        if method.externalAccountId?.trimmedNonEmpty != nil {
            let sourceStatus = (method.chargeSourceStatus ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if sourceStatus.isEmpty
                || sourceStatus.contains("VERIFIED")
                || sourceStatus.contains("ACTIVE")
                || sourceStatus.contains("READY")
                || sourceStatus.contains("ENABLED") {
                return true
            }
        }
        return false
    }

    private func normalizedVerificationStatus(_ method: PaymentMethodRecord) -> String {
        let status = (method.verificationStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if !status.isEmpty {
            return status
        }
        return method.phoneOwnershipVerified == true ? "VERIFIED" : "UNVERIFIED"
    }

    private func isVerifiedMobileMoneyFundingMethod(_ method: PaymentMethodRecord) -> Bool {
        guard method.phoneOwnershipVerified == true else { return false }
        let status = normalizedVerificationStatus(method)
        if status == "VERIFIED" {
            return true
        }
        return status.contains("ACTIVE")
            || status.contains("APPROVED")
            || status.contains("READY")
            || status.contains("COMPLETED")
    }
}

private extension Dictionary where Key == String, Value == Any {
    func string(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
        }
        return nil
    }

    func double(keys: [String]) -> Double? {
        for key in keys {
            if let number = self[key] as? NSNumber {
                return number.doubleValue
            }
            if let text = self[key] as? String {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
                if let value = Double(cleaned) {
                    return value
                }
            }
        }
        return nil
    }

    func bool(keys: [String], fallback: Bool = false) -> Bool {
        for key in keys {
            if let value = self[key] as? Bool {
                return value
            }
            if let number = self[key] as? NSNumber {
                return number.intValue != 0
            }
            if let text = self[key] as? String {
                let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["true", "yes", "1"].contains(normalized) {
                    return true
                }
                if ["false", "no", "0"].contains(normalized) {
                    return false
                }
            }
        }
        return fallback
    }

    func date(keys: [String]) -> Date? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp.dateValue()
            }
            if let date = self[key] as? Date {
                return date
            }
            if let number = self[key] as? NSNumber {
                let raw = number.doubleValue
                if raw > 1_000_000_000_000 {
                    return Date(timeIntervalSince1970: raw / 1000.0)
                }
                if raw > 0 {
                    return Date(timeIntervalSince1970: raw)
                }
            }
            if let text = self[key] as? String {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let raw = Double(cleaned) {
                    if raw > 1_000_000_000_000 {
                        return Date(timeIntervalSince1970: raw / 1000.0)
                    }
                    if raw > 0 {
                        return Date(timeIntervalSince1970: raw)
                    }
                }
            }
        }
        return nil
    }
}

private extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum WalletTransferError: LocalizedError {
    case invalidRecipient
    case invalidBeneficiary(reason: String)
    case verificationFailed(reason: String)
    case invalidPaymentMethod
    case unsupportedPayoutMethod
    case transferFailed(reason: String)

    var errorDescription: String? {
        switch self {
        case .invalidRecipient:
            return "Recipient is required."
        case .invalidBeneficiary(let reason):
            return reason
        case .verificationFailed(let reason):
            return reason
        case .invalidPaymentMethod:
            return "Payment method is missing."
        case .unsupportedPayoutMethod:
            return "Selected method is not a bank account or card."
        case .transferFailed(let reason):
            return reason
        }
    }
}
