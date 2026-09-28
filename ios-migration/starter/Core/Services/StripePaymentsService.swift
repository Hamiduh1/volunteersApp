import Foundation
import StripePayments

enum StripePaymentsServiceError: LocalizedError {
    case missingPublishableKey
    case unexpandedBuildSetting
    case invalidCardData
    case invalidBankData

    var errorDescription: String? {
        switch self {
        case .missingPublishableKey:
            return "Stripe publishable key is missing. Ensure STRIPE_PUBLISHABLE_KEY is set for the active iOS target (Build Settings or xcconfig) and exposed via Info.plist (INFOPLIST_KEY_STRIPE_PUBLISHABLE_KEY). If running from Xcode, clean build folder and reinstall the app."
        case .unexpandedBuildSetting:
            return "Stripe publishable key build setting was not expanded into Info.plist. Ensure the active target configuration uses the xcconfig that defines STRIPE_PUBLISHABLE_KEY, then clean build and reinstall the app."
        case .invalidCardData:
            return "Card details are incomplete."
        case .invalidBankData:
            return "Bank details are incomplete."
        }
    }
}

final class StripePaymentsService {
    static let shared = StripePaymentsService()

    private init() {}

    private(set) var lastConfigurationError: Error?

    /// Call once at app startup to surface configuration problems early.
    @discardableResult
    func bootstrap() -> Bool {
        do {
            try configureStripeIfNeeded()
            lastConfigurationError = nil
            return true
        } catch {
            lastConfigurationError = error
            return false
        }
    }

    func createCardToken(
        cardholderName: String,
        number: String,
        expiryMonth: UInt,
        expiryYear: UInt,
        cvc: String
    ) async throws -> String {
        try configureStripeIfNeeded()

        let cleanNumber = number.filter(\.isNumber)
        let cleanCVC = cvc.filter(\.isNumber)
        guard !cleanNumber.isEmpty, expiryMonth > 0, expiryYear > 0, !cleanCVC.isEmpty else {
            throw StripePaymentsServiceError.invalidCardData
        }

        let params = STPCardParams()
        params.name = cardholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        params.number = cleanNumber
        params.expMonth = NSNumber(value: expiryMonth).uintValue
        params.expYear = NSNumber(value: expiryYear).uintValue
        params.cvc = cleanCVC

        return try await withCheckedThrowingContinuation { continuation in
            STPAPIClient.shared.createToken(withCard: params) { token, error in
                // Resume on the main queue so `@MainActor` callers (e.g. payment UI) never continue from a Stripe URLSession callback thread.
                DispatchQueue.main.async {
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let tokenId = token?.tokenId, !tokenId.isEmpty else {
                        continuation.resume(throwing: StripePaymentsServiceError.invalidCardData)
                        return
                    }
                    continuation.resume(returning: tokenId)
                }
            }
        }
    }

    func createBankAccountToken(
        countryCode: String,
        currency: String,
        accountNumber: String,
        routingNumber: String?,
        accountHolderName: String
    ) async throws -> String {
        try configureStripeIfNeeded()

        let cleanCountryCode = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cleanCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let compactAccountNumber = accountNumber.replacingOccurrences(of: " ", with: "")
        let cleanRoutingNumber = routingNumber?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanCountryCode.isEmpty, !cleanCurrency.isEmpty, !compactAccountNumber.isEmpty else {
            throw StripePaymentsServiceError.invalidBankData
        }

        let params = STPBankAccountParams()
        params.country = cleanCountryCode
        params.currency = cleanCurrency
        params.accountNumber = compactAccountNumber
        params.routingNumber = cleanCountryCode == "US" ? cleanRoutingNumber : nil
        params.accountHolderName = accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        params.accountHolderType = .individual

        return try await withCheckedThrowingContinuation { continuation in
            STPAPIClient.shared.createToken(withBankAccount: params) { token, error in
                DispatchQueue.main.async {
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let tokenId = token?.tokenId, !tokenId.isEmpty else {
                        continuation.resume(throwing: StripePaymentsServiceError.invalidBankData)
                        return
                    }
                    continuation.resume(returning: tokenId)
                }
            }
        }
    }

    private func configureStripeIfNeeded() throws {
        let publishableKey = try stripePublishableKey()
        if STPAPIClient.shared.publishableKey != publishableKey {
            STPAPIClient.shared.publishableKey = publishableKey
        }
    }

    private func stripePublishableKey() throws -> String {
        func cleanedString(_ value: Any?) -> String? {
            switch value {
            case let string as String:
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            case let number as NSNumber:
                let trimmed = number.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            default:
                return nil
            }
        }

        func normalizedPublishableKey(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("pk_") else { return nil }
            return trimmed
        }

        func scanInfoPlist(_ bundle: Bundle) throws -> String? {
            // Prefer Android-style key name first (see `R.string.stripe_publishable_key` parity note in VolunteersAppiOS.xcconfig).
            let infoKeysToCheck = [
                "stripe_publishable_key",
                "STRIPE_PUBLISHABLE_KEY",
                "StripePublishableKey",
            ]

            for infoKeyName in infoKeysToCheck {
                let fromPlistAPI = cleanedString(bundle.object(forInfoDictionaryKey: infoKeyName))
                if let key = fromPlistAPI.flatMap(normalizedPublishableKey) {
                    return key
                }

                let fromDictionary = cleanedString(bundle.infoDictionary?[infoKeyName])
                if let key = fromDictionary.flatMap(normalizedPublishableKey) {
                    return key
                }
            }

            if let dict = bundle.infoDictionary {
                for (key, value) in dict where key.localizedCaseInsensitiveContains("STRIPE") {
                    guard let candidate = cleanedString(value) else { continue }
                    if candidate.contains("$(") && candidate.contains("STRIPE_PUBLISHABLE_KEY") {
                        throw StripePaymentsServiceError.unexpandedBuildSetting
                    }
                    if let pk = normalizedPublishableKey(candidate) {
                        return pk
                    }
                }
            }

            return nil
        }

        // Primary: generated Info.plist key via INFOPLIST_KEY_STRIPE_PUBLISHABLE_KEY.
        // Note: depending on how the code is linked (app target vs framework), the relevant Info.plist may not be Bundle.main.
        let bundlesToCheck: [Bundle] = [
            .main,
            Bundle(for: StripePaymentsService.self),
        ]

        for bundle in bundlesToCheck {
            if let key = try scanInfoPlist(bundle) {
                return key
            }
        }

        let envKey = ProcessInfo.processInfo.environment["STRIPE_PUBLISHABLE_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let envKey, !envKey.isEmpty, let pk = normalizedPublishableKey(envKey) {
            return pk
        }

        throw StripePaymentsServiceError.missingPublishableKey
    }
}
