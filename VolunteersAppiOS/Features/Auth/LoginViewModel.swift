import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

struct LoginRoleOption: Identifiable, Equatable {
    let id: String
    let label: String
    let value: String
}

@MainActor
final class LoginViewModel: ObservableObject {
    @Published var email = ""
    @Published var password = ""

    @Published var isLoading = false
    @Published var isResendingVerification = false
    @Published var isRequestingPhoneOtp = false
    @Published var isVerifyingPhoneOtp = false
    @Published var resendCooldownSeconds = 0
    @Published var phoneOtpCooldownSeconds = 0
    @Published var maskedPhoneForOtp: String?
    @Published var errorMessage: String?
    @Published var infoMessage: String?
    @Published var showOtherPhoneConfirmation = false

    private let db = Firestore.firestore()
    private let verificationCooldownSeconds = 120
    private var resendCooldownTask: Task<Void, Never>?
    private var phoneOtpCooldownTask: Task<Void, Never>?

    deinit {
        resendCooldownTask?.cancel()
        phoneOtpCooldownTask?.cancel()
    }

    func signIn() async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanEmail.isEmpty else {
            errorMessage = "Email is required."
            return
        }
        guard cleanEmail.contains("@") else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard !password.isEmpty else {
            errorMessage = "Password is required."
            return
        }

        isLoading = true
        errorMessage = nil
        infoMessage = nil
        defer { isLoading = false }

