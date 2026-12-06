import Foundation
import FirebaseFirestore

struct MobileMoneyOtpResult {
    let message: String
    let alreadyVerified: Bool
}

struct AttachExternalAccountResult {
    let externalAccountId: String?
    let walletTopUpReady: Bool
    let payoutAttachWarning: String?
}

struct CardFundingSetupIntent {
    let setupIntentId: String
    let clientSecret: String
}

/// In-app commerce services that can receive seller earnings through Stripe Connect.
/// Raw values match the backend's STRIPE_CONNECT_COMMERCE_SERVICES.
enum StripeConnectCommerceService: String, CaseIterable, Identifiable {
    case marketplace = "MARKETPLACE"
    case garageSale = "GARAGE_SALE"
    case datingServices = "DATING_SERVICES"
    case sponsoredAds = "SPONSORED_ADS"
    case paidEvents = "PAID_EVENTS"
    case organizerEarnings = "ORGANIZER_EARNINGS"
    case otherInAppCommerce = "OTHER_IN_APP_COMMERCE"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .marketplace: return "Marketplace"
        case .garageSale: return "Garage Sales"
        case .datingServices: return "Dating services"
        case .sponsoredAds: return "Sponsored ads"
        case .paidEvents: return "Paid events"
        case .organizerEarnings: return "Organizer earnings"
        case .otherInAppCommerce: return "Other in-app commerce"
        }
    }

    /// Products whose payouts go through Stripe Connect (card/bank inside Express).
    /// Mobile money receive routes never settle these.
    var requiresStripeConnectDestination: Bool {
        switch self {
        case .marketplace, .garageSale, .paidEvents, .organizerEarnings:
            return true
        case .datingServices, .sponsoredAds, .otherInAppCommerce:
            return false
        }
    }

    /// Shown in the seller-setup picker. Ads/dating fees are paid to the platform
    /// and do not need a separate Connect destination.
    static var sellerSetupOptions: [StripeConnectCommerceService] {
        allCases.filter(\.requiresStripeConnectDestination)
    }
}

struct AfriexPayoutMethodSyncResult {
    let success: Bool
    let syncedCount: Int
    let failedCount: Int
    let skippedCount: Int
    let message: String
}

struct CommerceSettlementSetupStatus {
    let stripePayoutReady: Bool
    let regionalDestinationReady: Bool
    let stripeSupportedForProfile: Bool
    /// Products already enabled on the user's Stripe Express account.
    let enabledCommerceServices: [String]

    /// True when the seller can receive Marketplace / Garage / paid-event money.
    /// Regional Afriex receive routes do **not** count — those are for Send Money only.
    var hasStripeCommerceSettlementLane: Bool {
        stripePayoutReady
    }

    @available(*, deprecated, message: "Use hasStripeCommerceSettlementLane for Marketplace/Garage/Events.")
    var hasAnyLiveSettlementLane: Bool {
        hasStripeCommerceSettlementLane
    }
}

final class PaymentsRepository {
    private let db = Firestore.firestore()

    func fetchPaymentMethods(uid: String, limit: Int = 50) async throws -> [PaymentMethodRecord] {
        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)

        let queries: [Query] = [
            collection.order(by: "createdAt", descending: true).limit(to: limit),
            collection.order(by: "timestamp", descending: true).limit(to: limit),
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

        return docsByPath.values
            .compactMap(parsePaymentMethod)
            .sorted { ($0.brand ?? $0.type ?? "").localizedCaseInsensitiveCompare($1.brand ?? $1.type ?? "") == .orderedAscending }
    }

    /// Payment methods are stored once per Firebase user and are shared across
    /// iOS and Android. Observe the canonical collection so a method linked on
    /// the other device appears without requiring the user to reopen this screen.
    func observePaymentMethods(
        uid: String,
        onChange: @escaping (Result<[PaymentMethodRecord], Error>) -> Void
    ) -> ListenerRegistration {
        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)

