import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

enum AgentAuthorizationFundingPreference: String {
    case stripeCard = "STRIPE_CARD"
    case afriexMobileMoney = "AFRIEX_MOBILE_MONEY"

    var buttonTitle: String {
        switch self {
        case .stripeCard:
            return "Pay by saved card"
        case .afriexMobileMoney:
            return "Pay by mobile money"
        }
    }
}

struct WalletTransferSubmissionResult {
    let success: Bool
    let message: String
    let payoutRequestId: String?
}

struct MobileMoneyRecipientVerification {
    let verificationId: String?
    let canProceed: Bool
    let accountRouteVerified: Bool?
    let reasonCode: String?
    let providerAccountName: String?
    let providerInstitutionName: String?
    let providerInstitutionCode: String?
    let matchLevel: String?
    let reasonMessage: String?

    var hasProviderAccountName: Bool {
        providerAccountName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Registration approved as a pending draft while Afriex resolve was down.
    /// Requires canProceed — a rejected resolve outage is a hard fail, not a saveable draft.
    var isPendingProviderRoute: Bool {
        guard canProceed else { return false }
        if accountRouteVerified == false { return true }
        let code = (reasonCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.contains("PENDING")
            || code.contains("RESOLVE_UNAVAILABLE")
            || code == "PENDING_CATALOG_ROUTE_PROVIDER_RESOLVE_UNAVAILABLE"
    }

    /// Hard outage / reject only. Never treat a saveable pending registration
    /// (`canProceed == true`) as "verification unavailable".
    var isTemporaryRouteCheckUnavailable: Bool {
        if canProceed { return false }
        let code = (reasonCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if code.contains("UNAVAILABLE")
            || code.contains("TEMPORARILY")
            || code.contains("PERMISSION")
            || code.contains("API_KEY")
            || code.contains("ACCESS") {
            return true
        }
        let message = (reasonMessage ?? "").lowercased()
        return message.contains("temporarily unavailable")
            || message.contains("try again shortly")
            || message.contains("not available")
    }
}

/// Result of an account-resolution check performed by the payout partner before
/// a bank recipient can be saved. This does not create a customer or move money.
struct BankRecipientVerification {
    let verificationId: String?
    let canProceed: Bool
    let providerAccountName: String?
    let providerInstitutionName: String?
    let providerInstitutionCode: String?
    let matchLevel: String?
    let reasonMessage: String?
}

final class GlobalWalletRepository {
    private enum TransferSubmissionProvider {
        case generic
        case afriexMobileMoney
    }

    private let db = Firestore.firestore()
    private let afriexLiveModeRepository = AfriexLiveModeRepository()

    private func sanitizePartnerFacingText(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let sanitized = trimmed
            .replacingOccurrences(of: "afriex", with: "payment partner", options: .caseInsensitive)
            .replacingOccurrences(of: "dahabshiil", with: "payment partner", options: .caseInsensitive)
            .replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return sanitized.isEmpty ? nil : sanitized
    }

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

    /// Blocks wallet cash-in / cash-out / balance funding while the app does not custody funds.
    private func assertStoredBalanceAllowed(operation: String) throws {
        guard WalletProductReleasePolicy.allowsStoredBalance else {
            throw WalletTransferError.transferFailed(
                reason: WalletProductReleasePolicy.walletFundingUnavailableMessage
            )
        }
        _ = operation
    }

    private func ensureBeneficiaryWriteReady() async throws {
        try await AppCheckPreflight.ensureTokenReady(forcingRefresh: true)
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
        let accountRouteVerified: Bool?
        let status: String?
        let matchLevel: String?
        let reasonCode: String?
        let reasonMessage: String?
        let provider: String?
        let providerAccountName: String?
        let providerInstitutionName: String?
        let providerInstitutionCode: String?
        let aml: BeneficiaryAmlVerification?
    }

    func fetchSummary(uid: String) async throws -> WalletSummary {
        try assertCurrentUser(uid: uid)
        async let userSnapTask = db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument()
        async let walletSnapTask = db.collection(FirestoreCollection.wallets.rawValue).document(uid).getDocument()
        let (userSnap, walletSnap) = try await (userSnapTask, walletSnapTask)
        let data = userSnap.data() ?? [:]
        let userWallet = data["wallet"] as? [String: Any] ?? [:]
        let walletMirror = walletSnap.data() ?? [:]
        let wallet = walletMirror.isEmpty ? userWallet : walletMirror

        let currency = wallet.string(keys: ["currency"])
            ?? data.string(keys: ["walletCurrency", "currency"])
            ?? "USD"
        let providerRaw = wallet.string(keys: ["provider", "walletProvider"])
            ?? userWallet.string(keys: ["provider", "walletProvider"])
            ?? data.string(keys: ["walletProvider", "defaultWalletProvider"])
            ?? WalletProviderKind.internalLedger.rawValue
        let provider = WalletProviderKind(rawValue: providerRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            ?? .internalLedger
        let providerCustomerId = wallet.string(keys: ["providerCustomerId"])
            ?? userWallet.string(keys: ["providerCustomerId"])
            ?? data.string(keys: ["providerCustomerId", "afriexCustomerId", "dahabshiilCustomerId"])
        let availableBalanceCents = wallet.int(keys: ["availableBalanceCents"])
            ?? userWallet.int(keys: ["availableBalanceCents"])
        let pendingDebitCents = wallet.int(keys: ["pendingDebitCents"])
            ?? userWallet.int(keys: ["pendingDebitCents"])
        let pendingCreditCents = wallet.int(keys: ["pendingCreditCents"])
            ?? userWallet.int(keys: ["pendingCreditCents"])
        let agentEarnings = data["agentEarnings"] as? [String: Any] ?? [:]
        let balance: Double
        if provider.isProviderHostedWallet {
            balance = Double(availableBalanceCents ?? 0) / 100.0
        } else {
            balance = wallet.double(keys: ["balance", "availableBalance", "currentBalance"])
                ?? userWallet.double(keys: ["balance", "availableBalance", "currentBalance"])
                ?? data.double(keys: ["walletBalance", "availableBalance", "balance"])
                ?? 0.0
        }
        let country = data.string(keys: ["country", "countryName", "countryCode"])
        return WalletSummary(
            balance: balance,
            currency: currency,
            country: country,
            provider: provider,
            providerCustomerId: providerCustomerId,
            availableBalanceCents: availableBalanceCents,
            pendingDebitCents: pendingDebitCents,
            pendingCreditCents: pendingCreditCents,
            agentEarningsBalance: agentEarnings.double(keys: ["balance"]) ?? 0.0,
            agentEarningsCurrency: agentEarnings.string(keys: ["currency"]) ?? currency,
            agentEarningsPendingAmount: agentEarnings.double(keys: ["pendingPayoutAmount"]),
            agentEarningsPendingStatus: agentEarnings.string(keys: ["pendingStatus", "lastPayoutStatus"]),
            agentEarningsLastCashoutAt: (agentEarnings["lastCashoutAt"] as? Timestamp)?.dateValue()
        )
    }

    func fetchHostedWalletProvisioningReadiness(uid: String) async throws -> HostedWalletProvisioningReadiness {
        try assertCurrentUser(uid: uid)
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument()
        let data = snapshot.data() ?? [:]

        let fullName = resolvedHostedWalletFullName(from: data)
        let email = data.string(keys: ["email"])
        let phoneNumber = data.string(keys: ["phoneVerifiedNumber", "phoneNumber"])
        // The verified number now lives in server-only user_private; the public flags still prove it exists.
        let hasServerVerifiedPhone = (data["phoneVerified"] as? Bool) == true
            || data["mobileMoneyPhoneOtpVerifiedAt"] is Timestamp
        let countryIso2 = resolvedHostedWalletCountryIso2(from: data)
        let country = resolvedHostedWalletCountry(from: data)
            ?? countryIso2.flatMap { CountryDirectory.localizedCountryName(forRegionCode: $0) }

        var missingFields: [String] = []
        if fullName?.trimmedNonEmpty == nil {
            missingFields.append("full name")
        }
        if email?.trimmedNonEmpty == nil {
            missingFields.append("email")
        }
        if phoneNumber?.trimmedNonEmpty == nil && !hasServerVerifiedPhone {
            missingFields.append("phone number")
        }
        if countryIso2?.trimmedNonEmpty == nil {
            missingFields.append("supported country")
        }

        return HostedWalletProvisioningReadiness(
            fullName: fullName?.trimmedNonEmpty,
            email: email?.trimmedNonEmpty,
            phoneNumber: phoneNumber?.trimmedNonEmpty,
            country: country?.trimmedNonEmpty,
            countryIso2: countryIso2?.trimmedNonEmpty,
            hasServerVerifiedPhone: hasServerVerifiedPhone,
            missingFields: missingFields
        )
    }

    func fetchSupportedRemittanceCountries() async throws -> [String] {
        let map = try await FunctionsService.shared.callMap(
            function: .getMobileMoneySupportedCountries,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let rawCountries = (data["supportedCountries"] as? [Any]) ?? []
        let countries = rawCountries.compactMap { value -> String? in
            guard let text = value as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let rawBankCountries = data["bankPayoutSupportedCountries"] as? [Any] {
            let bankCountries = rawBankCountries.compactMap { value -> String? in
                guard let text = value as? String else { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            _ = MobileMoneyCountryProfile.updateBankPayoutCountries(bankCountries)
        }
        if let rawInstitutionCountries = data["bankInstitutionListCountries"] as? [Any] {
            let institutionCountries = rawInstitutionCountries.compactMap { value -> String? in
                guard let text = value as? String else { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            _ = MobileMoneyCountryProfile.updateBankInstitutionListCountries(institutionCountries)
        }
        if let rawSwiftCountries = data["swiftPayoutSupportedCountries"] as? [Any] {
            let swiftCountries = rawSwiftCountries.compactMap { value -> String? in
                guard let text = value as? String else { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            _ = MobileMoneyCountryProfile.updateSwiftPayoutCountries(swiftCountries)
        }
        return MobileMoneyCountryProfile.updateLiveCorridorCountries(countries)
    }

    func fetchSupportedMobileMoneyDepositCountries() async throws -> [String] {
        let map = try await FunctionsService.shared.callMap(
            function: .getMobileMoneySupportedCountries,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let rawCountries = (data["mobileMoneyDepositSupportedCountries"] as? [Any]) ?? []
        let countries = rawCountries.compactMap { value -> String? in
            guard let text = value as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let rawComingSoonCountries = (data["mobileMoneyDepositComingSoonCountries"] as? [Any])
            ?? (data["mobileMoneyDepositPausedCountries"] as? [Any])
            ?? []
        let comingSoonCountries = rawComingSoonCountries.compactMap { value -> String? in
            guard let text = value as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        _ = MobileMoneyCountryProfile.updateMobileMoneyDepositComingSoonCountries(comingSoonCountries)
        return MobileMoneyCountryProfile.updateMobileMoneyDepositCountries(countries)
    }

    func initializeProviderHostedWallet(
        uid: String,
        provider: WalletProviderKind = .afriex,
        currency: String? = nil
    ) async throws -> WalletSummary {
        try assertCurrentUser(uid: uid)
        var payload: [String: Any] = ["provider": provider.rawValue]
        if let currency, !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }

        let map = try await FunctionsService.shared.callMap(
            function: .initializeProviderHostedWallet,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let resolvedProvider = WalletProviderKind(
            rawValue: (data.string(keys: ["provider"]) ?? provider.rawValue)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        ) ?? provider
        let availableBalanceCents = data.int(keys: ["availableBalanceCents"])
        let pendingDebitCents = data.int(keys: ["pendingDebitCents"])
        let pendingCreditCents = data.int(keys: ["pendingCreditCents"])
        let balance = data.double(keys: ["balance"])
            ?? Double(availableBalanceCents ?? 0) / 100.0
        return WalletSummary(
            balance: balance,
            currency: data.string(keys: ["currency"]) ?? currency ?? "USD",
            country: nil,
            provider: resolvedProvider,
            providerCustomerId: data.string(keys: ["providerCustomerId"]),
            availableBalanceCents: availableBalanceCents,
            pendingDebitCents: pendingDebitCents,
            pendingCreditCents: pendingCreditCents
        )
    }

    private func resolvedHostedWalletCountryIso2(from data: [String: Any]) -> String? {
        if let explicitIso2 = data.string(keys: ["countryCode", "countryIso2", "isoCountryCode"])?.trimmedNonEmpty {
            let uppercased = explicitIso2.uppercased()
            if Locale.isoRegionCodes.contains(uppercased) {
                return uppercased
            }
        }

        if let rawCountry = data.string(keys: ["country", "countryName"])?.trimmedNonEmpty {
            if let canonical = CountryDirectory.canonicalGlobalCountry(from: rawCountry),
               let regionCode = CountryDirectory.regionCode(forCountryName: canonical) {
                return regionCode.uppercased()
            }
            let uppercased = rawCountry.uppercased()
            if Locale.isoRegionCodes.contains(uppercased) {
                return uppercased
            }
        }

        return nil
    }

    private func resolvedHostedWalletCountry(from data: [String: Any]) -> String? {
        if let iso2 = resolvedHostedWalletCountryIso2(from: data),
           let localized = CountryDirectory.localizedCountryName(forRegionCode: iso2) {
            return localized
        }

        if let rawCountry = data.string(keys: ["country", "countryName"])?.trimmedNonEmpty,
           let canonical = CountryDirectory.canonicalGlobalCountry(from: rawCountry) {
            return canonical
        }

        return nil
    }

    private func resolvedHostedWalletFullName(from data: [String: Any]) -> String? {
        let candidates = [
            data.string(keys: ["name"]),
            data.string(keys: ["displayName"]),
            data.string(keys: ["fullName"]),
            data.string(keys: ["legalName"]),
            data.string(keys: ["username"])
        ]

        for candidate in candidates {
            guard let trimmed = candidate?.trimmedNonEmpty else { continue }
            if looksLikeHostedWalletEmail(trimmed) { continue }
            return trimmed
        }

        return nil
    }

    private func looksLikeHostedWalletEmail(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pattern = #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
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

        // Run history lookups concurrently so a slow secondary order field cannot
        // serialize Send Money refresh behind four round-trips.
        let queryResults = await withTaskGroup(
            of: (Result<[QueryDocumentSnapshot], Error>).self,
            returning: [(Result<[QueryDocumentSnapshot], Error>)].self
        ) { group in
            for query in queries {
                group.addTask {
                    do {
                        let snapshot = try await query.getDocuments()
                        return .success(snapshot.documents)
                    } catch {
                        return .failure(error)
                    }
                }
            }
            var collected: [(Result<[QueryDocumentSnapshot], Error>)] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        var docsByPath: [String: QueryDocumentSnapshot] = [:]
        var lastError: Error?
        for result in queryResults {
            switch result {
            case .success(let docs):
                for doc in docs {
                    docsByPath[doc.reference.path] = doc
                }
            case .failure(let error):
                lastError = error
            }
        }

        if docsByPath.isEmpty, let lastError {
            throw lastError
        }

        let storedTransactions = docsByPath.values.map(parseTransaction)
        // Android PendingTransferCollectionsListener: recover MM collections that
        // exist on payout_requests before (or without) a users/.../transactions row.
        // Bound the wait so a missing index / slow rules path cannot stall Send Money.
        let pendingCollections = await fetchPendingTransferCollectionsWithTimeout(uid: uid, limit: 100)
        let ordered = (storedTransactions + pendingCollections).sorted {
            let l = $0.createdAt ?? .distantPast
            let r = $1.createdAt ?? .distantPast
            return l > r
        }

        let coalesced = consolidateTransferActivity(ordered)
        return Array(coalesced.prefix(limit))
    }

    private func fetchPendingTransferCollectionsWithTimeout(
        uid: String,
        limit: Int,
        timeoutSeconds: TimeInterval = 4
    ) async -> [WalletTransactionRecord] {
        await withTaskGroup(of: [WalletTransactionRecord].self) { group in
            group.addTask { [self] in
                (try? await self.fetchPendingTransferCollections(uid: uid, limit: limit)) ?? []
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                return []
            }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
    }

    /// Matches Android `PendingTransferCollectionsListener`: read-only recovery for
    /// direct mobile-money collections created before their activity row exists.
    private func fetchPendingTransferCollections(uid: String, limit: Int) async throws -> [WalletTransactionRecord] {
        let pendingStatuses = [
            "PENDING",
            "PENDING_PROVIDER",
            "PROCESSING",
            "PROCESSING_PROVIDER",
            "FUNDING_RECONCILIATION_REQUIRED",
            "COLLECTION_SUBMISSION_RECONCILIATION_REQUIRED",
        ]
        let snapshot = try await db.collection(FirestoreCollection.payoutRequests.rawValue)
            .whereField("senderId", isEqualTo: uid)
            .whereField("status", in: pendingStatuses)
            .limit(to: max(limit, 1))
            .getDocuments()

        return snapshot.documents.compactMap { doc -> WalletTransactionRecord? in
            let data = doc.data()
            let type = (data.string(keys: ["type"]) ?? "").uppercased()
            let funding = (data.string(keys: ["fundingSource", "fundingSourceType"]) ?? "").uppercased()
            let intent = data.dictionary(keys: ["transferIntent"]) ?? [:]
            let mode = (intent.string(keys: ["mode"]) ?? "").uppercased()
            guard type == "CASH_IN",
                  funding == "EXTERNAL_MOBILE_MONEY",
                  mode == "MM_TO_MM" || mode == "APP_USER_MOBILE_MONEY" else {
                return nil
            }
            let recipient = intent.dictionary(keys: ["recipientInfo"]) ?? [:]
            let name = intent.string(keys: ["recipientName"])
                ?? recipient.string(keys: ["name"])
            let amount = abs(
                intent.double(keys: ["requestedAmount"])
                    ?? data.double(keys: ["requestedAmount", "amount"])
                    ?? 0
            )
            let isAppUser = mode == "APP_USER_MOBILE_MONEY"
            return WalletTransactionRecord(
                id: "pending_collection_\(doc.documentID)",
                title: isAppUser ? "App User Transfer" : "Mobile Money Transfer",
                type: "DEBIT",
                amount: -amount,
                status: data.string(keys: ["status"]) ?? "PENDING_PROVIDER",
                source: "EXTERNAL_MOBILE_MONEY",
                createdAt: data.date(keys: ["createdAt", "createdAtMs", "timestamp"]),
                note: nil,
                recipientUserId: intent.string(keys: ["recipientUserId"]),
                recipientName: name,
                recipientCountry: CountryDirectory.countryDisplayLabel(
                    forCountryName: intent.string(keys: ["recipientCountry"])
                        ?? recipient.string(keys: ["country"])
                ),
                beneficiaryId: nil,
                beneficiaryPhone: intent.string(keys: ["recipientPhone"]),
                destinationRoute: isAppUser ? "APP_USER" : "MOBILE_MONEY",
                payoutRequestId: doc.documentID,
                collectionRequestId: doc.documentID
            )
        }
    }

    func fetchBeneficiaries(uid: String, limit: Int = 300) async throws -> [BeneficiaryRecord] {
        try assertCurrentUser(uid: uid)
        // No orderBy: Firestore drops documents missing the ordered field, and
        // recipients saved by Android or older callables have no createdAt.
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .limit(to: max(limit, 300))
            .getDocuments()
        return Self.collapsedBeneficiaries(snapshot.documents.compactMap(parseBeneficiary))
    }

    /// One mobile number is one recipient. Older saves could create several
    /// documents for the same number; show the verified one only.
    static func collapsedBeneficiaries(_ records: [BeneficiaryRecord]) -> [BeneficiaryRecord] {
        var keptIndexByPhone: [String: Int] = [:]
        var kept: [BeneficiaryRecord] = []
        for record in records {
            guard let digits = record.mobileMoneyPhoneDigits else {
                kept.append(record)
                continue
            }
            if let index = keptIndexByPhone[digits] {
                if !kept[index].hasServerVerifiedStatus && record.hasServerVerifiedStatus {
                    kept[index] = record
                }
            } else {
                keptIndexByPhone[digits] = kept.count
                kept.append(record)
            }
        }
        return kept.sorted {
            ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending
        }
    }

    /// Keeps recipients added from another signed-in device visible without
    /// requiring the iOS sender to leave and reopen the Send Money screen.
    func observeBeneficiaries(
        uid: String,
        limit: Int = 200,
        onChange: @escaping (Result<[BeneficiaryRecord], Error>) -> Void
    ) throws -> ListenerRegistration {
        try assertCurrentUser(uid: uid)
        return db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            // Do not order on createdAt here. A legacy recipient without that
            // field must still appear alongside a recipient saved on Android.
            .limit(to: max(limit, 300))
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let self, let snapshot else { return }
                let beneficiaries = Self.collapsedBeneficiaries(
                    snapshot.documents.compactMap(self.parseBeneficiary)
                )
                onChange(.success(beneficiaries))
            }
    }

    func addBeneficiary(
        uid: String,
        name: String,
        country: String,
        network: String,
        phone: String,
        approvedVerificationId: String? = nil
    ) async throws -> BeneficiaryRecord {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = canonicalBeneficiaryCountry(country)
        let cleanNetwork = canonicalBeneficiaryNetwork(network, country: cleanCountry)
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
        if let requirementMessage = beneficiaryNetworkRequirementMessage(
            country: cleanCountry,
            network: cleanNetwork
        ) {
            throw WalletTransferError.invalidBeneficiary(reason: requirementMessage)
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Phone number is required.")
        }

        // The approved callable creates the record from its server-held
        // verification. This prevents a confirmed recipient from depending on
        // a separate client Firestore create permission.
        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document()
        let currency = resolvedBeneficiaryCurrencyCode(forCountry: cleanCountry)
        let applied = try await applyApprovedMobileMoneyVerification(
            uid: cleanUid,
            beneficiaryId: ref.documentID,
            verificationId: approvedVerificationId
        )

        return BeneficiaryRecord(
            id: applied.beneficiaryId,
            name: cleanName,
            country: cleanCountry,
            network: applied.institutionName ?? cleanNetwork,
            phone: cleanPhone,
            currency: currency,
            accountLast4: String(cleanPhone.suffix(4)),
            type: "MOBILE_MONEY",
            verificationStatus: applied.status,
            institutionCode: applied.institutionCode,
            providerInstitutionCode: applied.institutionCode,
            afriexInstitutionCode: applied.institutionCode,
            mobileMoneyInstitutionCode: applied.institutionCode,
            accountRouteVerified: applied.accountRouteVerified,
            providerRouteValidation: applied.providerRouteValidation,
            isVerified: applied.isVerified
        )
    }

    func verifyMobileMoneyRecipient(
        uid: String,
        name: String,
        country: String,
        network: String,
        phone: String
    ) async throws -> MobileMoneyRecipientVerification {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = canonicalBeneficiaryCountry(country)
        let cleanNetwork = canonicalBeneficiaryNetwork(network, country: cleanCountry)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)

        try assertCurrentUser(uid: cleanUid)
        guard !cleanName.isEmpty, !cleanCountry.isEmpty, !cleanNetwork.isEmpty, !cleanPhone.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Recipient name, country, network, and phone number are required."
            )
        }
        if let requirementMessage = beneficiaryNetworkRequirementMessage(
            country: cleanCountry,
            network: cleanNetwork
        ) {
            throw WalletTransferError.invalidBeneficiary(reason: requirementMessage)
        }

        // Match Android: resolve the live Afriex institution code for the selected
        // network label before createBeneficiaryVerification.
        let countryIso2 = CountryDirectory.regionCode(forCountryName: cleanCountry)?.uppercased()
            ?? String(cleanCountry.prefix(2)).uppercased()
        let institutions = (try? await afriexLiveModeRepository.getInstitutions(
            channel: "MOBILE_MONEY",
            countryCode: countryIso2,
            forceRefresh: false
        )) ?? []
        let matchedInstitution = institutions.first {
            ($0.institutionName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(cleanNetwork) == .orderedSame
        } ?? institutions.first {
            let name = ($0.institutionName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && (
                name.localizedCaseInsensitiveContains(cleanNetwork)
                    || cleanNetwork.localizedCaseInsensitiveContains(name)
            )
        }
        let institutionCode = matchedInstitution?.institutionCode?.trimmedNonEmpty
            ?? cleanNetwork

        let map = try await FunctionsService.shared.callMap(
            function: .createBeneficiaryVerification,
            data: [
                "verificationPurpose": "RECIPIENT_REGISTRATION",
                "type": "MOBILE_MONEY",
                "name": cleanName,
                "country": cleanCountry,
                "network": cleanNetwork,
                "institutionCode": institutionCode,
                "phone": cleanPhone,
                "mobileNumber": cleanPhone,
                "accountNumber": cleanPhone,
                "recipientBeneficiary": [
                    "name": cleanName,
                    "country": cleanCountry,
                    "network": cleanNetwork,
                    "phone": cleanPhone,
                    "mobileNumber": cleanPhone,
                    "accountNumber": cleanPhone,
                    "institutionCode": institutionCode,
                    "bankCode": institutionCode,
                    "type": "MOBILE_MONEY",
                    "currency": resolvedBeneficiaryCurrencyCode(forCountry: cleanCountry)
                ]
            ],
            requiresAppCheck: true
        )
        let verification = parseBeneficiaryVerificationResult(from: map)
        let purpose = ((map["data"] as? [String: Any]) ?? map)
            .string(keys: ["verificationPurpose"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if let purpose, purpose != "RECIPIENT_REGISTRATION" {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Recipient verification could not be prepared for saving. Tap Verify again, then save."
            )
        }
        return MobileMoneyRecipientVerification(
            verificationId: verification.verificationId,
            canProceed: verification.canProceed,
            accountRouteVerified: verification.accountRouteVerified,
            reasonCode: verification.reasonCode,
            providerAccountName: verification.providerAccountName,
            providerInstitutionName: verification.providerInstitutionName
                ?? matchedInstitution?.institutionName,
            providerInstitutionCode: verification.providerInstitutionCode
                ?? matchedInstitution?.institutionCode,
            matchLevel: verification.matchLevel,
            reasonMessage: verification.reasonMessage
        )
    }

    func verifyBankRecipient(
        uid: String,
        name: String,
        country: String,
        institutionCode: String,
        accountNumber: String,
        providerChannel: String?,
        recipientPhone: String,
        recipientEmail: String? = nil,
        recipientAddress: String? = nil,
        institutionAddress: String? = nil,
        correspondentBankName: String? = nil,
        correspondentBankAccountNumber: String? = nil
    ) async throws -> BankRecipientVerification {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = canonicalBeneficiaryCountry(country)
        let cleanInstitutionCode = institutionCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccountNumber = normalizedBankAccountNumber(accountNumber)
        let cleanProviderChannel = normalizedBankProviderChannel(providerChannel)
        let cleanRecipientPhone = recipientPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRecipientEmail = recipientEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRecipientAddress = recipientAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstitutionAddress = institutionAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSwift = cleanProviderChannel == "SWIFT"

        try assertCurrentUser(uid: cleanUid)
        guard !cleanName.isEmpty,
              !cleanCountry.isEmpty,
              !cleanInstitutionCode.isEmpty,
              !cleanAccountNumber.isEmpty,
              !cleanRecipientPhone.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Recipient name, country, phone, bank code, and account number are required."
            )
        }

        let countryCode = CountryDirectory.regionCode(forCountryName: cleanCountry)?.uppercased()
            ?? cleanCountry.uppercased()
        guard countryCode.count == 2 else {
            throw WalletTransferError.invalidBeneficiary(reason: "A valid recipient country is required.")
        }

        let channel = cleanProviderChannel == "SWIFT" ? "SWIFT" : "BANK_ACCOUNT"
        var request: [String: Any] = [
            "type": isSwift ? "SWIFT_BANK" : "BANK_ACCOUNT",
            "name": cleanName,
            "country": cleanCountry,
            "countryCode": countryCode,
            "institutionCode": cleanInstitutionCode,
            "accountNumber": cleanAccountNumber,
            "phone": cleanRecipientPhone,
            "providerChannel": channel,
            // The form values are the details the sender is asking the provider
            // to validate. The user still explicitly confirms the result before
            // the approval can create the saved recipient.
            "recipientDetailsConfirmed": true,
            "confirmedRecipientName": cleanName,
            "confirmedRecipientAccountNumber": cleanAccountNumber,
            "confirmedInstitutionCode": cleanInstitutionCode,
            "confirmedRecipientPhone": cleanRecipientPhone
        ]
        if CountryDirectory.regionCode(forCountryName: cleanCountry)?.uppercased() == "US" {
            request["routingCode"] = cleanInstitutionCode
        }
        if isSwift {
            request["swiftCode"] = cleanInstitutionCode
            request["recipientEmail"] = cleanRecipientEmail ?? ""
            request["recipientAddress"] = cleanRecipientAddress ?? ""
            request["bankAddress"] = cleanInstitutionAddress ?? ""
            request["correspondentBankName"] =
                correspondentBankName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            request["correspondentBankAccountNumber"] =
                correspondentBankAccountNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } else if let cleanRecipientAddress, !cleanRecipientAddress.isEmpty {
            request["recipientAddress"] = cleanRecipientAddress
        }
        let map = try await FunctionsService.shared.callMap(
            function: .createBankRecipientVerification,
            data: request,
            requiresAppCheck: true
        )
        let verification = parseBeneficiaryVerificationResult(from: map)

        return BankRecipientVerification(
            verificationId: verification.verificationId,
            canProceed: verification.canProceed,
            providerAccountName: verification.providerAccountName,
            providerInstitutionName: verification.providerInstitutionName,
            providerInstitutionCode: verification.providerInstitutionCode,
            matchLevel: verification.matchLevel,
            reasonMessage: verification.reasonMessage
        )
    }

    func updateBeneficiary(
        uid: String,
        beneficiaryId: String,
        name: String,
        country: String,
        network: String,
        phone: String,
        approvedVerificationId: String? = nil
    ) async throws -> BeneficiaryRecord {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBeneficiaryId = beneficiaryId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = canonicalBeneficiaryCountry(country)
        let cleanNetwork = canonicalBeneficiaryNetwork(network, country: cleanCountry)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)

        try assertCurrentUser(uid: cleanUid)
        guard !cleanUid.isEmpty, !cleanBeneficiaryId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary identifier is required.")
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
        if let requirementMessage = beneficiaryNetworkRequirementMessage(
            country: cleanCountry,
            network: cleanNetwork
        ) {
            throw WalletTransferError.invalidBeneficiary(reason: requirementMessage)
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Phone number is required.")
        }

        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document(cleanBeneficiaryId)

        let existing = try await ref.getDocument()
        guard existing.exists else {
            throw WalletTransferError.invalidBeneficiary(reason: "Recipient was not found.")
        }

        let currency = resolvedBeneficiaryCurrencyCode(forCountry: cleanCountry)
        guard approvedVerificationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Verify this mobile money recipient before saving changes."
            )
        }
        // The verification callable replaces this owner's route atomically. A
        // client must never temporarily write unverified recipient details.
        let applied = try await applyApprovedMobileMoneyVerification(
            uid: cleanUid,
            beneficiaryId: cleanBeneficiaryId,
            verificationId: approvedVerificationId,
            replaceExisting: true
        )

        return BeneficiaryRecord(
            id: applied.beneficiaryId,
            name: cleanName,
            country: cleanCountry,
            network: applied.institutionName ?? cleanNetwork,
            phone: cleanPhone,
            currency: currency,
            accountLast4: String(cleanPhone.suffix(4)),
            type: "MOBILE_MONEY",
            verificationStatus: applied.status,
            institutionCode: applied.institutionCode,
            providerInstitutionCode: applied.institutionCode,
            afriexInstitutionCode: applied.institutionCode,
            mobileMoneyInstitutionCode: applied.institutionCode,
            accountRouteVerified: applied.accountRouteVerified,
            providerRouteValidation: applied.providerRouteValidation,
            isVerified: applied.isVerified
        )
    }

    /// The server returns the id of an existing verified recipient when the same
    /// route is saved again, so callers must use `beneficiaryId` from here.
    private struct AppliedRecipientVerification {
        let status: String
        let beneficiaryId: String
        let accountRouteVerified: Bool?
        let providerRouteValidation: String?
        let isVerified: Bool?
        let institutionCode: String?
        let institutionName: String?
    }

    /// The device may clear verification while recipient details change, but only
    /// the backend can mark a route verified from an approved provider result.
    private func applyApprovedMobileMoneyVerification(
        uid: String,
        beneficiaryId: String,
        verificationId: String?,
        replaceExisting: Bool = false
    ) async throws -> AppliedRecipientVerification {
        try assertCurrentUser(uid: uid)
        guard let verificationId = verificationId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !verificationId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Verification is not complete. Verify the mobile-money account, then confirm the number before saving."
            )
        }

        var payload: [String: Any] = [
            "beneficiaryId": beneficiaryId,
            "verificationId": verificationId
        ]
        if replaceExisting {
            payload["replaceExisting"] = true
        }
        let result = try await FunctionsService.shared.callMap(
            function: .applyApprovedBeneficiaryVerification,
            data: payload,
            requiresAppCheck: true
        )
        let data = (result["data"] as? [String: Any]) ?? result
        let status = (data["verificationStatus"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let routeVerified = data["accountRouteVerified"] as? Bool
        let routeValidation = (data["providerRouteValidation"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let isPendingDraft = routeVerified == false
            || status.hasPrefix("PENDING")
            || status.contains("PENDING_")
            || routeValidation.hasPrefix("PENDING")
            || routeValidation.contains("PENDING_")
        // Android parity: registration may persist a pending draft when Afriex
        // resolve is down. Do not invent VERIFIED; Quote/Send stay gated.
        guard BeneficiaryRecord.isServerVerifiedStatus(status) || isPendingDraft else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "The mobile money number could not be verified. Check the number and network, then try again."
            )
        }
        return AppliedRecipientVerification(
            status: status.isEmpty ? (isPendingDraft ? "PENDING_AFRIEX_ROUTE_RESOLUTION" : status) : status,
            beneficiaryId: (data["beneficiaryId"] as? String)?.trimmedNonEmpty ?? beneficiaryId,
            accountRouteVerified: routeVerified,
            providerRouteValidation: routeValidation.isEmpty ? nil : routeValidation,
            isVerified: data["isVerified"] as? Bool,
            institutionCode: (data["institutionCode"] as? String)?.trimmedNonEmpty,
            institutionName: (data["institutionName"] as? String)?.trimmedNonEmpty
        )
    }

    /// The backend owns the verified status so a client cannot mark a bank
    /// recipient verified without a matching payment-partner result.
    private func applyApprovedBankRecipientVerification(
        uid: String,
        beneficiaryId: String,
        verificationId: String?,
        replaceExisting: Bool = false
    ) async throws -> AppliedRecipientVerification {
        try assertCurrentUser(uid: uid)
        guard let verificationId = verificationId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !verificationId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Verify the bank account before saving."
            )
        }

        var payload: [String: Any] = [
            "beneficiaryId": beneficiaryId,
            "verificationId": verificationId,
            "recipientConfirmed": true
        ]
        if replaceExisting {
            payload["replaceExisting"] = true
        }
        let result = try await FunctionsService.shared.callMap(
            function: .applyApprovedBankRecipientVerification,
            data: payload,
            requiresAppCheck: true
        )
        let data = (result["data"] as? [String: Any]) ?? result
        let status = (data["verificationStatus"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard BeneficiaryRecord.isServerVerifiedStatus(status) else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "The bank account could not be verified. Check the account details and try again."
            )
        }
        let routeVerified = data["accountRouteVerified"] as? Bool
        guard routeVerified == true else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "The bank account could not be verified. Check the account details and try again."
            )
        }
        let routeValidation = (data["providerRouteValidation"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AppliedRecipientVerification(
            status: status,
            beneficiaryId: (data["beneficiaryId"] as? String)?.trimmedNonEmpty ?? beneficiaryId,
            accountRouteVerified: true,
            providerRouteValidation: routeValidation.isEmpty ? nil : routeValidation,
            isVerified: data["isVerified"] as? Bool ?? true, // status + route already proven above
            institutionCode: (data["institutionCode"] as? String)?.trimmedNonEmpty,
            institutionName: (data["institutionName"] as? String)?.trimmedNonEmpty
                ?? (data["bankName"] as? String)?.trimmedNonEmpty
        )
    }

    /// Re-verifies a saved recipient through Afriex. Outside NG/GH, sender
    /// confirmation is accepted when resolve is down; NG/GH stay pending.
    /// Returns the refreshed record, or throws with a retry message when still pending.
    func refreshSavedBeneficiaryVerification(
        uid: String,
        beneficiary: BeneficiaryRecord
    ) async throws -> BeneficiaryRecord {
        try assertCurrentUser(uid: uid)
        let beneficiaryId = (beneficiary.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !beneficiaryId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Select the saved recipient again.")
        }
        let result = try await FunctionsService.shared.callMap(
            function: .refreshSavedBeneficiaryVerification,
            data: [
                "beneficiaryId": beneficiaryId,
                "recipientDetailsConfirmed": true
            ],
            requiresAppCheck: true
        )
        let data = (result["data"] as? [String: Any]) ?? result
        var refreshed = beneficiary
        if let name = (data["recipientName"] as? String)?.trimmedNonEmpty {
            refreshed.name = name
        }
        if let phone = (data["phone"] as? String)?.trimmedNonEmpty {
            refreshed.phone = phone
        }
        if let network = (data["institutionName"] as? String)?.trimmedNonEmpty {
            refreshed.network = network
        }
        if let country = (data["country"] as? String)?.trimmedNonEmpty {
            refreshed.country = country
        }
        if let type = (data["type"] as? String)?.trimmedNonEmpty {
            refreshed.type = type
        }
        if let accountNumber = (data["accountNumber"] as? String)?.trimmedNonEmpty {
            refreshed.accountNumber = accountNumber
        }
        if let institutionCode = (data["institutionCode"] as? String)?.trimmedNonEmpty {
            refreshed.institutionCode = institutionCode
        }
        if let bankName = (data["bankName"] as? String)?.trimmedNonEmpty {
            refreshed.bankName = bankName
        }
        if let swift = (data["swiftCode"] as? String)?.trimmedNonEmpty {
            refreshed.swiftBic = swift
        }
        if let status = (data["verificationStatus"] as? String)?.trimmedNonEmpty {
            refreshed.verificationStatus = status
        }
        if let routeVerified = data["accountRouteVerified"] as? Bool {
            refreshed.accountRouteVerified = routeVerified
        }
        if let verified = data["isVerified"] as? Bool {
            refreshed.isVerified = verified
        }
        // Always apply server route validation when present (including clearing a
        // prior PENDING_* marker). If the callable omits it but the route is now
        // verified, drop stale pending validation from the local merge copy.
        if data.keys.contains("providerRouteValidation") {
            let routeValidation = (data["providerRouteValidation"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            refreshed.providerRouteValidation = (routeValidation?.isEmpty == false) ? routeValidation : nil
        } else if refreshed.accountRouteVerified == true {
            let pending = (refreshed.providerRouteValidation ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if pending.contains("PENDING") {
                refreshed.providerRouteValidation = nil
            }
        }
        refreshed.id = (data["beneficiaryId"] as? String)?.trimmedNonEmpty ?? beneficiaryId

        let kind = (refreshed.type ?? "").uppercased()
        // Outside NG/GH, outage customer confirmation is sendable only when the
        // server also set accountRouteVerified. NG/GH (and any remaining pending
        // draft) stay saved but not send-ready — surface that without treating
        // it like a hard Add-Recipient outage.
        if !kind.contains("BANK"), !kind.contains("SWIFT") {
            if refreshed.isResolveOutageCustomerConfirmed,
               refreshed.accountRouteVerified == true,
               refreshed.isMobileMoneyRecipientReadyToSend {
                return refreshed
            }
            if refreshed.isProviderRouteVerificationPending || !refreshed.isMobileMoneyRecipientReadyToSend {
                throw WalletTransferError.invalidBeneficiary(
                    reason: "The provider could not check this mobile money number right now. The recipient stays saved as pending and was not changed. Try Confirm again later."
                )
            }
        }
        if !refreshed.hasServerVerifiedStatus {
            throw WalletTransferError.invalidBeneficiary(
                reason: "This saved recipient could not be verified. Add it again with the current details."
            )
        }
        return refreshed
    }

    func addBankBeneficiary(
        uid: String,
        name: String,
        country: String,
        bankName: String,
        institutionCode: String?,
        accountNumber: String,
        recipientPhone: String? = nil,
        providerChannel: String? = nil,
        recipientEmail: String? = nil,
        recipientAddress: String? = nil,
        institutionAddress: String? = nil,
        approvedVerificationId: String? = nil
    ) async throws -> BeneficiaryRecord {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = canonicalBeneficiaryCountry(country)
        let cleanBankName = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstitutionCode = institutionCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccountNumber = normalizedBankAccountNumber(accountNumber)
        let cleanRecipientPhone = recipientPhone?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanProviderChannel = normalizedBankProviderChannel(providerChannel)
        let cleanRecipientEmail = recipientEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRecipientAddress = recipientAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstitutionAddress = institutionAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSwift = cleanProviderChannel == "SWIFT"
        let beneficiaryType = isSwift ? "SWIFT_BANK" : "BANK_ACCOUNT"
        let storesOptionalUSRecipientAddress = CountryDirectory.regionCode(forCountryName: cleanCountry)?.uppercased() == "US"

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
        guard !cleanBankName.isEmpty || cleanInstitutionCode?.isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(reason: "Bank name or institution code is required.")
        }
        guard !cleanAccountNumber.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Bank account number is required.")
        }
        guard cleanRecipientPhone?.isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(reason: "Recipient phone number is required for bank transfers.")
        }
        if isSwift {
            guard cleanInstitutionCode?.isEmpty == false else {
                throw WalletTransferError.invalidBeneficiary(reason: "SWIFT/BIC code is required for international bank transfer.")
            }
            guard cleanRecipientEmail?.isValidEmailLike == true else {
                throw WalletTransferError.invalidBeneficiary(reason: "Recipient email is required for international bank transfer.")
            }
            guard cleanRecipientAddress?.isEmpty == false else {
                throw WalletTransferError.invalidBeneficiary(reason: "Recipient address is required for international bank transfer.")
            }
            guard cleanInstitutionAddress?.isEmpty == false else {
                throw WalletTransferError.invalidBeneficiary(reason: "Bank address is required for international bank transfer.")
            }
        }

        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document()

        let currency = resolvedBeneficiaryCurrencyCode(forCountry: cleanCountry)
        guard approvedVerificationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Verify this bank recipient before saving."
            )
        }
        // The backend creates the recipient from the approved verification. This
        // avoids a client-created draft that could be unverified or stale.
        let applied = try await applyApprovedBankRecipientVerification(
            uid: cleanUid,
            beneficiaryId: ref.documentID,
            verificationId: approvedVerificationId
        )

        return BeneficiaryRecord(
            id: applied.beneficiaryId,
            name: cleanName,
            country: cleanCountry,
            network: cleanBankName.isEmpty ? "Bank account" : cleanBankName,
            phone: cleanRecipientPhone,
            accountNumber: cleanAccountNumber,
            bankName: cleanBankName,
            institutionName: cleanBankName,
            currency: currency,
            accountLast4: String(cleanAccountNumber.suffix(4)),
            type: beneficiaryType,
            verificationStatus: applied.status,
            providerChannel: cleanProviderChannel,
            afriexProviderChannel: cleanProviderChannel,
            institutionCode: cleanInstitutionCode,
            providerInstitutionCode: cleanInstitutionCode,
            afriexInstitutionCode: cleanInstitutionCode,
            recipientEmail: isSwift ? cleanRecipientEmail : nil,
            recipientAddress: (isSwift || storesOptionalUSRecipientAddress) ? cleanRecipientAddress : nil,
            institutionAddress: isSwift ? cleanInstitutionAddress : nil,
            swiftBic: isSwift ? cleanInstitutionCode : nil,
            accountRouteVerified: applied.accountRouteVerified,
            providerRouteValidation: applied.providerRouteValidation,
            isVerified: applied.isVerified
        )
    }

    func updateBankBeneficiary(
        uid: String,
        beneficiaryId: String,
        name: String,
        country: String,
        bankName: String,
        institutionCode: String?,
        accountNumber: String,
        recipientPhone: String? = nil,
        providerChannel: String? = nil,
        recipientEmail: String? = nil,
        recipientAddress: String? = nil,
        institutionAddress: String? = nil,
        approvedVerificationId: String? = nil
    ) async throws -> BeneficiaryRecord {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBeneficiaryId = beneficiaryId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = canonicalBeneficiaryCountry(country)
        let cleanBankName = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstitutionCode = institutionCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccountNumber = normalizedBankAccountNumber(accountNumber)
        let cleanRecipientPhone = recipientPhone?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanProviderChannel = normalizedBankProviderChannel(providerChannel)
        let cleanRecipientEmail = recipientEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRecipientAddress = recipientAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstitutionAddress = institutionAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSwift = cleanProviderChannel == "SWIFT"
        let beneficiaryType = isSwift ? "SWIFT_BANK" : "BANK_ACCOUNT"
        let storesOptionalUSRecipientAddress = CountryDirectory.regionCode(forCountryName: cleanCountry)?.uppercased() == "US"

        try assertCurrentUser(uid: cleanUid)
        guard !cleanUid.isEmpty, !cleanBeneficiaryId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary identifier is required.")
        }
        guard !cleanName.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary name is required.")
        }
        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary country is required.")
        }
        guard !cleanBankName.isEmpty || cleanInstitutionCode?.isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(reason: "Bank name or institution code is required.")
        }
        guard !cleanAccountNumber.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Bank account number is required.")
        }
        guard cleanRecipientPhone?.isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(reason: "Recipient phone number is required for bank transfers.")
        }
        if isSwift {
            guard cleanInstitutionCode?.isEmpty == false else {
                throw WalletTransferError.invalidBeneficiary(reason: "SWIFT/BIC code is required for international bank transfer.")
            }
            guard cleanRecipientEmail?.isValidEmailLike == true else {
                throw WalletTransferError.invalidBeneficiary(reason: "Recipient email is required for international bank transfer.")
            }
            guard cleanRecipientAddress?.isEmpty == false else {
                throw WalletTransferError.invalidBeneficiary(reason: "Recipient address is required for international bank transfer.")
            }
            guard cleanInstitutionAddress?.isEmpty == false else {
                throw WalletTransferError.invalidBeneficiary(reason: "Bank address is required for international bank transfer.")
            }
        }

        let ref = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.beneficiaries.rawValue)
            .document(cleanBeneficiaryId)

        let existing = try await ref.getDocument()
        guard existing.exists else {
            throw WalletTransferError.invalidBeneficiary(reason: "Recipient was not found.")
        }

        let currency = resolvedBeneficiaryCurrencyCode(forCountry: cleanCountry)
        guard approvedVerificationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw WalletTransferError.invalidBeneficiary(
                reason: "Verify this bank recipient before saving changes."
            )
        }
        // The backend replaces the saved route only after the current approval
        // is checked against its server-held bank or SWIFT details.
        let applied = try await applyApprovedBankRecipientVerification(
            uid: cleanUid,
            beneficiaryId: cleanBeneficiaryId,
            verificationId: approvedVerificationId,
            replaceExisting: true
        )

