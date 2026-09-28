import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

struct WalletTransferSubmissionResult {
    let success: Bool
    let message: String
    let payoutRequestId: String?
}

final class GlobalWalletRepository {
    private enum TransferSubmissionProvider {
        case generic
        case afriexMobileMoney
    }

    private let db = Firestore.firestore()

    private func assertCurrentUser(uid: String) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }
        let authed = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authed.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Please log in again.")
        }
        guard authed == cleanUid else {
            throw WalletTransferError.transferFailed(reason: "Session mismatch. Please sign in again.")
        }
    }

    private struct BeneficiaryAmlVerification {
        let provider: String?
        let enabled: Bool?
        let screened: Bool?
        let blocked: Bool?
        let status: String?
        let reasonCode: String?
        let reasonMessage: String?
        let matchCount: Int?
        let topMatchName: String?
        let rawStatus: String?
    }

    private struct BeneficiaryVerificationResult {
        let verificationId: String?
        let canProceed: Bool
        let status: String?
        let matchLevel: String?
        let reasonCode: String?
        let reasonMessage: String?
        let provider: String?
        let aml: BeneficiaryAmlVerification?
    }

    func fetchSummary(uid: String) async throws -> WalletSummary {
        try assertCurrentUser(uid: uid)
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
        try assertCurrentUser(uid: uid)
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
        try assertCurrentUser(uid: uid)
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
        try assertCurrentUser(uid: uid)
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

        try assertCurrentUser(uid: cleanUid)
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
        try assertCurrentUser(uid: cleanUid)

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document(cleanBeneficiaryId)
            .delete()
    }

    func fetchPaymentMethods(uid: String, limit: Int = 60) async throws -> [PaymentMethodRecord] {
        try assertCurrentUser(uid: uid)
        return try await fetchPaymentMethodsForUserDocument(uid: uid, limit: limit)
    }

    private func fetchPaymentMethodsForUserDocument(uid: String, limit: Int = 60) async throws -> [PaymentMethodRecord] {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return [] }

        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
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
        // Recipient payout routing is a read-only lookup; it should not be gated by current-user assertions.
        return try await fetchPaymentMethodsForUserDocument(uid: recipientId, limit: limit)
    }

    func fetchRecipientLocaleHint(recipientUserId: String) async throws -> (country: String?, phone: String?) {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else { return (nil, nil) }

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(recipientId)
            .getDocument()
        let data = snapshot.data() ?? [:]

        let rawCountry = data.string(keys: ["country", "countryName", "countryCode"])
        let phone = data.string(keys: ["phoneNumber", "phone", "mobileNumber"])

        let country: String?
        if let rawCountry {
            let cleaned = rawCountry.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.count <= 3,
               let localized = Locale.current.localizedString(forRegionCode: cleaned.uppercased()) {
                country = localized
            } else {
                country = cleaned
            }
        } else {
            country = nil
        }

        return (country, phone)
    }

    func authorizeAgent() async throws -> String {
        let map = try await FunctionsService.shared.callMap(function: .payForAgentRole)
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? map.string(keys: ["message"]) ?? "Success! You are now an agent."
    }

    func completeAgentCashOut(secretCode: String) async throws -> String {
        let cleanCode = secretCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Secret code is required.")
        }
        let map = try await FunctionsService.shared.callMap(
            function: .processAgentPayout,
            data: ["secretCode": cleanCode],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Operation finished."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return message
    }

    func processAgentCashIn(
        recipientUserId: String,
        amount: Double,
        currency: String
    ) async throws -> String {
        let cleanRecipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRecipientId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Select the user receiving the cash-in.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .processAgentCashIn,
            data: [
                "recipientId": cleanRecipientId,
                "amount": amount,
                "currency": currency.uppercased()
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Agent cash-in completed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return message
    }

    func cashOutAgentEarnings() async throws -> String {
        let map = try await FunctionsService.shared.callMap(
            function: .cashOutAgentEarnings,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? map.string(keys: ["message"]) ?? "Earnings cash-out completed."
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

        let map = try await FunctionsService.shared.callMap(
            function: .createAgentPayoutCode,
            data: [
                "amount": amount,
                "currency": currency.uppercased()
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Agent cash-out code created."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }

        guard let code = data.string(keys: ["secretCode", "code"]), !code.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Code generation succeeded but no secret code was returned.")
        }

        let expiresAtMs = data.double(keys: ["expiresAtMs"])
        let expiresAt = expiresAtMs.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(timeIntervalSinceNow: 15 * 60)
        let returnedFee = AgentCashOutFeeRecord(
            rate: data.double(keys: ["feeRate"]) ?? fee.rate,
            fee: data.double(keys: ["fee"]) ?? fee.fee,
            totalDebit: data.double(keys: ["totalDebit", "walletDebitedAmount"]) ?? fee.totalDebit
        )
        return AgentWithdrawalCodeRecord(code: code, expiresAt: expiresAt, fee: returnedFee)
    }

    /// Option A: amount is always the USD ledger credit; local collection amount is computed server-side from FX.
    func depositWithMobileMoney(
        uid: String,
        amount: Double,
        phone: String,
        network: String,
        country: String,
        dialCode: String,
        localCurrency: String,
        paymentMethodId: String?,
        localAmount: Double? = nil
    ) async throws -> String {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        try assertCurrentUser(uid: cleanUid)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDialCode = dialCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMethodId = paymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !cleanUid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Mobile money phone is required.")
        }
        guard !cleanNetwork.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Mobile money network is required.")
        }
        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Mobile money country is required.")
        }
        guard !cleanMethodId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Select a saved mobile money method.")
        }

        let cleanLocalCurrency = localCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        var requestData: [String: Any] = [
            "senderId": cleanUid,
            "amount": amount,
            "currency": "USD",
            "phone": cleanPhone,
            "network": cleanNetwork,
            "country": cleanCountry,
            "dialCode": cleanDialCode,
            "localCurrency": cleanLocalCurrency.isEmpty ? "USD" : cleanLocalCurrency,
            "paymentMethodId": cleanMethodId,
            "type": "CASH_IN",
            "status": "PENDING",
            "source": "MOBILE_MONEY_CASH_IN_CLIENT",
            "timestamp": FieldValue.serverTimestamp(),
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let localAmount, localAmount > 0 {
            requestData["localAmount"] = localAmount
        }

        _ = try await db.collection(FirestoreCollection.payoutRequests.rawValue).addDocument(data: requestData)
        return "Deposit request sent. Approve on your phone. After confirmation, your wallet is credited \(String(format: "%.2f", amount)) USD."
    }

    /// Option A: amount is always debited in USD; local payout is computed server-side from FX.
    func withdrawToMobileMoney(
        uid: String,
        amount: Double,
        phone: String,
        network: String,
        country: String,
        dialCode: String,
        localCurrency: String,
        paymentMethodId: String?,
        localAmount: Double?
    ) async throws -> String {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        try assertCurrentUser(uid: cleanUid)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDialCode = dialCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMethodId = paymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !cleanUid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Mobile money phone is required.")
        }
        guard !cleanNetwork.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Mobile money network is required.")
        }
        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Mobile money country is required.")
        }
        guard !cleanMethodId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Select a saved mobile money method.")
        }

        var payload: [String: Any] = [
            "paymentMethodId": cleanMethodId,
            "amount": amount,
            "currency": "USD",
            "phoneNumber": cleanPhone,
            "network": cleanNetwork,
            "country": cleanCountry,
            "dialCode": cleanDialCode,
            "localCurrency": localCurrency
        ]
        if let localAmount, localAmount > 0 {
            payload["localAmount"] = localAmount
        }
        let map = try await FunctionsService.shared.callMap(
            function: .requestMobileMoneyCashOut,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Mobile money cash-out initiated."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return message
    }

    func depositFromExternalSource(
        uid: String,
        amount: Double,
        paymentMethodId: String,
        walletCurrency: String
    ) async throws -> String {
        try assertCurrentUser(uid: uid)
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
        // Android `canFundWithBank`: verified ACH source only (matches `TransactViewModel.isAchReadyBankFundingMethod`).
        let chargeSourceStatus = (methodData.string(keys: ["chargeSourceStatus"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let chargeSourceId = methodData.string(keys: ["chargeSourceId"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isAchEnabledBank = methodType == "BANK"
            && !chargeSourceId.isEmpty
            && chargeSourceStatus == "verified"

        if !isCard && !isAchEnabledBank {
            throw WalletTransferError.transferFailed(
                reason: "This funding source is not enabled for deposits. Use a linked card or ACH-enabled bank account."
            )
        }
        // Android `isChargeReadyCard` / Firebase `onDepositRequestCreated` for CARD.
        if isCard {
            let chargePm = methodData.string(keys: ["chargePaymentMethodId", "stripePaymentMethodId"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if chargePm.isEmpty {
                throw WalletTransferError.transferFailed(
                    reason: "This card needs to be re-linked before it can be used for deposits. Open Payment Methods and re-add it."
                )
            }
            if methodData.bool(keys: ["requiresRelinkForCharges"], fallback: false) {
                throw WalletTransferError.transferFailed(
                    reason: "This card needs to be re-linked before it can be used for deposits. Open Payment Methods and re-add it."
                )
            }
        }
        if isAchEnabledBank && !walletCurrency.uppercased().elementsEqual("USD") {
            throw WalletTransferError.transferFailed(
                reason: "Linked bank uses US ACH, which settles in USD. Switch your wallet to USD for a bank deposit, or use a card—card deposits use your wallet currency (\(walletCurrency.uppercased()))."
            )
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
            return "Deposit queued for processing. Your wallet balance increases after the card payment succeeds (usually within a short time)."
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
        note: String
    ) async throws -> WalletTransferSubmissionResult {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else {
            throw WalletTransferError.invalidRecipient
        }

        var payload: [String: Any] = [
            "recipientId": recipientId,
            "amount": amount,
            "fundingSourceType": "WALLET",
            "destinationType": "WALLET"
        ]
        if let transferNote = note.trimmedNonEmpty {
            payload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.uppercased()
        }
        return try await submitTransfer(payload: payload, defaultMessage: "Transfer completed.")
    }

    func sendToBeneficiary(
        beneficiary: BeneficiaryRecord,
        amount: Double,
        currency: String,
        note: String,
        fundingSourceType: String = "MOBILE_MONEY",
        fundingPaymentMethodId: String? = nil
    ) async throws -> WalletTransferSubmissionResult {
        let beneficiaryPayload = try buildBeneficiaryPayload(from: beneficiary)
        let verificationMap = try await FunctionsService.shared.callMap(
            function: .createBeneficiaryVerification,
            data: [
                "recipientBeneficiary": beneficiaryPayload,
                "amount": amount
            ]
        )
        let verification = parseBeneficiaryVerificationResult(from: verificationMap)
        if !verification.canProceed {
            let reason = firstNonEmpty([
                verification.reasonMessage,
                verification.reasonCode,
                verification.aml?.reasonMessage,
                verification.aml?.reasonCode,
                verification.aml?.status,
                verification.status
            ]) ?? "Transfer blocked by compliance screening."
            if isLikelyAfriexProviderBlock(message: reason) {
                throw WalletTransferError.afriexPayoutsBlocked(
                    reason: reason,
                    beneficiaryVerificationId: verification.verificationId?.trimmedNonEmpty
                )
            }
            throw WalletTransferError.verificationFailed(reason: reason)
        }
        guard let verificationId = verification.verificationId?.trimmedNonEmpty else {
            throw WalletTransferError.verificationFailed(reason: "Verification ID was not returned.")
        }

        var payload: [String: Any] = [
            "recipientBeneficiary": beneficiaryPayload,
            "beneficiaryVerificationId": verificationId,
            "amount": amount,
            "fundingSourceType": fundingSourceType
        ]
        if let fundingPaymentMethodId, !fundingPaymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["fundingSourceId"] = fundingPaymentMethodId
            payload["fundingPaymentMethodId"] = fundingPaymentMethodId
        }
        if let transferNote = note.trimmedNonEmpty {
            payload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.uppercased()
        }
        return try await submitTransfer(
            payload: payload,
            defaultMessage: "Transfer submitted.",
            requiresPayoutRequestId: true,
            provider: .afriexMobileMoney
        )
    }

    func sendToPaymentMethod(
        senderUserId: String,
        paymentMethod: PaymentMethodRecord,
        amount: Double,
        currency: String,
        note: String
    ) async throws -> WalletTransferSubmissionResult {
        try assertCurrentUser(uid: senderUserId)
        return try await sendToRecipientPayout(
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
        note: String
    ) async throws -> WalletTransferSubmissionResult {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else {
            throw WalletTransferError.invalidRecipient
        }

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

        if resolvedDestinationType != "WALLET" && (externalAccountId?.isEmpty ?? true) {
            let reason = resolvedDestinationType == "CARD" ?
                "This card is not configured for wallet withdrawals yet." :
                "This payout method is not fully configured for withdrawals yet."
            throw WalletTransferError.transferFailed(reason: reason)
        }

        var payload: [String: Any] = [
            "recipientId": recipientId,
            "recipientPaymentMethodId": recipientMethodIdentifier,
            "amount": amount,
            "fundingSourceType": "WALLET",
            "destinationType": resolvedDestinationType
        ]
        if let externalAccountId, !externalAccountId.isEmpty {
            payload["recipientExternalAccountId"] = externalAccountId
        }
        if let transferNote = note.trimmedNonEmpty {
            payload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.uppercased()
        }
        return try await submitTransfer(payload: payload, defaultMessage: "Payout submitted.")
    }

    private func submitTransfer(
        payload: [String: Any],
        defaultMessage: String,
        requiresPayoutRequestId: Bool = false,
        provider: TransferSubmissionProvider = .generic
    ) async throws -> WalletTransferSubmissionResult {
        do {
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

            let payoutRequestId = data.string(keys: ["payoutRequestId"]) ?? map.string(keys: ["payoutRequestId"])
            if requiresPayoutRequestId, payoutRequestId == nil {
                throw WalletTransferError.transferFailed(
                    reason: "Transfer could not be queued with the payout provider. Please try again or contact support."
                )
            }

            let message = data.string(keys: ["message"]) ?? map.string(keys: ["message"]) ?? defaultMessage
            return WalletTransferSubmissionResult(
                success: true,
                message: message,
                payoutRequestId: payoutRequestId
            )
        } catch {
            let nsError = error as NSError
            if provider == .afriexMobileMoney,
               nsError.domain == FunctionsErrorDomain,
               FunctionsErrorCode(rawValue: nsError.code) == .failedPrecondition {
                let backendMessage = parseFunctionsBackendMessage(from: nsError)
                // Only treat as an Afriex corridor/provider block when the message actually indicates that.
                // If parsing fails (nil), surface the raw Functions error instead of a misleading "payouts not enabled" banner.
                if let backendMessage, isLikelyAfriexProviderBlock(message: backendMessage) {
                    throw WalletTransferError.afriexPayoutsBlocked(reason: backendMessage, beneficiaryVerificationId: nil)
                }
            }
            throw error
        }
    }

    private func parseFunctionsBackendMessage(from error: NSError) -> String? {
        func clean(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        if let details = error.userInfo["details"] as? [String: Any] {
            if let message = clean(details["message"] as? String) { return message }
            if let reason = clean(details["reasonMessage"] as? String) { return reason }
            if let rawError = clean(details["error"] as? String) { return rawError }
        }
        if let detailsString = error.userInfo["details"] as? String,
           let data = detailsString.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = clean(json["message"] as? String) { return message }
            if let reason = clean(json["reasonMessage"] as? String) { return reason }
            if let err = clean(json["error"] as? String) { return err }
        }
        if let detailsText = clean(error.userInfo["details"] as? String) {
            return detailsText
        }
        if let topMessage = clean(error.userInfo["message"] as? String) {
            return topMessage
        }
        if let failureReason = clean(error.userInfo[NSLocalizedFailureReasonErrorKey] as? String) {
            return failureReason
        }
        if let localizedDescription = clean(error.userInfo[NSLocalizedDescriptionKey] as? String) {
            return localizedDescription
        }
        return clean(error.localizedDescription)
    }

    private func isLikelyAfriexProviderBlock(message: String?) -> Bool {
        let normalized = (message ?? "").lowercased()
        if normalized.contains("afriex") { return true }
        if normalized.contains("active-conf") { return true }
        if normalized.contains("provider") && normalized.contains("payout") { return true }
        if normalized.contains("payout") && normalized.contains("not enabled") { return true }
        if normalized.contains("payout") && normalized.contains("not supported") { return true }
        if normalized.contains("country") && normalized.contains("not supported") { return true }
        if normalized.contains("corridor") && (normalized.contains("not enabled") || normalized.contains("not supported")) {
            return true
        }
        return false
    }

    private func parseBeneficiaryVerificationResult(from map: [String: Any]) -> BeneficiaryVerificationResult {
        let data = (map["data"] as? [String: Any]) ?? map
        let amlData = data.dictionary(keys: ["aml"])
        let aml: BeneficiaryAmlVerification? = amlData.map { amlPayload in
            BeneficiaryAmlVerification(
                provider: amlPayload.string(keys: ["provider"]),
                enabled: amlPayload.optionalBool(keys: ["enabled"]),
                screened: amlPayload.optionalBool(keys: ["screened"]),
                blocked: amlPayload.optionalBool(keys: ["blocked"]),
                status: amlPayload.string(keys: ["status"]),
                reasonCode: amlPayload.string(keys: ["reasonCode"]),
                reasonMessage: amlPayload.string(keys: ["reasonMessage", "message"]),
                matchCount: amlPayload.int(keys: ["matchCount"]),
                topMatchName: amlPayload.string(keys: ["topMatchName"]),
                rawStatus: amlPayload.string(keys: ["rawStatus"])
            )
        }

        let status = data.string(keys: ["status"])
        let normalizedStatus = (status ?? "").uppercased()
        var canProceed = data.optionalBool(keys: ["canProceed", "verified"])
        if canProceed == nil, let amlBlocked = aml?.blocked {
            canProceed = !amlBlocked
        }
        if canProceed == nil, !normalizedStatus.isEmpty {
            canProceed = !["BLOCKED", "REJECTED", "DENIED", "FAILED"].contains(normalizedStatus)
        }

        return BeneficiaryVerificationResult(
            verificationId: data.string(keys: ["verificationId"]),
            canProceed: canProceed ?? true,
            status: status,
            matchLevel: data.string(keys: ["matchLevel"]),
            reasonCode: data.string(keys: ["reasonCode"]),
            reasonMessage: data.string(keys: ["reasonMessage", "message"]),
            provider: data.string(keys: ["provider"]),
            aml: aml
        )
    }

    private func firstNonEmpty(_ values: [String?]) -> String? {
        for value in values {
            if let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !cleaned.isEmpty {
                return cleaned
            }
        }
        return nil
    }

    private func parseTransaction(_ doc: QueryDocumentSnapshot) -> WalletTransactionRecord {
        let data = doc.data()
        let amount = data.double(keys: ["amount", "transactionAmount", "value", "netAmount"]) ?? 0
        let status = data.string(keys: ["status", "state"]) ?? "unknown"
        let type = data.string(keys: ["type", "transactionType", "source"]) ?? "transaction"
        let source = data.string(keys: ["source", "fundingSourceType", "destinationType"])
        let note = data.string(keys: ["description", "note", "memo", "message", "reason"])
        let title = data.string(keys: ["title", "label", "name"]) ?? type
        let createdAt = data.date(keys: ["timestamp", "createdAt", "lastUpdatedAt", "processedAt", "updatedAt"])

        return WalletTransactionRecord(
            id: doc.documentID,
            title: title,
            type: type,
            amount: amount,
            status: status,
            source: source,
            createdAt: createdAt,
            note: note,
            recipientUserId: data.string(keys: ["recipientId", "recipientUserId", "receiverId", "targetUserId", "toUserId"]),
            recipientName: data.string(keys: ["recipientName", "receiverName", "targetUserName", "toUserName", "counterpartyName"]),
            beneficiaryId: data.string(keys: ["beneficiaryId", "recipientBeneficiaryId"]),
            beneficiaryPhone: data.string(keys: ["beneficiaryPhone", "mobileNumber", "phone", "recipientPhone", "accountNumber"])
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
            return decoded
        }

        let data = doc.data()
        return PaymentMethodRecord(
            id: doc.documentID,
            type: data.string(keys: ["type", "methodType"]),
            label: data.string(keys: ["label"]),
            isDefault: data.bool(keys: ["isDefault"], fallback: false),
            brand: data.string(keys: ["brand", "network", "provider"]),
            last4: data.string(keys: ["last4", "accountLast4", "maskedLast4"]),
            holderName: data.string(keys: ["holderName", "accountHolderName", "name"]),
            cardHolderName: data.string(keys: ["cardHolderName", "holderName"]),
            cardNumber: data.string(keys: ["cardNumber"]),
            expiryDate: data.string(keys: ["expiryDate"]),
            status: data.string(keys: ["status"]),
            accountHolderName: data.string(keys: ["accountHolderName"]),
            bankName: data.string(keys: ["bankName", "bank", "institutionName"]),
            accountNumber: data.string(keys: ["accountNumber"]),
            routingNumber: data.string(keys: ["routingNumber"]),
            network: data.string(keys: ["network", "provider"]),
            country: data.string(keys: ["country", "countryCode"]),
            dialCode: data.string(keys: ["dialCode"]),
            currency: data.string(keys: ["currency"]),
            registeredName: data.string(keys: ["registeredName"]),
            phoneNumber: data.string(keys: ["phoneNumber", "phone", "mobileNumber"]),
            verificationStatus: data.string(keys: ["verificationStatus"]),
            verificationMethod: data.string(keys: ["verificationMethod"]),
            lastVerificationError: data.string(keys: ["lastVerificationError"]),
            externalAccountId: data.string(keys: ["externalAccountId", "stripeExternalAccountId"]),
            chargePaymentMethodId: data.string(keys: ["chargePaymentMethodId"]),
            stripePaymentMethodId: data.string(keys: ["stripePaymentMethodId"]),
            chargeSourceId: data.string(keys: ["chargeSourceId"]),
            chargeCustomerId: data.string(keys: ["chargeCustomerId"]),
            chargeSourceStatus: data.string(keys: ["chargeSourceStatus"]),
            achDebitEnabled: data.bool(keys: ["achDebitEnabled"], fallback: false),
            achCreditEnabled: data.bool(keys: ["achCreditEnabled"], fallback: false),
            requiresRelinkForCharges: data.bool(keys: ["requiresRelinkForCharges"], fallback: false),
            requiresPayoutSetup: data.bool(keys: ["requiresPayoutSetup"], fallback: false),
            phoneOwnershipVerified: data.bool(keys: ["phoneOwnershipVerified", "isPhoneVerified"], fallback: false)
        )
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

    func optionalBool(keys: [String]) -> Bool? {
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
        return nil
    }

    func int(keys: [String]) -> Int? {
        for key in keys {
            if let number = self[key] as? NSNumber {
                return number.intValue
            }
            if let text = self[key] as? String,
               let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return value
            }
        }
        return nil
    }

    func dictionary(keys: [String]) -> [String: Any]? {
        for key in keys {
            if let value = self[key] as? [String: Any] {
                return value
            }
        }
        return nil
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
    case afriexPayoutsBlocked(reason: String?, beneficiaryVerificationId: String?)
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
        case .afriexPayoutsBlocked(let reason, _):
            if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return reason
            }
            return "Afriex payout is not available for this corridor or configuration. Contact support with the transfer details."
        case .transferFailed(let reason):
            return reason
        }
    }

    var backendReason: String? {
        switch self {
        case .afriexPayoutsBlocked(let reason, _):
            return reason
        default:
            return nil
        }
    }
}
