import Foundation
import Combine
import UIKit
import StripePayments

struct PaymentMethodActionResult {
    let success: Bool
    let message: String
    let alreadyVerified: Bool

    init(success: Bool, message: String, alreadyVerified: Bool = false) {
        self.success = success
        self.message = message
        self.alreadyVerified = alreadyVerified
    }
}

@MainActor
final class PaymentMethodsViewModel: ObservableObject {
    @Published private(set) var methods: [PaymentMethodRecord] = []
    @Published private(set) var payoutStatus: PayoutSetupStatusRecord?
    @Published var isLoading = false
    @Published var isWorking = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var onboardingUrl = ""

    private let repository = PaymentsRepository()
    private var currentUserId = ""

    /// Set synchronously from the view so add / refresh flows never run with an empty uid before
    /// async `refresh` completes (avoids Firestore `users/` + empty document id failures).
    func adoptLoggedInUser(_ user: AppSessionUser) {
        currentUserId = user.uid
    }

    var cardMethods: [PaymentMethodRecord] {
        methods.filter { normalizedType($0) == "CARD" }
    }

    var bankMethods: [PaymentMethodRecord] {
        methods.filter { normalizedType($0) == "BANK" }
    }

    var mobileMoneyMethods: [PaymentMethodRecord] {
        methods.filter { normalizedType($0) == "MOBILE_MONEY" }
    }

