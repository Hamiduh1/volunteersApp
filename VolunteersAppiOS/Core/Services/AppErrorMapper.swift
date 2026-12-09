import Foundation
import FirebaseAuth
import FirebaseFunctions
import FirebaseStorage

enum AppErrorMapper {
    static func message(from error: Error) -> String {
        sanitizeUserFacingMessage(resolveMessage(from: error))
    }

    /// Removes provider/backend branding and maps common wallet setup failures to plain language.
    static func sanitizeUserFacingMessage(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let lower = trimmed.lowercased()

        if lower.contains("already exists")
            || lower.contains("already_exists")
            || lower.contains("already registered")
            || lower.contains("duplicate") {
            if lower.contains("phone") || lower.contains("mobile") {
                return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "This phone number is already linked to another transfer account. Use a different number or contact support." :
                    "This phone number is already linked to another wallet account. Use a different number or contact support."
            }
            if lower.contains("email") {
                return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "This email is already linked to another transfer account. Contact support if you need help." :
                    "This email is already linked to another wallet account. Contact support if you need help."
            }
            if lower.contains("customer") || lower.contains("account") || lower.contains("user") {
                return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "These details are already linked to another transfer account. Use different profile details or contact support." :
                    "These details are already linked to another wallet account. Use different profile details or contact support."
            }
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "This information is already linked to another transfer account. Contact support if you need help." :
                "This information is already linked to another wallet account. Contact support if you need help."
        }

        if lower.contains("hosted wallet activation is not enabled")
            || lower.contains("business api access")
            || lower.contains("invalid_business_api_request")
            || lower.contains("invalid business api request") {
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Direct transfer setup is not available for this account yet. Please contact support." :
                "Wallet activation is not available for this account yet. Please contact support."
        }

        if lower.contains("configured api credentials")
            || lower.contains("auth-header setup")
            || lower.contains("invalid authorization header")
            || lower.contains("authorization header is missing")
            || lower.contains("authentication_error")
            || lower.contains("bank code lookup could not authenticate") {
            // Prefer a bank/SWIFT-specific message when this is clearly a code lookup.
            if lower.contains("bank code")
                || lower.contains("swift")
                || lower.contains("bic")
                || lower.contains("routing number")
                || lower.contains("institution") {
                return "Bank code lookup could not authenticate with the payment partner. This is a server API-key configuration issue — not a problem with the SWIFT/BIC you entered. Ask support to confirm the live payment-partner API key is deployed."
            }
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Direct transfer setup is temporarily unavailable. Please try again later or contact support." :
                "Wallet activation is temporarily unavailable. Please try again later or contact support."
        }

        if lower.contains("swift/bic belongs to")
            || lower.contains("does not match the selected recipient country")
            || lower.contains("swift code country") {
            return trimmed
        }

        if lower.contains("could not activate your hosted wallet")
            || lower.contains("could not activate your wallet")
            || lower.contains("hosted wallet auto-provisioning failed") {
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "We could not finish your transfer setup right now. Check your profile details and try again, or contact support." :
                "We could not activate your wallet right now. Check your profile details and try again, or contact support."
        }

        if lower.contains("mobile money phone otp is not configured")
            || lower.contains("mobile_money_phone_otp_provider")
            || lower.contains("twilio verify is missing")
            || lower.contains("phone verification is not available") {
            return "Phone verification is not available right now. Please try again later or contact support."
        }

        if lower.contains("live transfer pricing")
            || (lower.contains("transfer pricing") && lower.contains("unavailable")) {
            return "Live transfer pricing is temporarily unavailable for this route. Refresh and try again."
        }

        if lower.contains("exchange rate")
            || (lower.contains("fx") && lower.contains("unavailable")) {
            return "Live exchange rate is temporarily unavailable right now. Refresh and try again."
        }

        if lower.contains("email_verification_provider is not configured")
            || lower.contains("email verification provider is not configured") {
            return "Email verification is not available right now. Try phone OTP on the verify screen, or contact support."
        }

        if lower.contains("resend email provider is enabled but")
            || (lower.contains("resend_api_key") && lower.contains("missing")) {
            return "Verification email could not be sent because the mail service is not fully configured. Try phone OTP or contact support."
        }

        if lower.contains("app check") || lower.contains("appcheck") || lower.contains("app attestation") {
            return "Verification was blocked by Firebase App Check. Register this device’s debug token in Firebase Console → App Check, then rebuild and try again."
        }

        // Stripe Managed Risk / full-dashboard accounts require card_payments with transfers.
        if lower.contains("transfers capability") && lower.contains("card_payments") {
            return "Seller setup needs a fresh Stripe account for current payout rules. Tap Reset seller setup, then start Marketplace earnings again."
        }
        if lower.contains("recreated for current stripe payout")
            || lower.contains("reset seller setup") {
            return neutralizingPartnerNames(trimmed)
        }

        if lower.contains("verify this mobile money phone number with otp")
            || lower.contains("verify phone with otp") {
            return trimmed
        }

        if lower.contains("failed_to_create_business_payment_method")
            || lower.contains("failed to create business payment method") {
            return "We could not verify this mobile money number with the payment partner. Confirm the selected country, network, and number. If they are correct, this route is not enabled for this account yet."
        }

        // Pending registration / confirm copy must stay intact. A successful
        // canProceed pending draft is not a hard Add-Recipient failure.
        if lower.contains("saved as pending")
            || lower.contains("stays saved as pending")
            || lower.contains("pending until the provider")
            || lower.contains("pending provider confirmation")
            || (lower.contains("try confirm again") && lower.contains("pending")) {
            return neutralizingPartnerNames(trimmed)
        }

        // Afriex GET /payment-method/resolve hard rejects: thrown 401/403 / API-key
        // / access-pending, or INTERNAL_SERVER_ERROR when the callable fails closed.
        // Do not use this for successful pending registration (canProceed: true).
        if lower.contains("internal_server_error")
            || lower.contains("internal server error")
            || (lower.contains("it's not you") && lower.contains("reach out to support"))
            || (lower.contains("its not you") && lower.contains("reach out to support")) {
            if lower.contains("payment-method")
                || lower.contains("payment method")
                || lower.contains("mobile money")
                || lower.contains("/api/v1/")
                || lower.contains("get /api") {
                return "Mobile money verification is temporarily unavailable. Your number was not rejected — try again shortly. No money was moved."
            }
        }

        if lower.contains("afriex")
            || lower.contains("dahabshiil")
            || lower.contains("stripe")
            || lower.contains("provider-hosted wallet")
            || lower.contains("hosted wallet") && lower.contains("provider") {
            return replaceProviderBranding(in: trimmed)
        }

        return trimmed
    }

