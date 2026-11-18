import Foundation
import FirebaseAuth
import FirebaseFirestore

struct AuthSignUpResult {
    let user: User
    let verificationEmailSent: Bool
    let verificationStatusMessage: String?
}

struct EmailVerificationDispatchResult {
    let cooldownSeconds: Int
    let alreadyVerified: Bool
    let maskedEmail: String?

    var userFacingSentMessage: String {
        if alreadyVerified {
            return "This email is already verified. You can continue to your dashboard."
        }
        if let maskedEmail, !maskedEmail.isEmpty {
            return "Verification email sent to \(maskedEmail). Check your inbox for the 6-digit code."
        }
        return "Verification email sent. Check your inbox for the 6-digit code."
    }
}

final class AuthService {
    static let shared = AuthService()
    private init() {}

    var currentUser: User? {
        Auth.auth().currentUser
    }

    func observeAuthState(_ onChange: @escaping (User?) -> Void) -> AuthStateDidChangeListenerHandle {
        Auth.auth().addStateDidChangeListener { _, user in
            onChange(user)
        }
    }

    func removeObserver(_ handle: AuthStateDidChangeListenerHandle) {
        Auth.auth().removeStateDidChangeListener(handle)
    }

    func signIn(email: String, password: String) async throws -> User {
        // When App Check enforcement is on for Authentication, sign-in fails with
        // FIRAuthInternalErrorDomain unless a valid App Check token is attached first.
        try? await AppCheckPreflight.ensureTokenReady(forcingRefresh: false)

        var lastError: Error?
        for attempt in 0..<3 {
            do {
                let result = try await Auth.auth().signIn(withEmail: email, password: password)
                return result.user
            } catch {
                lastError = error
                let nsError = error as NSError
                let isAuthInternal =
                    (nsError.domain == AuthErrorDomain
                        && AuthErrorCode(rawValue: nsError.code) == .internalError)
                    || nsError.domain == "FIRAuthInternalErrorDomain"
                guard isAuthInternal, attempt < 2 else {
                    throw error
                }
                try? await AppCheckPreflight.ensureTokenReady(forcingRefresh: true)
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
        throw lastError ?? NSError(
            domain: "AuthService",
            code: 1008,
            userInfo: [NSLocalizedDescriptionKey: "Sign-in failed. Please try again."]
        )
    }

    func signUp(
        email: String,
        password: String,
        name: String,
        username: String,
        phoneNumber: String? = nil,
        country: String? = nil,
        companyName: String? = nil,
        birthDate: Date? = nil,
        role: AppUserRole = .volunteer
    ) async throws -> AuthSignUpResult {
        let result = try await Auth.auth().createUser(withEmail: email, password: password)
        let user = result.user

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let emailPrefix = cleanEmail.split(separator: "@").first.map(String.init) ?? "user"
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPhone = phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanPhone = rawPhone.isEmpty ? "" : (AuthPhoneNumber.normalizeForStorage(rawPhone) ?? "")
        let cleanCountry = country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanCompany = companyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedRole = role.rawValue

        if !rawPhone.isEmpty && cleanPhone.isEmpty {
            throw NSError(
                domain: "AuthService",
                code: 1006,
                userInfo: [NSLocalizedDescriptionKey: AuthPhoneNumber.validationMessage()]
            )
        }

        var primaryPayload: [String: Any] = [
            "uid": user.uid,
            "email": cleanEmail,
            "name": cleanName.isEmpty ? emailPrefix : cleanName,
            "username": cleanUsername.isEmpty ? emailPrefix : cleanUsername,
            "phoneNumber": cleanPhone,
            "country": cleanCountry,
            "userType": normalizedRole,
            "role": normalizedRole,
            "userRole": normalizedRole,
            "profileStatus": "active",
            "emailVerified": user.isEmailVerified,
            "phoneVerified": false,
            "phoneVerificationMethod": NSNull(),
            "wallet": ["balance": 0],
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ]
        var androidCompatiblePayload: [String: Any] = [
            "uid": user.uid,
            "email": cleanEmail,
            "name": cleanName.isEmpty ? emailPrefix : cleanName,
            "phoneNumber": cleanPhone,
            "country": cleanCountry,
            "userType": normalizedRole,
            "role": normalizedRole,
            "createdAt": FieldValue.serverTimestamp(),
            "profileStatus": "active",
            "emailVerified": user.isEmailVerified,
            "phoneVerified": false,
            "phoneVerificationMethod": NSNull(),
            "wallet": ["balance": 0]
        ]

        if normalizedRole == AppUserRole.organizer.rawValue || normalizedRole == AppUserRole.employer.rawValue {
            primaryPayload["organizationName"] = cleanCompany
            primaryPayload["companyName"] = cleanCompany
            primaryPayload["businessRegistered"] = false
            androidCompatiblePayload["organizationName"] = cleanCompany
            androidCompatiblePayload["companyName"] = cleanCompany
            androidCompatiblePayload["businessRegistered"] = false
        } else if normalizedRole == AppUserRole.volunteer.rawValue, let birthDate {
            let cutoffDate = Calendar.current.date(byAdding: .year, value: -18, to: Date()) ?? Date()
            let isMinor = birthDate > cutoffDate
            primaryPayload["birthDate"] = Timestamp(date: birthDate)
            primaryPayload["isMinor"] = isMinor
            primaryPayload["requiresParentalConsent"] = isMinor
            primaryPayload["canAccessDating"] = !isMinor
            androidCompatiblePayload["birthDate"] = Timestamp(date: birthDate)
            androidCompatiblePayload["isMinor"] = isMinor
            androidCompatiblePayload["requiresParentalConsent"] = isMinor
            androidCompatiblePayload["canAccessDating"] = !isMinor
        }

        let userRef = Firestore.firestore()
            .collection(FirestoreCollection.users.rawValue)
            .document(user.uid)

        var profileSaved = false
        do {
            try await userRef.setData(primaryPayload, merge: true)
            profileSaved = true
        } catch {
            // Retry with Android-compatible fields in case strict rules reject extra iOS-only keys.
            do {
                try await userRef.setData(androidCompatiblePayload)
                profileSaved = true
            } catch {
                if !profileSaved {
                    do {
                        try await user.delete()
                    } catch {
                        print("AuthService: failed to delete auth user after profile write failure: \(error.localizedDescription)")
                    }
                }
                throw error
            }
        }

        let verificationDispatch = await dispatchVerificationEmailAfterSignUp()

        // Organizer/employer companion docs are created only after verification via
        // enrollAsOrganizer / enrollAsEmployer (Firestore client create is denied).

        return AuthSignUpResult(
            user: user,
            verificationEmailSent: verificationDispatch.sent,
            verificationStatusMessage: verificationDispatch.statusMessage
        )
    }

    private func dispatchVerificationEmailAfterSignUp() async -> (sent: Bool, statusMessage: String?) {
        do {
            try await AppCheckPreflight.ensureTokenReady(forcingRefresh: false)
            let result = try await requestEmailVerificationCode()
            return (true, result.userFacingSentMessage)
        } catch {
            #if DEBUG
            print("AuthService: failed to request initial verification code: \(error.localizedDescription)")
            #endif
            let mapped = AppErrorMapper.message(from: error)
            return (false, mapped)
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }

    func signOutClearingRemotePushTokens() async throws {
        await PushTokenRegistrationService.clearServerTokensBeforeSignOut()
        await DeviceSessionService.releaseCurrentPhone()
        try signOut()
    }

    func sendPasswordReset(email: String) async throws {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanEmail.isEmpty else {
            throw NSError(
                domain: "AuthService",
                code: 1007,
                userInfo: [NSLocalizedDescriptionKey: "Email is required."]
            )
        }

        _ = try await FunctionsService.shared.call(
            function: .requestPasswordResetLink,
            data: ["email": cleanEmail],
            requiresAppCheck: true
        )
    }

    func requestEmailVerificationCode() async throws -> EmailVerificationDispatchResult {
        try await AppCheckPreflight.ensureTokenReady(forcingRefresh: false)
        let response = try await FunctionsService.shared.callMap(
            function: .requestEmailVerificationCode,
            requiresAppCheck: true
        )
        let alreadyVerified = (response["alreadyVerified"] as? Bool) ?? false
        let cooldown = (response["cooldownSeconds"] as? NSNumber)?.intValue ?? 120
        let maskedEmail = (response["maskedEmail"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return EmailVerificationDispatchResult(
            cooldownSeconds: cooldown,
            alreadyVerified: alreadyVerified,
            maskedEmail: maskedEmail?.isEmpty == false ? maskedEmail : nil
        )
    }

    func verifyEmailCode(email: String, code: String) async throws {
        // Server always verifies against Auth.currentUser.email; client email is ignored.
        _ = email
        try await AppCheckPreflight.ensureTokenReady(forcingRefresh: false)
        _ = try await FunctionsService.shared.call(
            function: .verifyEmailVerificationCode,
            data: [
                "code": code
            ],
            requiresAppCheck: true
        )
    }

    /// Creates `employers/{uid}` + locks users.role after account verification.
    func enrollAsEmployer(organizationName: String?, email: String? = nil) async throws {
        let cleanOrg = organizationName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var payload: [String: Any] = [:]
        if !cleanOrg.isEmpty {
            payload["organizationName"] = cleanOrg
        }
        if let email, !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["email"] = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        try await AppCheckPreflight.ensureTokenReady(forcingRefresh: false)
        _ = try await FunctionsService.shared.call(
            function: .enrollAsEmployer,
            data: payload,
            requiresAppCheck: true
        )
    }

    /// Creates `organizers/{uid}` + locks users.role after account verification.
    func enrollAsOrganizer(organizationName: String?, email: String? = nil) async throws {
        let cleanOrg = organizationName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var payload: [String: Any] = [:]
        if !cleanOrg.isEmpty {
            payload["organizationName"] = cleanOrg
        }
        if let email, !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["email"] = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        try await AppCheckPreflight.ensureTokenReady(forcingRefresh: false)
        _ = try await FunctionsService.shared.call(
            function: .enrollAsOrganizer,
            data: payload,
            requiresAppCheck: true
        )
    }

    /// After verify / login: enroll employer or organizer when users.role requests it.
    func enrollRoleCompanionIfNeeded(userDoc: DocumentSnapshot) async {
        let data = userDoc.data() ?? [:]
        let role = AppUserRole(
            rawRole: (data["role"] as? String)
                ?? (data["userRole"] as? String)
                ?? (data["userType"] as? String)
        )
        let organizationName = [
            data["organizationName"] as? String,
            data["companyName"] as? String,
            data["name"] as? String
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            ?? (role == .employer ? "Employer" : "Organizer")
        let email = (data["email"] as? String) ?? currentUser?.email
        do {
            switch role {
            case .employer:
                try await enrollAsEmployer(organizationName: organizationName, email: email)
            case .organizer:
                try await enrollAsOrganizer(organizationName: organizationName, email: email)
            default:
                break
            }
        } catch {
            print("AuthService: role companion enroll failed: \(error.localizedDescription)")
        }
    }
}
