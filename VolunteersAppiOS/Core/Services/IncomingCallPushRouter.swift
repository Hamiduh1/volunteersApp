import Foundation
import Combine
import UIKit
import FirebaseAuth

extension Notification.Name {
    /// Posted when Firebase Messaging issues or refreshes an FCM token (`VolunteersAppDelegate`).
    static let fcmTokenUpdated = Notification.Name("FCMTokenUpdated")
    /// Posted from `VolunteersAppDelegate` when the user interacts with an incoming-call notification.
    static let incomingCallOpenRequested = Notification.Name("IncomingCallOpenRequested")
    /// Posted when the user opens a **chat message** push (direct or group).
    static let chatMessageOpenRequested = Notification.Name("ChatMessageOpenRequested")
    /// Posted after the user **answers** a CallKit incoming call so SwiftUI can present `ChatCallView`.
    static let incomingCallPresentInAppFromCallKit = Notification.Name("IncomingCallPresentInAppFromCallKit")
}

/// Bridges FCM notification actions / taps into SwiftUI (incoming call or new message → open chat).
@MainActor
final class IncomingCallPushRouter: ObservableObject {
    struct PresentedCall: Identifiable, Equatable {
        let chatId: String
        let callId: String
        let callType: String
        let callerId: String
        let callerName: String
        let channelName: String
        let autoAnswer: Bool

        var id: String { "\(chatId)|\(callId)" }

        var resolvedChannelName: String {
            if !channelName.isEmpty { return channelName }
            return Self.buildAgoraCallChannelName(chatId: chatId, sessionId: callId)
        }

        private static func buildAgoraCallChannelName(chatId _: String, sessionId: String) -> String {
            let cleanSessionId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
            var raw = "call_\(cleanSessionId)"
            raw = raw.replacingOccurrences(of: " ", with: "_")
            if raw.count > 64 {
                raw = String(raw.prefix(64))
            }
            return raw
        }
    }

    enum ActiveSheet: Identifiable, Equatable {
        case incomingCall(PresentedCall)
        case chatMessage(chatId: String)

        var id: String {
            switch self {
            case .incomingCall(let call):
                return "call-\(call.id)"
            case .chatMessage(let chatId):
                return "chat-\(chatId)"
            }
        }
    }

    @Published var activeSheet: ActiveSheet?

    private var observers: [NSObjectProtocol] = []

