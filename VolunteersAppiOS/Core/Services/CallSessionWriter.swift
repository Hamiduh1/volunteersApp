import Foundation
import FirebaseFirestore

/// Terminal `call_sessions` writes (hang up / decline).
///
/// Older deployed rules reject a single update that both adds the user's uid to a response list
/// and leaves `ringing` (the request exceeds the rules evaluation budget). When that happens the
/// participant entry and the status change are written as two smaller updates, which those rules
/// accept for hang-ups. The server turns `ended`/`declined` into call history and releases the chat lock.
enum CallSessionWriter {
    static func end(callId: String, uid: String, endWholeCall: Bool) async {
        guard let ref = sessionRef(callId), let cleanUid = clean(uid) else { return }
        let addSelf: [String: Any] = [
            "endedParticipantIds": FieldValue.arrayUnion([cleanUid]),
            "updatedAt": FieldValue.serverTimestamp()
        ]
        guard endWholeCall else {
            await write(ref, addSelf, label: "end")
            return
        }
        var combined = addSelf
        combined["status"] = "ended"
        if await write(ref, combined, label: "end") { return }
        await write(ref, addSelf, label: "end participant")
        await write(ref, statusOnly("ended"), label: "end status")
    }

    static func decline(callId: String, uid: String, isGroup: Bool) async {
        guard let ref = sessionRef(callId), let cleanUid = clean(uid) else { return }
        let addSelf: [String: Any] = [
            "declinedParticipantIds": FieldValue.arrayUnion([cleanUid]),
            "updatedAt": FieldValue.serverTimestamp()
        ]
        guard !isGroup else {
            await write(ref, addSelf, label: "decline")
            return
        }
        var combined = addSelf
        combined["status"] = "declined"
        if await write(ref, combined, label: "decline") { return }
        // Recording the decline still stops this user's devices from ringing again; the caller's
        // own timeout ends the session.
        await write(ref, addSelf, label: "decline participant")
    }

    private static func statusOnly(_ status: String) -> [String: Any] {
        ["status": status, "updatedAt": FieldValue.serverTimestamp()]
    }

    private static func clean(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func sessionRef(_ callId: String) -> DocumentReference? {
        guard let cleanCallId = clean(callId) else { return nil }
        return Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .document(cleanCallId)
    }

    @discardableResult
    private static func write(_ ref: DocumentReference, _ data: [String: Any], label: String) async -> Bool {
        do {
            try await ref.updateData(data)
            return true
        } catch {
            #if DEBUG
            print("Call session \(label) write rejected: \(error.localizedDescription)")
            #endif
            return false
        }
    }
}