    func refresh(user: AppSessionUser) async {
        adoptLoggedInUser(user)
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let methodsTask = repository.fetchPaymentMethods(uid: user.uid)
            async let payoutTask = repository.fetchPayoutStatus()
            methods = try await methodsTask
            payoutStatus = try await payoutTask
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func startPayoutSetup() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }
        do {
            try await repository.createConnectAccount()
            onboardingUrl = try await repository.createOnboardingLink()
            payoutStatus = try await repository.fetchPayoutStatus()
            statusMessage = onboardingUrl.isEmpty ? "Payout setup started." : "Payout setup link generated."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func createOnboardingLink() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }
        do {
            onboardingUrl = try await repository.createOnboardingLink()
            if onboardingUrl.isEmpty {
                errorMessage = "Onboarding URL was not returned."
            } else {
                statusMessage = "Onboarding link generated."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Android parity (`AddCreditCardSheet` + `addPaymentMethodWithExternalAccount`): Stripe card token, then `addPaymentMethod` + `attachExternalAccount`.
    func addCard(name: String, number: String, expiry: String, cvc: String) async -> PaymentMethodActionResult {
        let sanitizedNumber = number.filter(\.isNumber)
        let sanitizedCVC = cvc.filter(\.isNumber)
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Cardholder name is required.")
        }
        if let error = validateCardNumber(sanitizedNumber) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateExpiry(expiry) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateCVC(sanitizedCVC) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        guard let expiryComponents = parsedExpiry(expiry) else {
            return PaymentMethodActionResult(success: false, message: "Expiry must be in MM/YY format.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let payoutTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let chargeTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let response = try await repository.createCardRecord(
                cardHolderName: name,
                brand: inferredCardBrand(for: sanitizedNumber),
                last4: String(sanitizedNumber.suffix(4)),
                expiryDate: expiry,
                isDefault: methods.isEmpty
            )
            do {
                try await repository.attachExternalAccount(
                    paymentMethodId: response.paymentMethodId,
                    externalAccountToken: payoutTokenId,
                    methodType: "CARD",
                    chargeExternalAccountToken: chargeTokenId
                )
                methods = try await repository.fetchPaymentMethods(uid: currentUserId)
                return PaymentMethodActionResult(success: true, message: response.message)
            } catch {
                methods = try await repository.fetchPaymentMethods(uid: currentUserId)
                let pendingMessage = "Card saved. Additional Stripe linking is pending: \(AppErrorMapper.message(from: error))"
                return PaymentMethodActionResult(success: true, message: pendingMessage)
            }
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func relinkCard(methodId: String, name: String, number: String, expiry: String, cvc: String) async -> PaymentMethodActionResult {
        let cleanMethodId = methodId.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedNumber = number.filter(\.isNumber)
        let sanitizedCVC = cvc.filter(\.isNumber)
        guard !cleanMethodId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Card identifier is missing.")
        }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Cardholder name is required.")
        }
        if let error = validateCardNumber(sanitizedNumber) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateExpiry(expiry) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateCVC(sanitizedCVC) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        guard let expiryComponents = parsedExpiry(expiry) else {
            return PaymentMethodActionResult(success: false, message: "Expiry must be in MM/YY format.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let payoutTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let chargeTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            try await repository.attachExternalAccount(
                paymentMethodId: cleanMethodId,
                externalAccountToken: payoutTokenId,
                methodType: "CARD",
                chargeExternalAccountToken: chargeTokenId
            )
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: "Card re-linked successfully.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func addBankAccount(
        bankName: String,
        accountHolderName: String,
        accountNumber: String,
        routingNumber: String,
        countryCode: String,
        currency: String
    ) async -> PaymentMethodActionResult {
        let normalizedCountryCode = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sanitized = normalizeBankAccountNumber(accountNumber, countryCode: normalizedCountryCode)
        let sanitizedRouting = routingNumber.filter(\.isNumber)
        let normalizedCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Bank name is required.")
        }
        if accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Account holder name is required.")
        }
        if normalizedCountryCode.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Country is required.")
        }
        if normalizedCurrency.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Currency is required.")
        }
        if let error = validateBankAccountNumber(sanitized, countryCode: normalizedCountryCode) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if normalizedCountryCode == "US" && sanitizedRouting.count != 9 {
            return PaymentMethodActionResult(success: false, message: "Routing number is required for US accounts.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let payoutTokenId = try await StripePaymentsService.shared.createBankAccountToken(
                countryCode: normalizedCountryCode,
                currency: normalizedCurrency,
                accountNumber: sanitized,
                routingNumber: normalizedCountryCode == "US" ? sanitizedRouting : nil,
                accountHolderName: accountHolderName
            )
            let chargeTokenId: String?
            if normalizedCountryCode == "US" {
                chargeTokenId = try await StripePaymentsService.shared.createBankAccountToken(
                    countryCode: normalizedCountryCode,
                    currency: normalizedCurrency,
                    accountNumber: sanitized,
                    routingNumber: sanitizedRouting,
                    accountHolderName: accountHolderName
                )
            } else {
                chargeTokenId = nil
            }

            let response = try await repository.createBankAccountRecord(
                bankName: bankName,
                accountHolderName: accountHolderName,
                accountNumber: sanitized,
                routingNumber: normalizedCountryCode == "US" ? sanitizedRouting : nil,
                countryCode: normalizedCountryCode,
                currency: normalizedCurrency,
                isDefault: methods.isEmpty
            )
            do {
                try await repository.attachExternalAccount(
                    paymentMethodId: response.paymentMethodId,
                    externalAccountToken: payoutTokenId,
                    methodType: "BANK",
                    chargeExternalAccountToken: chargeTokenId
                )
                methods = try await repository.fetchPaymentMethods(uid: currentUserId)
                return PaymentMethodActionResult(success: true, message: response.message)
            } catch {
                methods = try await repository.fetchPaymentMethods(uid: currentUserId)
                let pendingMessage = "Bank account saved. Additional Stripe linking is pending: \(AppErrorMapper.message(from: error))"
                return PaymentMethodActionResult(success: true, message: pendingMessage)
            }
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    /// US bank via Stripe Financial Connections (Android `PaymentMethodsScreen` instant flow).
    func addUsBankAccountViaFinancialConnections(
        label: String,
        accountHolderName: String,
        email: String?,
        presenter: UIViewController
    ) async -> PaymentMethodActionResult {
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHolder = accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanLabel.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Bank label is required.")
        }
        if cleanHolder.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Account holder name is required.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let clientSecret = try await repository.createUsBankAccountSetupIntent(
                accountHolderName: cleanHolder,
                email: email
            )

            let returnURL = "volunteersapp://stripe-redirect"
            let collectedPaymentMethodId: String = try await withCheckedThrowingContinuation { continuation in
                let collector = STPBankAccountCollector()
                let params = STPCollectBankAccountParams.collectUSBankAccountParams(
                    with: cleanHolder,
                    email: email
                )
                collector.collectBankAccountForSetup(
                    clientSecret: clientSecret,
                    returnURL: returnURL,
                    params: params,
                    from: presenter,
                    onEvent: { _ in },
                    completion: { setupIntent, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let setupIntent else {
                            continuation.resume(
                                throwing: PaymentMethodsError.invalidResponse("Stripe did not return a bank setup intent.")
                            )
                            return
                        }

                        if let paymentMethod = setupIntent.paymentMethod,
                           !paymentMethod.stripeId.isEmpty {
                            continuation.resume(returning: paymentMethod.stripeId)
                            return
                        }
                        let obj = setupIntent as AnyObject
                        let candidateKeys = ["paymentMethodID", "paymentMethodId", "paymentMethod", "payment_method"]
                        for key in candidateKeys {
                            if let value = obj.value?(forKey: key) as? String,
                               value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("pm_") {
                                continuation.resume(returning: value)
                                return
                            }
                        }

                        continuation.resume(
                            throwing: PaymentMethodsError.invalidResponse("Stripe did not return a linked bank payment method id.")
                        )
                    }
                )
            }

            let saved = try await repository.addUsBankAccountFromFinancialConnections(
                stripePaymentMethodId: collectedPaymentMethodId,
                label: cleanLabel,
                accountHolderName: cleanHolder,
                isDefault: methods.isEmpty
            )

            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: saved.message)
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func normalizedMobileMoneyNational(phone: String, dialCode: String) -> String {
        let raw = phone.filter(\.isNumber)
        let dialDigits = normalizeDialCode(dialCode).filter(\.isNumber)
        return Self.stripLeadingNationalTrunkZeros(raw, dialDigits: dialDigits)
    }

    func canonicalMobileMoneyOtpKey(phone: String, dialCode: String) -> String {
        "\(normalizeDialCode(dialCode))\(normalizedMobileMoneyNational(phone: phone, dialCode: dialCode))"
    }

    func addMobileMoneyAccount(
        phone: String,
        network: String,
        registeredName: String,
        country: String,
        dialCode: String,
        currency: String
    ) async -> PaymentMethodActionResult {
        let normalizedDialCode = normalizeDialCode(dialCode)
        if normalizedDialCode == "+" {
            return PaymentMethodActionResult(success: false, message: "Dial code is required.")
        }
        let national = normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
        if national.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Phone number is required.")
        }
        if national.count < 8 || national.count > 15 {
            return PaymentMethodActionResult(success: false, message: "Phone number must be 8-15 digits.")
        }
        if network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Network is required.")
        }
        if registeredName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Registered name is required.")
        }
        if country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Country is required.")
        }
        let normalizedCurrency = currency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if normalizedCurrency.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Currency is required.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await repository.addMobileMoneyAccount(
                phone: national,
                network: network.trimmingCharacters(in: .whitespacesAndNewlines),
                registeredName: registeredName.trimmingCharacters(in: .whitespacesAndNewlines),
                country: country.trimmingCharacters(in: .whitespacesAndNewlines),
                dialCode: normalizedDialCode,
                currency: normalizedCurrency,
                isDefault: methods.isEmpty
            )
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: response.message)
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func requestMobileMoneyVerification(methodId: String) async -> PaymentMethodActionResult {
        isWorking = true
        defer { isWorking = false }
        do {
            let message = try await repository.requestMobileMoneyVerification(paymentMethodId: methodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: message)
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func requestMobileMoneyPhoneOtp(
        phone: String,
        dialCode: String
    ) async -> PaymentMethodActionResult {
        let normalizedDialCode = normalizeDialCode(dialCode)
        if normalizedDialCode == "+" {
            return PaymentMethodActionResult(success: false, message: "Dial code is required.")
        }
        let national = normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
        if national.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Phone number is required.")
        }
        if national.count < 8 || national.count > 15 {
            return PaymentMethodActionResult(success: false, message: "Phone number must be 8-15 digits.")
        }
        do {
            let message = try await repository.requestMobileMoneyPhoneOtp(
                phone: national,
                dialCode: normalizedDialCode
            )
            return PaymentMethodActionResult(
                success: true,
                message: message.message,
                alreadyVerified: message.alreadyVerified
            )
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func verifyMobileMoneyPhoneOtp(
        phone: String,
        dialCode: String,
        code: String
    ) async -> PaymentMethodActionResult {
        let normalizedDialCode = normalizeDialCode(dialCode)
        if normalizedDialCode == "+" {
            return PaymentMethodActionResult(success: false, message: "Dial code is required.")
        }
        let national = normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
        if national.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Phone number is required.")
        }
        if national.count < 8 || national.count > 15 {
            return PaymentMethodActionResult(success: false, message: "Phone number must be 8-15 digits.")
        }
        let cleanCode = code.filter(\.isNumber)
        if cleanCode.count != 6 {
            return PaymentMethodActionResult(success: false, message: "Enter the 6-digit code.")
        }
        do {
            let message = try await repository.verifyMobileMoneyPhoneOtp(
                phone: national,
                dialCode: normalizedDialCode,
                code: cleanCode
            )
            return PaymentMethodActionResult(
                success: true,
                message: message.message,
                alreadyVerified: message.alreadyVerified
            )
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func deletePaymentMethod(methodId: String) async -> PaymentMethodActionResult {
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "You must be logged in.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.deletePaymentMethod(uid: currentUserId, methodId: methodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: "Payment method deleted successfully.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func setDefault(methodId: String) async -> PaymentMethodActionResult {
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "You must be logged in.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.setDefaultPaymentMethod(uid: currentUserId, methodId: methodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: "Default payment method updated.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func isDefault(_ method: PaymentMethodRecord) -> Bool {
        method.isDefault == true
    }

    func methodId(_ method: PaymentMethodRecord) -> String {
        if let id = method.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        if let external = method.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines), !external.isEmpty {
            return external
        }
        return ""
    }

    func displayName(_ method: PaymentMethodRecord) -> String {
        switch normalizedType(method) {
        case "CARD":
            return method.label ?? method.brand ?? "Card"
        case "BANK":
            return method.label ?? method.bankName ?? "Bank Account"
        case "MOBILE_MONEY":
            let network = method.network ?? method.brand ?? "Mobile Money"
            let phone = method.phoneNumber ?? ""
            return phone.isEmpty ? network : "\(network) (\(phone))"
        default:
            return method.label ?? method.brand ?? method.type ?? "Method"
        }
    }

    func subtitle(_ method: PaymentMethodRecord) -> String {
        let last4 = method.last4 ?? "0000"
        switch normalizedType(method) {
        case "CARD":
            return "**** **** **** \(last4)"
        case "BANK":
            return "Account ****\(last4)"
        case "MOBILE_MONEY":
            let status = normalizedVerificationStatus(method)
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
            return "\(method.country ?? "") - \(status)"
        default:
            return "**** \(last4)"
        }
    }

    func setupStatusMessage(_ method: PaymentMethodRecord) -> String? {
        switch normalizedType(method) {
        case "CARD":
            let hasChargeMethod =
                method.chargePaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.stripePaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let hasPayoutAttachment =
                method.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if hasChargeMethod && method.requiresRelinkForCharges != true {
                return hasPayoutAttachment ?
                    nil :
                    (method.requiresPayoutSetup == true ?
                        "This card is ready for deposits. Complete payout setup to enable card withdrawals." :
                        "This card is ready for deposits. Card payout attachment is still pending.")
            }
            return "Stripe charge setup is still required before this card can fund transfers."
        case "BANK":
            let hasPayoutAttachment =
                method.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let hasAchSource =
                method.chargeSourceId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.achDebitEnabled == true
            if hasPayoutAttachment && hasAchSource {
                return nil
            }
            if hasPayoutAttachment {
                return "Payout attachment is saved, but ACH funding is not fully linked yet."
            }
            if hasAchSource {
                return "ACH funding is linked, but payout attachment is still missing."
            }
            return "Payout or ACH linking is still required before this bank account is fully ready."
        case "MOBILE_MONEY":
            if method.phoneOwnershipVerified != true {
                return "OTP ownership verification and provider verification are required before cash-out."
            }
            if normalizedVerificationStatus(method) != "VERIFIED" {
                return "Provider verification is still required before cash-out."
            }
            return nil
        default:
            return nil
        }
    }

    func normalizedVerificationStatus(_ method: PaymentMethodRecord) -> String {
        let status = (method.verificationStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !status.isEmpty {
            return status
        }
        return method.phoneOwnershipVerified == true ? "VERIFIED" : "UNVERIFIED"
    }

    private func normalizedType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func validateCardNumber(_ number: String) -> String? {
        if number.isEmpty { return "Card number is required." }
        if number.count < 12 || number.count > 19 { return "Card number length is invalid." }
        if !passesLuhn(number) { return "Card number is invalid." }
        return nil
    }

    private func validateExpiry(_ expiry: String) -> String? {
        let pattern = try? NSRegularExpression(pattern: "^(0[1-9]|1[0-2])/[0-9]{2}$")
        let range = NSRange(location: 0, length: expiry.count)
        guard pattern?.firstMatch(in: expiry, options: [], range: range) != nil else {
            return "Expiry must be in MM/YY format."
        }

        let parts = expiry.split(separator: "/")
        guard parts.count == 2,
              let month = Int(parts[0]),
              let year = Int(parts[1]) else {
            return "Expiry must be in MM/YY format."
        }

        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date()) % 100
        let currentMonth = calendar.component(.month, from: Date())

        if year < currentYear || (year == currentYear && month < currentMonth) {
            return "Card is expired."
        }

        return nil
    }

    private func validateCVC(_ cvc: String) -> String? {
        if cvc.isEmpty { return "Security code is required." }
        if cvc.count < 3 || cvc.count > 4 { return "Security code must be 3 or 4 digits." }
        return nil
    }

    private func parsedExpiry(_ expiry: String) -> (month: UInt, year: UInt)? {
        let parts = expiry.split(separator: "/")
        guard parts.count == 2,
              let monthValue = UInt(parts[0]),
              let yearValue = UInt(parts[1]) else {
            return nil
        }

        let normalizedYear: UInt
        if yearValue < 100 {
            normalizedYear = 2000 + yearValue
        } else {
            normalizedYear = yearValue
        }

        return (monthValue, normalizedYear)
    }

    private func inferredCardBrand(for cardNumber: String) -> String {
        if cardNumber.hasPrefix("4") { return "VISA" }
        let prefix2 = Int(cardNumber.prefix(2)) ?? 0
        let prefix4 = Int(cardNumber.prefix(4)) ?? 0
        if (51...55).contains(prefix2) || (2221...2720).contains(prefix4) {
            return "MASTERCARD"
        }
        if ["34", "37"].contains(String(cardNumber.prefix(2))) {
            return "AMEX"
        }
        if ["60", "65", "64"].contains(String(cardNumber.prefix(2))) || cardNumber.hasPrefix("6011") {
            return "DISCOVER"
        }
        return "CARD"
    }

    private func normalizeBankAccountNumber(_ input: String, countryCode: String) -> String {
        let compact = input.replacingOccurrences(of: " ", with: "")
        if countryCode == "US" {
            return String(compact.filter(\.isNumber).prefix(18))
        }
        return String(compact.filter { $0.isLetter || $0.isNumber }.uppercased().prefix(34))
    }

    private func validateBankAccountNumber(_ number: String, countryCode: String) -> String? {
        if number.isEmpty { return "Account number is required." }
        if countryCode == "US" {
            if number.contains(where: { !$0.isNumber }) { return "Account number must contain digits only." }
            if number.count < 6 { return "Account number is too short." }
            if number.count > 18 { return "Account number is too long." }
            return nil
        }

        if number.count < 6 { return "Account number/IBAN is too short." }
        if number.count > 34 { return "Account number/IBAN is too long." }
        return nil
    }

    private func passesLuhn(_ number: String) -> Bool {
        var sum = 0
        var shouldDouble = false

        for char in number.reversed() {
            guard var digit = Int(String(char)) else { return false }
            if shouldDouble {
                digit *= 2
                if digit > 9 { digit -= 9 }
            }
            sum += digit
            shouldDouble.toggle()
        }
        return sum % 10 == 0
    }

    private func normalizeDialCode(_ value: String) -> String {
        let digits = value.filter(\.isNumber)
        return digits.isEmpty ? "+" : "+\(digits)"
    }

    private static func stripLeadingNationalTrunkZeros(_ nationalDigits: String, dialDigits: String) -> String {
        var digits = nationalDigits
        guard !dialDigits.isEmpty, digits.first == "0", !digits.hasPrefix(dialDigits) else {
            return digits
        }
        let stripped = String(digits.drop(while: { $0 == "0" }))
        if stripped.count >= 8 && stripped.count <= 15 {
            digits = stripped
        }
        return digits
    }
}