    private static let partnerNamePattern = "(?:Stripe|Afriex|Dahabshiil)"

    /// Display-only cleanup that hides payment partner names (Stripe, Afriex, Dahabshiil) from user-facing text.
    /// Never apply to identifiers, payload values, or anything written back to Firestore.
    static func neutralizingPartnerNames(_ text: String) -> String {
        let lower = text.lowercased()
        guard lower.contains("stripe") || lower.contains("afriex") || lower.contains("dahabshiil") else {
            return text
        }
        let p = partnerNamePattern
        let rules: [(String, String)] = [
            ("\\s*\\(\\s*\(p)(?:\\s+[A-Za-z]+)*\\s*\\)", ""),
            ("\\b\(p)\\s+(?=(?:card|bank|account|payout|wallet|transfer|charge|withdrawal|withdraw|funding|route|mobile|local|swift|ach)s?\\b)", ""),
            ("\\s+(?:via|through|by|on|with)\\s+\(p)(?:\\s+(?:Business\\s+API|Connect))?\\b", ""),
            ("\\b\(p)\\s+Business\\s+API\\b", "payment provider"),
            ("\\b\(p)\\s+Connect(?:ed)?\\b", "payout"),
            ("\\b\(p)[-_](?=[A-Za-z])", ""),
            ("\\b\(p)'s\\b", "the payment provider's"),
            ("\\b\(p)\\b", "payment provider"),
            ("payment provider(?:\\s+payment provider)+", "payment provider"),
            ("\\b(?:the|a|an)\\s+the\\s+payment provider", "the payment provider"),
            ("\\ban\\s+payment provider", "a payment provider"),
            ("[ \\t]{2,}", " "),
            ("\\s+([.,;:!?])", "$1")
        ]
        var result = text
        for (pattern, template) in rules {
            result = result.replacingOccurrences(
                of: pattern,
                with: template,
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceProviderBranding(in message: String) -> String {
        var result = neutralizingPartnerNames(message)
        let replacements = [
            "provider-hosted wallet",
            "hosted wallet",
        ]
        for token in replacements {
            result = result.replacingOccurrences(of: token, with: "payment provider", options: .caseInsensitive)
        }
        result = result.replacingOccurrences(of: "payment provider payment provider", with: "payment provider", options: .caseInsensitive)
        if WalletProductReleasePolicy.isTransactionOnlyRelease {
            result = result.replacingOccurrences(of: "activate your wallet", with: "finish your transfer setup", options: .caseInsensitive)
            result = result.replacingOccurrences(of: "adding money", with: "starting transfers", options: .caseInsensitive)
            result = result.replacingOccurrences(of: "add money", with: "send money", options: .caseInsensitive)
        }
        let cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Something went wrong with transfer setup. Please try again or contact support." :
                "Something went wrong with wallet setup. Please try again or contact support."
        }
        return cleaned
    }

    /// Raw callable/backend text before user-facing sanitization (for error classification).
    static func rawBackendMessage(from error: Error) -> String? {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain else { return nil }
        return extractFunctionsBackendMessage(from: nsError)
    }

    private static func resolveMessage(from error: Error) -> String {
        let nsError = error as NSError

        if nsError.domain == "FIRAuthInternalErrorDomain" {
            return authInternalErrorMessage(from: nsError)
        }

        if nsError.domain == AuthErrorDomain,
           let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .emailAlreadyInUse:
                return "This email is already registered. Sign in or reset the password."
            case .invalidEmail:
                return "Enter a valid email address."
            case .wrongPassword, .userNotFound, .invalidCredential:
                // Same wording for wrong password and unknown email so login
                // cannot be used to enumerate accounts.
                return "Email or password is incorrect."
            case .weakPassword:
                return "Password is too weak. Use at least 8 characters with mixed character types."
            case .userDisabled:
                return "This account has been disabled. Contact support."
            case .operationNotAllowed:
                return "Email/password sign-in is temporarily unavailable. Try again later."
            case .networkError:
                return "Network unavailable. Check your connection and try again."
            case .tooManyRequests:
                return "Too many attempts. Please wait a moment and try again."
            case .invalidAPIKey:
                return "Firebase Auth API key is invalid. Check the iOS GoogleService-Info.plist for this app."
            case .appNotAuthorized:
                return "This iOS app is not authorized for Firebase Auth. Check the bundle ID and iOS app registration in Firebase."
            case .keychainError:
                return "The device keychain could not complete sign-in. Restart the app/device and try again."
            case .userTokenExpired, .invalidUserToken:
                return "Your session expired. Sign in again."
            case .internalError:
                return authInternalErrorMessage(from: nsError)
            default:
                break
            }
        }

        if nsError.domain == FunctionsErrorDomain,
           let code = FunctionsErrorCode(rawValue: nsError.code) {
            let backendMessage = extractFunctionsBackendMessage(from: nsError)
            switch code {
            case .failedPrecondition:
                return backendMessage ?? "Operation cannot be completed right now. Check wallet balance and required setup, then retry."
            case .permissionDenied:
                return backendMessage ?? "Permission denied for this action. Check Firestore/Storage rules and user role access."
            case .invalidArgument:
                return backendMessage ?? "Some submitted fields are invalid. Review your inputs and try again."
            case .unauthenticated:
                return backendMessage ?? "Your session may be expired. Sign in again and retry."
            case .notFound:
                return backendMessage ?? "Backend function is not deployed or unavailable. Deploy latest functions and try again."
            case .resourceExhausted:
                return backendMessage ?? "Rate limit reached. Please wait a moment and retry."
            case .unavailable:
                return backendMessage ?? "Backend is temporarily unavailable. Please retry in a moment."
            case .deadlineExceeded:
                return backendMessage ?? "Request timed out. Please retry."
            case .internal:
                // Callable `INTERNAL` often drops server text on iOS; see `cleaned` filtering "internal".
                return backendMessage ?? "Server error while processing your request. Please try again."
            default:
                break
            }
        }

        if nsError.domain == StorageErrorDomain,
           let code = StorageErrorCode(rawValue: nsError.code) {
            switch code {
            case .unauthenticated:
                return "Upload blocked because your Firebase session is missing or expired. Sign in again and retry."
            case .unauthorized:
                // Prefer Firebase’s own message (includes gs://bucket/object). Optional ResponseBody
                // often carries JSON from GCS (e.g. App Check / rule evaluation hints).
                let primary = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                if let body = nsError.userInfo["ResponseBody"] as? String {
                    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        let cap = 220
                        let suffix = trimmed.count > cap ? String(trimmed.prefix(cap)) + "…" : trimmed
                        if primary.isEmpty {
                            return "Firebase Storage refused the upload. Server detail: \(suffix)"
                        }
                        return "\(primary) Server detail: \(suffix)"
                    }
                }
                if !primary.isEmpty {
                    return primary
                }
                return "Firebase Storage refused this upload. Check App Check enforcement, Storage rules, and that you are signed in."
            case .quotaExceeded:
                return "Firebase Storage quota was exceeded. Try again later or review the project's Storage limits."
            case .retryLimitExceeded:
                return "Upload timed out while contacting Firebase Storage. Check your connection and retry."
            case .bucketNotFound:
                return "Firebase Storage bucket is not configured for this iOS app. Check GoogleService-Info.plist and Firebase project settings."
            case .projectNotFound:
                return "Firebase Storage project could not be found. Verify the app is pointing to the correct Firebase project."
            case .objectNotFound:
                return "Uploaded file could not be found in Firebase Storage."
            case .cancelled:
                return "Upload was cancelled."
            case .invalidArgument:
                return "Upload request is invalid. Check the selected file type and try again."
            default:
                break
            }
        }