    init() {
        observers.append(
            NotificationCenter.default.addObserver(
                forName: .incomingCallOpenRequested,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                self.handleIncomingCall(userInfo: note.userInfo)
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(
                forName: .chatMessageOpenRequested,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                self.handleChatMessage(userInfo: note.userInfo)
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(
                forName: .incomingCallPresentInAppFromCallKit,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                self.presentIncomingCallInApp(userInfo: note.userInfo)
            }
        )
    }

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func dismiss() {
        activeSheet = nil
        ActiveCallCoordinator.shared.setIncomingPromptActive(false)
        ChatSoundEffects.shared.stopCallRing()
    }

    private func handleIncomingCall(userInfo: [AnyHashable: Any]?) {
        let flat = Self.flattenStringFields(userInfo ?? [:])
        guard flat["type"] == "incoming_call" else { return }

        if let uid = AuthService.shared.currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
           !uid.isEmpty {
            let receiverId = (flat["receiverId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !receiverId.isEmpty, receiverId != uid { return }
            let callerId = (flat["callerId"] ?? flat["senderId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if callerId == uid { return }
        }

        let chatId = (flat["chatId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callId = (flat["callId"] ?? flat["sessionId"] ?? flat["callSessionId"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callerId = (flat["callerId"] ?? flat["otherUserId"] ?? flat["peerUid"] ?? flat["senderId"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callerName = (flat["callerName"] ?? flat["fromName"] ?? "Incoming call")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callType = (flat["callType"] ?? "audio").trimmingCharacters(in: .whitespacesAndNewlines)
        let channelName = (flat["agoraChannelName"] ?? flat["channelName"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        guard !chatId.isEmpty, !callId.isEmpty else { return }

        if LiveRoomActivity.isHostBroadcasting {
            Task { await CallKitIncomingCallCoordinator.declineIncomingCallIfRinging(callId: callId) }
            return
        }

        let resolvedType = callType.isEmpty ? "audio" : callType
        let resolvedName = callerName.isEmpty ? "Incoming call" : callerName
        let presented = PresentedCall(
            chatId: chatId,
            callId: callId,
            callType: resolvedType,
            callerId: callerId,
            callerName: resolvedName,
            channelName: channelName,
            autoAnswer: false
        )

        // Always route through CallKit so iOS plays the native incoming ring (lock screen + foreground).
        if CallKitIncomingCallCoordinator.shared.isTrackingIncomingCall(callId: callId) {
            return
        }

        CallKitIncomingCallCoordinator.shared.reportIncoming(
            chatId: chatId,
            callId: callId,
            callerId: callerId,
            callerName: resolvedName,
            callType: resolvedType,
            channelName: channelName
        ) { [weak self] callKitTookOwnership in
            guard let self else { return }
            if callKitTookOwnership {
                // System ring should play; coordinator schedules in-app fallback if it does not.
            } else {
                ChatSoundEffects.shared.startCallRing(isOutgoing: false)
                ActiveCallCoordinator.shared.setIncomingPromptActive(true)
                self.activeSheet = .incomingCall(presented)
                CallKitIncomingCallCoordinator.markRingingOnThisDevice(callId: callId)
            }
        }
    }

    private func presentIncomingCallInApp(userInfo: [AnyHashable: Any]?) {
        let flat = Self.flattenStringFields(userInfo ?? [:])
        guard flat["type"] == "incoming_call" else { return }

        let chatId = (flat["chatId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callId = (flat["callId"] ?? flat["sessionId"] ?? flat["callSessionId"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callerId = (flat["callerId"] ?? flat["otherUserId"] ?? flat["peerUid"] ?? flat["senderId"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callerName = (flat["callerName"] ?? flat["fromName"] ?? "Incoming call")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callType = (flat["callType"] ?? "audio").trimmingCharacters(in: .whitespacesAndNewlines)
        let channelName = (flat["agoraChannelName"] ?? flat["channelName"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let autoAnswer = (flat["callKitAnswered"] ?? "") == "1"

        guard !chatId.isEmpty, !callId.isEmpty else { return }

        let presented = PresentedCall(
            chatId: chatId,
            callId: callId,
            callType: callType.isEmpty ? "audio" : callType,
            callerId: callerId,
            callerName: callerName.isEmpty ? "Incoming call" : callerName,
            channelName: channelName,
            autoAnswer: autoAnswer
        )

        if autoAnswer {
            let didPresent = ActiveCallCoordinator.shared.present(
                ChatCallDescriptor(
                    id: callId,
                    chatId: chatId,
                    channelName: presented.resolvedChannelName,
                    callType: presented.callType,
                    peerName: presented.callerName,
                    callerId: callerId
                )
            )
            if !didPresent {
                CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: callId)
                Task { await CallKitIncomingCallCoordinator.declineIncomingCallIfRinging(callId: callId) }
            }
            return
        }

        ActiveCallCoordinator.shared.setIncomingPromptActive(true)
        activeSheet = .incomingCall(presented)
        CallKitIncomingCallCoordinator.markRingingOnThisDevice(callId: callId)
    }

    private func shouldPreferInAppPrompt(flat: [String: String]) -> Bool {
        let appIsActive = UIApplication.shared.applicationState == .active
        let presentationMode = (flat["presentationMode"] ?? flat["preferredPresentation"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if appIsActive && (presentationMode == "in_app_prompt" || presentationMode == "in_app") {
            return true
        }

        let actionIdentifier = (flat["actionIdentifier"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if appIsActive && !actionIdentifier.isEmpty {
            return true
        }

        return appIsActive && (flat["foregroundPresentation"] ?? "") == "1"
    }

    private func handleChatMessage(userInfo: [AnyHashable: Any]?) {
        let flat = Self.flattenStringFields(userInfo ?? [:])
        guard flat["type"] == "chat_message" else { return }

        let chatId = (flat["chatId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chatId.isEmpty else { return }

        activeSheet = .chatMessage(chatId: chatId)
    }

    /// Normalizes FCM/APNs `userInfo` into string keys (custom `data` fields are usually top-level strings).
    private static func flattenStringFields(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        var out: [String: String] = [:]

        func ingest(key: String, value: Any) {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanKey.isEmpty, cleanKey != "aps" else { return }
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

        return out
    }
}
