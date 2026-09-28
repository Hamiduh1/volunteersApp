import Foundation
import FirebaseAuth
import FirebaseFunctions

enum AppErrorMapper {
    static func message(from error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == AuthErrorDomain,
           let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .emailAlreadyInUse:
                return "This email is already registered. Sign in or reset the password."
            case .invalidEmail:
                return "Enter a valid email address."
            case .wrongPassword:
                return "Incorrect password."
            case .userNotFound:
                return "No account found for this email."
            case .weakPassword:
                return "Password is too weak. Use at least 6 characters."
            case .networkError:
                return "Network unavailable. Check your connection and try again."
            case .tooManyRequests:
                return "Too many attempts. Please wait a moment and try again."
            case .internalError:
                return "Authentication service is temporarily unavailable. Please try again."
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
                return backendMessage ?? "Server error while processing your request. Please try again."
            default:
                break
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
        if lower.contains("a similar object exists in live mode")
            || lower.contains("a similar object exists in test mode")
            || (lower.contains("test mode key was used") && lower.contains("live mode"))
            || (lower.contains("live mode key was used") && lower.contains("test mode")) {
            return "Stripe key mode mismatch detected. The iOS app and Firebase Functions must both use live keys or both use test keys."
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
        if lower.contains("network") || lower.contains("offline") || lower.contains("unable to resolve host") {
            return "Network unavailable. Check your connection and try again."
        }
        if lower.contains("internal error") || lower.contains("internalerror") {
            return "Authentication service is temporarily unavailable. Please try again."
        }
        if raw.isEmpty {
            return "Something went wrong. Please try again."
        }
        return raw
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
