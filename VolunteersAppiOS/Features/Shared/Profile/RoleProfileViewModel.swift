import Foundation
import Combine
import FirebaseFirestore

struct RoleProfileData {
    let uid: String
    let displayName: String
    let email: String
    let phone: String?
    let role: AppUserRole
    let profileImageURL: String?
    let location: String?
}

@MainActor
final class RoleProfileViewModel: ObservableObject {
    @Published private(set) var profile: RoleProfileData?
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let db = Firestore.firestore()

    func load(user: AppSessionUser) async {
        isLoading = true
        defer { isLoading = false }

        do {
            let userData = try await fetchDocument(collection: .users, id: user.uid)
            let serverRole = AppUserRole(rawRole: string(in: userData, keys: ["role", "userRole"]))
            let role = serverRole == .unknown ? user.role : serverRole

            var roleData: [String: Any] = [:]
            if let roleCollection = roleCollection(for: role) {
                roleData = try await fetchDocument(collection: roleCollection, id: user.uid)
            }

            let displayName = firstNonEmpty([
                string(in: userData, keys: ["name", "username", "displayName", "fullName"]),
                string(in: roleData, keys: ["name", "username", "displayName", "fullName", "organizationName", "companyName"]),
                user.email
            ]) ?? "User"

            let email = firstNonEmpty([
                user.email,
                string(in: userData, keys: ["email"]),
                string(in: roleData, keys: ["email", "contactEmail"])
            ]) ?? "No email"

            let phone = firstNonEmpty([
                string(in: userData, keys: ["phoneNumber", "phone"]),
                string(in: roleData, keys: ["phoneNumber", "phone", "contactPhone"])
            ])

            let profileImageURL = firstNonEmpty([
                string(in: userData, keys: ["profileImageUrl", "photoURL", "avatarUrl"]),
                string(in: roleData, keys: ["profileImageUrl", "photoURL", "avatarUrl"])
            ])

            let location = firstNonEmpty([
                string(in: userData, keys: ["locationName", "locationAddress", "city"]),
                string(in: roleData, keys: ["locationName", "locationAddress", "city"])
            ])

            profile = RoleProfileData(
                uid: user.uid,
                displayName: displayName,
                email: email,
                phone: phone,
                role: role,
                profileImageURL: profileImageURL,
                location: location
            )
        } catch {
            errorMessage = error.localizedDescription
            profile = RoleProfileData(
                uid: user.uid,
                displayName: user.email ?? "User",
                email: user.email ?? "No email",
                phone: nil,
                role: user.role,
                profileImageURL: nil,
                location: nil
            )
        }
    }

    private func fetchDocument(collection: FirestoreCollection, id: String) async throws -> [String: Any] {
        let snap = try await db.collection(collection.rawValue).document(id).getDocument()
        return snap.data() ?? [:]
    }

    private func roleCollection(for role: AppUserRole) -> FirestoreCollection? {
        switch role {
        case .organizer:
            return .organizers
        case .employer:
            return .employers
        default:
            return nil
        }
    }

    private func firstNonEmpty(_ values: [String?]) -> String? {
        values
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private func string(in data: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = data[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
            if let value = data[key] as? NSNumber {
                return value.stringValue
            }
        }
        return nil
    }
}