        return BeneficiaryRecord(
            id: applied.beneficiaryId,
            name: cleanName,
            country: cleanCountry,
            network: cleanBankName.isEmpty ? "Bank account" : cleanBankName,
            phone: cleanRecipientPhone,
            accountNumber: cleanAccountNumber,
            bankName: cleanBankName,
            institutionName: cleanBankName,
            currency: currency,
            accountLast4: String(cleanAccountNumber.suffix(4)),
            type: beneficiaryType,
            verificationStatus: applied.status,
            providerChannel: cleanProviderChannel,
            afriexProviderChannel: cleanProviderChannel,
            institutionCode: cleanInstitutionCode,
            providerInstitutionCode: cleanInstitutionCode,
            afriexInstitutionCode: cleanInstitutionCode,
            recipientEmail: isSwift ? cleanRecipientEmail : nil,
            recipientAddress: (isSwift || storesOptionalUSRecipientAddress) ? cleanRecipientAddress : nil,
            institutionAddress: isSwift ? cleanInstitutionAddress : nil,
            swiftBic: isSwift ? cleanInstitutionCode : nil,
            accountRouteVerified: applied.accountRouteVerified,
            providerRouteValidation: applied.providerRouteValidation,
            isVerified: applied.isVerified
        )
    }

    func deleteBeneficiary(uid: String, beneficiaryId: String) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBeneficiaryId = beneficiaryId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty, !cleanBeneficiaryId.isEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary identifier is required.")
        }
        try assertCurrentUser(uid: cleanUid)

        try await ensureBeneficiaryWriteReady()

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
        let methods = try await fetchRecipientPaymentMethods(recipientUserId: recipientId, limit: 1)
        return !methods.isEmpty
    }

    func fetchRecipientPaymentMethods(recipientUserId: String, limit: Int = 60) async throws -> [PaymentMethodRecord] {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else { return [] }
        let map = try await FunctionsService.shared.callMap(
            function: .getRecipientPayoutMethods,
            data: ["recipientId": recipientId],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let items = data["methods"] as? [[String: Any]] ?? []
        return items.prefix(limit).compactMap { item in
            let methodId = item.string(keys: ["id"])
            guard var method = parsePaymentMethodData(item, documentId: methodId) else { return nil }
            let deliveryRoute = item.string(keys: ["deliveryRoute"])?.uppercased()
            method.providerChannel = deliveryRoute == "SWIFT" ? "SWIFT" :
                (deliveryRoute == "BANK" ? "BANK_ACCOUNT" : deliveryRoute)
            method.appUserReceiveRouteVerified = item.optionalBool(keys: ["appUserReceiveRouteVerified"])
            method.accountRouteVerified = item.optionalBool(keys: ["accountRouteVerified", "routeVerified"])
            method.payoutReady = item.optionalBool(keys: ["payoutReady"])
            method.providerRouteValidation = item.string(keys: ["providerRouteValidation"])
            // getRecipientPayoutMethods already filters to both-true routes. Older
            // deployments echo only appUserReceiveRouteVerified; do not invent
            // readiness when either flag is explicitly false.
            if method.appUserReceiveRouteVerified == true, method.accountRouteVerified == nil {
                method.accountRouteVerified = true
            }
            guard method.appUserReceiveRouteVerified == true,
                  method.accountRouteVerified == true,
                  method.payoutReady != false else {
                return nil
            }
            return method
        }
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

    func authorizeAgent(
        fundingPreference: AgentAuthorizationFundingPreference = .stripeCard
    ) async throws -> String {
        let map = try await FunctionsService.shared.callMap(
            function: .payForAgentRole,
            data: ["fundingPreference": fundingPreference.rawValue]
        )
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
        try assertStoredBalanceAllowed(operation: "agent cash-in")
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
        try assertStoredBalanceAllowed(operation: "deposit")
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        try assertCurrentUser(uid: cleanUid)
        let cleanMethodId = paymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !cleanUid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "You must be logged in.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }
        guard !cleanMethodId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Select a saved mobile money method.")
        }

        let cleanLocalCurrency = localCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        var requestData: [String: Any] = [
            "paymentMethodId": cleanMethodId,
            "amount": amount,
            "localCurrency": cleanLocalCurrency.isEmpty ? "USD" : cleanLocalCurrency
        ]
        if let localAmount, localAmount > 0 {
            requestData["localAmount"] = localAmount
        }

        let map = try await FunctionsService.shared.callMap(
            function: .requestMobileMoneyCashIn,
            data: requestData,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Deposit request sent."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return message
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
        try assertStoredBalanceAllowed(operation: "withdraw")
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

    func lookupAgentCustomerByPhone(
        country: String,
        network: String,
        phoneNumber: String
    ) async throws -> AgentCustomerLookupRecord {
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Country is required.")
        }
        guard !cleanNetwork.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Network is required.")
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Phone number is required.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentLookupCustomerByPhone,
            data: [
                "country": cleanCountry,
                "network": cleanNetwork,
                "phoneNumber": cleanPhone
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Customer lookup failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerLookup(data)
    }

    func startAgentCustomerWithdrawal(
        customerUserId: String,
        country: String,
        network: String,
        phoneNumber: String,
        amount: Double,
        currency: String
    ) async throws -> AgentCustomerWithdrawalSessionRecord {
        let cleanCustomerUserId = customerUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard !cleanCustomerUserId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Customer lookup must complete first.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentStartCustomerWithdrawal,
            data: [
                "customerUserId": cleanCustomerUserId,
                "country": cleanCountry,
                "network": cleanNetwork,
                "phoneNumber": cleanPhone,
                "amount": amount,
                "currency": cleanCurrency.isEmpty ? "USD" : cleanCurrency
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Could not start withdrawal."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerWithdrawalSession(data)
    }

    func verifyAgentCustomerWithdrawalOtp(
        sessionId: String,
        otpCode: String
    ) async throws -> AgentCustomerWithdrawalSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOtpCode = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Withdrawal session is missing.")
        }
        guard !cleanOtpCode.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "OTP is required.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentVerifyCustomerWithdrawalOtp,
            data: [
                "sessionId": cleanSessionId,
                "otpCode": cleanOtpCode
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "OTP verification failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerWithdrawalSession(data, fallbackSessionId: cleanSessionId)
    }

    func requestAgentCustomerWithdrawalApproval(sessionId: String) async throws -> AgentCustomerWithdrawalSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Withdrawal session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentRequestCustomerWithdrawalApproval,
            data: ["sessionId": cleanSessionId],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Customer approval request failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerWithdrawalSession(data, fallbackSessionId: cleanSessionId)
    }

    func getAgentCustomerWithdrawalSession(sessionId: String) async throws -> AgentCustomerWithdrawalSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Withdrawal session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentGetCustomerWithdrawalSession,
            data: ["sessionId": cleanSessionId],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Could not load the withdrawal session."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerWithdrawalSession(data, fallbackSessionId: cleanSessionId)
    }

    func confirmAgentCustomerCashHandover(sessionId: String) async throws -> AgentCustomerWithdrawalSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Withdrawal session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentConfirmCustomerCashHandover,
            data: ["sessionId": cleanSessionId],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Cash handover confirmation failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerWithdrawalSession(data, fallbackSessionId: cleanSessionId)
    }

    func cancelAgentCustomerWithdrawal(
        sessionId: String,
        reason: String
    ) async throws -> AgentCustomerWithdrawalSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Withdrawal session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentCancelCustomerWithdrawal,
            data: [
                "sessionId": cleanSessionId,
                "reason": cleanReason.isEmpty ? "CANCELLED_BY_AGENT" : cleanReason
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Cancellation failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerWithdrawalSession(data, fallbackSessionId: cleanSessionId)
    }

    func processAgentCustomerDepositByPhone(
        country: String,
        network: String,
        phoneNumber: String,
        amount: Double,
        currency: String
    ) async throws -> String {
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Country is required.")
        }
        guard !cleanNetwork.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Network is required.")
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Phone number is required.")
        }
        guard amount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Amount must be positive.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentProcessCustomerDepositByPhone,
            data: [
                "country": cleanCountry,
                "network": cleanNetwork,
                "phoneNumber": cleanPhone,
                "amount": amount,
                "currency": cleanCurrency.isEmpty ? "USD" : cleanCurrency
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Deposit could not be completed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return message
    }

    func startAgentCustomerMobileMoneyCollection(
        country: String,
        network: String,
        phoneNumber: String,
        localAmount: Double,
        localCurrency: String
    ) async throws -> AgentCustomerMobileMoneyCollectionSessionRecord {
        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNetwork = network.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLocalCurrency = localCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard !cleanCountry.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Country is required.")
        }
        guard !cleanNetwork.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Network is required.")
        }
        guard !cleanPhone.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Phone number is required.")
        }
        guard localAmount > 0 else {
            throw WalletTransferError.transferFailed(reason: "Collection amount must be positive.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentStartCustomerMobileMoneyCollection,
            data: [
                "country": cleanCountry,
                "network": cleanNetwork,
                "phoneNumber": cleanPhone,
                "localAmount": localAmount,
                "localCurrency": cleanLocalCurrency.isEmpty ? "USD" : cleanLocalCurrency
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Could not start the mobile-money collection."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerMobileMoneyCollectionSession(data)
    }

    func getAgentCustomerMobileMoneyCollectionSession(
        sessionId: String
    ) async throws -> AgentCustomerMobileMoneyCollectionSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Collection session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentGetCustomerMobileMoneyCollectionSession,
            data: ["sessionId": cleanSessionId],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Could not load the collection session."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerMobileMoneyCollectionSession(data, fallbackSessionId: cleanSessionId)
    }

    func confirmAgentCustomerMobileMoneyCollectionCashHandover(
        sessionId: String
    ) async throws -> AgentCustomerMobileMoneyCollectionSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Collection session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentConfirmCustomerMobileMoneyCollectionCashHandover,
            data: ["sessionId": cleanSessionId],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Cash handover confirmation failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerMobileMoneyCollectionSession(data, fallbackSessionId: cleanSessionId)
    }

    func cancelAgentCustomerMobileMoneyCollection(
        sessionId: String,
        reason: String
    ) async throws -> AgentCustomerMobileMoneyCollectionSessionRecord {
        let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Collection session is missing.")
        }

        let map = try await FunctionsService.shared.callMap(
            function: .agentCancelCustomerMobileMoneyCollection,
            data: [
                "sessionId": cleanSessionId,
                "reason": cleanReason.isEmpty ? "CANCELLED_BY_AGENT" : cleanReason
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let success = data.bool(keys: ["success"], fallback: true)
        let message = data.string(keys: ["message", "error"]) ?? "Cancellation failed."
        if !success {
            throw WalletTransferError.transferFailed(reason: message)
        }
        return try parseAgentCustomerMobileMoneyCollectionSession(data, fallbackSessionId: cleanSessionId)
    }

    func depositFromExternalSource(
        uid: String,
        amount: Double,
        paymentMethodId: String,
        walletCurrency: String,
        localQuote: WalletQuoteRecord? = nil
    ) async throws -> String {
        try assertCurrentUser(uid: uid)
        _ = walletCurrency
        _ = localQuote
        try assertStoredBalanceAllowed(operation: "deposit")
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
        if methodType == "CARD" {
            throw WalletTransferError.transferFailed(
                reason: "Card deposits are not supported. Use mobile money or a verified local bank account."
            )
        }
        let channel = (methodData.string(keys: ["providerChannel", "afriexProviderChannel"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if channel == "SWIFT" || channel == "WIRE" {
            throw WalletTransferError.transferFailed(
                reason: "SWIFT banks cannot deposit—SWIFT is payout/withdraw only. Use mobile money or a local bank. Cards are for withdrawals only."
            )
        }
        // Legacy Stripe ACH bank top-ups are disabled — deposits are MM / local bank only.
        throw WalletTransferError.transferFailed(
            reason: "Wallet bank deposits collect through supported local banks. Use mobile money to add money, or fund a Send Money transfer from a verified local bank route. SWIFT cannot fund."
        )
    }

    func getQuote(
        amount: Double,
        fromCurrency: String,
        toCurrency: String,
        destinationCountry: String? = nil,
        destinationRoute: String? = nil,
        providerChannel: String? = nil,
        fundingSourceType: String? = nil
    ) async throws -> WalletQuoteRecord {
        if let destinationRoute = destinationRoute?.trimmingCharacters(in: .whitespacesAndNewlines),
           !destinationRoute.isEmpty {
            return try await getTransferQuote(
                amount: amount,
                fromCurrency: fromCurrency,
                toCurrency: toCurrency,
                destinationCountry: destinationCountry,
                destinationRoute: destinationRoute,
                providerChannel: providerChannel,
                fundingSourceType: fundingSourceType
            )
        }

        let payload = buildQuotePayload(
            amount: amount,
            fromCurrency: fromCurrency,
            toCurrency: toCurrency,
            destinationCountry: destinationCountry,
            destinationRoute: destinationRoute,
            providerChannel: providerChannel,
            fundingSourceType: fundingSourceType
        )
        let map = try await FunctionsService.shared.callMap(
            function: .getSecureExchangeRate,
            data: payload
        )
        return try parseQuoteRecord(
            from: map,
            fallbackAmount: amount,
            fallbackFromCurrency: fromCurrency,
            fallbackToCurrency: toCurrency
        )
    }

    /// Live provider-backed units of `toCurrency` per 1 `fromCurrency` for display estimates.
    /// The locked transfer quote remains the only authority for a send.
    func getReferenceFxRate(fromCurrency: String, toCurrency: String) async throws -> Double {
        let from = fromCurrency.uppercased()
        let to = toCurrency.uppercased()
        if from == to { return 1 }
        let map = try await FunctionsService.shared.callMap(
            function: .getAfriexRates,
            data: [
                "fromCurrency": from,
                "toCurrency": to,
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        if let rate = data.double(keys: ["rate", "exchangeRate"]), rate > 0 {
            return rate
        }
        throw WalletTransferError.transferFailed(reason: "Live exchange rate for \(from) → \(to) is unavailable.")
    }

    func getTransferQuote(
        amount: Double,
        fromCurrency: String,
        toCurrency: String,
        destinationCountry: String? = nil,
        destinationRoute: String,
        providerChannel: String? = nil,
        fundingSourceType: String? = nil,
        fundingPaymentMethodId: String? = nil,
        recipientContext: [String: Any] = [:]
    ) async throws -> WalletQuoteRecord {
        var payload = buildQuotePayload(
            amount: amount,
            fromCurrency: fromCurrency,
            toCurrency: toCurrency,
            destinationCountry: destinationCountry,
            destinationRoute: destinationRoute,
            providerChannel: providerChannel,
            fundingSourceType: fundingSourceType
        )
        // USD principal; server validates the funding method and recipient route at quote time.
        payload["principalAmount"] = amount
        payload["principalCurrency"] = fromCurrency.uppercased()
        if let fundingPaymentMethodId = fundingPaymentMethodId?.trimmedNonEmpty {
            payload["fundingPaymentMethodId"] = fundingPaymentMethodId
            payload["fundingSourceId"] = fundingPaymentMethodId
        }
        for (key, value) in recipientContext {
            payload[key] = value
        }
        if !recipientContext.isEmpty {
            payload["recipientContext"] = recipientContext
        }
        let map = try await FunctionsService.shared.callMap(
            function: .getWalletTransferQuote,
            data: payload
        )
        return try parseQuoteRecord(
            from: map,
            fallbackAmount: amount,
            fallbackFromCurrency: fromCurrency,
            fallbackToCurrency: toCurrency
        )
    }

    private func buildQuotePayload(
        amount: Double,
        fromCurrency: String,
        toCurrency: String,
        destinationCountry: String? = nil,
        destinationRoute: String? = nil,
        providerChannel: String? = nil,
        fundingSourceType: String? = nil
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "amount": amount,
            "fromCurrency": fromCurrency,
            "toCurrency": toCurrency
        ]
        if let destinationCountry = destinationCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
           !destinationCountry.isEmpty {
            payload["destinationCountry"] = destinationCountry
        }
        if let destinationRoute = destinationRoute?.trimmingCharacters(in: .whitespacesAndNewlines),
           !destinationRoute.isEmpty {
            payload["destinationRoute"] = destinationRoute.uppercased()
        }
        if let providerChannel = providerChannel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !providerChannel.isEmpty {
            payload["providerChannel"] = providerChannel.uppercased()
        }
        if let fundingSourceType = fundingSourceType?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fundingSourceType.isEmpty {
            let canonicalFundingSourceType = fundingSourceType
                .replacingOccurrences(of: "-", with: "_")
                .replacingOccurrences(of: " ", with: "_")
                .uppercased()
            payload["fundingSourceType"] = canonicalFundingSourceType
            payload["fundingType"] = canonicalFundingSourceType
            payload["fundingTypeSource"] = canonicalFundingSourceType
            payload["fundingSource"] = canonicalFundingSourceType
        }
        return payload
    }

    private func parseQuoteRecord(
        from rawMap: [String: Any],
        fallbackAmount: Double,
        fallbackFromCurrency: String,
        fallbackToCurrency: String
    ) throws -> WalletQuoteRecord {
        let data = (rawMap["data"] as? [String: Any]) ?? rawMap
        // getWalletTransferQuote returns fxRate, totalFee/corridorFee, totalDebit and quotedAtMs.
        let sourceAmount = data.double(keys: ["sourceAmount", "amount"]) ?? fallbackAmount
        let sourceCurrency = data.string(keys: ["sourceCurrency", "fromCurrency"]) ?? fallbackFromCurrency
        let targetCurrency = data.string(keys: ["targetCurrency", "toCurrency"]) ?? fallbackToCurrency
        let sameCurrency = sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ==
            targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let rate = data.double(keys: ["rate", "exchangeRate", "fxRate"]) ?? (sameCurrency ? 1 : nil),
              rate > 0 else {
            throw WalletTransferError.transferFailed(
                reason: "Live transfer pricing is unavailable. Refresh the quote before sending money."
            )
        }
        let recipientAmount = data.double(keys: ["recipientAmount", "convertedAmount", "targetAmount"]) ?? (fallbackAmount * rate)
        let pricing = data.dictionary(keys: ["pricing"]) ?? data.dictionary(keys: ["quotePricing"])
        let capturedAtMs: Int64? = {
            for key in ["fetchedAtMs", "capturedAtMs", "quotedAtMs"] {
                if let number = data[key] as? NSNumber {
                    return number.int64Value
                }
                if let value = data[key] as? Int64 {
                    return value
                }
            }
            return nil
        }() ?? Int64(Date().timeIntervalSince1970 * 1000)
        // Combined customer fee (transfer + funding). Prefer explicit combined keys;
        // do not reuse transfer-only keys here or US→US split rows double-count.
        let corridorFeeAmount =
            pricing?.double(keys: ["corridorFeeAmount", "totalFee", "feeAmount"]) ??
            data.double(keys: ["corridorFeeAmount", "totalFee", "feeAmount", "corridorFee"])
        let totalDebitAmount =
            pricing?.double(keys: ["totalDebitAmount", "collectionAmount"]) ??
            data.double(keys: ["totalDebitAmount", "collectionAmount", "totalDebit", "totalDeduction"])
        let derivedFeeAmount: Double? = {
            guard corridorFeeAmount == nil,
                  let totalDebitAmount,
                  totalDebitAmount > sourceAmount else {
                return nil
            }
            return totalDebitAmount - sourceAmount
        }()
        // Transfer-only = provider + owner. Never fall back to corridorFeeAmount
        // (that field is the combined customer fee on current quote responses).
        let transferFeeAmount =
            pricing?.double(keys: ["transferFeeAmount", "transferFeeUsd"]) ??
            data.double(keys: ["transferFeeAmount", "transferFeeUsd"])
        let fundingFeeAmount =
            pricing?.double(keys: ["fundingFeeAmount", "fundingFee", "topUpFeeUsd"]) ??
            data.double(keys: ["fundingFeeAmount", "fundingFee", "topUpFeeUsd"])
        // One customer-visible fee: transfer fee + funding fee (total debit − principal).
        let combinedFeeAmount: Double? = {
            // Prefer total debit − principal whenever the quote carried a debit total.
            if let totalDebitAmount, totalDebitAmount >= sourceAmount,
               transferFeeAmount != nil || fundingFeeAmount != nil || corridorFeeAmount != nil {
                return totalDebitAmount - sourceAmount
            }
            if let transferFeeAmount {
                return transferFeeAmount + (fundingFeeAmount ?? 0)
            }
            // Legacy quotes stored transfer-only in corridorFee and top-up separately.
            if let corridorFeeAmount {
                return corridorFeeAmount + (fundingFeeAmount ?? 0)
            }
            return fundingFeeAmount
        }()
        let resolvedFeeAmount = combinedFeeAmount ?? derivedFeeAmount
        let int64Value: (String) -> Int64? = { key in
            if let number = data[key] as? NSNumber { return number.int64Value }
            if let number = pricing?[key] as? NSNumber { return number.int64Value }
            if let text = data[key] as? String,
               let date = ISO8601DateFormatter().date(from: text) {
                return Int64(date.timeIntervalSince1970 * 1000)
            }
            return nil
        }
        let expiresAtMs = int64Value("expiresAtMs") ?? int64Value("expiresAt") ?? int64Value("quoteExpiresAtMs")
        let quoteId =
            data.string(keys: ["quoteId", "transferQuoteId", "id"]) ??
            pricing?.string(keys: ["quoteId"])

        return WalletQuoteRecord(
            rate: rate,
            recipientAmount: recipientAmount,
            sourceAmount: sourceAmount,
            sourceCurrency: sourceCurrency,
            targetCurrency: targetCurrency,
            capturedAtMs: capturedAtMs,
            corridorFeeAmount: resolvedFeeAmount,
            corridorFeeCurrency:
                pricing?.string(keys: ["corridorFeeCurrency", "transferFeeCurrency", "feeCurrency"]) ??
                data.string(keys: ["corridorFeeCurrency", "transferFeeCurrency", "feeCurrency", "totalDebitCurrency", "debitCurrency"]),
            corridorFeeLabel:
                pricing?.string(keys: ["corridorFeeLabel", "transferFeeLabel", "feeLabel"]) ??
                data.string(keys: ["corridorFeeLabel", "transferFeeLabel", "feeLabel"]),
            totalDebitAmount: totalDebitAmount,
            totalDebitCurrency:
                pricing?.string(keys: ["totalDebitCurrency"]) ??
                data.string(keys: ["totalDebitCurrency", "currency", "debitCurrency"]),
            pricingDisclosure:
                pricing?.string(keys: ["note", "pricingDisclosure"]) ??
                data.string(keys: ["note", "pricingDisclosure"]),
            quoteId: quoteId,
            expiresAtMs: expiresAtMs,
            transferFeeAmount: transferFeeAmount,
            fundingFeeAmount: fundingFeeAmount,
            fundingCollectionAmount:
                pricing?.double(keys: ["fundingCollectionAmount"]) ??
                data.double(keys: ["fundingCollectionAmount"]),
            fundingCollectionCurrency:
                pricing?.string(keys: ["fundingCollectionCurrency"]) ??
                data.string(keys: ["fundingCollectionCurrency"])
        )
    }

    func sendToAppUser(
        recipientUserId: String,
        recipientPaymentMethodId: String? = nil,
        amount: Double,
        currency: String,
        note: String,
        fundingSourceType: String = "",
        fundingPaymentMethodId: String? = nil,
        localQuote: WalletQuoteRecord? = nil,
        clientRequestId: String? = nil
    ) async throws -> WalletTransferSubmissionResult {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else {
            throw WalletTransferError.invalidRecipient
        }

        let cleanRecipientMethodId = recipientPaymentMethodId?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanRecipientMethodId.isEmpty else {
            throw WalletTransferError.transferFailed(
                reason: "Select how the member receives the money (mobile money, local bank, or SWIFT)."
            )
        }

        let receiveRoute = try await resolveAppUserReceiveRoute(
            recipientUserId: recipientId,
            paymentMethodId: cleanRecipientMethodId
        )

        var payload: [String: Any] = [
            "recipientId": recipientId,
            "amount": amount,
            "fundingSourceType": fundingSourceType,
            // Customer lane is App User; the server re-resolves the member's
            // verified MM/bank/SWIFT receive route for provider delivery.
            "destinationRoute": "APP_USER",
            "sendLane": "APP_USER",
            "destinationType": receiveRoute.destinationType,
            "recipientPaymentMethodId": cleanRecipientMethodId
        ]
        if let channel = receiveRoute.providerChannel {
            payload["providerChannel"] = channel
            payload["afriexProviderChannel"] = channel
        }
        if let fundingPaymentMethodId, !fundingPaymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["fundingPaymentMethodId"] = fundingPaymentMethodId
            payload["fundingSourceId"] = fundingPaymentMethodId
        }
        if let transferNote = note.trimmedNonEmpty {
            payload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.uppercased()
        }
        attachLocalQuote(to: &payload, quote: localQuote)
        if let clientRequestId = clientRequestId?.trimmedNonEmpty {
            payload["clientRequestId"] = clientRequestId
        }
        // Card-funded sends still use the Afriex payout queue for MM/bank/SWIFT delivery.
        // EXTERNAL_CARD is collection only; destination is never CARD here.
        let provider: TransferSubmissionProvider = .afriexMobileMoney
        return try await submitTransfer(
            payload: payload,
            defaultMessage: "Transfer submitted and awaiting provider confirmation.",
            requiresPayoutRequestId: true,
            provider: provider,
            callable: .sendToAppUser
        )
    }

    private struct AppUserReceiveRoute {
        let destinationType: String
        let providerChannel: String?
    }

    /// Maps the recipient's receive method to an Afriex delivery rail (never wallet balance / card).
    /// Another member's payment_methods are owner-read-only in Firestore, so this uses the
    /// verified summaries from `getRecipientPayoutMethods`; the server re-resolves the
    /// verified route when the transfer is submitted.
    private func resolveAppUserReceiveRoute(
        recipientUserId: String,
        paymentMethodId: String
    ) async throws -> AppUserReceiveRoute {
        let methods = try await fetchRecipientPaymentMethods(recipientUserId: recipientUserId, limit: 60)
        guard let method = methods.first(where: { $0.id == paymentMethodId }) else {
            throw WalletTransferError.transferFailed(
                reason: "Recipient receive method is no longer available. Reselect how they receive the money."
            )
        }

        let type = (method.type ?? "").uppercased()
        let brand = (method.brand ?? "").uppercased()

        if type.contains("CARD") || brand.contains("VISA") || brand.contains("MASTERCARD") || brand.contains("AMEX") {
            throw WalletTransferError.transferFailed(
                reason: "Cards cannot receive Send Money. Deliver to the member's mobile money, local bank, or SWIFT route."
            )
        }

        guard method.appUserReceiveRouteVerified == true,
              method.accountRouteVerified == true else {
            throw WalletTransferError.transferFailed(
                reason: "The selected receive route is not provider-verified. Ask the member to update their receive routes."
            )
        }

        if type.contains("MOBILE") {
            return AppUserReceiveRoute(destinationType: "MOBILE_MONEY", providerChannel: "MOBILE_MONEY")
        }

        if type.contains("BANK") || type.contains("ACCOUNT") {
            let isSwift = method.providerChannel == "SWIFT" || type.contains("SWIFT")
            return AppUserReceiveRoute(
                destinationType: "BANK",
                providerChannel: isSwift ? "SWIFT" : "BANK_ACCOUNT"
            )
        }

        throw WalletTransferError.transferFailed(
            reason: "Recipient receive method is not supported. Use mobile money, local bank, or SWIFT."
        )
    }

    func sendToBeneficiary(
        beneficiary: BeneficiaryRecord,
        amount: Double,
        currency: String,
        note: String,
        fundingSourceType: String = "",
        fundingPaymentMethodId: String? = nil,
        localQuote: WalletQuoteRecord? = nil,
        clientRequestId: String? = nil
    ) async throws -> WalletTransferSubmissionResult {
        // Fail closed at the repository boundary — never rely only on UI gates.
        if isBankBeneficiary(beneficiary) {
            guard beneficiary.hasServerVerifiedStatus,
                  beneficiary.accountRouteVerified == true else {
                throw WalletTransferError.invalidBeneficiary(
                    reason: "This bank recipient needs verification before sending money."
                )
            }
        } else {
            guard beneficiary.isMobileMoneyRecipientReadyToSend else {
                throw WalletTransferError.invalidBeneficiary(
                    reason: beneficiary.isProviderRouteVerificationPending
                        ? "This mobile money recipient is still pending provider confirmation. Check again before sending."
                        : "This mobile money recipient needs verification before sending money."
                )
            }
        }

        let beneficiaryPayload = try buildBeneficiaryPayload(from: beneficiary)
        let deliveryRoute: String
        if isBankBeneficiary(beneficiary) {
            deliveryRoute = resolvedBankProviderChannel(for: beneficiary) == "SWIFT" ? "SWIFT" : "BANK"
        } else {
            deliveryRoute = "MOBILE_MONEY"
        }

        var payload: [String: Any] = [
            "recipientBeneficiary": beneficiaryPayload,
            "amount": amount,
            "fundingSourceType": fundingSourceType,
            "destinationRoute": deliveryRoute,
            "destinationType": deliveryRoute
        ]
        // The saved recipient id travels inside recipientBeneficiary. A top-level
        // recipientId marks an App User send, and the server's card, bank and
        // mobile money funding paths reject beneficiary sends that carry one.
        if !isBankBeneficiary(beneficiary) {
            // Server also enforces this; keep iOS aligned so outage/route-only
            // recipients re-resolve before the sender is charged.
            let reuseSavedRecipientVerification = beneficiary.canReuseSavedMobileMoneyVerificationAtSend
            let verificationMap = try await FunctionsService.shared.callMap(
                function: .createBeneficiaryVerification,
                data: [
                    "verificationPurpose": "TRANSFER",
                    "recipientBeneficiary": beneficiaryPayload,
                    "amount": amount,
                    "reuseSavedRecipientVerification": reuseSavedRecipientVerification
                ],
                requiresAppCheck: true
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
            payload["beneficiaryVerificationId"] = verificationId
        }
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
        attachLocalQuote(to: &payload, quote: localQuote)
        if let clientRequestId = clientRequestId?.trimmedNonEmpty {
            payload["clientRequestId"] = clientRequestId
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
        note: String,
        fundingSourceType: String = "",
        fundingPaymentMethodId: String? = nil,
        localQuote: WalletQuoteRecord? = nil,
        clientRequestId: String? = nil
    ) async throws -> WalletTransferSubmissionResult {
        let recipientId = recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipientId.isEmpty else {
            throw WalletTransferError.invalidRecipient
        }

        let normalizedFunding = fundingSourceType
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let resolvedFundingSourceType: String
        if normalizedFunding.isEmpty ||
            normalizedFunding == "WALLET" ||
            normalizedFunding == "PROVIDER_HOSTED_WALLET" ||
            normalizedFunding == "HOSTED_WALLET" ||
            normalizedFunding == "BALANCE" ||
            normalizedFunding == "STORED_BALANCE" {
            // Debiting a stored app balance is blocked while custody is off.
            try assertStoredBalanceAllowed(operation: "withdraw")
            resolvedFundingSourceType = normalizedFunding.isEmpty ? "WALLET" : normalizedFunding
        } else {
            resolvedFundingSourceType = normalizedFunding
        }

        let methodId = paymentMethod.id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let externalAccountId = paymentMethod.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipientMethodIdentifier = methodId ?? ""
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

        if resolvedDestinationType == "CARD" {
            let isExternalSendMoneyFunding =
                resolvedFundingSourceType == "EXTERNAL_CARD" ||
                resolvedFundingSourceType == "EXTERNAL_BANK" ||
                resolvedFundingSourceType == "EXTERNAL_MOBILE_MONEY"
            if isExternalSendMoneyFunding || !WalletProductReleasePolicy.allowsStoredBalance {
                // Cards are Stripe withdraw/seller destinations only — not Afriex Send Money receive.
                throw WalletTransferError.transferFailed(
                    reason: "Cards cannot receive Send Money. Deliver to the member's mobile money, local bank, or SWIFT route instead."
                )
            }
        }

        let payoutReadyStripe = paymentMethod.payoutReady == true || !(externalAccountId?.isEmpty ?? true)
        let hasAfriexDestination =
            paymentMethod.providerDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            paymentMethod.afriexDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            paymentMethod.destinationId?.trimmedNonEmpty != nil
        let payoutReadyAfriexBank =
            resolvedDestinationType == "BANK" &&
            hasAfriexDestination &&
            paymentMethod.providerDestinationVerified != false
        let payoutReady = payoutReadyStripe || payoutReadyAfriexBank
        if resolvedDestinationType != "WALLET" && !payoutReady {
            let reason = resolvedDestinationType == "CARD" ?
                "This card is not configured for Stripe withdrawals yet." :
                "This bank is not configured for withdrawals yet. Activate the bank route in Payment Methods."
            throw WalletTransferError.transferFailed(reason: reason)
        }

        var payload: [String: Any] = [
            "recipientId": recipientId,
            "recipientPaymentMethodId": recipientMethodIdentifier,
            "amount": amount,
            "fundingSourceType": resolvedFundingSourceType,
            "destinationType": resolvedDestinationType
        ]
        if let fundingPaymentMethodId, !fundingPaymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["fundingPaymentMethodId"] = fundingPaymentMethodId
            payload["fundingSourceId"] = fundingPaymentMethodId
        }
        if let transferNote = note.trimmedNonEmpty {
            payload["note"] = transferNote
        }
        if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.uppercased()
        }
        attachLocalQuote(to: &payload, quote: localQuote)
        if let clientRequestId = clientRequestId?.trimmedNonEmpty {
            payload["clientRequestId"] = clientRequestId
        }
        let usesHostedOrExternalAfriexQueue =
            resolvedFundingSourceType == "PROVIDER_HOSTED_WALLET" ||
            resolvedFundingSourceType == "EXTERNAL_BANK" ||
            resolvedFundingSourceType == "EXTERNAL_MOBILE_MONEY" ||
            payoutReadyAfriexBank
        // EXTERNAL_CARD remains Stripe-path for card payouts; do not force Afriex queue for cards.
        let provider: TransferSubmissionProvider =
            (usesHostedOrExternalAfriexQueue && resolvedDestinationType != "CARD") ? .afriexMobileMoney : .generic
        return try await submitTransfer(
            payload: payload,
            defaultMessage: "Payout submitted.",
            requiresPayoutRequestId: provider == .afriexMobileMoney,
            provider: provider
        )
    }

    func fetchTransferReceipt(
        payoutRequestId: String,
        draft: WalletTransferReceiptRecord? = nil
    ) async throws -> WalletTransferReceiptRecord {
        let cleanPayoutRequestId = payoutRequestId.trimmingCharacters(in: .whitespacesAndNewlines)
        if shouldPollAfriexTransferStatus(payoutRequestId: cleanPayoutRequestId, receipt: draft) {
            _ = try? await afriexLiveModeRepository.pollTransactionStatus(
                payoutRequestId: cleanPayoutRequestId
            )
        }

        var payload: [String: Any] = [
            "payoutRequestId": cleanPayoutRequestId
        ]
        if let draft {
            payload["draft"] = serializeTransferReceiptDraft(draft)
        }
        let map = try await FunctionsService.shared.callMap(
            function: .getWalletTransferReceipt,
            data: payload,
            requiresAppCheck: true
        )
        let receiptMap = (map["receipt"] as? [String: Any]) ?? map
        return try parseTransferReceipt(receiptMap, draft: draft)
    }

    private func shouldPollAfriexTransferStatus(
        payoutRequestId: String,
        receipt: WalletTransferReceiptRecord?
    ) -> Bool {
        guard !payoutRequestId.isEmpty else { return false }
        guard let receipt else { return false }
        // App-user sends are fulfilled through the recipient's saved Afriex bank
        // or mobile-money route, so they need the same provider-status refresh.
        guard receipt.lane == .mobileMoney || receipt.lane == .bankAccount || receipt.lane == .appUser else { return false }
        guard !receipt.progressState.isTerminal else { return false }

        let normalizedStatus = receipt.status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedProviderStatus = receipt.providerStatus?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? ""
        let hasProviderReference = receipt.providerReference?.trimmedNonEmpty != nil
        let providerPendingStates: Set<String> = [
            "PENDING",
            "PENDING_PROVIDER",
            "PROCESSING",
            "PROCESSING_PROVIDER",
            "IN_PROGRESS",
        ]
        let statusLooksPending =
            hasProviderReference ||
            providerPendingStates.contains(normalizedStatus) ||
            providerPendingStates.contains(normalizedProviderStatus)
        guard statusLooksPending else { return false }

        if let updatedAt = receipt.updatedAt {
            let statusAge = Date().timeIntervalSince(updatedAt)
            if statusAge < 15 {
                return false
            }
        }

        return true
    }

    func sendTransferReceipt(
        payoutRequestId: String?,
        receipt: WalletTransferReceiptRecord,
        channels: [String] = ["EMAIL", "SMS"]
    ) async throws -> WalletTransferReceiptDeliveryResult {
        var payload: [String: Any] = [
            "channels": channels,
            "draft": serializeTransferReceiptDraft(receipt)
        ]
        if let payoutRequestId = payoutRequestId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !payoutRequestId.isEmpty {
            payload["payoutRequestId"] = payoutRequestId
        }
        let map = try await FunctionsService.shared.callMap(
            function: .sendWalletTransferReceipt,
            data: payload,
            requiresAppCheck: true
        )
        return WalletTransferReceiptDeliveryResult(
            deliveredChannels: map.stringArray(keys: ["deliveredChannels"]),
            skippedChannels: map.stringArray(keys: ["skippedChannels"]),
            message: map.string(keys: ["message"]) ?? "Receipt delivery update unavailable."
        )
    }

    private func submitTransfer(
        payload: [String: Any],
        defaultMessage: String,
        requiresPayoutRequestId: Bool = false,
        provider: TransferSubmissionProvider = .generic,
        callable: CallableFunction = .initiateTransfer
    ) async throws -> WalletTransferSubmissionResult {
        do {
            let normalizedPayload = try await normalizeTransferFundingPayload(payload)
            if let localQuote = normalizedPayload["localQuote"] as? [String: Any],
               let expiresAtMs = (localQuote["expiresAtMs"] as? NSNumber)?.int64Value,
               Int64(Date().timeIntervalSince1970 * 1000) >= expiresAtMs {
                throw WalletTransferError.transferFailed(reason: "This quote has expired. Refresh the quote before sending.")
            }
            let map = try await FunctionsService.shared.callMap(
                function: callable,
                data: normalizedPayload
            )
            let data = (map["data"] as? [String: Any]) ?? map
            let success = data.bool(keys: ["success"], fallback: true)
            if !success {
                let message = data.string(keys: ["message", "error"]) ?? "Transfer could not be completed."
                throw WalletTransferError.transferFailed(reason: message)
            }

            let payoutRequestId = data.string(keys: ["payoutRequestId"])?.trimmedNonEmpty
                ?? map.string(keys: ["payoutRequestId"])?.trimmedNonEmpty
            if requiresPayoutRequestId, payoutRequestId == nil {
                throw WalletTransferError.transferFailed(
                    reason: "We couldn't confirm whether this transfer went through. Check Activity or contact support before sending again."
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
            // A send locked for funding reconciliation can arrive as UNAVAILABLE. Its "do not retry,
            // contact support" text must reach the customer instead of the generic unknown-outcome
            // message used for network failures, together with the payment reference it asks for.
            if nsError.domain == FunctionsErrorDomain,
               let backendMessage = parseFunctionsBackendMessage(from: nsError) {
                let details = nsError.userInfo["details"] as? [String: Any]
                let isReconciliationLock = details?.string(keys: ["reasonCode"]) == "FUNDING_RECONCILIATION_REQUIRED"
                    || backendMessage.localizedCaseInsensitiveContains("contact support with your payment reference")
                if isReconciliationLock {
                    if let reference = details?.string(keys: ["payoutRequestId"])?.trimmedNonEmpty {
                        throw WalletTransferError.transferFailed(reason: "\(backendMessage)\n\nPayment reference: \(reference)")
                    }
                    throw WalletTransferError.transferFailed(reason: backendMessage)
                }
            }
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

    private func normalizeTransferFundingPayload(_ payload: [String: Any]) async throws -> [String: Any] {
        var normalizedPayload = payload
        let fundingSourceType = [
            "fundingSourceType",
            "fundingType",
            "fundingTypeSource",
            "fundingSource",
            "funding_source_type",
            "FundingSourceType",
            "FundingTypeSource"
        ].compactMap { key in
            (payload[key] as? String)?.trimmedNonEmpty
        }.first
        guard let fundingSourceType else {
            throw WalletTransferError.transferFailed(reason: "Select a saved funding method before sending.")
        }

        let canonicalFundingSourceType = fundingSourceType
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .uppercased()

        let allowedExternalFunding: Set<String> = [
            "EXTERNAL_CARD",
            "EXTERNAL_BANK",
            "EXTERNAL_MOBILE_MONEY"
        ]
        let storedBalanceSources: Set<String> = [
            "WALLET",
            "PROVIDER_HOSTED_WALLET",
            "HOSTED_WALLET",
            "BALANCE",
            "STORED_BALANCE"
        ]

        if !WalletProductReleasePolicy.allowsStoredBalance {
            if storedBalanceSources.contains(canonicalFundingSourceType) {
                throw WalletTransferError.transferFailed(
                    reason: WalletProductReleasePolicy.walletFundingUnavailableMessage
                )
            }
            guard allowedExternalFunding.contains(canonicalFundingSourceType) else {
                throw WalletTransferError.transferFailed(
                    reason: "Unsupported funding method. Use a charge-ready card, a verified US bank (ACH), or mobile money."
                )
            }
        } else if !storedBalanceSources.contains(canonicalFundingSourceType),
                  !allowedExternalFunding.contains(canonicalFundingSourceType) {
            throw WalletTransferError.transferFailed(
                reason: "Unsupported funding method. Use a charge-ready card, local bank, mobile money, or available balance."
            )
        }

        if canonicalFundingSourceType == "EXTERNAL_MOBILE_MONEY",
           let rail = transferDeliveryRail(payload),
           rail == "BANK" || rail == "SWIFT" {
            throw WalletTransferError.transferFailed(
                reason: "Mobile money funding is not available for bank or SWIFT delivery. Use a charge-ready card or a verified US bank (ACH)."
            )
        }

        normalizedPayload["fundingSourceType"] = canonicalFundingSourceType
        normalizedPayload["fundingType"] = canonicalFundingSourceType
        normalizedPayload["fundingTypeSource"] = canonicalFundingSourceType
        normalizedPayload["fundingSource"] = canonicalFundingSourceType

        if let fundingPaymentMethodId =
            (payload["fundingPaymentMethodId"] as? String)?.trimmedNonEmpty ??
            (payload["fundingSourceId"] as? String)?.trimmedNonEmpty ??
            (payload["paymentMethodId"] as? String)?.trimmedNonEmpty {
            normalizedPayload["fundingPaymentMethodId"] = fundingPaymentMethodId
            normalizedPayload["fundingSourceId"] = fundingPaymentMethodId
            if allowedExternalFunding.contains(canonicalFundingSourceType) {
                try await assertExternalFundingMethodReady(
                    fundingSourceType: canonicalFundingSourceType,
                    paymentMethodId: fundingPaymentMethodId
                )
            }
        } else if allowedExternalFunding.contains(canonicalFundingSourceType) {
            throw WalletTransferError.transferFailed(reason: "Select a saved funding method before sending.")
        }
        return normalizedPayload
    }

    /// Re-validates funding method from Firestore so UI selection alone cannot bypass rail rules.
    private func assertExternalFundingMethodReady(
        fundingSourceType: String,
        paymentMethodId: String
    ) async throws {
        let uid = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else {
            throw WalletTransferError.transferFailed(reason: "Please log in again.")
        }

        let snap = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)
            .document(paymentMethodId)
            .getDocument()
        guard snap.exists, let data = snap.data() else {
            throw WalletTransferError.transferFailed(reason: "Selected funding method was not found.")
        }

        let type = (data.string(keys: ["type", "methodType"]) ?? "").uppercased()
        let brand = (data.string(keys: ["brand"]) ?? "").uppercased()
        let channel = (data.string(keys: ["providerChannel", "afriexProviderChannel"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let country = data.string(keys: ["country", "cardCountry"]) ?? ""

        switch fundingSourceType {
        case "EXTERNAL_CARD":
            let looksCard = type.contains("CARD") || brand.contains("VISA") || brand.contains("MASTERCARD") || brand.contains("AMEX")
            guard looksCard else {
                throw WalletTransferError.transferFailed(reason: "Selected funding method is not a card.")
            }
            let hasChargePm =
                data.string(keys: ["chargePaymentMethodId", "stripePaymentMethodId"])?.trimmedNonEmpty != nil
            guard hasChargePm else {
                throw WalletTransferError.transferFailed(
                    reason: "Link this card for Stripe charges in Payment Methods before funding Send Money."
                )
            }
            if data.bool(keys: ["requiresRelinkForCharges"], fallback: false) {
                throw WalletTransferError.transferFailed(
                    reason: "Re-link this card in Payment Methods before using it to fund Send Money."
                )
            }

        case "EXTERNAL_BANK":
            let looksBank = type.contains("BANK") || type.contains("ACCOUNT")
            guard looksBank else {
                throw WalletTransferError.transferFailed(reason: "Selected funding method is not a bank account.")
            }
            if channel == "SWIFT" || channel == "WIRE" {
                throw WalletTransferError.transferFailed(
                    reason: "SWIFT banks cannot fund Send Money—SWIFT is payout-only. Use a charge-ready card, a verified US bank (ACH), or mobile money."
                )
            }
            guard Self.isUnitedStatesCountry(country) else {
                throw WalletTransferError.transferFailed(
                    reason: "Bank funding is available for verified US bank accounts (ACH) only. Fund with a charge-ready card or mobile money."
                )
            }
            let achStatus = (data.string(keys: ["chargeSourceStatus", "achVerificationStatus"]) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let hasAchSource = data.string(keys: ["chargeSourceId", "stripeBankAccountId"])?.trimmedNonEmpty != nil
            guard hasAchSource, achStatus == "verified" else {
                throw WalletTransferError.transferFailed(
                    reason: "Verify this US bank for ACH in Payment Methods before funding Send Money."
                )
            }

        case "EXTERNAL_MOBILE_MONEY":
            let looksMM = type.contains("MOBILE")
            guard looksMM else {
                throw WalletTransferError.transferFailed(reason: "Selected funding method is not mobile money.")
            }
            let verification = (data.string(keys: ["verificationStatus"]) ?? "").uppercased()
            let ownershipVerified = data.bool(keys: ["phoneOwnershipVerified"], fallback: false)
            guard ownershipVerified, verification == "VERIFIED" else {
                throw WalletTransferError.transferFailed(
                    reason: "Complete mobile money verification in Payment Methods before funding."
                )
            }
            let canonicalCountry = CountryDirectory.canonicalGlobalCountry(from: country)
                ?? MobileMoneyCountryProfile.profile(for: country)?.country
                ?? country
            guard !canonicalCountry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WalletTransferError.transferFailed(
                    reason: "This mobile money method needs a supported collection country."
                )
            }
            let depositOk = MobileMoneyCountryProfile.mobileMoneyDepositCountries.contains {
                $0.caseInsensitiveCompare(canonicalCountry) == .orderedSame
                    || CountryDirectory.regionCode(forCountryName: $0)?.uppercased()
                        == CountryDirectory.regionCode(forCountryName: canonicalCountry)?.uppercased()
            }
            guard depositOk else {
                throw WalletTransferError.transferFailed(
                    reason: MobileMoneyCountryProfile.mobileMoneyDepositUnavailableMessage(for: canonicalCountry)
                )
            }

        default:
            break
        }
    }

    static func isUnitedStatesCountry(_ country: String?) -> Bool {
        let trimmed = (country ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let upper = trimmed.uppercased()
        if upper == "US" || upper == "USA" || upper == "UNITED STATES" || upper == "UNITED STATES OF AMERICA" {
            return true
        }
        return CountryDirectory.regionCode(forCountryName: trimmed)?.uppercased() == "US"
    }

    /// Delivery rail inferred from the transfer payload: MOBILE_MONEY, BANK, SWIFT, or nil.
    private func transferDeliveryRail(_ payload: [String: Any]) -> String? {
        var candidates: [String] = []
        for key in ["providerChannel", "destinationType", "afriexPayoutRoute", "route"] {
            if let value = (payload[key] as? String)?.trimmedNonEmpty { candidates.append(value) }
        }
        if let beneficiary = payload["recipientBeneficiary"] as? [String: Any] {
            for key in ["providerChannel", "type", "afriexPayoutRoute", "route"] {
                if let value = (beneficiary[key] as? String)?.trimmedNonEmpty { candidates.append(value) }
            }
        }
        let normalized = candidates.map {
            $0.replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_").uppercased()
        }
        if normalized.contains(where: { $0 == "SWIFT" || $0 == "WIRE" }) { return "SWIFT" }
        if normalized.contains(where: { $0 == "BANK" || $0 == "BANK_ACCOUNT" }) { return "BANK" }
        if normalized.contains(where: { $0 == "MOBILE_MONEY" || $0 == "MOBILEMONEY" }) { return "MOBILE_MONEY" }
        return nil
    }

    private func isLocalBankFundingCountry(_ country: String) -> Bool {
        let trimmed = country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let canonical = CountryDirectory.canonicalGlobalCountry(from: trimmed)
            ?? MobileMoneyCountryProfile.profile(for: trimmed)?.country
            ?? trimmed
        if MobileMoneyCountryProfile.bankPayoutCountries.contains(where: {
            $0.caseInsensitiveCompare(canonical) == .orderedSame
        }) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.bankPayoutCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == region
        }
    }

    private func isSwiftOnlyFundingCountry(_ country: String) -> Bool {
        let trimmed = country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let canonical = CountryDirectory.canonicalGlobalCountry(from: trimmed)
            ?? MobileMoneyCountryProfile.profile(for: trimmed)?.country
            ?? trimmed
        if MobileMoneyCountryProfile.swiftOnlyPayoutCountries.contains(canonical) {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return MobileMoneyCountryProfile.swiftOnlyPayoutCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == region
        }
    }

    private func attachLocalQuote(to payload: inout [String: Any], quote: WalletQuoteRecord?) {
        guard let quote else { return }
        let sourceCurrency = quote.sourceCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let targetCurrency = quote.targetCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !sourceCurrency.isEmpty, !targetCurrency.isEmpty else { return }

        var localQuote: [String: Any] = [
            "rate": quote.rate,
            "sourceAmount": quote.sourceAmount,
            "sourceCurrency": sourceCurrency,
            "targetAmount": quote.recipientAmount,
            "targetCurrency": targetCurrency,
            "recipientAmount": quote.recipientAmount,
        ]
        if let corridorFeeAmount = quote.corridorFeeAmount {
            localQuote["corridorFeeAmount"] = corridorFeeAmount
        }
        if let corridorFeeCurrency = quote.corridorFeeCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
           !corridorFeeCurrency.isEmpty {
            localQuote["corridorFeeCurrency"] = corridorFeeCurrency.uppercased()
        }
        if let corridorFeeLabel = quote.corridorFeeLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !corridorFeeLabel.isEmpty {
            localQuote["corridorFeeLabel"] = corridorFeeLabel
        }
        if let totalDebitAmount = quote.totalDebitAmount {
            localQuote["totalDebitAmount"] = totalDebitAmount
        }
        if let totalDebitCurrency = quote.totalDebitCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
           !totalDebitCurrency.isEmpty {
            localQuote["totalDebitCurrency"] = totalDebitCurrency.uppercased()
        }
        if let pricingDisclosure = quote.pricingDisclosure?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pricingDisclosure.isEmpty {
            localQuote["pricingDisclosure"] = pricingDisclosure
        }
        if let capturedAtMs = quote.capturedAtMs {
            localQuote["fetchedAtMs"] = capturedAtMs
            localQuote["capturedAtMs"] = capturedAtMs
        }
        if let expiresAtMs = quote.effectiveExpiresAtMs {
            localQuote["expiresAtMs"] = expiresAtMs
        }
        if let fundingFeeAmount = quote.fundingFeeAmount {
            localQuote["fundingFeeAmount"] = fundingFeeAmount
        }
        if let transferFeeAmount = quote.transferFeeAmount {
            localQuote["transferFeeAmount"] = transferFeeAmount
        }
        if let fundingCollectionAmount = quote.fundingCollectionAmount {
            localQuote["fundingCollectionAmount"] = fundingCollectionAmount
        }
        if let fundingCollectionCurrency = quote.fundingCollectionCurrency?.trimmedNonEmpty {
            localQuote["fundingCollectionCurrency"] = fundingCollectionCurrency.uppercased()
        }
        if let quoteId = quote.quoteId?.trimmedNonEmpty {
            localQuote["quoteId"] = quoteId
            payload["quoteId"] = quoteId
        }
        payload["localQuote"] = localQuote
    }

    private func serializeTransferReceiptDraft(_ receipt: WalletTransferReceiptRecord) -> [String: Any] {
        var payload: [String: Any] = [
            "lane": receipt.lane.rawValue,
            "progressState": receipt.progressState.rawValue,
            "amount": receipt.amount,
            "currency": receipt.currency,
            "recipientName": receipt.recipientName,
            "deliveryMethod": receipt.deliveryMethod,
            "fundingMethod": receipt.fundingMethod,
            "status": receipt.status,
            "statusMessage": receipt.statusMessage,
            "createdAtMs": Int64(receipt.createdAt.timeIntervalSince1970 * 1000)
        ]
        if let payoutRequestId = receipt.payoutRequestId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !payoutRequestId.isEmpty {
            payload["payoutRequestId"] = payoutRequestId
        }
        if let localAmount = receipt.localAmount {
            payload["localAmount"] = localAmount
        }
        if let localCurrency = receipt.localCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
           !localCurrency.isEmpty {
            payload["localCurrency"] = localCurrency
        }
        if let transferFeeAmount = receipt.transferFeeAmount {
            payload["transferFeeAmount"] = transferFeeAmount
        }
        if let transferFeeCurrency = receipt.transferFeeCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
           !transferFeeCurrency.isEmpty {
            payload["transferFeeCurrency"] = transferFeeCurrency.uppercased()
        }
        if let totalDebitAmount = receipt.totalDebitAmount {
            payload["totalDebitAmount"] = totalDebitAmount
        }
        if let totalDebitCurrency = receipt.totalDebitCurrency?.trimmingCharacters(in: .whitespacesAndNewlines),
           !totalDebitCurrency.isEmpty {
            payload["totalDebitCurrency"] = totalDebitCurrency.uppercased()
        }
        if let recipientDetail = receipt.recipientDetail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recipientDetail.isEmpty {
            payload["recipientDetail"] = recipientDetail
        }
        if let recipientCountry = receipt.recipientCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recipientCountry.isEmpty {
            payload["recipientCountry"] = recipientCountry
        }
        if let deliveryRoute = receipt.deliveryRoute?.trimmingCharacters(in: .whitespacesAndNewlines),
           !deliveryRoute.isEmpty {
            payload["deliveryRoute"] = deliveryRoute
        }
        if let recipientGets = receipt.recipientGets?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recipientGets.isEmpty {
            payload["recipientGets"] = recipientGets
        }
        if let customerName = receipt.customerName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customerName.isEmpty {
            payload["customerName"] = customerName
        }
        if let customerEmail = receipt.customerEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customerEmail.isEmpty {
            payload["customerEmail"] = customerEmail
        }
        if let customerPhone = receipt.customerPhone?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customerPhone.isEmpty {
            payload["customerPhone"] = customerPhone
        }
        if let reference = receipt.reference?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reference.isEmpty {
            payload["reference"] = reference
        }
        if let providerReference = receipt.providerReference?.trimmingCharacters(in: .whitespacesAndNewlines),
           !providerReference.isEmpty {
            payload["providerReference"] = providerReference
        }
        if let providerStatus = receipt.providerStatus?.trimmingCharacters(in: .whitespacesAndNewlines),
           !providerStatus.isEmpty {
            payload["providerStatus"] = providerStatus
        }
        if let updatedAt = receipt.updatedAt {
            payload["updatedAtMs"] = Int64(updatedAt.timeIntervalSince1970 * 1000)
        }
        return payload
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
        if normalized.contains("invalid_business_api_request") { return true }
        if normalized.contains("business api request") { return true }
        if normalized.contains("active-conf") { return true }
        if normalized.contains("processor not found") { return true }
        if normalized.contains("provider") && normalized.contains("payout") { return true }
        if normalized.contains("payout") && normalized.contains("not enabled") { return true }
        if normalized.contains("payout") && normalized.contains("not supported") { return true }
        if normalized.contains("route") && normalized.contains("not enabled") { return true }
        if normalized.contains("route") && normalized.contains("unavailable") { return true }
        if normalized.contains("temporarily paused") { return true }
        if normalized.contains("country") && normalized.contains("not supported") { return true }
        if normalized.contains("corridor") &&
            (normalized.contains("not enabled") || normalized.contains("not supported") || normalized.contains("temporarily paused")) {
            return true
        }
        return false
    }

    private func parseBeneficiaryVerificationResult(from map: [String: Any]) -> BeneficiaryVerificationResult {
        let data = (map["data"] as? [String: Any]) ?? map
        let providerData = data.dictionary(keys: ["provider"]) ?? [:]
        let amlData = data.dictionary(keys: ["aml"])
        let aml: BeneficiaryAmlVerification? = amlData.map { amlPayload in
            BeneficiaryAmlVerification(
                provider: amlPayload.string(keys: ["provider"]),
                enabled: amlPayload.optionalBool(keys: ["enabled"]),
                screened: amlPayload.optionalBool(keys: ["screened"]),
                blocked: amlPayload.optionalBool(keys: ["blocked"]),
                status: amlPayload.string(keys: ["status"]),
                reasonCode: amlPayload.string(keys: ["reasonCode"]),
                reasonMessage: sanitizePartnerFacingText(amlPayload.string(keys: ["reasonMessage", "message"])),
                matchCount: amlPayload.int(keys: ["matchCount"]),
                topMatchName: amlPayload.string(keys: ["topMatchName"]),
                rawStatus: amlPayload.string(keys: ["rawStatus"])
            )
        }

        let status = data.string(keys: ["status"])
        let normalizedStatus = (status ?? "").uppercased()
        // Only an explicit provider pass creates a recipient; missing signals fail closed.
        var canProceed = data.optionalBool(keys: ["canProceed", "verified"])
        if aml?.blocked == true {
            canProceed = false
        }
        if canProceed == nil, !normalizedStatus.isEmpty {
            canProceed = [
                "VERIFIED", "MATCHED", "APPROVED", "SUCCESS", "CONFIRMED", "ROUTE_CONFIRMED", "PASSED"
            ].contains(normalizedStatus)
        }

        return BeneficiaryVerificationResult(
            verificationId: data.string(keys: ["verificationId"]),
            canProceed: canProceed ?? false,
            accountRouteVerified: data.optionalBool(keys: ["accountRouteVerified", "routeVerified"]),
            status: status,
            matchLevel: data.string(keys: ["matchLevel"]),
            reasonCode: data.string(keys: ["reasonCode"]),
            reasonMessage: sanitizePartnerFacingText(data.string(keys: ["reasonMessage", "message"])),
            provider: providerData.string(keys: ["providerName", "name"]) ?? data.string(keys: ["provider"]),
            // The verification callables return these at the top level; recipientName
            // is the provider's name only when accountNameVerified is true.
            providerAccountName: providerData.string(keys: ["providerAccountName", "recipientName"])
                ?? data.string(keys: ["providerResolvedName"])
                ?? (data.optionalBool(keys: ["accountNameVerified"]) == true ? data.string(keys: ["recipientName"]) : nil),
            providerInstitutionName: providerData.string(keys: ["resolvedInstitutionName", "institutionName", "predictedProvider"])
                ?? data.string(keys: ["institutionName"]),
            providerInstitutionCode: providerData.string(keys: ["resolvedInstitutionCode", "institutionCode"])
                ?? data.string(keys: ["institutionCode"]),
            aml: aml
        )
    }

    private func parseAgentCustomerLookup(_ data: [String: Any]) throws -> AgentCustomerLookupRecord {
        let customerUserId = data.string(keys: ["customerUserId", "uid", "userId"])
        let customerType = AgentCustomerLookupType(
            rawValue: (data.string(keys: ["customerType"]) ?? "").uppercased()
        ) ?? (customerUserId == nil ? .walkInCustomer : .walletCustomer)

        let authMode = AgentCustomerWithdrawalAuthMode(
            rawValue: (data.string(keys: ["authMode"]) ?? "").uppercased()
        ) ?? .phoneOtp
        let allowedModes = data.stringArray(keys: ["allowedModes"]).compactMap {
            AgentCustomerLookupMode(rawValue: $0.uppercased())
        }
        let inferredAllowedModes: [AgentCustomerLookupMode]
        if !allowedModes.isEmpty {
            inferredAllowedModes = allowedModes
        } else if customerUserId != nil {
            inferredAllowedModes = [
                .walletDeposit,
                data.bool(keys: ["withdrawalEnabled", "canWithdraw"], fallback: true) ? .walletWithdrawal : nil
            ].compactMap { $0 }
        } else {
            inferredAllowedModes = []
        }

        return AgentCustomerLookupRecord(
            customerType: customerType,
            customerUserId: customerUserId,
            maskedName: data.string(keys: ["maskedName", "customerMaskedName", "name"]) ?? "Customer",
            maskedPhoneNumber: data.string(keys: ["maskedPhoneNumber", "customerMaskedPhone", "phoneNumber"]) ?? "Hidden",
            walletCurrency: data.string(keys: ["walletCurrency", "currency"]) ?? "USD",
            maxWithdrawableAmount: data.double(keys: ["maxWithdrawableAmount", "maxAmount", "availableAmount"]) ?? 0,
            withdrawalEnabled: data.bool(keys: ["withdrawalEnabled", "canWithdraw"], fallback: true),
            authMode: authMode,
            allowedModes: inferredAllowedModes,
            riskFlags: data.stringArray(keys: ["riskFlags"])
        )
    }

    private func parseAgentCustomerWithdrawalSession(
        _ data: [String: Any],
        fallbackSessionId: String? = nil
    ) throws -> AgentCustomerWithdrawalSessionRecord {
        guard let id = data.string(keys: ["sessionId", "payoutRequestId", "id"]) ?? fallbackSessionId else {
            throw WalletTransferError.transferFailed(reason: "Withdrawal session id was not returned.")
        }

        let flowStage = AgentCustomerWithdrawalFlowStage(
            rawValue: (data.string(keys: ["flowStage", "stage"]) ?? "").uppercased()
        ) ?? .phoneCaptured
        let authMode = AgentCustomerWithdrawalAuthMode(
            rawValue: (data.string(keys: ["authMode"]) ?? "").uppercased()
        ) ?? .phoneOtp

        return AgentCustomerWithdrawalSessionRecord(
            id: id,
            status: data.string(keys: ["status"]) ?? "PENDING",
            flowStage: flowStage,
            authMode: authMode,
            agentId: data.string(keys: ["agentId"]) ?? "",
            customerUserId: data.string(keys: ["customerUserId", "uid", "userId"]) ?? "",
            maskedCustomerName: data.string(keys: ["maskedName", "customerMaskedName", "name"]) ?? "",
            maskedPhoneNumber: data.string(keys: ["maskedPhoneNumber", "customerMaskedPhone", "phoneNumber"]) ?? "",
            amount: data.double(keys: ["amount", "walletDebitedAmount"]) ?? 0,
            currency: data.string(keys: ["currency", "walletCurrency"]) ?? "",
            localAmount: data.double(keys: ["localAmount"]),
            localCurrency: data.string(keys: ["localCurrency"]),
            providerReference: data.string(keys: ["providerReference"]),
            otpExpiresAt: data.date(keys: ["otpExpiresAt", "otpExpiresAtMs"]),
            cashHandoverExpiresAt: data.date(keys: ["cashHandoverExpiresAt", "cashHandoverExpiresAtMs", "fundsReservationExpiresAt"]),
            riskFlags: data.stringArray(keys: ["riskFlags"]),
            failureReason: data.string(keys: ["failureReason", "reason", "error"])
        )
    }

    private func parseAgentCustomerMobileMoneyCollectionSession(
        _ data: [String: Any],
        fallbackSessionId: String? = nil
    ) throws -> AgentCustomerMobileMoneyCollectionSessionRecord {
        guard let id = data.string(keys: ["sessionId", "payoutRequestId", "id"]) ?? fallbackSessionId else {
            throw WalletTransferError.transferFailed(reason: "Collection session id was not returned.")
        }

        let flowStage = AgentCustomerMobileMoneyCollectionFlowStage(
            rawValue: (data.string(keys: ["flowStage", "stage"]) ?? "").uppercased()
        ) ?? .collectionPending
        let customerType = AgentCustomerLookupType(
            rawValue: (data.string(keys: ["customerType"]) ?? "").uppercased()
        ) ?? .walkInCustomer

        return AgentCustomerMobileMoneyCollectionSessionRecord(
            id: id,
            status: data.string(keys: ["status"]) ?? "PENDING",
            flowStage: flowStage,
            agentId: data.string(keys: ["agentId"]) ?? "",
            customerUserId: data.string(keys: ["customerUserId", "uid", "userId"]),
            customerType: customerType,
            maskedCustomerName: data.string(keys: ["maskedName", "customerMaskedName", "name"]) ?? "",
            maskedPhoneNumber: data.string(keys: ["maskedPhoneNumber", "customerMaskedPhone", "phoneNumber"]) ?? "",
            amount: data.double(keys: ["amount", "walletCreditedAmount"]) ?? 0,
            currency: data.string(keys: ["currency", "walletCurrency"]) ?? "",
            localAmount: data.double(keys: ["localAmount"]),
            localCurrency: data.string(keys: ["localCurrency"]),
            providerReference: data.string(keys: ["providerReference", "providerTransferId"]),
            providerStatus: data.string(keys: ["providerStatus"]),
            providerMessage: data.string(keys: ["providerMessage"]),
            cashConfirmedAt: data.date(keys: ["cashConfirmedAt", "cashConfirmedAtMs"]),
            riskFlags: data.stringArray(keys: ["riskFlags"]),
            failureReason: data.string(keys: ["failureReason", "reason", "error"])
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

    private func parseTransferReceipt(
        _ data: [String: Any],
        draft: WalletTransferReceiptRecord? = nil
    ) throws -> WalletTransferReceiptRecord {
        let status = data.string(keys: ["status"]) ?? "PENDING_PROVIDER"

        // getWalletTransferReceipt returns status/sendLane/fundingSource only;
        // derive the client fields from them and keep the submitted draft's details.
        let lane: WalletTransferReceiptLane = {
            if let rawLane = data.string(keys: ["lane", "transferLane", "sendLane"]),
               let parsed = WalletTransferReceiptLane(
                   rawValue: rawLane.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
               ) {
                return parsed
            }
            return draft?.lane ?? .mobileMoney
        }()

        let progressState: WalletTransferReceiptProgressState = {
            if let rawProgress = data.string(keys: ["progressState", "lifecycleState"]),
               let parsed = WalletTransferReceiptProgressState(
                   rawValue: rawProgress.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
               ) {
                // Older servers could label a completed funding step as delivered.
                if parsed == .delivered && Self.receiptProgressState(forStatus: status) != .delivered {
                    return Self.receiptProgressState(forStatus: status)
                }
                return parsed
            }
            return Self.receiptProgressState(forStatus: status)
        }()

        let createdAt = data.date(keys: ["createdAt", "createdAtMs", "submittedAt", "submittedAtMs", "timestamp"])
            ?? draft?.createdAt
            ?? Date()
        let updatedAt = data.date(keys: ["updatedAt", "updatedAtMs", "processedAt", "processedAtMs", "lastUpdatedAt"])
        let amount = data.double(keys: ["amount"]) ?? draft?.amount ?? 0
        let currency = data.string(keys: ["currency"]) ?? draft?.currency ?? "USD"
        let recipientName = sanitizePartnerFacingText(data.string(keys: ["recipientName"]))
            ?? draft?.recipientName
            ?? "Recipient"
        let deliveryMethod = sanitizePartnerFacingText(data.string(keys: ["deliveryMethod"]))
            ?? draft?.deliveryMethod
            ?? (lane == .appUser ? "App member" : (lane == .bankAccount ? "Bank account" : "Mobile money"))
        let fundingMethod = sanitizePartnerFacingText(data.string(keys: ["fundingMethod"]))
            ?? draft?.fundingMethod
            ?? Self.receiptFundingLabel(forSource: data.string(keys: ["fundingSource", "fundingSourceType"]))
        let statusMessage = sanitizePartnerFacingText(data.string(keys: ["statusMessage", "message"])) ?? "Transfer update unavailable."
        let recipientAmount = data.double(keys: ["localAmount", "recipientAmount"])
        let recipientCurrency = data.string(keys: ["localCurrency", "recipientCurrency"])

        return WalletTransferReceiptRecord(
            id: data.string(keys: ["id", "receiptId", "payoutRequestId"]) ?? draft?.id ?? UUID().uuidString,
            payoutRequestId: data.string(keys: ["payoutRequestId"]) ?? draft?.payoutRequestId,
            lane: lane,
            progressState: progressState,
            amount: amount,
            currency: currency,
            transferFeeAmount: data.double(keys: ["transferFeeAmount", "corridorFeeAmount", "totalFee"]) ?? draft?.transferFeeAmount,
            transferFeeCurrency: data.string(keys: ["transferFeeCurrency", "corridorFeeCurrency"]) ?? draft?.transferFeeCurrency ?? currency,
            totalDebitAmount: data.double(keys: ["totalDebitAmount", "totalDebit"]) ?? draft?.totalDebitAmount,
            totalDebitCurrency: data.string(keys: ["totalDebitCurrency"]) ?? draft?.totalDebitCurrency ?? currency,
            localAmount: recipientAmount ?? draft?.localAmount,
            localCurrency: recipientCurrency ?? draft?.localCurrency,
            recipientName: recipientName,
            recipientDetail: draft?.recipientDetail ?? sanitizePartnerFacingText(data.string(keys: ["recipientDetail", "recipientPhone"])),
            recipientCountry: CountryDirectory.countryDisplayLabel(
                forCountryName: sanitizePartnerFacingText(
                    data.string(keys: ["recipientCountry", "country", "beneficiaryCountry", "destinationCountry"])
                )
            ) ?? draft?.recipientCountry,
            deliveryMethod: deliveryMethod,
            deliveryRoute: sanitizePartnerFacingText(data.string(keys: ["deliveryRoute", "routeDetail"])) ?? draft?.deliveryRoute,
            fundingMethod: fundingMethod,
            recipientGets: sanitizePartnerFacingText(data.string(keys: ["recipientGets"])) ?? draft?.recipientGets,
            customerName: sanitizePartnerFacingText(data.string(keys: ["customerName"])) ?? draft?.customerName,
            customerEmail: data.string(keys: ["customerEmail"]) ?? draft?.customerEmail,
            customerPhone: data.string(keys: ["customerPhone"]) ?? draft?.customerPhone,
            reference: data.string(keys: ["reference", "payoutRequestId"]) ?? draft?.reference,
            providerReference: data.string(keys: ["providerReference"]) ?? draft?.providerReference,
            status: status,
            providerStatus: data.string(keys: ["providerStatus"]),
            statusMessage: statusMessage,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// Mirrors the backend's receipt statusLabel mapping (buildTransferReceiptPayload).
    static func receiptProgressState(forStatus rawStatus: String) -> WalletTransferReceiptProgressState {
        let status = rawStatus.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status == "RETURNED" || status == "REFUNDED" || status == "REVERSED"
            || status.contains("RECONCILIATION_REQUIRED")
            || status.contains("FAIL") || status.contains("CANCEL") || status.contains("DECLINE") {
            return .failed
        }
        if ["COMPLETED", "SUCCESS", "SUCCEEDED", "DELIVERED"].contains(status) {
            return .delivered
        }
        if status.contains("PROCESSING") || status.contains("IN_PROGRESS") || status.contains("FUNDING_COMPLETED") {
            return .inProgress
        }
        return .pending
    }

    private static func receiptFundingLabel(forSource rawSource: String?) -> String {
        switch (rawSource ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "EXTERNAL_CARD", "CARD": return "Card"
        case "EXTERNAL_BANK", "BANK": return "US bank account (ACH)"
        case "EXTERNAL_MOBILE_MONEY", "MOBILE_MONEY": return "Mobile money"
        case "WALLET": return "Saved balance"
        default: return "Funding method"
        }
    }

    private func parseTransaction(_ doc: QueryDocumentSnapshot) -> WalletTransactionRecord {
        let data = doc.data()
        let recipientInfo = data.dictionary(keys: ["recipientInfo", "recipient", "recipientBeneficiary", "beneficiary"]) ?? [:]
        let paymentMethod = data.dictionary(keys: ["paymentMethod", "recipientPaymentMethod"]) ?? [:]
        // Pending external collections retain the intended payout route here
        // until the payout request exists, so it remains in the right send loop.
        let transferIntent = data.dictionary(keys: ["transferIntent"]) ?? [:]
        func transactionString(keys: [String]) -> String? {
            data.string(keys: keys)
                ?? recipientInfo.string(keys: keys)
                ?? paymentMethod.string(keys: keys)
                ?? transferIntent.string(keys: keys)
        }
        let amount = data.double(keys: ["amount", "transactionAmount", "value", "netAmount"]) ?? 0
        let status = data.string(keys: ["status", "state"]) ?? "unknown"
        let type = data.string(keys: ["type", "transactionType", "source"]) ?? "transaction"
        let source = data.string(keys: ["source", "fundingSourceType", "destinationType"])
        let note = sanitizePartnerFacingText(data.string(keys: ["description", "note", "memo", "message", "reason"]))
        let title = sanitizePartnerFacingText(data.string(keys: ["title", "label", "name"])) ?? type
        let createdAt = data.date(keys: ["timestamp", "createdAt", "lastUpdatedAt", "processedAt", "updatedAt"])
        let destinationRoute = transactionString(keys: ["destinationRoute", "afriexPayoutRoute", "route", "recipientRoute", "recipientType", "type", "providerChannel", "afriexProviderChannel"])
        let normalizedRoute = destinationRoute?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_") ?? ""
        let usesExternalBeneficiaryRoute = [
            "BANK",
            "BANK_ACCOUNT",
            "LOCAL_BANK",
            "SWIFT",
            "WIRE",
            "MOBILE_MONEY",
            "MOBILEMONEY",
            "MM"
        ].contains(normalizedRoute)
        let explicitRecipientUserId = transactionString(keys: ["recipientUserId", "receiverId", "targetUserId", "toUserId"])
        let fallbackRecipientId = transactionString(keys: ["recipientId"])
        let recipientUserId = explicitRecipientUserId ?? (usesExternalBeneficiaryRoute ? nil : fallbackRecipientId)
        let beneficiaryId = transactionString(keys: ["beneficiaryId", "recipientBeneficiaryId", "id"]) ?? (usesExternalBeneficiaryRoute ? fallbackRecipientId : nil)
        let recipientCountry = CountryDirectory.countryDisplayLabel(
            forCountryName: sanitizePartnerFacingText(
                transactionString(keys: ["recipientCountry", "country", "beneficiaryCountry", "destinationCountry"])
            )
        )

        return WalletTransactionRecord(
            id: doc.documentID,
            title: title,
            type: type,
            amount: amount,
            status: status,
            source: source,
            createdAt: createdAt,
            note: note,
            recipientUserId: recipientUserId,
            recipientName: sanitizePartnerFacingText(transactionString(keys: ["recipientName", "receiverName", "targetUserName", "toUserName", "counterpartyName", "name", "registeredName", "accountHolderName"])),
            recipientCountry: recipientCountry,
            beneficiaryId: beneficiaryId,
            beneficiaryPhone: sanitizePartnerFacingText(transactionString(keys: ["beneficiaryPhone", "mobileNumber", "phone", "recipientPhone", "accountNumber", "bankAccountNumber", "fullAccountNumber"])),
            destinationRoute: destinationRoute,
            payoutRequestId: data.string(keys: ["payoutRequestId"]),
            collectionRequestId: data.string(keys: ["collectionRequestId"])
        )
    }

    /// Matches Android `consolidateTransferActivity`: one lifecycle row per payout /
    /// collection id so funding + delivery legs (and pending recovery rows) do not
    /// duplicate across iOS and Android recent activity.
    private func consolidateTransferActivity(
        _ transactions: [WalletTransactionRecord]
    ) -> [WalletTransactionRecord] {
        let normalized = transactions.map { tx -> WalletTransactionRecord in
            guard let collectionId = tx.collectionRequestId?.trimmedNonEmpty else { return tx }
            // Prefer the collection id as the shared lifecycle key (Android parity).
            if tx.payoutRequestId?.trimmedNonEmpty == nil || tx.payoutRequestId != collectionId {
                return WalletTransactionRecord(
                    id: tx.id,
                    title: tx.title,
                    type: tx.type,
                    amount: tx.amount,
                    status: tx.status,
                    source: tx.source,
                    createdAt: tx.createdAt,
                    note: tx.note,
                    recipientUserId: tx.recipientUserId,
                    recipientName: tx.recipientName,
                    recipientCountry: tx.recipientCountry,
                    beneficiaryId: tx.beneficiaryId,
                    beneficiaryPhone: tx.beneficiaryPhone,
                    destinationRoute: tx.destinationRoute,
                    payoutRequestId: collectionId,
                    collectionRequestId: collectionId
                )
            }
            return tx
        }

        var groups: [String: [WalletTransactionRecord]] = [:]
        var standalone: [WalletTransactionRecord] = []
        for tx in normalized {
            if let payoutId = tx.payoutRequestId?.trimmedNonEmpty {
                groups[payoutId, default: []].append(tx)
            } else {
                standalone.append(tx)
            }
        }

        let representatives = groups.values.compactMap { group -> WalletTransactionRecord? in
            group.max { lhs, rhs in
                let leftScore = transferLifecycleScore(lhs)
                let rightScore = transferLifecycleScore(rhs)
                if leftScore != rightScore { return leftScore < rightScore }
                let leftDate = lhs.createdAt ?? .distantPast
                let rightDate = rhs.createdAt ?? .distantPast
                return leftDate < rightDate
            }
        }

        var seenIds = Set<String>()
        var consolidated: [WalletTransactionRecord] = []
        for tx in representatives + standalone {
            if seenIds.insert(tx.id).inserted {
                consolidated.append(tx)
            }
        }
        return consolidated.sorted {
            ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
        }
    }

    private func transferLifecycleScore(_ transaction: WalletTransactionRecord) -> Int {
        var score = 0
        let source = (transaction.source ?? "").uppercased()
        let title = transaction.title.lowercased()
        let note = (transaction.note ?? "").lowercased()
        let hasPayoutId = transaction.payoutRequestId?.trimmedNonEmpty != nil
        let isLifecycle = hasPayoutId
            || source.contains("WALLET_TRANSFER")
            || source.contains("MOBILE_MONEY")
            || title.contains("sent money")
            || title.contains("transfer")
            || title.contains("send money")
        if isLifecycle { score += 4 }
        if hasPayoutId { score += 3 }
        if title.contains("transfer") { score += 2 }
        if title.contains("sent money") { score += 2 }
        let isFundingLeg = transaction.isTransferFundingActivity
            || source.contains("EXTERNAL_")
            || source.contains("STRIPE")
            || source.contains("CARD")
            || source.contains("DEPOSIT")
            || source.contains("FUNDING")
            || title.contains("deposit")
            || title.contains("top-up")
            || title.contains("cash in")
            || title.contains("funding")
            || note.contains("funding")
        if !isFundingLeg { score += 1 }
        return score
    }

    private func parseBeneficiary(_ doc: QueryDocumentSnapshot) -> BeneficiaryRecord? {
        if var decoded = try? doc.data(as: BeneficiaryRecord.self) {
            if decoded.id == nil || decoded.id?.isEmpty == true {
                decoded.id = doc.documentID
            }
            let canonicalCountry = canonicalBeneficiaryCountry(decoded.country)
            decoded.country = canonicalCountry
            decoded.network = canonicalBeneficiaryNetwork(decoded.network, country: canonicalCountry)
            // The backend saves SWIFT details as swiftCode / bankAddress / invoiceReference.
            let raw = doc.data()
            if decoded.swiftBic?.trimmedNonEmpty == nil {
                decoded.swiftBic = raw.string(keys: ["swiftCode", "bic"])
            }
            if decoded.institutionAddress?.trimmedNonEmpty == nil {
                decoded.institutionAddress = raw.string(keys: ["bankAddress"])
            }
            if decoded.transactionInvoice?.trimmedNonEmpty == nil {
                decoded.transactionInvoice = raw.string(keys: ["invoiceReference"])
            }
            // Keep Android/iOS shared route-readiness fields even when Codable
            // skipped a numeric/string boolean from an older client write.
            if decoded.accountRouteVerified == nil {
                decoded.accountRouteVerified = raw.optionalBool(keys: [
                    "accountRouteVerified", "routeVerified", "providerRouteVerified"
                ])
            }
            if decoded.providerRouteValidation == nil {
                decoded.providerRouteValidation = raw.string(keys: ["providerRouteValidation"])
            }
            if decoded.isVerified == nil {
                decoded.isVerified = raw.optionalBool(keys: [
                    "isVerified", "verified", "providerVerified", "isProviderVerified"
                ])
            }
            return decoded
        }

        let data = doc.data()
        let canonicalCountry = canonicalBeneficiaryCountry(data.string(keys: ["country", "countryCode"]))
        let type = data.string(keys: ["type", "route", "afriexPayoutRoute"])
        let isBank = normalizedRouteType(type).contains("BANK")
        return BeneficiaryRecord(
            id: doc.documentID,
            name: data.string(keys: ["name", "fullName", "recipientName"]),
            country: canonicalCountry,
            network: canonicalBeneficiaryNetwork(
                data.string(keys: isBank ? ["network", "bankName", "institutionName", "provider"] : ["network", "provider"]),
                country: canonicalCountry
            ),
            phone: data.string(keys: isBank ? ["phone", "phoneNumber", "recipientPhone", "mobileNumber"] : ["phone", "mobileNumber", "accountNumber"]),
            accountNumber: data.string(keys: ["accountNumber", "accountNumberRaw", "bankAccountNumber", "fullAccountNumber"]),
            bankName: data.string(keys: ["bankName", "institutionName"]),
            institutionName: data.string(keys: ["institutionName", "bankName"]),
            providerInstitutionName: data.string(keys: ["providerInstitutionName"]),
            currency: data.string(keys: ["currency"]),
            accountLast4: data.string(keys: ["accountLast4", "last4"]),
            type: type,
            verificationStatus: data.string(keys: ["verificationStatus", "status"]),
            afriexCustomerId: data.string(keys: ["afriexCustomerId", "customerId"]),
            providerCustomerId: data.string(keys: ["providerCustomerId"]),
            mobileMoneyProviderCustomerId: data.string(keys: ["mobileMoneyProviderCustomerId"]),
            afriexDestinationPaymentMethodId: data.string(keys: ["afriexDestinationPaymentMethodId"]),
            providerDestinationPaymentMethodId: data.string(keys: ["providerDestinationPaymentMethodId"]),
            destinationId: data.string(keys: ["destinationId"]),
            providerChannel: data.string(keys: ["providerChannel"]),
            afriexProviderChannel: data.string(keys: ["afriexProviderChannel"]),
            institutionCode: data.string(keys: ["institutionCode"]),
            providerInstitutionCode: data.string(keys: ["providerInstitutionCode", "providerCode", "networkCode"]),
            afriexInstitutionCode: data.string(keys: ["afriexInstitutionCode"]),
            mobileMoneyInstitutionCode: data.string(keys: ["mobileMoneyInstitutionCode"]),
            recipientEmail: data.string(keys: ["recipientEmail", "email"]),
            recipientAddress: data.string(keys: ["recipientAddress", "address"]),
            institutionAddress: data.string(keys: ["institutionAddress", "bankAddress"]),
            transactionInvoice: data.string(keys: ["transactionInvoice", "invoice", "invoiceReference", "transferPurpose"]),
            swiftBic: data.string(keys: ["swiftBic", "swiftCode", "bic"]),
            accountRouteVerified: data.optionalBool(keys: [
                "accountRouteVerified", "routeVerified", "providerRouteVerified"
            ]),
            providerRouteValidation: data.string(keys: ["providerRouteValidation"]),
            isVerified: data.optionalBool(keys: [
                "isVerified", "verified", "providerVerified", "isProviderVerified"
            ])
        )
    }

    private func parsePaymentMethod(_ doc: QueryDocumentSnapshot) -> PaymentMethodRecord? {
        if var decoded = try? doc.data(as: PaymentMethodRecord.self) {
            if decoded.id == nil || decoded.id?.isEmpty == true {
                decoded.id = doc.documentID
            }
            return decoded
        }

        return parsePaymentMethodData(doc.data(), documentId: doc.documentID)
    }

    private func parsePaymentMethodData(_ data: [String: Any], documentId: String?) -> PaymentMethodRecord? {
        return PaymentMethodRecord(
            id: documentId,
            type: data.string(keys: ["type", "methodType"]),
            label: data.string(keys: ["label"]),
            isDefault: data.bool(keys: ["isDefault"], fallback: false),
            brand: data.string(keys: ["brand", "network", "provider"]),
            last4: data.string(keys: ["last4", "accountLast4", "maskedLast4"]),
            holderName: data.string(keys: ["holderName", "accountHolderName", "name"]),
            cardHolderName: data.string(keys: ["cardHolderName", "holderName"]),
            cardNumber: data.string(keys: ["cardNumber"]),
            cardCountry: data.string(keys: ["cardCountry", "cardCountryCode", "cardIssuerCountry", "issuerCountry"]),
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
            accountRouteVerified: data.optionalBool(keys: ["accountRouteVerified", "routeVerified"]),
            appUserReceiveRouteVerified: data.optionalBool(keys: ["appUserReceiveRouteVerified"]),
            providerRouteValidation: data.string(keys: ["providerRouteValidation"]),
            providerDestinationVerified: data.optionalBool(keys: ["providerDestinationVerified"]),
            providerDestinationSyncStatus: data.string(keys: ["providerDestinationSyncStatus"]),
            lastProviderDestinationSyncError: data.string(keys: ["lastProviderDestinationSyncError"]),
            externalAccountId: data.string(keys: ["externalAccountId", "stripeExternalAccountId"]),
            chargePaymentMethodId: data.string(keys: ["chargePaymentMethodId"]),
            stripePaymentMethodId: data.string(keys: ["stripePaymentMethodId"]),
            chargeSourceId: data.string(keys: ["chargeSourceId"]),
            providerSourcePaymentMethodId: data.string(keys: ["providerSourcePaymentMethodId", "afriexSourcePaymentMethodId", "sourceId"]),
            sourceId: data.string(keys: ["sourceId", "providerSourcePaymentMethodId", "afriexSourcePaymentMethodId"]),
            afriexCustomerId: data.string(keys: ["afriexCustomerId", "customerId"]),
            providerCustomerId: data.string(keys: ["providerCustomerId"]),
            afriexDestinationPaymentMethodId: data.string(keys: ["afriexDestinationPaymentMethodId"]),
            providerDestinationPaymentMethodId: data.string(keys: ["providerDestinationPaymentMethodId"]),
            destinationId: data.string(keys: ["destinationId"]),
            institutionCode: data.string(keys: ["institutionCode"]),
            providerInstitutionCode: data.string(keys: ["providerInstitutionCode", "providerCode", "networkCode"]),
            afriexInstitutionCode: data.string(keys: ["afriexInstitutionCode"]),
            mobileMoneyInstitutionCode: data.string(keys: ["mobileMoneyInstitutionCode"]),
            chargeCustomerId: data.string(keys: ["chargeCustomerId"]),
            chargeSourceStatus: data.string(keys: ["chargeSourceStatus"]),
            achDebitEnabled: data.bool(keys: ["achDebitEnabled"], fallback: false),
            achCreditEnabled: data.bool(keys: ["achCreditEnabled"], fallback: false),
            requiresRelinkForCharges: data.bool(keys: ["requiresRelinkForCharges"], fallback: false),
            requiresPayoutSetup: data.bool(keys: ["requiresPayoutSetup"], fallback: false),
            lastPayoutAttachError: data.string(keys: ["lastPayoutAttachError"]),
            phoneOwnershipVerified: data.bool(keys: ["phoneOwnershipVerified", "isPhoneVerified"], fallback: false),
            payoutReady: data.optionalBool(keys: ["payoutReady"])
        )
    }

    private func buildBeneficiaryPayload(from beneficiary: BeneficiaryRecord) throws -> [String: Any] {
        guard let name = beneficiary.name?.trimmedNonEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary name is missing.")
        }
        guard let rawCountry = beneficiary.country?.trimmedNonEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary country is missing.")
        }
        let country = canonicalBeneficiaryCountry(rawCountry)
        let isBank = isBankBeneficiary(beneficiary)

        if isBank {
            guard let accountNumber = beneficiary.accountNumber?.trimmedNonEmpty else {
                throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary bank account number is missing.")
            }
            guard let recipientPhone = beneficiary.phone?.trimmedNonEmpty else {
                throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary phone number is required for bank transfers. Edit this bank recipient and add their phone number.")
            }
            let providerChannel = resolvedBankProviderChannel(for: beneficiary)
            let isSwift = providerChannel == "SWIFT"
            var payload: [String: Any] = [
                "name": name,
                "country": country,
                "phone": recipientPhone,
                "phoneNumber": recipientPhone,
                "recipientPhone": recipientPhone,
                "accountNumber": accountNumber,
                "accountNumberRaw": accountNumber,
                "fullAccountNumber": accountNumber,
                "bankAccountNumber": accountNumber,
                "type": isSwift ? "SWIFT_BANK" : "BANK_ACCOUNT",
                "route": providerChannel,
                "afriexPayoutRoute": providerChannel
            ]
            if let id = beneficiary.id?.trimmedNonEmpty { payload["id"] = id }
            if let bankName = beneficiary.bankName?.trimmedNonEmpty
                ?? beneficiary.institutionName?.trimmedNonEmpty
                ?? beneficiary.providerInstitutionName?.trimmedNonEmpty
                ?? beneficiary.network?.trimmedNonEmpty {
                payload["bankName"] = bankName
                payload["institutionName"] = bankName
                payload["network"] = bankName
            }
            if let currency = beneficiary.currency?.trimmedNonEmpty {
                payload["currency"] = currency.uppercased()
            } else {
                payload["currency"] = resolvedBeneficiaryCurrencyCode(forCountry: country)
            }
            appendBeneficiaryProviderFields(from: beneficiary, to: &payload)
            payload["providerChannel"] = providerChannel
            payload["afriexProviderChannel"] = providerChannel
            return payload
        }

        guard let phone = beneficiary.phone?.trimmedNonEmpty ?? beneficiary.accountLast4?.trimmedNonEmpty else {
            throw WalletTransferError.invalidBeneficiary(reason: "Beneficiary account number or phone is missing.")
        }

        var payload: [String: Any] = [
            "name": name,
            "country": country,
            "accountNumber": phone,
            "mobileNumber": phone,
            "type": "MOBILE_MONEY",
            "route": "MOBILE_MONEY",
            "afriexPayoutRoute": "MOBILE_MONEY"
        ]
        if let id = beneficiary.id?.trimmedNonEmpty { payload["id"] = id }
        let normalizedNetwork = canonicalBeneficiaryNetwork(beneficiary.network, country: country)
        if let network = normalizedNetwork.trimmedNonEmpty {
            payload["network"] = network
        }
        let currency = beneficiary.currency?.trimmedNonEmpty?.uppercased()
            ?? resolvedBeneficiaryCurrencyCode(forCountry: country)
        payload["currency"] = currency
        appendBeneficiaryProviderFields(from: beneficiary, to: &payload)
        return payload
    }

    private func appendBeneficiaryProviderFields(from beneficiary: BeneficiaryRecord, to payload: inout [String: Any]) {
        let providerFields: [(String, String?)] = [
            ("afriexCustomerId", beneficiary.afriexCustomerId),
            ("providerCustomerId", beneficiary.providerCustomerId),
            ("mobileMoneyProviderCustomerId", beneficiary.mobileMoneyProviderCustomerId),
            ("afriexDestinationPaymentMethodId", beneficiary.afriexDestinationPaymentMethodId),
            ("providerDestinationPaymentMethodId", beneficiary.providerDestinationPaymentMethodId),
            ("destinationId", beneficiary.destinationId),
            ("providerChannel", beneficiary.providerChannel),
            ("afriexProviderChannel", beneficiary.afriexProviderChannel),
            ("institutionCode", beneficiary.institutionCode),
            ("providerInstitutionCode", beneficiary.providerInstitutionCode),
            ("afriexInstitutionCode", beneficiary.afriexInstitutionCode),
            ("mobileMoneyInstitutionCode", beneficiary.mobileMoneyInstitutionCode),
            ("recipientEmail", beneficiary.recipientEmail),
            ("recipientAddress", beneficiary.recipientAddress),
            ("institutionAddress", beneficiary.institutionAddress),
            ("swiftBic", beneficiary.swiftBic)
        ]
        for (key, value) in providerFields {
            if let clean = value?.trimmedNonEmpty {
                payload[key] = clean
            }
        }
        // Server fingerprints / Afriex submit prefer bankCode for MM institution.
        let mmInstitutionCode = beneficiary.institutionCode?.trimmedNonEmpty
            ?? beneficiary.providerInstitutionCode?.trimmedNonEmpty
            ?? beneficiary.afriexInstitutionCode?.trimmedNonEmpty
            ?? beneficiary.mobileMoneyInstitutionCode?.trimmedNonEmpty
        if let mmInstitutionCode, payload["bankCode"] == nil {
            payload["bankCode"] = mmInstitutionCode
            payload["institutionCode"] = payload["institutionCode"] ?? mmInstitutionCode
        }
    }

    private func resolvedBeneficiaryCurrencyCode(forCountry country: String) -> String {
        if let profile = MobileMoneyCountryProfile.profile(for: country),
           let code = profile.currency.trimmedNonEmpty {
            return code.uppercased()
        }
        if let code = CountryDirectory.currencyCode(forCountryName: country)?.trimmedNonEmpty {
            return code.uppercased()
        }
        return "USD"
    }

    private func canonicalBeneficiaryCountry(_ rawCountry: String?) -> String {
        guard let raw = rawCountry?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return ""
        }
        if let profile = MobileMoneyCountryProfile.profile(for: raw) {
            return profile.country
        }
        if let canonical = CountryDirectory.canonicalGlobalCountry(from: raw) {
            return canonical
        }
        return raw
    }

    private func canonicalBeneficiaryNetwork(_ rawNetwork: String?, country: String) -> String {
        MobileMoneyCountryProfile.canonicalNetwork(rawNetwork, for: country)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func normalizedBankAccountNumber(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isWhitespace && $0 != "-" }
    }

    private func normalizedBankProviderChannel(_ raw: String?) -> String {
        let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_") ?? ""
        return normalized == "SWIFT" ? "SWIFT" : "BANK_ACCOUNT"
    }

    private func resolvedBankProviderChannel(for beneficiary: BeneficiaryRecord) -> String {
        // Server-saved SWIFT recipients carry type SWIFT_BANK but no providerChannel.
        if beneficiary.type?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "SWIFT_BANK" {
            return "SWIFT"
        }
        let savedChannel = normalizedBankProviderChannel(
            beneficiary.providerChannel ?? beneficiary.afriexProviderChannel
        )
        guard savedChannel == "SWIFT", isLocalBankCountry(beneficiary.country) else {
            return savedChannel
        }

        // Older local-bank recipients could retain a SWIFT marker after an
        // interrupted route migration. Only keep SWIFT when its required data
        // was actually saved; otherwise send through the local bank rail.
        let hasSwiftDetails = [
            beneficiary.swiftBic,
            beneficiary.recipientEmail,
            beneficiary.recipientAddress,
            beneficiary.institutionAddress
        ].contains { $0?.trimmedNonEmpty != nil }
        return hasSwiftDetails ? "SWIFT" : "BANK_ACCOUNT"
    }

    private func isLocalBankCountry(_ country: String?) -> Bool {
        guard let regionCode = CountryDirectory.regionCode(forCountryName: country) else {
            return false
        }
        return MobileMoneyCountryProfile.bankInstitutionListCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0) == regionCode
        }
    }

    private func normalizedRouteType(_ raw: String?) -> String {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_") ?? ""
    }

    private func isBankBeneficiary(_ beneficiary: BeneficiaryRecord) -> Bool {
        let type = normalizedRouteType(beneficiary.type)
        if type.contains("BANK") { return true }
        let providerChannel = normalizedRouteType(beneficiary.providerChannel ?? beneficiary.afriexProviderChannel)
        if providerChannel == "BANK_ACCOUNT" || providerChannel == "SWIFT" || providerChannel == "WIRE" {
            return true
        }
        let routeHint = normalizedRouteType(beneficiary.network)
        if routeHint == "BANK_ACCOUNT" || routeHint == "BANK" || routeHint == "SWIFT" || routeHint == "WIRE" {
            return true
        }
        let isExplicitMobileMoney =
            type.contains("MOBILE") ||
            type == "MOMO" ||
            providerChannel.contains("MOBILE") ||
            providerChannel == "MOMO" ||
            routeHint.contains("MOBILE") ||
            routeHint == "MOMO" ||
            beneficiary.mobileMoneyInstitutionCode?.trimmedNonEmpty != nil
        if isExplicitMobileMoney { return false }
        return beneficiary.accountNumber?.trimmedNonEmpty != nil ||
            beneficiary.bankName?.trimmedNonEmpty != nil ||
            beneficiary.institutionName?.trimmedNonEmpty != nil ||
            beneficiary.swiftBic?.trimmedNonEmpty != nil ||
            beneficiary.providerInstitutionCode?.trimmedNonEmpty != nil ||
            beneficiary.afriexInstitutionCode?.trimmedNonEmpty != nil ||
            beneficiary.institutionCode?.trimmedNonEmpty != nil
    }

    private func beneficiaryNetworkRequirementMessage(country: String, network: String) -> String? {
        guard MobileMoneyCountryProfile.requiresSpecificNetworkSelection(for: country),
              !MobileMoneyCountryProfile.isSupportedSpecificNetwork(network, for: country) else {
            return nil
        }
        let options = MobileMoneyCountryProfile.supportedNetworkOptions(for: country)
        let optionsText = ListFormatter.localizedString(byJoining: options)
        guard !optionsText.isEmpty else { return "Select a supported network for \(country)." }
        return "Select a supported network for \(country): \(optionsText)."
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
            if let number = self[key] as? Double {
                return number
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

    func stringArray(keys: [String]) -> [String] {
        for key in keys {
            if let items = self[key] as? [String] {
                return items
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            if let rawItems = self[key] as? [Any] {
                return rawItems.compactMap { item in
                    guard let text = item as? String else { return nil }
                    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return cleaned.isEmpty ? nil : cleaned
                }
            }
        }
        return []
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

    var isValidEmailLike: Bool {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        guard let atIndex = trimmed.firstIndex(of: "@"),
              atIndex != trimmed.startIndex,
              atIndex != trimmed.index(before: trimmed.endIndex) else {
            return false
        }
        let domain = trimmed[trimmed.index(after: atIndex)...]
        return domain.contains(".") && !trimmed.contains(" ")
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
            return AppErrorMapper.sanitizeUserFacingMessage(reason)
        case .verificationFailed(let reason):
            return AppErrorMapper.sanitizeUserFacingMessage(reason)
        case .invalidPaymentMethod:
            return "Payment method is missing."
        case .unsupportedPayoutMethod:
            return "Selected method is not a bank account or card."
        case .afriexPayoutsBlocked(let reason, _):
            if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return AppErrorMapper.sanitizeUserFacingMessage(reason)
            }
            return "This payout route is not available for this transfer. Contact support with the transfer details."
        case .transferFailed(let reason):
            return AppErrorMapper.sanitizeUserFacingMessage(reason)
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
