import Foundation
import FirebaseAuth
import FirebaseFirestore

final class AlertsRepository {
    private let db = Firestore.firestore()
    private var userSummaryCache: [String: (name: String, photoUrl: String?)] = [:]

    private func assertCurrentUser(uid: String) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else {
            throw NSError(
                domain: "AlertsRepository",
                code: 2000,
                userInfo: [NSLocalizedDescriptionKey: "User session unavailable."]
            )
        }
        let authed = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authed.isEmpty else {
            throw NSError(
                domain: "AlertsRepository",
                code: 2001,
                userInfo: [NSLocalizedDescriptionKey: "Please log in again."]
            )
        }
        guard authed == cleanUid else {
            throw NSError(
                domain: "AlertsRepository",
                code: 2002,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch. Please sign in again."]
            )
        }
    }

    func fetchNotificationSettings(uid: String) async throws -> NotificationSettingsRecord {
        try assertCurrentUser(uid: uid)
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreCollection.settings.rawValue)
            .document("notifications")
            .getDocument()

        guard let data = snapshot.data() else {
            return NotificationSettingsRecord()
        }

        return NotificationSettingsRecord(
            newFollowers: data.bool("newFollowers", fallback: true),
            jokesPosts: data.bool("jokesPosts", fallback: true),
            liveStreams: data.bool("liveStreams", fallback: true),
            datingActivity: data.bool("datingActivity", fallback: true),
            eventReminders: data.bool("eventReminders", fallback: true),
            appUpdates: data.bool("appUpdates", fallback: false)
        )
    }

    func updateNotificationSetting(uid: String, field: NotificationSettingField, enabled: Bool) async throws {
        try assertCurrentUser(uid: uid)
        try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreCollection.settings.rawValue)
            .document("notifications")
            .setData(
                [
                    field.rawValue: enabled,
                    "updatedAt": FieldValue.serverTimestamp()
                ],
                merge: true
            )
    }

    func fetchCommunityAlerts(uid: String, limit: Int = 40) async throws -> [CommunityAlertRecord] {
        try assertCurrentUser(uid: uid)
        async let invitationAlerts = fetchInvitationAlerts(uid: uid, limit: limit)
        async let liveAlerts = fetchLiveSessionAlerts(limit: min(15, max(5, limit / 3)))
        async let configAlerts = fetchConfiguredCommunityAlerts(limit: min(15, max(5, limit / 3)))

        var merged: [CommunityAlertRecord] = []
        merged.append(contentsOf: (try? await invitationAlerts) ?? [])
        merged.append(contentsOf: (try? await liveAlerts) ?? [])
        merged.append(contentsOf: (try? await configAlerts) ?? [])

        var byId: [String: CommunityAlertRecord] = [:]
        for alert in merged {
            byId[alert.id] = alert
        }
        return byId.values
            .sorted { $0.timestamp > $1.timestamp }
            .prefix(limit)
            .map { $0 }
    }

    private func fetchInvitationAlerts(uid: String, limit: Int) async throws -> [CommunityAlertRecord] {
        async let direct = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .limit(to: limit)
            .getDocuments()

        async let legacy = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.chatInvitations.rawValue)
            .limit(to: limit)
            .getDocuments()

        async let blindDate = db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
            .limit(to: limit)
            .getDocuments()

        let snapshots = try await [direct, legacy, blindDate]
        var alerts: [CommunityAlertRecord] = []

        for snapshot in snapshots {
            for doc in snapshot.documents {
                let data = doc.data()
                let status = data.string("status")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "pending"
                if status != "pending" && status != "new" {
                    continue
                }

                let senderId =
                    doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (data.string("senderId") ?? data.string("inviterId") ?? data.string("fromUid") ?? "")
                    : doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
                let senderSummary = await resolveUserSummary(uid: senderId)
                let senderName =
                    senderSummary?.name
                    ?? data.string("senderName")
                    ?? data.string("inviterName")
                    ?? "Community Member"
                let context =
                    data.string("context")
                    ?? data.string("source")
                    ?? "Chat invitation"
                let imageUrl =
                    senderSummary?.photoUrl
                    ?? data.string("senderProfileImageUrl")
                    ?? data.string("senderProfilePicUrl")
                    ?? data.string("senderAvatarUrl")
                let timestamp =
                    data.timestamp(keys: ["timestamp", "updatedAt", "createdAt", "sentAt"])?.dateValue()
                    ?? Date()

                alerts.append(
                    CommunityAlertRecord(
                        id: "invite:\(doc.reference.path)",
                        title: "New invitation from \(senderName)",
                        description: context,
                        source: "invitation",
                        imageUrl: imageUrl,
                        timestamp: timestamp
                    )
                )
            }
        }

        return alerts
    }

    private func resolveUserSummary(uid: String) async -> (name: String, photoUrl: String?)? {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return nil }
        if let cached = userSummaryCache[cleanUid] {
            return cached
        }

        do {
            let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
                .document(cleanUid)
                .getDocument()
            let data = snapshot.data() ?? [:]
            let summary = (
                name: data.string("name") ?? data.string("username") ?? data.string("email") ?? "Community Member",
                photoUrl: data.string("profilePictureUrl") ?? data.string("profileImageUrl") ?? data.string("avatarUrl")
            )
            userSummaryCache[cleanUid] = summary
            return summary
        } catch {
            return nil
        }
    }

    private func fetchLiveSessionAlerts(limit: Int) async throws -> [CommunityAlertRecord] {
        var documents: [QueryDocumentSnapshot] = []
        var seenIds = Set<String>()

        for status in ["LIVE", "live", "active"] {
            let snapshot = try await db.collection(FirestoreCollection.liveSessions.rawValue)
                .whereField("viewAccessMode", isEqualTo: LiveViewAccessMode.public.rawValue)
                .whereField("status", isEqualTo: status)
                .limit(to: limit)
                .getDocuments()
            for document in snapshot.documents where seenIds.insert(document.documentID).inserted {
                documents.append(document)
            }
            if documents.count >= limit { break }
        }

        return documents.prefix(limit).map { doc in
            let data = doc.data()
            let title = data.string("title") ?? "Live session"
            let hostName = data.string("hostName") ?? "Community host"
            let timestamp =
                data.timestamp(keys: ["createdAt", "startTime", "updatedAt"])?.dateValue()
                ?? Date()
            return CommunityAlertRecord(
                id: "live:\(doc.documentID)",
                title: "Live now: \(title)",
                description: "Hosted by \(hostName)",
                source: "live",
                imageUrl: nil,
                timestamp: timestamp,
                notificationType: "liveStream",
                referenceId: doc.documentID,
                actorId: data.string("hostId") ?? data.string("hostUid"),
                liveSessionId: doc.documentID
            )
        }
    }

    private func fetchConfiguredCommunityAlerts(limit: Int) async throws -> [CommunityAlertRecord] {
        let snapshot = try await db.collection(FirestoreCollection.appConfig.rawValue)
            .document("community_alerts")
            .getDocument()

        guard let data = snapshot.data(),
              let items = data["items"] as? [[String: Any]] else {
            return []
        }

        return items.prefix(limit).compactMap { item in
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let description = (item["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty || !description.isEmpty else { return nil }

            let rawTimestamp = item["timestamp"]
            let timestamp: Date
            if let ts = rawTimestamp as? Timestamp {
                timestamp = ts.dateValue()
            } else if let date = rawTimestamp as? Date {
                timestamp = date
            } else {
                timestamp = Date()
            }

            return CommunityAlertRecord(
                id: "config:\((item["id"] as? String) ?? UUID().uuidString)",
                title: title.isEmpty ? "Community alert" : title,
                description: description.isEmpty ? "Stay connected with Volunteers App updates." : description,
                source: "community_config",
                imageUrl: item["imageUrl"] as? String,
                timestamp: timestamp
            )
        }
    }
}

private extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? {
        guard let value = self[key] as? String else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    func bool(_ key: String, fallback: Bool) -> Bool {
        if let value = self[key] as? Bool {
            return value
        }
        if let value = self[key] as? NSNumber {
            return value.boolValue
        }
        return fallback
    }

    func timestamp(keys: [String]) -> Timestamp? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp
            }
            if let date = self[key] as? Date {
                return Timestamp(date: date)
            }
            if let num = self[key] as? NSNumber {
                let raw = num.doubleValue
                if raw > 1_000_000_000_000 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw / 1000.0))
                }
                if raw > 0 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw))
                }
            }
        }
        return nil
    }
}
