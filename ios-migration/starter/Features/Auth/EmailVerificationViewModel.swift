import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

@MainActor
final class EmailVerificationViewModel: ObservableObject {
    @Published var email = ""
    @Published var code = ""

    @Published var isLoading = false
    @Published var isResending = false
    @Published var isRequestingPhoneOtp = false
    @Published var isVerifyingPhoneOtp = false
    @Published var resendCooldownSeconds = 0
    @Published var phoneOtpCooldownSeconds = 0
    @Published var maskedPhoneForOtp: String?
    @Published var errorMessage: String?
    @Published var infoMessage: String?
    @Published var verificationSuccess = false

    private let db = Firestore.firestore()
    private let cooldownSeconds = 120
    private var cooldownTask: Task<Void, Never>?
    private var phoneCooldownTask: Task<Void, Never>?

    deinit {
        cooldownTask?.cancel()
        phoneCooldownTask?.cancel()
    }

    func refreshSessionState(prefilledEmail: String?) async {
        if email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            email = prefilledEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        }

        guard let currentUser = AuthService.shared.currentUser else {
            infoMessage = "Enter your account email and the latest 6-digit code."
            return
        }

        email = currentUser.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? email
        do {
            let snapshot = try await db.collection("users").document(currentUser.uid).getDocument()
            let lastSentAtMs = (snapshot.get("verificationEmailLastSentAtMs") as? NSNumber)?.doubleValue ?? 0
            let elapsedMs = Date().timeIntervalSince1970 * 1000 - lastSentAtMs
            let remaining = Int((Double(cooldownSeconds) * 1000 - elapsedMs) / 1000)
            if remaining > 0 {
                startCooldown(remaining)
            }
            let phoneOtpLastSentAtMs = (snapshot.get("mobileMoneyPhoneOtpLastSentAtMs") as? NSNumber)?.doubleValue ?? 0
            let phoneElapsedMs = Date().timeIntervalSince1970 * 1000 - phoneOtpLastSentAtMs
            let phoneRemaining = Int((60_000 - phoneElapsedMs) / 1000)
            if phoneRemaining > 0 {
                startPhoneCooldown(phoneRemaining)
            }
            let storedPhone = [
                snapshot.get("phoneNumber") as? String,
                snapshot.get("phone") as? String,
                snapshot.get("mobile") as? String
            ]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
            if let normalizedPhone = AuthPhoneNumber.normalizeForStorage(storedPhone) {
                maskedPhoneForOtp = maskPhoneForDisplay(normalizedPhone)
            }
        } catch {
            // Keep UI responsive even if cooldown metadata lookup fails.
        }
    }

    func verifyCode() async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let extractedCode = extractSixDigitCode(from: code)

        guard !cleanEmail.isEmpty else {
            errorMessage = "Enter your account email first."
            return
        }
        guard let extractedCode, !extractedCode.isEmpty else {
            errorMessage = "Enter the 6-digit verification code from your email."
            return
        }

        isLoading = true
        errorMessage = nil
        infoMessage = nil
        defer { isLoading = false }

        do {
            try await AuthService.shared.verifyEmailCode(email: cleanEmail, code: extractedCode)
            if let currentUser = AuthService.shared.currentUser {
                try? await currentUser.reload()
            }
            verificationSuccess = true
            infoMessage = AuthService.shared.currentUser == nil
                ? "Email verified successfully. Please log in."
                : "Email verified successfully. Opening your dashboard..."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func resendVerificationEmail() async {
        guard resendCooldownSeconds == 0 else {
            infoMessage = "Please wait \(resendCooldownSeconds)s before resending."
            return
        }
        guard let user = AuthService.shared.currentUser else {
            errorMessage = "Session expired. Go to Login and use 'Resend verification email'."
            return
        }

        isResending = true
        errorMessage = nil
        infoMessage = nil
        defer { isResending = false }

        do {
            try await user.reload()
            let userDoc = try await db.collection("users").document(user.uid).getDocument()
            if user.isEmailVerified || isPhoneVerified(userDoc: userDoc) {
                infoMessage = "Account already verified. Continue to login."
                return
            }

            let cooldown = try await AuthService.shared.requestEmailVerificationCode()
            startCooldown(cooldown)
            infoMessage = "Verification email sent. Enter the latest 6-digit code."
        } catch {
            if let cooldown = extractCooldownSeconds(from: error), cooldown > 0 {
                startCooldown(cooldown)
            }
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func requestPhoneOtp() async {
        guard phoneOtpCooldownSeconds == 0 else {
            infoMessage = "Please wait \(phoneOtpCooldownSeconds)s before requesting another SMS code."
            return
        }
        guard let user = AuthService.shared.currentUser else {
            errorMessage = "Session expired. Go to Login and request phone OTP there."
            return
        }

        isRequestingPhoneOtp = true
        errorMessage = nil
        infoMessage = nil
        defer { isRequestingPhoneOtp = false }

        do {
            let phoneNumber = try await loadPhoneForVerification(userId: user.uid)
            let response = try await FunctionsService.shared.callMap(
                function: .requestMobileMoneyPhoneOtp,
                data: ["phoneNumber": phoneNumber],
                requiresAppCheck: true
            )
            let data = (response["data"] as? [String: Any]) ?? response
            let cooldown = (data["cooldownSeconds"] as? NSNumber)?.intValue ?? 60
            let candidateMask = (data["maskedPhone"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let maskedPhone: String
            if let candidateMask, !candidateMask.isEmpty {
                maskedPhone = candidateMask
            } else {
                maskedPhone = maskPhoneForDisplay(phoneNumber)
            }
            maskedPhoneForOtp = maskedPhone
            startPhoneCooldown(cooldown)
            infoMessage = "SMS code sent to \(maskedPhone)."
        } catch {
            if let cooldown = extractCooldownSeconds(from: error), cooldown > 0 {
                startPhoneCooldown(cooldown)
            }
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func verifyPhoneOtp(code: String) async {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanCode.range(of: #"^\d{6}$"#, options: .regularExpression) != nil else {
            errorMessage = "Phone OTP code must be exactly 6 digits."
            return
        }
        guard let user = AuthService.shared.currentUser else {
            errorMessage = "Session expired. Log in again to verify by phone OTP."
            return
        }

        isVerifyingPhoneOtp = true
        errorMessage = nil
        infoMessage = nil
        defer { isVerifyingPhoneOtp = false }

        do {
            let phoneNumber = try await loadPhoneForVerification(userId: user.uid)
            _ = try await FunctionsService.shared.callMap(
                function: .verifyMobileMoneyPhoneOtp,
                data: [
                    "phoneNumber": phoneNumber,
                    "code": cleanCode
                ],
                requiresAppCheck: true
            )
            verificationSuccess = true
            infoMessage = AuthService.shared.currentUser == nil
                ? "Phone verified successfully. Please log in."
                : "Phone verified successfully. Opening your dashboard..."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func startCooldown(_ seconds: Int) {
        let safeSeconds = max(0, seconds)
        cooldownTask?.cancel()
        resendCooldownSeconds = safeSeconds
        guard safeSeconds > 0 else { return }

        cooldownTask = Task { [weak self] in
            guard let self else { return }
            var remaining = safeSeconds
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                remaining -= 1
                await MainActor.run {
                    self.resendCooldownSeconds = remaining
                }
            }
        }
    }

    private func startPhoneCooldown(_ seconds: Int) {
        let safeSeconds = max(0, seconds)
        phoneCooldownTask?.cancel()
        phoneOtpCooldownSeconds = safeSeconds
        guard safeSeconds > 0 else { return }

        phoneCooldownTask = Task { [weak self] in
            guard let self else { return }
            var remaining = safeSeconds
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                remaining -= 1
                await MainActor.run {
                    self.phoneOtpCooldownSeconds = remaining
                }
            }
        }
    }

    private func loadPhoneForVerification(userId: String) async throws -> String {
        let userDoc = try await db.collection("users").document(userId).getDocument()
        let rawPhone = [
            userDoc.get("phoneNumber") as? String,
            userDoc.get("phone") as? String,
            userDoc.get("mobile") as? String
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        guard let normalized = AuthPhoneNumber.normalizeForStorage(rawPhone) else {
            throw NSError(
                domain: "EmailVerificationViewModel",
                code: 1001,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "No valid international phone number was found on your account. Use email verification instead."
                ]
            )
        }
        return normalized
    }

    private func extractSixDigitCode(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.range(of: #"^\d{6}$"#, options: .regularExpression) != nil {
            return trimmed
        }
        return trimmed.range(of: #"\b\d{6}\b"#, options: .regularExpression).map {
            String(trimmed[$0])
        }
    }

    private func maskPhoneForDisplay(_ phone: String) -> String {
        AuthPhoneNumber.mask(phone)
    }

    private func isPhoneVerified(userDoc: DocumentSnapshot) -> Bool {
        if (userDoc.get("phoneVerified") as? Bool) == true { return true }
        if (userDoc.get("phoneVerifiedAt") as? Timestamp) != nil { return true }
        if (userDoc.get("mobileMoneyPhoneOtpVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func extractCooldownSeconds(from error: Error) -> Int? {
        let nsError = error as NSError
        if let details = nsError.userInfo["details"] as? [String: Any],
           let cooldown = (details["cooldownSeconds"] as? NSNumber)?.intValue {
            return cooldown
        }
        if let cooldown = (nsError.userInfo["cooldownSeconds"] as? NSNumber)?.intValue {
            return cooldown
        }
        return nil
    }
}