        if nsError.domain == NSCocoaErrorDomain,
           [4, 260].contains(nsError.code) {
            return "The selected photo or video file is no longer available on the device. Pick it again and retry."
        }

        if nsError.domain == "ChatRepository" || nsError.domain == "ConversationDetailViewModel" {
            let appMessage = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !appMessage.isEmpty {
                return appMessage
            }
        }

        let raw = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()

        // Stripe iOS SDK (tokenization, PaymentMethods, etc.) — surface card/bank messages instead of a generic NSError string.
        if nsError.domain.lowercased().contains("stripe") {
            let stripeMessageKeys = [
                "com.stripe.lib:ErrorMessageKey",
                "com.stripe.lib:cardErrorMessageKey",
                "STPErrorMessageKey",
            ]
            for key in stripeMessageKeys {
                if let text = nsError.userInfo[key] as? String {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            if let failure = nsError.userInfo[NSLocalizedFailureReasonErrorKey] as? String {
                let trimmed = failure.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if !raw.isEmpty && raw != "The operation couldn’t be completed."
                && raw != "The operation couldn't be completed." {
                return raw
            }
        }

        if lower.contains("app check")
            || lower.contains("app attestation failed")
            || lower.contains("exchangeapptestattestation")
            || lower.contains("exchangedebugtoken")
            || lower.contains("exchangedevicechecktoken")
            || lower.contains("firebaseappcheck.googleapis.com") {
            return "Upload blocked by App Check attestation. Verify your iOS App Check provider/token setup, then retry."
        }
        if lower.contains("required permission for this endpoint")
            || lower.contains("does not have the required permission")
            || (lower.contains("required permission") && lower.contains("acct_")) {
            return "Your card payout account needs to be set up again. Open Payment Methods, tap Reset Payout Setup, then Continue Setup and link this payment method again."
        }
        if lower.contains("only live keys can access")
            || lower.contains("test mode account link for an account that was created in live mode") {
            return "Payout setup mode mismatch. Open Payment Methods and finish setup again."
        }
        if lower.contains("a similar object exists in live mode")
            || lower.contains("a similar object exists in test mode")
            || (lower.contains("test mode key was used") && lower.contains("live mode"))
            || (lower.contains("live mode key was used") && lower.contains("test mode")) {
            return "Saved payout details do not match the current environment. Finish setup in Payment Methods."
        }
        if lower.contains("permission_denied") || lower.contains("insufficient permissions") {
            return "Permission denied for this action. Check Firestore/Storage rules and user role access."
        }
        if lower.contains("postsponsoredad")
            && (lower.contains("not found") || lower.contains("function") || lower.contains("unavailable")) {
            return "postSponsoredAd is not available yet. Deploy latest Firebase Functions and retry."
        }
        if lower.contains("failed_precondition") && (lower.contains("index") || lower.contains("query requires")) {
            return "This query needs a Firestore index. Create/deploy the required index and try again."
        }
        if lower.contains("unauthenticated") || lower.contains("authentication") || lower.contains("auth") {
            return "Your session may be expired. Sign in again and retry."
        }
        if lower.contains("not_found") || lower.contains("not found") {
            return "Requested data was not found."
        }
        if lower.contains("deadline-exceeded") || lower.contains("timed out") || lower.contains("timeout") {
            return "Request timed out. Please retry."
        }
        if isTransportNetworkFailureMessage(lower) {
            return "Network unavailable. Check your connection and try again."
        }
        if lower.contains("internal error") || lower.contains("internalerror") {
            return authInternalErrorMessage(from: nsError)
        }
        if raw.isEmpty {
            return "Something went wrong. Please try again."
        }
        return raw
    }

    private static func isTransportNetworkFailureMessage(_ lower: String) -> Bool {
        if lower.contains("user is offline")
            || lower.contains("recipient is offline")
            || lower.contains("signed in and online") {
            return false
        }
        return lower.contains("unable to resolve host")
            || lower.contains("not connected to the internet")
            || lower.contains("network connection was lost")
            || lower.contains("internet connection appears to be offline")
            || (lower.contains("network") && (lower.contains("unavailable") || lower.contains("error") || lower.contains("failed")))
    }

    private static func authInternalErrorMessage(from nsError: NSError) -> String {
        let detail = diagnosticDetail(from: nsError)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lower = detail.lowercased()

        if lower.contains("app check") || lower.contains("appcheck") || lower.contains("app attestation") {
            return "Sign-in was blocked by Firebase App Check. Register this device’s debug token in Firebase Console → App Check, then rebuild and try again."
        }
        if lower.contains("network") || lower.contains("offline") {
            return "Network unavailable during sign-in. Check your connection and try again."
        }
        if lower.contains("keychain") {
            return "The device keychain could not complete sign-in. Force quit the app, restart the device, and try again."
        }

        #if DEBUG
        if !detail.isEmpty, detail.uppercased() != "INTERNAL" {
            return "Sign-in failed (Firebase Auth internal): \(detail). If this persists, verify App Check debug token registration for this build."
        }
        #endif

        return "Sign-in could not reach Firebase Authentication. This is usually App Check enforcement or a network issue — not a wrong password. Force quit, reopen, and try again. If it persists, register the App Check debug token in Firebase Console."
    }

    private static func diagnosticDetail(from nsError: NSError) -> String? {
        let keys: [String] = [
            NSLocalizedFailureReasonErrorKey,
            NSDebugDescriptionErrorKey,
            NSLocalizedDescriptionKey,
        ]
        for key in keys {
            if let value = nsError.userInfo[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty,
                   trimmed != "An internal error has occurred, print and inspect the error details for more information." {
                    return trimmed
                }
            }
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            let underlyingText = underlying.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !underlyingText.isEmpty {
                return underlyingText
            }
        }
        return nil
    }

    private static func extractFunctionsBackendMessage(from nsError: NSError) -> String? {
        func cleaned(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let lower = trimmed.lowercased()
            if lower == "an internal error has occurred, print and inspect the error details for more information." {
                return nil
            }
            // Firebase Callable `INTERNAL` errors: iOS SDK drops the server message and uses this label.
            if lower == "internal" {
                return nil
            }
            if lower == "the operation couldn’t be completed."
                || lower == "the operation couldn't be completed." {
                return nil
            }
            return trimmed
        }

        if let details = nsError.userInfo["details"] as? [String: Any] {
            if let message = cleaned(details["message"] as? String) {
                return message
            }
            if let reason = cleaned(details["reasonMessage"] as? String) {
                return reason
            }
            if let error = cleaned(details["error"] as? String) {
                return error
            }
        }

        if let detailsString = nsError.userInfo["details"] as? String,
           let data = detailsString.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = cleaned(json["message"] as? String) { return message }
            if let reason = cleaned(json["reasonMessage"] as? String) { return reason }
            if let err = cleaned(json["error"] as? String) { return err }
        }

        if let detailsText = cleaned(nsError.userInfo["details"] as? String) {
            return detailsText
        }
        if let topMessage = cleaned(nsError.userInfo["message"] as? String) {
            return topMessage
        }
        if let failureReason = cleaned(nsError.userInfo[NSLocalizedFailureReasonErrorKey] as? String) {
            return failureReason
        }
        if let localized = cleaned(nsError.userInfo[NSLocalizedDescriptionKey] as? String) {
            return localized
        }
        return cleaned(nsError.localizedDescription)
    }
}