        return collection.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                onChange(.failure(error))
                return
            }
            guard let self, let snapshot else { return }
            let methods = snapshot.documents
                .compactMap(self.parsePaymentMethod)
                .sorted {
                    ($0.brand ?? $0.type ?? "").localizedCaseInsensitiveCompare($1.brand ?? $1.type ?? "") == .orderedAscending
                }
            onChange(.success(methods))
        }
    }

    func fetchUserProfileCountry(uid: String) async throws -> String? {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .getDocument()
        guard snapshot.exists else { return nil }
        let data = snapshot.data() ?? [:]
        return data.string(keys: ["country", "countryCode"])
    }

    func fetchPayoutStatus() async throws -> PayoutSetupStatusRecord {
        let map = try await FunctionsService.shared.callMap(
            function: .getConnectAccountStatus,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map

        let rawServices = (data["commerceServices"] as? [Any]) ?? []
        let commerceServices = rawServices.compactMap { value -> String? in
            let cleaned = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return cleaned.isEmpty ? nil : cleaned
        }

        return PayoutSetupStatusRecord(
            hasAccount: data.bool(keys: ["hasAccount", "hasStripeAccount", "accountExists"], fallback: false),
            detailsSubmitted: data.bool(keys: ["detailsSubmitted", "isDetailsSubmitted"], fallback: false),
            payoutsEnabled: data.bool(keys: ["payoutsEnabled", "isPayoutsEnabled"], fallback: false),
            chargesEnabled: data.bool(keys: ["chargesEnabled", "isChargesEnabled"], fallback: false),
            currentlyDue: (data["currentlyDue"] as? [String]) ?? [],
            eventuallyDue: (data["eventuallyDue"] as? [String]) ?? [],
            commerceServices: commerceServices
        )
    }

    func fetchCommerceSettlementSetupStatus(uid: String) async throws -> CommerceSettlementSetupStatus {
        async let methodsTask = fetchPaymentMethods(uid: uid)
        async let payoutStatusTask = fetchPayoutStatus()
        async let profileCountryTask = fetchUserProfileCountry(uid: uid)

        let methods = try await methodsTask
        let payoutStatus = try? await payoutStatusTask
        let profileCountry = try? await profileCountryTask

        let stripePayoutReady = (payoutStatus?.hasAccount == true)
            && (payoutStatus?.detailsSubmitted == true)
            && (payoutStatus?.chargesEnabled == true)
            && (payoutStatus?.payoutsEnabled == true)

        // Kept for diagnostics only. Afriex MM/bank receive routes fund Send Money;
        // they never settle Marketplace, Garage Sales, or paid-event earnings.
        let regionalDestinationReady = methods.contains(where: isVerifiedProviderMobileMoneyMethod)
            || methods.contains(where: providerDestinationLooksReady)

        let stripeSupportedForProfile: Bool = {
            if let profileCountry, CountryDirectory.isStripeSupportedPayoutCountry(profileCountry) {
                return true
            }
            return methods.contains { method in
                let type = normalizedPaymentType(method)
                guard type == "CARD" || type == "BANK" else { return false }
                return CountryDirectory.isStripeSupportedPayoutCountry(method.country)
            }
        }()

        return CommerceSettlementSetupStatus(
            stripePayoutReady: stripePayoutReady,
            regionalDestinationReady: regionalDestinationReady,
            stripeSupportedForProfile: stripeSupportedForProfile,
            enabledCommerceServices: payoutStatus?.commerceServices ?? []
        )
    }

    /// The server enables Connect per in-app commerce service and rejects calls without one.
    /// `platform: ANDROID` selects the hosted return pages that redirect to `volunteersapp://`,
    /// which closes the in-app authentication session.
    private func connectSetupPayload(commerceService: StripeConnectCommerceService) -> [String: Any] {
        [
            "purpose": "BUSINESS_EARNINGS",
            "commerceService": commerceService.rawValue,
            "platform": "ANDROID"
        ]
    }

    func createConnectAccount(commerceService: StripeConnectCommerceService) async throws {
        _ = try await FunctionsService.shared.call(
            function: .createConnectAccount,
            data: connectSetupPayload(commerceService: commerceService),
            requiresAppCheck: true
        )
    }

    func createOnboardingLink(commerceService: StripeConnectCommerceService) async throws -> String {
        let map = try await FunctionsService.shared.callMap(
            function: .createConnectOnboardingLink,
            data: connectSetupPayload(commerceService: commerceService),
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["url", "onboardingUrl", "accountLinkUrl", "link"]) ?? ""
    }

    func syncConnectPayoutMethods() async throws -> Int {
        let map = try await FunctionsService.shared.callMap(
            function: .syncConnectPayoutMethods,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let count = data["syncedCount"] ?? data["paymentMethodCount"]
        if let number = count as? NSNumber {
            return number.intValue
        }
        if let string = count as? String, let value = Int(string) {
            return value
        }
        return 0
    }

    func syncAfriexPayoutMethods(paymentMethodId: String? = nil) async throws -> AfriexPayoutMethodSyncResult {
        var payload: [String: Any] = [:]
        if let paymentMethodId = paymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !paymentMethodId.isEmpty {
            payload["paymentMethodId"] = paymentMethodId
        }
        let map = try await FunctionsService.shared.callMap(
            function: .syncAfriexPayoutMethods,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return AfriexPayoutMethodSyncResult(
            success: data.bool(keys: ["success"], fallback: false),
            syncedCount: data.intValue(keys: ["syncedCount"]),
            failedCount: data.intValue(keys: ["failedCount"]),
            skippedCount: data.intValue(keys: ["skippedCount"]),
            message: data.string(keys: ["message"]) ?? "Payout route sync completed."
        )
    }

    func resetPayoutSetup(resetStripeCustomer: Bool = true) async throws -> String {
        let payload: [String: Any] = ["resetStripeCustomer": resetStripeCustomer]
        let map = try await FunctionsService.shared.callMap(
            function: .resetPayoutSetup,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? "Payout setup was reset."
    }

    func createUsBankAccountSetupIntent(
        accountHolderName: String,
        email: String?
    ) async throws -> String {
        let payload: [String: Any] = [
            "accountHolderName": accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines),
            "email": email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        ]
        let map = try await FunctionsService.shared.callMap(
            function: .createUsBankAccountSetupIntent,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        guard let clientSecret = data.string(keys: ["clientSecret"]), !clientSecret.isEmpty else {
            throw PaymentMethodsError.invalidResponse("Bank setup client secret was not returned.")
        }
        return clientSecret
    }

    func addUsBankAccountFromFinancialConnections(
        stripePaymentMethodId: String,
        label: String,
        accountHolderName: String,
        isDefault: Bool
    ) async throws -> (paymentMethodId: String, message: String) {
        let payload: [String: Any] = [
            "stripePaymentMethodId": stripePaymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines),
            "label": label.trimmingCharacters(in: .whitespacesAndNewlines),
            "accountHolderName": accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines),
            "isDefault": isDefault
        ]
        let map = try await FunctionsService.shared.callMap(
            function: .addUsBankAccountFromFinancialConnections,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        guard let paymentMethodId = data.string(keys: ["paymentMethodId"]), !paymentMethodId.isEmpty else {
            throw PaymentMethodsError.invalidResponse("Failed to save linked US bank account.")
        }
        return (
            paymentMethodId: paymentMethodId,
            message: data.string(keys: ["message"]) ?? "US bank account linked successfully."
        )
    }

    func createCardRecord(
        cardHolderName: String,
        brand: String,
        last4: String,
        expiryDate: String,
        isDefault: Bool
    ) async throws -> (paymentMethodId: String, message: String) {
        let payload: [String: Any] = [
            "type": "CARD",
            "label": "Card ending in \(last4)",
            "cardHolderName": cardHolderName,
            "cardNumber": "**** **** **** \(last4)",
            "expiryDate": expiryDate,
            "brand": brand,
            "last4": last4,
            "isDefault": isDefault
        ]
        return try await addPaymentMethod(payload: payload)
    }

    /// Must match Functions `CARD_OFF_SESSION_CONSENT_VERSION`.
    static let cardOffSessionConsentVersion = "2026-11-17.v1"

    func createCardFundingSetupIntent(offSessionConsentAccepted: Bool) async throws -> CardFundingSetupIntent {
        guard offSessionConsentAccepted else {
            throw PaymentMethodsError.invalidResponse(
                "Confirm that this card may be saved for future transfers before continuing."
            )
        }
        let map = try await FunctionsService.shared.callMap(
            function: .createCardFundingSetupIntent,
            data: [
                "offSessionConsentAccepted": true,
                "offSessionConsentVersion": Self.cardOffSessionConsentVersion
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        guard let setupIntentId = data.string(keys: ["setupIntentId"]),
              setupIntentId.hasPrefix("seti_"),
              let clientSecret = data.string(keys: ["clientSecret"]),
              !clientSecret.isEmpty else {
            throw PaymentMethodsError.invalidResponse("Card setup could not be initialized.")
        }
        return CardFundingSetupIntent(setupIntentId: setupIntentId, clientSecret: clientSecret)
    }

    func saveCardFundingMethod(
        setupIntentId: String,
        isDefault: Bool,
        replacingPaymentMethodId: String? = nil,
        offSessionConsentAccepted: Bool
    ) async throws -> (paymentMethodId: String, message: String) {
        guard offSessionConsentAccepted else {
            throw PaymentMethodsError.invalidResponse(
                "Confirm that this card may be saved for future transfers before continuing."
            )
        }
        var payload: [String: Any] = [
            "setupIntentId": setupIntentId.trimmingCharacters(in: .whitespacesAndNewlines),
            "isDefault": isDefault,
            "offSessionConsentAccepted": true,
            "offSessionConsentVersion": Self.cardOffSessionConsentVersion
        ]
        if let replacingPaymentMethodId = replacingPaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !replacingPaymentMethodId.isEmpty {
            payload["replacingPaymentMethodId"] = replacingPaymentMethodId
        }
        let map = try await FunctionsService.shared.callMap(
            function: .saveCardFundingMethod,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        guard let paymentMethodId = data.string(keys: ["paymentMethodId"]), !paymentMethodId.isEmpty else {
            throw PaymentMethodsError.invalidResponse("Verified card could not be saved.")
        }
        return (
            paymentMethodId: paymentMethodId,
            message: data.string(keys: ["message"]) ?? "Card verified and saved."
        )
    }

    func updateBankPaymentMethod(
        paymentMethodId: String,
        bankName: String,
        accountHolderName: String,
        accountNumber: String,
        routingNumber: String?,
        countryCode: String,
        currency: String
    ) async throws -> String {
        var payload: [String: Any] = [
            "paymentMethodId": paymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines),
            "bankName": bankName.trimmingCharacters(in: .whitespacesAndNewlines),
            "accountHolderName": accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines),
            "accountNumber": accountNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "country": countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            "currency": currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        ]
        if let routingNumber = routingNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !routingNumber.isEmpty {
            payload["routingNumber"] = routingNumber
        }
        let map = try await FunctionsService.shared.callMap(
            function: .updateBankPaymentMethod,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? "Bank details saved."
    }

    func createBankAccountRecord(
        bankName: String,
        accountHolderName: String,
        accountNumber: String,
        routingNumber: String?,
        countryCode: String,
        currency: String,
        isDefault: Bool
    ) async throws -> (paymentMethodId: String, message: String) {
        let compact = accountNumber.replacingOccurrences(of: " ", with: "")
        let last4 = String(compact.suffix(4))
        let payload: [String: Any] = [
            "type": "BANK",
            "label": bankName,
            "bankName": bankName,
            "accountHolderName": accountHolderName,
            "accountNumber": compact,
            "last4": last4,
            "routingNumber": routingNumber ?? "",
            "country": countryCode,
            "currency": currency,
            "isDefault": isDefault
        ]
        return try await addPaymentMethod(payload: payload)
    }

    /// Saves the member's own local bank or SWIFT bank as a route that receives app member transfers.
    /// `institutionCode` is the Afriex bank code, the US ABA routing number, or the SWIFT/BIC.
    func saveAppUserReceiveRoute(
        isSwift: Bool,
        countryCode: String,
        accountHolderName: String,
        accountNumber: String,
        institutionCode: String,
        swiftDetails: [String: String] = [:]
    ) async throws -> (paymentMethodId: String, message: String) {
        var payload: [String: Any] = [
            "type": isSwift ? "SWIFT" : "BANK",
            "country": countryCode,
            "accountHolderName": accountHolderName,
            "accountNumber": accountNumber.replacingOccurrences(of: " ", with: ""),
            "institutionCode": institutionCode
        ]
        if isSwift {
            payload["swiftCode"] = institutionCode
            for (key, value) in swiftDetails where !value.isEmpty {
                payload[key] = value
            }
        }
        let map = try await FunctionsService.shared.callMap(
            function: .saveAppUserReceiveRoute,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        guard let paymentMethodId = data.string(keys: ["paymentMethodId"]), !paymentMethodId.isEmpty else {
            throw PaymentMethodsError.invalidResponse("The receive route was not saved.")
        }
        return (paymentMethodId, data.string(keys: ["message"]) ?? "Receive route saved.")
    }

    func addMobileMoneyAccount(
        phone: String,
        network: String,
        registeredName: String,
        country: String,
        dialCode: String,
        currency: String,
        isDefault: Bool
    ) async throws -> (paymentMethodId: String, message: String) {
        let payload: [String: Any] = [
            "type": "MOBILE_MONEY",
            "label": "\(network) (\(phone))",
            "phoneNumber": phone,
            "network": network,
            "registeredName": registeredName,
            "country": country,
            "dialCode": dialCode,
            "currency": currency,
            "isDefault": isDefault
        ]
        return try await addPaymentMethod(payload: payload)
    }

    func requestMobileMoneyVerification(
        paymentMethodId: String,
        verificationLocalAmount: Double? = nil
    ) async throws -> String {
        guard !paymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PaymentMethodsError.invalidInput("Payment method id is required.")
        }
        var payload: [String: Any] = ["paymentMethodId": paymentMethodId]
        if let verificationLocalAmount, verificationLocalAmount > 0 {
            payload["verificationLocalAmount"] = verificationLocalAmount
            // Keep sending the legacy field until every backend environment is updated.
            payload["amountUsd"] = verificationLocalAmount
        }
        let map = try await FunctionsService.shared.callMap(
            function: .requestMobileMoneyMethodVerification,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        return data.string(keys: ["message"]) ?? "Verification request sent. Approve on your phone."
    }

    func requestMobileMoneyPhoneOtp(
        phone: String,
        dialCode: String
    ) async throws -> MobileMoneyOtpResult {
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDialCode = dialCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPhone.isEmpty else {
            throw PaymentMethodsError.invalidInput("Phone number is required.")
        }

        let payload: [String: Any] = [
            "phoneNumber": cleanPhone,
            "dialCode": cleanDialCode,
            "purpose": "MOBILE_MONEY_METHOD"
        ]
        let map = try await FunctionsService.shared.callMap(
            function: .requestMobileMoneyPhoneOtp,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let alreadyVerified = data.bool(keys: ["alreadyVerified"], fallback: false)
        if let message = data.string(keys: ["message"]), !message.isEmpty {
            return MobileMoneyOtpResult(message: message, alreadyVerified: alreadyVerified)
        }
        if alreadyVerified {
            return MobileMoneyOtpResult(message: "Phone number already verified.", alreadyVerified: true)
        }
        return MobileMoneyOtpResult(message: "Verification code sent.", alreadyVerified: false)
    }

    func verifyMobileMoneyPhoneOtp(
        phone: String,
        dialCode: String,
        code: String
    ) async throws -> MobileMoneyOtpResult {
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDialCode = dialCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPhone.isEmpty else {
            throw PaymentMethodsError.invalidInput("Phone number is required.")
        }
        guard !cleanCode.isEmpty else {
            throw PaymentMethodsError.invalidInput("Verification code is required.")
        }

        let payload: [String: Any] = [
            "phoneNumber": cleanPhone,
            "dialCode": cleanDialCode,
            "code": cleanCode,
            "purpose": "MOBILE_MONEY_METHOD"
        ]
        let map = try await FunctionsService.shared.callMap(
            function: .verifyMobileMoneyPhoneOtp,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let alreadyVerified = data.bool(keys: ["alreadyVerified"], fallback: false)
        if let message = data.string(keys: ["message"]), !message.isEmpty {
            return MobileMoneyOtpResult(message: message, alreadyVerified: alreadyVerified)
        }
        if alreadyVerified {
            return MobileMoneyOtpResult(message: "Phone number already verified.", alreadyVerified: true)
        }
        return MobileMoneyOtpResult(message: "Phone number verified. You can now save this method.", alreadyVerified: false)
    }

    /// Deletes through the backend so private fields and provider links are cleaned together.
    func deletePaymentMethod(uid: String, methodId: String) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMethodId = methodId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty, !cleanMethodId.isEmpty else {
            throw PaymentMethodsError.invalidInput("Payment method identifier is required.")
        }
        _ = try await FunctionsService.shared.callMap(
            function: .deletePaymentMethod,
            data: ["paymentMethodId": cleanMethodId],
            requiresAppCheck: true
        )
    }

    /// Updates `isDefault` across the caller's payment methods via Firestore batch.
    /// Parity note: in-repo Android `PaymentsViewModel.setAsDefault` uses the same batch pattern.
    func setDefaultPaymentMethod(uid: String, methodId: String) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMethodId = methodId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty, !cleanMethodId.isEmpty else {
            throw PaymentMethodsError.invalidInput("Payment method identifier is required.")
        }
        let collection = db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)
        let snapshot = try await collection.getDocuments()
        let batch = db.batch()
        for doc in snapshot.documents {
            batch.updateData(["isDefault": doc.documentID == cleanMethodId], forDocument: doc.reference)
        }
        try await batch.commit()
    }

    func attachExternalAccount(
        paymentMethodId: String,
        externalAccountToken: String,
        methodType: String,
        chargeExternalAccountToken: String? = nil,
        bankName: String? = nil,
        accountHolderName: String? = nil,
        accountNumber: String? = nil,
        routingNumber: String? = nil,
        country: String? = nil,
        currency: String? = nil
    ) async throws -> AttachExternalAccountResult {
        let cleanPaymentMethodId = paymentMethodId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanExternalAccountToken = externalAccountToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMethodType = methodType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard !cleanPaymentMethodId.isEmpty else {
            throw PaymentMethodsError.invalidInput("Payment method identifier is required.")
        }
        guard !cleanExternalAccountToken.isEmpty else {
            throw PaymentMethodsError.invalidInput("External account token is required.")
        }
        guard !cleanMethodType.isEmpty else {
            throw PaymentMethodsError.invalidInput("Payment method type is required.")
        }

        var payload: [String: Any] = [
            "paymentMethodId": cleanPaymentMethodId,
            "externalAccountToken": cleanExternalAccountToken,
            "methodType": cleanMethodType
        ]
        if let chargeExternalAccountToken,
           !chargeExternalAccountToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["chargeExternalAccountToken"] = chargeExternalAccountToken
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let bankName, !bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["bankName"] = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let accountHolderName, !accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["accountHolderName"] = accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let accountNumber, !accountNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["accountNumber"] = accountNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let routingNumber, !routingNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["routingNumber"] = routingNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let country, !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["country"] = country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        if let currency, !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["currency"] = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }

        let map = try await FunctionsService.shared.callMap(
            function: .attachExternalAccount,
            data: payload,
            requiresAppCheck: true
        )
        let externalAccountId = map.string(keys: ["externalAccountId"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let walletTopUpReady = map.bool(keys: ["walletTopUpReady"], fallback: false)
        let payoutAttachWarning = map.string(keys: ["payoutAttachWarning"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AttachExternalAccountResult(
            externalAccountId: externalAccountId?.isEmpty == false ? externalAccountId : nil,
            walletTopUpReady: walletTopUpReady,
            payoutAttachWarning: payoutAttachWarning?.isEmpty == false ? payoutAttachWarning : nil
        )
    }

    private func addPaymentMethod(payload: [String: Any]) async throws -> (paymentMethodId: String, message: String) {
        let map = try await FunctionsService.shared.callMap(
            function: .addPaymentMethod,
            data: payload,
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        guard let paymentMethodId = data.string(keys: ["paymentMethodId", "id"]), !paymentMethodId.isEmpty else {
            throw PaymentMethodsError.invalidResponse("Failed to save payment method.")
        }
        let message = data.string(keys: ["message"]) ?? "Payment method saved successfully."
        return (paymentMethodId, message)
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
            last4: data.string(keys: ["last4", "accountLast4", "maskedLast4"]) ?? extractLast4(from: data.string(keys: ["cardNumber", "accountNumber"])),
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
            providerResolvedName: data.string(keys: ["providerResolvedName"]),
            accountNameVerified: data.optionalBool(keys: ["accountNameVerified"]),
            accountRouteVerified: data.optionalBool(keys: ["accountRouteVerified"]),
            appUserReceiveRouteVerified: data.optionalBool(keys: ["appUserReceiveRouteVerified"]),
            appUserReceiveRouteLabel: data.string(keys: ["appUserReceiveRouteLabel"]),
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
            providerChannel: data.string(keys: ["providerChannel"]),
            afriexProviderChannel: data.string(keys: ["afriexProviderChannel"]),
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

    private func extractLast4(from maskedValue: String?) -> String? {
        guard let maskedValue else { return nil }
        let digits = maskedValue.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        return String(digits.suffix(4))
    }

    private func normalizedPaymentType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private func normalizedVerificationStatus(_ method: PaymentMethodRecord) -> String {
        let status = (method.verificationStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if !status.isEmpty {
            return status
        }
        // Missing status is unverified — never infer VERIFIED from phoneOwnership.
        return "UNVERIFIED"
    }

    private func providerDestinationLooksReady(_ method: PaymentMethodRecord) -> Bool {
        guard normalizedPaymentType(method) == "BANK" else { return false }
        let hasDestination = method.providerDestinationPaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || method.afriexDestinationPaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || method.destinationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return hasDestination && method.providerDestinationVerified != false
    }

    private func isVerifiedProviderMobileMoneyMethod(_ method: PaymentMethodRecord) -> Bool {
        normalizedPaymentType(method) == "MOBILE_MONEY"
            && method.phoneOwnershipVerified == true
            && normalizedVerificationStatus(method) == "VERIFIED"
            && method.providerDestinationVerified != false
            && (method.providerDestinationPaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.afriexDestinationPaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.destinationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }
}

private extension Dictionary where Key == String, Value == Any {
    func string(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
            if let number = self[key] as? NSNumber {
                let cleaned = number.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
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

    func intValue(keys: [String]) -> Int {
        for key in keys {
            if let number = self[key] as? NSNumber {
                return number.intValue
            }
            if let text = self[key] as? String,
               let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return value
            }
        }
        return 0
    }
}

enum PaymentMethodsError: LocalizedError {
    case invalidInput(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message):
            return message
        case .invalidResponse(let message):
            return message
        }
    }
}
