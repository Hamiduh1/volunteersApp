import Foundation
import FirebaseFirestore

enum UserRoleResolver {
    static func resolve(
        uid: String,
        userData: [String: Any],
        db: Firestore = Firestore.firestore()
    ) async -> AppUserRole {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return .volunteer }

        let signals = await roleSignals(uid: cleanUid, db: db)
        return AppUserRole.resolveBestMatch(
            candidates: AppUserRole.roleFieldCandidates(from: userData),
            hasOrganizerSignal: signals.hasOrganizerSignal,
            hasEmployerSignal: signals.hasEmployerSignal
        )
    }

    private struct RoleSignals {
        let hasOrganizerSignal: Bool
        let hasEmployerSignal: Bool
    }

    private static func roleSignals(uid: String, db: Firestore) async -> RoleSignals {
        async let hasOrganizerSignal = organizerSignalExists(uid: uid, db: db)
        async let hasEmployerSignal = employerSignalExists(uid: uid, db: db)
        return await RoleSignals(
            hasOrganizerSignal: hasOrganizerSignal,
            hasEmployerSignal: hasEmployerSignal
        )
    }

    private static func organizerSignalExists(uid: String, db: Firestore) async -> Bool {
        // Only the server-enrolled organizers/{uid} doc elevates role. Hosted
        // events alone must not turn a volunteer into an organizer.
        await documentExists(
            db.collection(FirestoreCollection.organizers.rawValue).document(uid)
        )
    }

    private static func employerSignalExists(uid: String, db: Firestore) async -> Bool {
        // Only the server-enrolled employers/{uid} doc elevates role. Owned jobs
        // alone must not turn a volunteer into an employer.
        await documentExists(
            db.collection(FirestoreCollection.employers.rawValue).document(uid)
        )
    }

    private static func documentExists(_ ref: DocumentReference) async -> Bool {
        guard let snapshot = try? await ref.getDocument() else { return false }
        return snapshot.exists
    }
}
