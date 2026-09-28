import Foundation
import FirebaseAuth
import FirebaseFirestore

final class UserNotificationsRepository {
    private let db = Firestore.firestore()

    func fetchNotifications(uid: String, limit: Int = 50) async throws -> [UserNotificationRecord] {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return [] }
        try assertCurrentUser(uid: cleanUid)

        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.notifications.rawValue)
            .order(by: "createdAt", descending: true)
            .limit(to: min(max(limit, 1), 100))
            .getDocuments()

        return snapshot.documents.compactMap(parseNotification)
    }

    func markRead(uid: String, notificationId: String) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = notificationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty, !cleanId.isEmpty else { return }
        try assertCurrentUser(uid: cleanUid)

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.notifications.rawValue)
            .document(cleanId)
            .setData(["read": true], merge: true)
    }

    private func parseNotification(_ document: QueryDocumentSnapshot) -> UserNotificationRecord? {
        let data = document.data()
        let title = (data["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = (data["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let type = (data["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty || !body.isEmpty else { return nil }

        let actorId = (data["actorId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let referenceId = (data["referenceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRead = (data["read"] as? Bool) ?? false
        let createdAt = (data["createdAt"] as? Timestamp)?.dateValue()

        return UserNotificationRecord(
            id: document.documentID,
            type: type,
            title: title.isEmpty ? "Notification" : title,
            body: body,
            actorId: actorId?.isEmpty == false ? actorId : nil,
            referenceId: referenceId?.isEmpty == false ? referenceId : nil,
            isRead: isRead,
            createdAt: createdAt
        )
    }

    private func assertCurrentUser(uid: String) throws {
        guard let currentUid = Auth.auth().currentUser?.uid else {
            throw NSError(domain: "auth", code: 401, userInfo: [NSLocalizedDescriptionKey: "You must be signed in."])
        }
        guard currentUid == uid else {
            throw NSError(domain: "auth", code: 403, userInfo: [NSLocalizedDescriptionKey: "Notification access denied."])
        }
    }
}
