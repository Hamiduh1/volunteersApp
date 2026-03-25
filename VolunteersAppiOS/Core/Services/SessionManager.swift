import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

struct AppSessionUser {
    let uid: String
    let email: String?
    let role: AppUserRole
}

@MainActor
final class SessionManager: ObservableObject {
    enum SessionState {
        case loading
        case signedOut
        case signedIn(AppSessionUser)
        case error(String)
    }

    @Published private(set) var state: SessionState = .loading
    private var authHandle: AuthStateDidChangeListenerHandle?

    init() {
        start()
    }

    deinit {
        if let authHandle {
            AuthService.shared.removeObserver(authHandle)
        }
    }

    func start() {
        guard authHandle == nil else { return }
        authHandle = AuthService.shared.observeAuthState { [weak self] user in
            guard let self else { return }
            Task { await self.handleAuthChange(user) }
        }
    }

    private func handleAuthChange(_ user: User?) async {
        guard let user else {
            state = .signedOut
            return
        }

        state = .loading
        do {
            try await user.reload()
            if !user.isEmailVerified {
                try? AuthService.shared.signOut()
                state = .signedOut
                return
            }
            let role = try await resolveRole(uid: user.uid)
            state = .signedIn(
                AppSessionUser(uid: user.uid, email: user.email, role: role)
            )
        } catch {
            state = .error(AppErrorMapper.message(from: error))
        }
    }

    private func resolveRole(uid: String) async throws -> AppUserRole {
        let db = Firestore.firestore()
        let userRef = db.collection("users").document(uid)

        async let userDocTask = userRef.getDocument()
        async let organizerDocTask = db.collection("organizers").document(uid).getDocument()
        async let employerDocTask = db.collection("employers").document(uid).getDocument()

        let userDoc = try await userDocTask
        let organizerDoc = try await organizerDocTask
        let employerDoc = try await employerDocTask

        let data = userDoc.data() ?? [:]
        let storedRoleString = [
            data["role"] as? String,
            data["userRole"] as? String,
            data["userType"] as? String,
            data["accountType"] as? String,
            data["profileType"] as? String
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        let storedRole = AppUserRole(rawRole: storedRoleString)

        let resolvedRole: AppUserRole
        switch storedRole {
        case .owner, .admin, .associate, .support, .supportAssociate:
            resolvedRole = storedRole
        case .organizer:
            resolvedRole = .organizer
        case .employer:
            resolvedRole = .employer
        case .agent, .volunteer, .user, .unknown:
            if organizerDoc.exists {
                resolvedRole = .organizer
            } else if employerDoc.exists {
                resolvedRole = .employer
            } else if storedRole == .agent {
                resolvedRole = .agent
            } else if storedRole == .unknown {
                resolvedRole = .volunteer
            } else {
                resolvedRole = storedRole
            }
        }

        if storedRole != resolvedRole || storedRoleString == nil {
            try? await userRef.setData(
                [
                    "role": resolvedRole.rawValue,
                    "userRole": resolvedRole.rawValue,
                    "userType": resolvedRole.rawValue,
                    "updatedAt": FieldValue.serverTimestamp()
                ],
                merge: true
            )
        }

        let cleanName = (data["name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = (data["email"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOrganization = (
            (data["organizationName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (data["companyName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        )

        if resolvedRole == .organizer, !organizerDoc.exists {
            try? await db.collection("organizers").document(uid).setData(
                [
                    "uid": uid,
                    "name": cleanName ?? "",
                    "organizationName": cleanOrganization,
                    "contactEmail": cleanEmail ?? "",
                    "createdAt": FieldValue.serverTimestamp(),
                    "lastUpdatedAt": FieldValue.serverTimestamp()
                ],
                merge: true
            )
        } else if resolvedRole == .employer, !employerDoc.exists {
            try? await db.collection("employers").document(uid).setData(
                [
                    "uid": uid,
                    "organizationName": cleanOrganization,
                    "companyName": cleanOrganization,
                    "contactEmail": cleanEmail ?? "",
                    "createdAt": FieldValue.serverTimestamp(),
                    "lastUpdatedAt": FieldValue.serverTimestamp()
                ],
                merge: true
            )
        }

        return resolvedRole
    }
}
