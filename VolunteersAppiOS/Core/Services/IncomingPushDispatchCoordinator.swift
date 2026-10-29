import Foundation
import FirebaseAuth
import UIKit

/// Routes remote push payloads (VoIP, FCM, APNs) into CallKit or chat UX.
enum IncomingPushDispatchCoordinator {
    private static let handledIncomingCallIds = NSMutableSet()
    private static let handledLock = NSLock()

    static func flattenedStringFields(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        var out: [String: String] = [:]

        func ingest(key: String, value: Any) {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanKey.isEmpty, cleanKey != "aps", cleanKey != "gcm" else { return }
            if let s = value as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out[cleanKey] = t }
            } else if let n = value as? NSNumber {
                out[cleanKey] = n.stringValue
            }
        }

        for (anyKey, value) in userInfo {
            guard let key = anyKey as? String else { continue }
            ingest(key: key, value: value)
        }

        if let dataDict = userInfo["data"] as? [String: Any] {
            for (k, v) in dataDict {
                ingest(key: k, value: v)
            }
        }

        if let gcmData = userInfo["gcm.notification.data"] as? [String: Any] {
            for (k, v) in gcmData {
                ingest(key: k, value: v)
            }
        }

        return out
    }

    /// Handles VoIP / silent / background FCM payloads. Returns when CallKit work is finished (for PushKit completion).
    static func handleRemotePayload(
        _ userInfo: [AnyHashable: Any],
        isVoipPush: Bool = false,
        completion: (() -> Void)? = nil
    ) {
        let flat = flattenedStringFields(userInfo)
        guard isPayloadForCurrentDevice(flat) else {
            finishWithoutRinging(flat: flat, isVoipPush: isVoipPush, completion: completion)
            return
        }
        let type = (flat["type"] ?? "").lowercased()

        switch type {
        case "incoming_call":
            handleIncomingCall(flat: flat, isVoipPush: isVoipPush, completion: completion)
        case "call_cancelled", "call_ended", "call_declined", "call_missed":
            handleCallCancelled(flat: flat, isVoipPush: isVoipPush, completion: completion)
        case "chat_message":
            handleChatMessage(flat: flat)
            finishWithoutRinging(flat: flat, isVoipPush: isVoipPush, completion: completion)
        default:
            finishWithoutRinging(flat: flat, isVoipPush: isVoipPush, completion: completion)
        }
    }

    private static func payloadCallId(_ flat: [String: String]) -> String {
        (flat["callId"] ?? flat["sessionId"] ?? flat["callSessionId"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// iOS terminates the app for any VoIP push that doesn't report a call to CallKit, and after
    /// repeated violations stops delivering VoIP pushes to it at all, so incoming calls never ring.
    private static func finishWithoutRinging(
        flat: [String: String],
        isVoipPush: Bool,
        completion: (() -> Void)?
    ) {
        guard isVoipPush else {
            completion?()
            return
        }
        let callerName = (flat["callerName"] ?? flat["fromName"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let acknowledge = {
            CallKitIncomingCallCoordinator.shared.acknowledgeVoipPushWithoutRinging(
                callId: payloadCallId(flat),
                callerName: callerName
            ) {
                completion?()
            }
        }
        if Thread.isMainThread {
            acknowledge()
        } else {
            DispatchQueue.main.async(execute: acknowledge)
        }
    }

    private static func currentUserId() -> String? {
        Auth.auth().currentUser?.uid
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
    }

    /// Drops delayed notifications addressed to a different installation after an account switches phones.
    private static func isPayloadForCurrentDevice(_ flat: [String: String]) -> Bool {
        let targetDeviceId = (flat["targetDeviceId"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return targetDeviceId.isEmpty || targetDeviceId == DeviceSessionIdentity.identifier
    }

    /// When `receiverId` is present, it must match the signed-in user (prevents stale/shared-device rings).
    /// When Auth is not restored yet (cold VoIP wake), allow the push so CallKit can still ring.
    private static func isPayloadForCurrentUser(_ flat: [String: String], allowMissingReceiver: Bool = false) -> Bool {
        let receiverId = (flat["receiverId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uid = currentUserId() else {
            return allowMissingReceiver
        }
        if receiverId.isEmpty { return allowMissingReceiver }
        return receiverId == uid
    }

    private static func handleIncomingCall(
        flat: [String: String],
        isVoipPush: Bool,
        completion: (() -> Void)?
    ) {
        let skip = {
            finishWithoutRinging(flat: flat, isVoipPush: isVoipPush, completion: completion)
        }
        guard isPayloadForCurrentUser(flat, allowMissingReceiver: true) else {
            skip()
            return
        }

        let chatId = (flat["chatId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callId = payloadCallId(flat)
        let callerId = (flat["callerId"] ?? flat["senderId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callerName = (flat["callerName"] ?? flat["fromName"] ?? "Incoming call")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callType = (flat["callType"] ?? "audio").trimmingCharacters(in: .whitespacesAndNewlines)
        let channelName = (flat["agoraChannelName"] ?? flat["channelName"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !chatId.isEmpty, !callId.isEmpty else {
            skip()
            return
        }

        if let uid = currentUserId(), callerId == uid {
            skip()
            return
        }

        // A call would take over the shared Agora engine and the mic of a live broadcast.
        if LiveRoomActivity.isHostBroadcasting {
            if !shouldSkipDuplicateIncomingCall(callId) {
                Task { await CallKitIncomingCallCoordinator.declineIncomingCallIfRinging(callId: callId) }
            }
            if isVoipPush {
                CallKitIncomingCallCoordinator.shared.reportIncomingAsBusy(callerName: callerName) {
                    completion?()
                }
            } else {
                completion?()
            }
            return
        }

        // The same call usually arrives several times: VoIP push, FCM data message and the
        // Firestore listener. Only the first one rings.
        if shouldSkipDuplicateIncomingCall(callId) {
            skip()
            return
        }

        let reportOnMain = {
            // Do not replace a connected or minimized call with a second
            // incoming overlay. The caller will receive the normal timeout.
            guard !ActiveCallCoordinator.shared.hasActiveCall,
                  !ActiveCallCoordinator.shared.hasEnded(callId: callId) else {
                skip()
                return
            }
            // Always prefer CallKit so lock-screen / background rings use the system
            // phone ringtone instead of a silent banner notification.
            CallKitIncomingCallCoordinator.shared.reportIncoming(
                chatId: chatId,
                callId: callId,
                callerId: callerId,
                callerName: callerName.isEmpty ? "Incoming call" : callerName,
                callType: callType.isEmpty ? "audio" : callType,
                channelName: channelName
            ) { callKitTookOwnership in
                if callKitTookOwnership {
                    completion?()
                    return
                }
                // CallKit unavailable (rare) — fall back to in-app ring + prompt.
                // This device has still surfaced a real incoming-call UI, so acknowledge it to
                // the caller just as the CallKit path does.
                CallKitIncomingCallCoordinator.markRingingOnThisDevice(callId: callId)
                ChatSoundEffects.shared.startCallRing(isOutgoing: false)
                ActiveCallCoordinator.shared.setIncomingPromptActive(true)
                var userInfo: [AnyHashable: Any] = [:]
                for (k, v) in flat { userInfo[k] = v }
                NotificationCenter.default.post(
                    name: .incomingCallOpenRequested,
                    object: nil,
                    userInfo: userInfo
                )
                completion?()
            }
        }

        if Thread.isMainThread {
            reportOnMain()
        } else {
            DispatchQueue.main.async(execute: reportOnMain)
        }
    }

    private static func handleCallCancelled(
        flat: [String: String],
        isVoipPush: Bool,
        completion: (() -> Void)?
    ) {
        let skip = {
            finishWithoutRinging(flat: flat, isVoipPush: isVoipPush, completion: completion)
        }
        guard isPayloadForCurrentUser(flat, allowMissingReceiver: true) else {
            skip()
            return
        }

        let callId = payloadCallId(flat)
        guard !callId.isEmpty else {
            skip()
            return
        }

        // A late incoming push for this call must not ring after the caller gave up.
        _ = shouldSkipDuplicateIncomingCall(callId)

        // An accepted session clears its ringing mirror. During a rollout an
        // older backend can still send a late cancellation for that cleanup;
        // never let it tear down the call the receiver has already answered.
        if ActiveCallCoordinator.shared.activeCall?.id
            .trimmingCharacters(in: .whitespacesAndNewlines) == callId {
            skip()
            return
        }

        let finish = {
            ChatSoundEffects.shared.stopCallRing()
            // Acknowledge first: ending the call drops its UUID, and a VoIP push must still report one.
            finishWithoutRinging(flat: flat, isVoipPush: isVoipPush) {
                CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: callId)
                completion?()
            }
        }

        if Thread.isMainThread {
            finish()
        } else {
            DispatchQueue.main.async(execute: finish)
        }
    }

    private static func handleChatMessage(flat: [String: String]) {
        let chatId = (flat["chatId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chatId.isEmpty else { return }

        guard isPayloadForCurrentUser(flat, allowMissingReceiver: true) else { return }

        let senderId = (flat["senderId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let uid = currentUserId(), senderId == uid { return }

        if UIApplication.shared.applicationState == .active {
            ChatSoundEffects.shared.playIncomingMessageBeep()
        }
    }

    private static func shouldSkipDuplicateIncomingCall(_ callId: String) -> Bool {
        handledLock.lock()
        defer { handledLock.unlock() }
        if handledIncomingCallIds.contains(callId) {
            return true
        }
        handledIncomingCallIds.add(callId)
        return false
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
