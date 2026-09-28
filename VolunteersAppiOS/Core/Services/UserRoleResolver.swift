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
        if await documentExists(
            db.collection(FirestoreCollection.organizers.rawValue).document(uid)
        ) {
            return true
        }

        if await queryHasResults(
            db.collection(FirestoreCollection.users.rawValue)
                .document(uid)
                .collection(FirestoreSubcollection.hostedEvents.rawValue)
                .limit(to: 1)
        ) {
            return true
        }

        let queries: [Query] = [
            db.collection(FirestoreCollection.events.rawValue)
                .whereField("organizerId", isEqualTo: uid)
                .limit(to: 1),
            db.collection(FirestoreCollection.events.rawValue)
                .whereField("organizerUid", isEqualTo: uid)
                .limit(to: 1)
        ]

        for query in queries where await queryHasResults(query) {
            return true
        }
        return false
    }

    private static func employerSignalExists(uid: String, db: Firestore) async -> Bool {
        if await documentExists(
            db.collection(FirestoreCollection.employers.rawValue).document(uid)
        ) {
            return true
        }

        let queries: [Query] = [
            db.collection(FirestoreCollection.jobs.rawValue)
                .whereField("employerId", isEqualTo: uid)
                .limit(to: 1),
            db.collection(FirestoreCollection.jobs.rawValue)
                .whereField("employerUid", isEqualTo: uid)
                .limit(to: 1)
        ]

        for query in queries where await queryHasResults(query) {
            return true
        }
        return false
    }

    private static func documentExists(_ ref: DocumentReference) async -> Bool {
        guard let snapshot = try? await ref.getDocument() else { return false }
        return snapshot.exists
    }

    private static func queryHasResults(_ query: Query) async -> Bool {
        guard let snapshot = try? await query.getDocuments() else { return false }
        return !snapshot.documents.isEmpty
    }
}
