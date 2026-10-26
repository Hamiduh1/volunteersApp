import Foundation
import FirebaseAuth
import FirebaseFirestore

final class UserSafetyRepository {
    private let db = Firestore.firestore()

    private func assertCurrentUser(uid: String) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        let authed = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authed.isEmpty else {
            throw NSError(
                domain: "UserSafetyRepository",
                code: 90,
                userInfo: [NSLocalizedDescriptionKey: "Please log in again."]
            )
        }
        guard authed == cleanUid else {
            throw NSError(
                domain: "UserSafetyRepository",
                code: 91,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch. Please sign in again."]
            )
        }
    }

    func fetchBlockedUsers(uid: String, limit: Int = 250) async throws -> [BlockedUserRecord] {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return [] }
        try assertCurrentUser(uid: cleanUid)

        let primary = try await fetchBlockedUsers(
            uid: cleanUid,
            subcollection: FirestoreSubcollection.blockedUsers,
            limit: limit
        )
        let legacy = (try? await fetchBlockedUsers(
            uid: cleanUid,
            subcollection: FirestoreSubcollection.blockedUsersLegacy,
            limit: limit
        )) ?? []

        var merged: [String: BlockedUserRecord] = [:]
        for record in primary + legacy {
            merged[record.blockedUid] = record
        }

        return merged.values.sorted { lhs, rhs in
            let left = lhs.createdAt?.dateValue() ?? .distantPast
            let right = rhs.createdAt?.dateValue() ?? .distantPast
            if left != right {
                return left > right
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func fetchBlockedUserIds(uid: String) async throws -> Set<String> {
        Set(try await fetchBlockedUsers(uid: uid).map(\.blockedUid))
    }

    @discardableResult
    func blockUser(blocker: AppSessionUser, blocked: DirectoryUserRecord) async throws -> BlockedUserRecord {
        let blockerUid = blocker.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let blockedUid = blocked.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        try assertCurrentUser(uid: blockerUid)
        guard !blockerUid.isEmpty else {
            throw NSError(
                domain: "UserSafetyRepository",
                code: 101,
                userInfo: [NSLocalizedDescriptionKey: "Authentication required."]
            )
        }
        guard !blockedUid.isEmpty, blockedUid != blockerUid else {
            throw NSError(
                domain: "UserSafetyRepository",
                code: 102,
                userInfo: [NSLocalizedDescriptionKey: "Invalid user selected for blocking."]
            )
        }

        let payload: [String: Any] = [
            "blockedUid": blockedUid,
            "name": blocked.name,
            "email": blocked.email,
            "username": blocked.username,
            "phoneNumber": blocked.phoneNumber,
            "profileImageUrl": blocked.profileImageUrl as Any,
            "blockedByUid": blockerUid,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ]

        try await db.collection(FirestoreCollection.users.rawValue)
            .document(blockerUid)
            .collection(FirestoreSubcollection.blockedUsers.rawValue)
            .document(blockedUid)
            .setData(payload, merge: true)

        return BlockedUserRecord(
            id: blockedUid,
            blockedUid: blockedUid,
            name: blocked.name,
            email: blocked.email,
            username: blocked.username,
            phoneNumber: blocked.phoneNumber,
            profileImageUrl: blocked.profileImageUrl,
            createdAt: Timestamp(date: Date())
        )
    }

    /// Writes the same `user_reports` shape Android uses so reports land in the owner moderation queue.
    func reportUser(
        reporterUid: String,
        reporterName: String,
        reportedUid: String,
        reportedName: String,
        reason: String,
        details: String,
        eventName: String,
        source: String,
        category: String = "Dating",
        contentType: String? = nil,
        contentPath: String? = nil
    ) async throws {
        let cleanReporter = reporterUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReported = reportedUid.trimmingCharacters(in: .whitespacesAndNewlines)
        try assertCurrentUser(uid: cleanReporter)
        guard !cleanReporter.isEmpty, !cleanReported.isEmpty, cleanReporter != cleanReported else {
            throw NSError(
                domain: "UserSafetyRepository",
                code: 110,
                userInfo: [NSLocalizedDescriptionKey: "Invalid user selected for reporting."]
            )
        }
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanReason.isEmpty else {
            throw NSError(
                domain: "UserSafetyRepository",
                code: 111,
                userInfo: [NSLocalizedDescriptionKey: "Choose a reason for your report."]
            )
        }
        let cleanDetails = String(details.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))

        var payload: [String: Any] = [
            "reportingUserId": cleanReporter,
            "reportedByUid": cleanReporter,
            "reportingUserDisplayName": reporterName,
            "reportedUserId": cleanReported,
            "reportedUserName": reportedName,
            "reason": cleanReason,
            "reasonForReport": cleanDetails.isEmpty ? cleanReason : "\(cleanReason): \(cleanDetails)",
            "description": cleanDetails,
            "category": category,
            "eventName": String(eventName.prefix(300)),
            "context": String(eventName.prefix(300)),
            "source": source,
            "status": "open",
            "createdAt": FieldValue.serverTimestamp(),
        ]
        if let contentType, !contentType.isEmpty {
            payload["contentType"] = contentType
        }
        if let contentPath, !contentPath.isEmpty {
            payload["contentPath"] = contentPath
        }
        try await db.collection(FirestoreCollection.userReports.rawValue).addDocument(data: payload)
    }

    /// Unfollows in both directions so a blocked user stops seeing and receiving the blocker's posts.
    func severFollowRelationship(currentUid: String, otherUid: String) async {
        let cleanCurrent = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOther = otherUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrent.isEmpty, !cleanOther.isEmpty, cleanCurrent != cleanOther else { return }
        let users = db.collection(FirestoreCollection.users.rawValue)
        let refs = [
            users.document(cleanCurrent).collection("following").document(cleanOther),
            users.document(cleanOther).collection("followers").document(cleanCurrent),
            users.document(cleanCurrent).collection("followers").document(cleanOther),
            users.document(cleanOther).collection("following").document(cleanCurrent),
        ]
        for ref in refs {
            try? await ref.delete()
        }
    }

    func unblockUser(blockerUid: String, blockedUid: String) async throws {
        let cleanBlockerUid = blockerUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBlockedUid = blockedUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBlockerUid.isEmpty, !cleanBlockedUid.isEmpty else { return }
        try assertCurrentUser(uid: cleanBlockerUid)

        let userRef = db.collection(FirestoreCollection.users.rawValue).document(cleanBlockerUid)
        let batch = db.batch()
        batch.deleteDocument(
            userRef.collection(FirestoreSubcollection.blockedUsers.rawValue).document(cleanBlockedUid)
        )
        batch.deleteDocument(
            userRef.collection(FirestoreSubcollection.blockedUsersLegacy.rawValue).document(cleanBlockedUid)
        )
        try await batch.commit()
    }

    private func fetchBlockedUsers(
        uid: String,
        subcollection: FirestoreSubcollection,
        limit: Int
    ) async throws -> [BlockedUserRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(subcollection.rawValue)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap(parseBlockedUser)
    }

    private func parseBlockedUser(_ document: QueryDocumentSnapshot) -> BlockedUserRecord? {
        let data = document.data()
        let blockedUid = data.firstNonEmptyString(keys: ["blockedUid", "blockedUserId", "userId", "uid"]) ?? document.documentID
        guard !blockedUid.isEmpty else { return nil }

        return BlockedUserRecord(
            id: document.documentID,
            blockedUid: blockedUid,
            name: data.firstNonEmptyString(keys: ["name", "blockedUserName", "displayName", "username", "email"]) ?? "Blocked user",
            email: data.firstNonEmptyString(keys: ["email", "blockedUserEmail"]) ?? "",
            username: data.firstNonEmptyString(keys: ["username", "blockedUsername"]) ?? "",
            phoneNumber: data.firstNonEmptyString(keys: ["phoneNumber", "phone", "blockedUserPhone"]) ?? "",
            profileImageUrl: data.firstNonEmptyString(keys: ["profileImageUrl", "profilePictureUrl", "avatarUrl"]),
            createdAt: data.firstTimestamp(keys: ["createdAt", "blockedAt", "timestamp"])
        )
    }
}

private extension Dictionary where Key == String, Value == Any {
    func firstNonEmptyString(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    func firstTimestamp(keys: [String]) -> Timestamp? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp
            }
            if let date = self[key] as? Date {
                return Timestamp(date: date)
            }
        }
        return nil
    }
}
