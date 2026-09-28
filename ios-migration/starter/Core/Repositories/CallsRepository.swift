import Foundation
import FirebaseFirestore

final class CallsRepository {
    private let db = Firestore.firestore()
    private var userNameCache: [String: String] = [:]

    func fetchCallLogs(uid: String, limit: Int = 150) async throws -> [CallLogRecord] {
        async let feedLogs = fetchUserCallHistoryFeed(uid: uid, limit: limit)
        let fromFeed = try await feedLogs
        if fromFeed.count >= limit {
            return Array(dedupeAndSort(fromFeed).prefix(limit))
        }

        let remaining = max(0, limit - fromFeed.count)
        let legacy = try await fetchCallLogsFromChats(
            uid: uid,
            chatLimit: 90,
            perChatLogLimit: min(40, max(remaining, 12))
        )
        return Array(dedupeAndSort(fromFeed + legacy).prefix(limit))
    }

    /// Server-maintained denormalized feed (`users/{uid}/call_history/*`) populated by Cloud Functions.
    private func fetchUserCallHistoryFeed(uid: String, limit: Int) async throws -> [CallLogRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.callHistory.rawValue)
            .order(by: "startedAt", descending: true)
            .limit(to: limit)
            .getDocuments()

        var records: [CallLogRecord] = []
        records.reserveCapacity(snapshot.documents.count)
        for doc in snapshot.documents {
            if let parsed = await parseCallLog(
                data: doc.data(),
                docId: doc.documentID,
                currentUid: uid,
                chatId: nil
            ) {
                records.append(parsed)
            }
        }
        return records
    }

    /// Legacy path: scan chats the user participates in. Kept as a fallback until the per-user feed is fully backfilled.
    private func fetchCallLogsFromChats(uid: String, chatLimit: Int, perChatLogLimit: Int) async throws -> [CallLogRecord] {
        let chatsSnapshot = try await db.collection(FirestoreCollection.chats.rawValue)
            .whereField("participants", arrayContains: uid)
            .limit(to: chatLimit)
            .getDocuments()

        let chatIds = chatsSnapshot.documents.map(\.documentID)
        var logs: [CallLogRecord] = []
        logs.reserveCapacity(chatIds.count * min(perChatLogLimit, 25))

        try await withThrowingTaskGroup(of: [CallLogRecord].self) { group in
            for chatId in chatIds {
                group.addTask { [db] in
                    let callLogsSnapshot = try await db.collection(FirestoreCollection.chats.rawValue)
                        .document(chatId)
                        .collection(FirestoreSubcollection.callLogs.rawValue)
                        .order(by: "startedAt", descending: true)
                        .limit(to: perChatLogLimit)
                        .getDocuments()

                    var local: [CallLogRecord] = []
                    local.reserveCapacity(callLogsSnapshot.documents.count)
                    for doc in callLogsSnapshot.documents {
                        if let parsed = await self.parseCallLog(
                            data: doc.data(),
                            docId: doc.documentID,
                            currentUid: uid,
                            chatId: chatId
                        ) {
                            local.append(parsed)
                        }
                    }
                    return local
                }
            }

            for try await batch in group {
                logs.append(contentsOf: batch)
            }
        }

        return dedupeAndSort(logs)
    }

    private func resolveDirection(currentUid: String, callerId: String?, receiverId: String?, status: String) -> String {
        let normalizedStatus = status.lowercased()
        if normalizedStatus == "missed", receiverId == currentUid {
            return "missed"
        }
        if callerId == currentUid {
            return "outgoing"
        }
        return "incoming"
    }

    private func resolvePeerUid(currentUid: String, callerId: String?, receiverId: String?) -> String? {
        if callerId == currentUid { return receiverId }
        if receiverId == currentUid { return callerId }
        return callerId ?? receiverId
    }

    private func resolvePeerName(uid: String?) async throws -> String {
        guard let uid, !uid.isEmpty else { return "Unknown user" }
        if let cached = userNameCache[uid] { return cached }

        let userSnap = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .getDocument()
        let data = userSnap.data() ?? [:]
        let resolved = (data["name"] as? String)
            ?? (data["username"] as? String)
            ?? (data["email"] as? String)
            ?? "Unknown user"
        userNameCache[uid] = resolved
        return resolved
    }

    private func parseCallLog(
        data: [String: Any],
        docId: String,
        currentUid: String,
        chatId: String?
    ) async -> CallLogRecord? {
        let resolvedChatId = chatId ?? data.firstNonEmptyString(keys: ["chatId", "conversationId"])
        let callerId = data.firstNonEmptyString(keys: ["callerId", "fromUid", "initiatorUid"])
        let receiverId = data.firstNonEmptyString(keys: ["receiverId", "toUid", "targetUid"])
        let participantIds = data.firstStringArray(keys: ["participantIds", "participants"])
        let groupName = data.firstNonEmptyString(keys: ["groupName"])
        let isGroupFlag = data["isGroupCall"] as? Bool
            ?? data["isGroup"] as? Bool
            ?? (data.firstNonEmptyString(keys: ["chatType"])?.lowercased() == "group")
        let isGroup = isGroupFlag || participantIds.count > 2
        let type = (data.firstNonEmptyString(keys: ["type", "callType"]) ?? "audio").lowercased()
        let status = (data.firstNonEmptyString(keys: ["status"]) ?? "unknown").lowercased()
        let rawDirection = data.firstNonEmptyString(keys: ["direction"])?.lowercased()
        let direction = rawDirection ?? resolveDirection(
            currentUid: currentUid,
            callerId: callerId,
            receiverId: receiverId,
            status: status
        )

        let peerUid = data.firstNonEmptyString(keys: ["peerUid"]) ?? resolvePeerUid(
            currentUid: currentUid,
            callerId: callerId,
            receiverId: receiverId
        )

        let peerNameFromPayload = data.firstNonEmptyString(keys: ["peerName", "calleeName", "callerName"])
        let peerName: String
        if isGroup {
            peerName = groupName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? (groupName ?? "Group Call")
                : "Group Call"
        } else if let peerNameFromPayload, !peerNameFromPayload.isEmpty {
            peerName = peerNameFromPayload
        } else {
            peerName = (try? await resolvePeerName(uid: peerUid)) ?? "Unknown user"
        }

        let startedAt = data.firstTimestamp(keys: ["startedAt", "timestamp", "createdAt", "startTime"])
        let endedAt = data.firstTimestamp(keys: ["endedAt", "finishedAt", "endTime"])
        let durationSec = data.firstInt(keys: ["durationSec", "durationSeconds", "duration"])

        return CallLogRecord(
            id: docId,
            chatId: resolvedChatId,
            callerId: callerId,
            receiverId: receiverId,
            participantIds: participantIds,
            peerUid: isGroup ? nil : peerUid,
            peerName: peerName,
            groupName: isGroup ? groupName : nil,
            isGroupCall: isGroup,
            isGroup: isGroup,
            type: type,
            callType: type,
            direction: direction,
            status: status,
            startedAt: startedAt,
            endedAt: endedAt,
            durationSec: durationSec,
            durationSeconds: durationSec
        )
    }

    private func dedupeAndSort(_ logs: [CallLogRecord]) -> [CallLogRecord] {
        let deduped = Dictionary(
            logs.map { (key(for: $0), $0) },
            uniquingKeysWith: { first, second in
                let lhs = first.startedAt?.dateValue() ?? .distantPast
                let rhs = second.startedAt?.dateValue() ?? .distantPast
                return rhs > lhs ? second : first
            }
        ).values

        return deduped.sorted {
            let l = $0.startedAt?.dateValue() ?? .distantPast
            let r = $1.startedAt?.dateValue() ?? .distantPast
            return l > r
        }
    }

    private func key(for log: CallLogRecord) -> String {
        if let chatId = log.chatId, let id = log.id, !chatId.isEmpty, !id.isEmpty {
            return "\(chatId):\(id)"
        }
        let caller = log.callerId ?? "na"
        let receiver = log.receiverId ?? "na"
        let startedAt = log.startedAt?.dateValue().timeIntervalSince1970 ?? 0
        return "\(caller):\(receiver):\(Int(startedAt))"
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
            if let number = self[key] as? NSNumber {
                let raw = number.doubleValue
                if raw > 1_000_000_000_000 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw / 1000.0))
                }
                if raw > 0 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw))
                }
            }
            if let text = self[key] as? String, let raw = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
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

    func firstInt(keys: [String]) -> Int? {
        for key in keys {
            if let value = self[key] as? Int {
                return value
            }
            if let value = self[key] as? NSNumber {
                return value.intValue
            }
            if let text = self[key] as? String, let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return value
            }
        }
        return nil
    }

    func firstStringArray(keys: [String]) -> [String] {
        for key in keys {
            if let value = self[key] as? [String] {
                return value
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            if let value = self[key] as? [Any] {
                let mapped = value.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !mapped.isEmpty {
                    return mapped
                }
            }
        }
        return []
    }
}
