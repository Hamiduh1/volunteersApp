import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

struct AppSessionUser {
    let uid: String
    let email: String?
    let role: AppUserRole
}

struct PendingVerificationSession {
    let uid: String
    let email: String?
}

@MainActor
final class AuthSessionTransitionCoordinator {
    static let shared = AuthSessionTransitionCoordinator()

    var suppressSessionRouting = false

    private init() {}
}

@MainActor
final class SessionManager: ObservableObject {
    enum SessionState {
        case loading
        case signedOut
        case verificationRequired(PendingVerificationSession)
        case signedIn(AppSessionUser)
        case error(String)
    }

    @Published private(set) var state: SessionState = .loading
    private var authHandle: AuthStateDidChangeListenerHandle?
    private var startupFallbackTask: Task<Void, Never>?

    init() {
        start()
    }

    deinit {
        if let authHandle {
            AuthService.shared.removeObserver(authHandle)
        }
        startupFallbackTask?.cancel()
    }

    func start() {
        guard authHandle == nil else { return }
        if AuthService.shared.currentUser == nil {
            state = .signedOut
        }
        scheduleStartupFallback()
        authHandle = AuthService.shared.observeAuthState { [weak self] user in
            guard let self else { return }
            Task { await self.handleAuthChange(user) }
        }
        if let currentUser = AuthService.shared.currentUser {
            Task { await handleAuthChange(currentUser) }
        }
    }

    func refreshCurrentUserState() async {
        await handleAuthChange(AuthService.shared.currentUser)
    }

    private func handleAuthChange(_ user: User?) async {
        guard let user else {
            startupFallbackTask?.cancel()
            state = .signedOut
            return
        }

        if AuthSessionTransitionCoordinator.shared.suppressSessionRouting {
            // During transient sign-in sessions (verification actions), we intentionally avoid
            // routing the app. Ensure the startup fallback doesn't race and force-sign-out UI.
            startupFallbackTask?.cancel()
            return
        }

        state = .loading
        let verificationSession = PendingVerificationSession(uid: user.uid, email: user.email)
        do {
            let userDoc = try await loadUserDocument(uid: user.uid)
            let emailVerified = isEmailVerified(authUser: user, userDoc: userDoc)
            if !emailVerified && !isPhoneVerified(userDoc) {
                startupFallbackTask?.cancel()
                state = .verificationRequired(verificationSession)
                return
            }
            let role = try await resolveRole(uid: user.uid, prefetchedUserDoc: userDoc)
            startupFallbackTask?.cancel()
            state = .signedIn(
                AppSessionUser(uid: user.uid, email: user.email, role: role)
            )
        } catch {
            if isPermissionDeniedError(error) {
                if !user.isEmailVerified {
                    startupFallbackTask?.cancel()
                    state = .verificationRequired(verificationSession)
                    return
                }
                let fallbackRole = await inferRoleWhenUserDocRestricted(uid: user.uid)
                startupFallbackTask?.cancel()
                state = .signedIn(
                    AppSessionUser(uid: user.uid, email: user.email, role: fallbackRole)
                )
                return
            }
            startupFallbackTask?.cancel()
            state = .error(AppErrorMapper.message(from: error))
        }
    }

    private func scheduleStartupFallback() {
        startupFallbackTask?.cancel()
        startupFallbackTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { return }
            if AuthSessionTransitionCoordinator.shared.suppressSessionRouting { return }
            if case .loading = self.state {
                self.state = .signedOut
            }
        }
    }

    private func loadUserDocument(uid: String) async throws -> DocumentSnapshot {
        let ref = Firestore.firestore().collection("users").document(uid)
        if let cached = try? await ref.getDocument(source: .cache), cached.exists {
            return cached
        }
        return try await ref.getDocument()
    }

    private func isEmailVerified(authUser: User, userDoc: DocumentSnapshot) -> Bool {
        if authUser.isEmailVerified { return true }
        if (userDoc.get("emailVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func inferRoleWhenUserDocRestricted(uid: String) async -> AppUserRole {
        let db = Firestore.firestore()
        let organizerDoc = try? await db.collection("organizers").document(uid).getDocument()
        if organizerDoc?.exists == true { return .organizer }
        let employerDoc = try? await db.collection("employers").document(uid).getDocument()
        if employerDoc?.exists == true { return .employer }
        return .volunteer
    }

    private func isPermissionDeniedError(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied") || message.contains("insufficient permissions")
    }

    private func resolveRole(uid: String, prefetchedUserDoc: DocumentSnapshot? = nil) async throws -> AppUserRole {
        let db = Firestore.firestore()
        let userRef = db.collection("users").document(uid)

        let userDoc: DocumentSnapshot
        if let prefetchedUserDoc {
            userDoc = prefetchedUserDoc
        } else {
            userDoc = try await userRef.getDocument()
        }
        // Best-effort role collection reads. Some rule sets block direct access to
        // organizer/employer collections for volunteer accounts.
        let organizerDoc = try? await db.collection("organizers").document(uid).getDocument()
        let employerDoc = try? await db.collection("employers").document(uid).getDocument()
        let hasOrganizerProfile = organizerDoc?.exists == true
        let hasEmployerProfile = employerDoc?.exists == true

        if let data = userDoc.data() {
            let roleCandidates = [
                data["userRole"] as? String,
                data["role"] as? String,
                data["userType"] as? String,
                data["accountType"] as? String,
                data["profileType"] as? String
            ]
            for candidate in roleCandidates {
                let parsed = AppUserRole(rawRole: candidate)
                if parsed != .unknown {
                    let resolved = reconcileRole(
                        parsed,
                        hasOrganizerProfile: hasOrganizerProfile,
                        hasEmployerProfile: hasEmployerProfile
                    )
                    await syncCanonicalRoleIfNeeded(
                        userRef: userRef,
                        data: data,
                        role: resolved
                    )
                    return resolved
                }
            }
        }

        if hasOrganizerProfile {
            await syncCanonicalRoleIfNeeded(
                userRef: userRef,
                data: userDoc.data() ?? [:],
                role: .organizer
            )
            return .organizer
        }

        if hasEmployerProfile {
            await syncCanonicalRoleIfNeeded(
                userRef: userRef,
                data: userDoc.data() ?? [:],
                role: .employer
            )
            return .employer
        }

        await syncCanonicalRoleIfNeeded(
            userRef: userRef,
            data: userDoc.data() ?? [:],
            role: .volunteer
        )
        return .volunteer
    }

    private func isPhoneVerified(_ userDoc: DocumentSnapshot) -> Bool {
        if (userDoc.get("phoneVerified") as? Bool) == true { return true }
        if (userDoc.get("phoneVerifiedAt") as? Timestamp) != nil { return true }
        if (userDoc.get("mobileMoneyPhoneOtpVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func reconcileRole(
        _ current: AppUserRole,
        hasOrganizerProfile: Bool,
        hasEmployerProfile: Bool
    ) -> AppUserRole {
        switch current {
        case .owner, .admin, .associate, .support, .supportAssociate:
            return current
        case .organizer:
            return .organizer
        case .employer:
            return .employer
        case .volunteer, .user, .agent, .unknown:
            if hasOrganizerProfile { return .organizer }
            if hasEmployerProfile { return .employer }
            return .volunteer
        }
    }

    private func syncCanonicalRoleIfNeeded(
        userRef: DocumentReference,
        data: [String: Any],
        role: AppUserRole
    ) async {
        // Mirror Android rules: client should not mutate role fields during session resolution.
        _ = userRef
        _ = data
        _ = role
        return
    }

    private func normalizedRoleField(_ value: String?) -> String? {
        value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
    }
}