        do {
            AuthSessionTransitionCoordinator.shared.suppressSessionRouting = true
            let user = try await AuthService.shared.signIn(email: cleanEmail, password: password)
            try? await user.reload()
            do {
                let userDoc = try await db.collection("users").document(user.uid).getDocument()
                if !userDoc.exists {
                    try? AuthService.shared.signOut()
                    throw NSError(
                        domain: "LoginViewModel",
                        code: 1002,
                        userInfo: [NSLocalizedDescriptionKey: "User profile not found in database."]
                    )
                }
                let phoneVerified = isPhoneVerified(userDoc: userDoc)
                let emailVerified = isEmailVerified(authUser: user, userDoc: userDoc)
                if !emailVerified && !phoneVerified {
                    infoMessage = "Verification required. Opening the verification screen..."
                    AuthSessionTransitionCoordinator.shared.resumeSessionRouting()
                    return
                }

                let resolvedRole = await resolveStoredRole(userId: user.uid, userDoc: userDoc)
                if resolvedRole == .employer {
                    try await ensureEmployerProfile(for: user, userDoc: userDoc)
                } else if resolvedRole == .organizer {
                    try await ensureOrganizerProfile(for: user, userDoc: userDoc)
                }
            } catch {
                if isPermissionDeniedError(error) {
                    infoMessage = "Signed in. Opening your dashboard..."
                } else {
                    throw error
                }
            }

            let deviceClaim = try await DeviceSessionService.claimCurrentPhone(replaceExisting: false)
            if deviceClaim.requiresConfirmation {
                infoMessage = "This account is signed in on another phone."
                showOtherPhoneConfirmation = true
                return
            }
            infoMessage = "Signed in. Opening your dashboard..."
            AuthSessionTransitionCoordinator.shared.resumeSessionRouting()
        } catch {
            AuthSessionTransitionCoordinator.shared.suppressSessionRouting = false
            try? AuthService.shared.signOut()
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func confirmOtherPhoneSignOut() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let deviceClaim = try await DeviceSessionService.claimCurrentPhone(replaceExisting: true)
            guard !deviceClaim.requiresConfirmation else {
                throw NSError(
                    domain: "LoginViewModel",
                    code: 1011,
                    userInfo: [NSLocalizedDescriptionKey: "We could not switch this account to this phone. Try again."]
                )
            }
            showOtherPhoneConfirmation = false
            infoMessage = "Other phone signed out. Opening your dashboard..."
            AuthSessionTransitionCoordinator.shared.resumeSessionRouting()
        } catch {
            showOtherPhoneConfirmation = false
            AuthSessionTransitionCoordinator.shared.suppressSessionRouting = false
            try? AuthService.shared.signOut()
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func keepOtherPhoneSignedIn() {
        showOtherPhoneConfirmation = false
        AuthSessionTransitionCoordinator.shared.suppressSessionRouting = false
        try? AuthService.shared.signOut()
    }

    func resendVerificationEmail() async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanEmail.isEmpty, !cleanPassword.isEmpty else {
            errorMessage = "Enter your email and password first, then tap resend."
            return
        }
        guard resendCooldownSeconds == 0 else {
            infoMessage = "Please wait \(resendCooldownSeconds)s before requesting another verification email."
            return
        }

        isResendingVerification = true
        errorMessage = nil
        infoMessage = nil
        defer { isResendingVerification = false }

        do {
            let dispatch = try await performTransientVerificationSession(
                email: cleanEmail,
                password: cleanPassword
            ) { user in
                try await user.reload()
                let userDoc = try await db.collection("users").document(user.uid).getDocument()
                if isEmailVerified(authUser: user, userDoc: userDoc) || isPhoneVerified(userDoc: userDoc) {
                    throw NSError(
                        domain: "LoginViewModel",
                        code: 1007,
                        userInfo: [NSLocalizedDescriptionKey: "Your account is already verified. Log in now."]
                    )
                }
                return try await AuthService.shared.requestEmailVerificationCode()
            }
            startResendCooldown(dispatch.cooldownSeconds)
            infoMessage = dispatch.userFacingSentMessage
        } catch {
            if let cooldown = extractCooldownSeconds(from: error), cooldown > 0 {
                startResendCooldown(cooldown)
            }
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func requestPhoneVerificationOtp() async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanEmail.isEmpty, !cleanPassword.isEmpty else {
            errorMessage = "Enter your email and password first, then request phone OTP."
            return
        }
        guard phoneOtpCooldownSeconds == 0 else {
            infoMessage = "Please wait \(phoneOtpCooldownSeconds)s before requesting another SMS code."
            return
        }

        isRequestingPhoneOtp = true
        errorMessage = nil
        infoMessage = nil
        defer { isRequestingPhoneOtp = false }

        do {
            let (cooldown, maskedPhone) = try await performTransientVerificationSession(
                email: cleanEmail,
                password: cleanPassword
            ) { user in
                let phoneNumber = try await loadPhoneForVerification(userId: user.uid)
                let response = try await FunctionsService.shared.callMap(
                    function: .requestMobileMoneyPhoneOtp,
                    data: [
                        "phoneNumber": phoneNumber,
                        "purpose": "ACCOUNT_PHONE"
                    ],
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
                return (cooldown, maskedPhone)
            }
            maskedPhoneForOtp = maskedPhone
            startPhoneOtpCooldown(cooldown)
            infoMessage = "SMS code sent to \(maskedPhone)."
        } catch {
            if let cooldown = extractCooldownSeconds(from: error), cooldown > 0 {
                startPhoneOtpCooldown(cooldown)
            }
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func verifyPhoneVerificationOtp(code: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanEmail.isEmpty, !cleanPassword.isEmpty else {
            errorMessage = "Enter your email and password first, then verify the SMS code."
            return
        }
        guard cleanCode.range(of: #"^\d{6}$"#, options: .regularExpression) != nil else {
            errorMessage = "Phone OTP code must be exactly 6 digits."
            return
        }

        isVerifyingPhoneOtp = true
        errorMessage = nil
        infoMessage = nil
        defer { isVerifyingPhoneOtp = false }

        do {
            let maskedPhone = try await performTransientVerificationSession(
                email: cleanEmail,
                password: cleanPassword
            ) { user in
                let phoneNumber = try await loadPhoneForVerification(userId: user.uid)
                _ = try await FunctionsService.shared.callMap(
                    function: .verifyMobileMoneyPhoneOtp,
                    data: [
                        "phoneNumber": phoneNumber,
                        "code": cleanCode,
                        "purpose": "ACCOUNT_PHONE"
                    ],
                    requiresAppCheck: true
                )
                return maskPhoneForDisplay(phoneNumber)
            }
            maskedPhoneForOtp = maskedPhone
            infoMessage = "Phone verified successfully. You can log in now."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func performTransientVerificationSession<T>(
        email: String,
        password: String,
        operation: (User) async throws -> T
    ) async throws -> T {
        AuthSessionTransitionCoordinator.shared.suppressSessionRouting = true
        defer {
            AuthSessionTransitionCoordinator.shared.suppressSessionRouting = false
            try? AuthService.shared.signOut()
        }
        let user = try await AuthService.shared.signIn(email: email, password: password)
        return try await operation(user)
    }

    private func startResendCooldown(_ seconds: Int) {
        let safeSeconds = max(0, seconds)
        resendCooldownTask?.cancel()
        resendCooldownSeconds = safeSeconds
        guard safeSeconds > 0 else { return }

        resendCooldownTask = Task { [weak self] in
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

    private func startPhoneOtpCooldown(_ seconds: Int) {
        let safeSeconds = max(0, seconds)
        phoneOtpCooldownTask?.cancel()
        phoneOtpCooldownSeconds = safeSeconds
        guard safeSeconds > 0 else { return }

        phoneOtpCooldownTask = Task { [weak self] in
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
        guard let normalized = AuthPhoneNumber.normalizeStoredInternational(rawPhone) else {
            throw NSError(
                domain: "LoginViewModel",
                code: 1005,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "No phone number found on your account profile."
                ]
            )
        }
        let digits = normalized.filter(\.isNumber)
        guard (8...15).contains(digits.count) else {
            throw NSError(
                domain: "LoginViewModel",
                code: 1006,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Your account phone number is invalid. Update it in profile and try again."
                ]
            )
        }
        return normalized
    }

    private func maskPhoneForDisplay(_ phone: String) -> String {
        AuthPhoneNumber.mask(phone)
    }

    private func isPhoneVerified(userDoc: DocumentSnapshot) -> Bool {
        if (userDoc.get("phoneVerified") as? Bool) == true { return true }
        if (userDoc.get("phoneVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func isEmailVerified(authUser: User, userDoc: DocumentSnapshot) -> Bool {
        if authUser.isEmailVerified { return true }
        if (userDoc.get("emailVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func resolveStoredRole(userId: String, userDoc: DocumentSnapshot) async -> AppUserRole {
        let data = userDoc.data() ?? [:]
        return await UserRoleResolver.resolve(uid: userId, userData: data, db: db)
    }

    private func ensureOrganizerProfile(for user: User, userDoc: DocumentSnapshot) async throws {
        let organizerRef = db.collection("organizers").document(user.uid)
        let organizerDoc = try await organizerRef.getDocument()
        if organizerDoc.exists { return }

        let organizationName =
            (userDoc.get("organizationName") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (userDoc.get("companyName") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (userDoc.get("name") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "Organizer"

        let displayName =
            (userDoc.get("name") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? organizationName

        try await organizerRef.setData(
            [
                "uid": user.uid,
                "name": displayName,
                "organizationName": organizationName,
                "createdAt": FieldValue.serverTimestamp(),
                "lastUpdatedAt": FieldValue.serverTimestamp(),
            ],
            merge: true
        )
    }

    private func ensureEmployerProfile(for user: User, userDoc: DocumentSnapshot) async throws {
        let employerRef = db.collection("employers").document(user.uid)
        let employerDoc = try await employerRef.getDocument()
        if employerDoc.exists { return }

        let organizationName =
            (userDoc.get("organizationName") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (userDoc.get("companyName") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (userDoc.get("name") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "Employer"

        let displayName =
            (userDoc.get("name") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? organizationName

        try await employerRef.setData(
            [
                "uid": user.uid,
                "name": displayName,
                "organizationName": organizationName,
                "contactEmail": user.email ?? "",
                "createdAt": FieldValue.serverTimestamp()
            ],
            merge: true
        )
    }

    private func isPermissionDeniedError(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied") || message.contains("insufficient permissions")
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
