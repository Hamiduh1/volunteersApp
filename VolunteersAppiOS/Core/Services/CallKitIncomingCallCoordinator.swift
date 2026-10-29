import Foundation
import CallKit
import AVFoundation
import FirebaseAuth
import FirebaseFirestore
import UIKit

/// Presents **system incoming-call UI** (CallKit) for FCM / Firestore-driven rings, then hands off
/// to `ChatCallView` after the user answers. Declines update `call_sessions` when possible.
///
/// **Note:** True lock-screen wake + ring without a user gesture still works best with **PushKit VoIP**
/// pushes; this coordinator uses `CXProvider.reportNewIncomingCall` from app/Firebase events, which
/// matches typical FCM + in-app / notification flows.
final class CallKitIncomingCallCoordinator: NSObject, CXProviderDelegate {
    static let shared = CallKitIncomingCallCoordinator()

    private let provider: CXProvider
    private let callController = CXCallController()
    private let callKitQueue = DispatchQueue(label: "com.volunteersapp.callkit")
    private let lock = NSLock()

    private var uuidByCallId: [String: UUID] = [:]
    private var callIdByUUID: [UUID: String] = [:]
    private var callTypeByUUID: [UUID: String] = [:]
    private var pendingFlatPayloadByUUID: [UUID: [String: String]] = [:]

    private override init() {
        let config = CXProviderConfiguration(localizedName: "Volunteers")
        config.supportsVideo = true
        config.maximumCallsPerCallGroup = 1
        config.maximumCallGroups = 1
        config.includesCallsInRecents = true
        // nil = system phone ringtone (required for lock-screen ring UX).
        config.ringtoneSound = nil
        config.supportedHandleTypes = [.generic]
        if let icon = UIImage(named: "AppIcon")?.pngData() {
            config.iconTemplateImageData = icon
        }
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: callKitQueue)
    }

    func isTrackingIncomingCall(callId: String) -> Bool {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return uuidByCallId[clean] != nil
    }

    /// Reports an incoming call to CallKit. On success, the app should **not** immediately present
    /// `ChatCallView` (the system UI handles ringing). On failure, present in-app as a fallback.
    func reportIncoming(
        chatId: String,
        callId: String,
        callerId: String,
        callerName: String,
        callType: String,
        channelName: String,
        completion: @escaping (_ callKitTookOwnership: Bool) -> Void
    ) {
        let cleanCallId = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty else {
            DispatchQueue.main.async { completion(false) }
            return
        }

        lock.lock()
        if let existingUUID = uuidByCallId[cleanCallId] {
            lock.unlock()
            reconfirmReportedCall(existingUUID) { completion(true) }
            return
        }

        let uuid = UUID()
        uuidByCallId[cleanCallId] = uuid
        callIdByUUID[uuid] = cleanCallId
        callTypeByUUID[uuid] = callType

        var flat: [String: String] = [:]
        flat["type"] = "incoming_call"
        flat["chatId"] = chatId
        flat["callId"] = cleanCallId
        flat["sessionId"] = cleanCallId
        flat["callSessionId"] = cleanCallId
        flat["callerId"] = callerId
        flat["callerName"] = callerName
        flat["callType"] = callType
        flat["agoraChannelName"] = channelName
        pendingFlatPayloadByUUID[uuid] = flat
        lock.unlock()

        // Prepare the category before CallKit activates the session on answer.
        configureAudioSessionForCall(type: callType)

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName.isEmpty ? "Incoming call" : callerName)
        update.localizedCallerName = callerName.isEmpty ? "Incoming call" : callerName
        update.hasVideo = callType.lowercased() == "video"

        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            guard let self else { return }
            if let error {
                #if DEBUG
                print("CallKit reportNewIncomingCall failed: \(error.localizedDescription)")
                #endif
                self.removeMappings(for: uuid, callId: cleanCallId)
                DispatchQueue.main.async { completion(false) }
            } else {
                Self.markRingingOnThisDevice(callId: cleanCallId)
                self.endRingIfCallAlreadyFinished(callId: cleanCallId)
                DispatchQueue.main.async {
                    ActiveCallCoordinator.shared.markCallKitRinging(callId: cleanCallId)
                    completion(true)
                }
            }
        }
    }

    /// PushKit requires every VoIP push to report a call, so a device that can't take calls reports
    /// one and ends it immediately instead of ringing.
    func reportIncomingAsBusy(callerName: String, completion: @escaping () -> Void) {
        reportIncomingAndEnd(callerName: callerName, reason: .unanswered, completion: completion)
    }

    /// Satisfies PushKit for a VoIP push that must not ring (duplicate, cancelled, stale, or for
    /// another account/phone). A call that is already on screen is re-confirmed, never replaced.
    func acknowledgeVoipPushWithoutRinging(callId: String, callerName: String, completion: @escaping () -> Void) {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let existingUUID = clean.isEmpty ? nil : uuidByCallId[clean]
        lock.unlock()
        if let existingUUID {
            reconfirmReportedCall(existingUUID, completion: completion)
        } else {
            reportIncomingAndEnd(callerName: callerName, reason: .remoteEnded, completion: completion)
        }
    }

    private func reportIncomingAndEnd(
        callerName: String,
        reason: CXCallEndedReason,
        completion: @escaping () -> Void
    ) {
        let uuid = UUID()
        let update = CXCallUpdate()
        let displayName = callerName.isEmpty ? "Incoming call" : callerName
        update.remoteHandle = CXHandle(type: .generic, value: displayName)
        update.localizedCallerName = displayName
        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            if error == nil {
                self?.provider.reportCall(with: uuid, endedAt: nil, reason: reason)
            }
            DispatchQueue.main.async { completion() }
        }
    }

    /// Re-reporting a known UUID fails with `callUUIDAlreadyExists` and leaves the ringing UI
    /// untouched, but it still counts as reporting the VoIP push to CallKit.
    private func reconfirmReportedCall(_ uuid: UUID, completion: @escaping () -> Void) {
        provider.reportNewIncomingCall(with: uuid, update: CXCallUpdate()) { [weak self] error in
            if error == nil {
                // CallKit had already discarded this UUID, so the report created a new blank call.
                self?.provider.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded)
            }
            DispatchQueue.main.async { completion() }
        }
    }

    /// Ends the system call UI when the in-app call screen finishes (user hung up or error).
    func reportCallEnded(sessionId: String) {
        let clean = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        ChatSoundEffects.shared.stopCallRing()

        lock.lock()
        let uuid = uuidByCallId[clean]
        lock.unlock()

        guard let uuid else { return }

        DispatchQueue.main.async {
            ActiveCallCoordinator.shared.clearCallKitRinging(callId: clean)
            // Provider events can arrive before the Firestore listener. Closing
            // the matching root overlay makes sure Agora leaves immediately.
            ActiveCallCoordinator.shared.dismissIfMatching(callId: clean)
        }

        let action = CXEndCallAction(call: uuid)
        let transaction = CXTransaction(action: action)
        callController.request(transaction) { _ in }
        removeMappings(for: uuid, callId: clean)
    }

    static func declineIncomingCallIfRinging(callId: String) async {
        await markCallDeclinedIfRinging(callId: callId)
    }

    /// Tells the caller this device is ringing; Android callers stay on "Calling…" until a
    /// participant appears in `ringingParticipantIds`.
    static func markRingingOnThisDevice(callId: String) {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        Task {
            guard let uid = await signedInUidAfterColdStart() else { return }
            do {
                try await Firestore.firestore()
                    .collection(FirestoreCollection.callSessions.rawValue)
                    .document(clean)
                    .updateData([
                        "ringingParticipantIds": FieldValue.arrayUnion([uid]),
                        "ringingAt": FieldValue.serverTimestamp(),
                    ])
            } catch {
                #if DEBUG
                print("Ringing receipt update skipped: \(error.localizedDescription)")
                #endif
            }
        }
    }

    /// APNs holds a VoIP push while the phone is offline, so it can arrive after the caller gave up.
    private func endRingIfCallAlreadyFinished(callId: String) {
        Task {
            guard await Self.signedInUidAfterColdStart() != nil,
                  let snapshot = try? await Firestore.firestore()
                    .collection(FirestoreCollection.callSessions.rawValue)
                    .document(callId)
                    .getDocument(source: .server) else { return }
            let status = ((snapshot.data()?["status"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !snapshot.exists || ["ended", "declined", "missed"].contains(status) else { return }
            reportCallEnded(sessionId: callId)
        }
    }

    /// A VoIP push can wake the app before Firebase Auth restores the session.
    private static func signedInUidAfterColdStart() async -> String? {
        for _ in 0..<20 {
            if let uid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
               !uid.isEmpty {
                return uid
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }

    private func removeMappings(for uuid: UUID, callId: String) {
        lock.lock()
        uuidByCallId.removeValue(forKey: callId)
        callIdByUUID.removeValue(forKey: uuid)
        callTypeByUUID.removeValue(forKey: uuid)
        pendingFlatPayloadByUUID.removeValue(forKey: uuid)
        lock.unlock()
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        ChatSoundEffects.shared.stopCallRing()
        DispatchQueue.main.async {
            // A CallKit reset means the system has discarded all call state, so
            // no app-owned audio/video session may remain connected.
            ActiveCallCoordinator.shared.dismiss()
        }
        lock.lock()
        let resetCallIds = Array(uuidByCallId.keys)
        uuidByCallId.removeAll()
        callIdByUUID.removeAll()
        callTypeByUUID.removeAll()
        pendingFlatPayloadByUUID.removeAll()
        lock.unlock()

        // If the system discards a still-ringing incoming call, settle the
        // matching session instead of leaving the caller to ring until timeout.
        for callId in resetCallIds {
            Task {
                await Self.markCallDeclinedIfRinging(callId: callId)
            }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let uuid = action.callUUID
        lock.lock()
        let flat = pendingFlatPayloadByUUID[uuid]
        let callType = callTypeByUUID[uuid] ?? "audio"
        lock.unlock()

        guard let flat else {
            action.fail()
            return
        }

        // CallKit owns activation. Configuring before fulfillment avoids a lock-screen
        // race where Agora joins before iOS has established a call audio route.
        configureAudioSessionForCall(type: callType)
        action.fulfill()
        ChatSoundEffects.shared.stopCallRing()

        DispatchQueue.main.async {
            ActiveCallCoordinator.shared.markIncomingCallConnecting()
        }

        var userInfo: [AnyHashable: Any] = [:]
        for (k, v) in flat {
            userInfo[k] = v
        }
        userInfo["callKitAnswered"] = "1"

        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .incomingCallPresentInAppFromCallKit,
                object: nil,
                userInfo: userInfo
            )
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let uuid = action.callUUID
        lock.lock()
        let callId = callIdByUUID[uuid]
        pendingFlatPayloadByUUID.removeValue(forKey: uuid)
        callTypeByUUID.removeValue(forKey: uuid)
        if let callId {
            uuidByCallId.removeValue(forKey: callId)
        }
        callIdByUUID.removeValue(forKey: uuid)
        lock.unlock()

        ChatSoundEffects.shared.stopCallRing()

        DispatchQueue.main.async {
            ActiveCallCoordinator.shared.clearCallKitRinging(callId: callId)
            ActiveCallCoordinator.shared.dismissIfMatching(callId: callId ?? "")
        }

        action.fulfill()

        if let callId, !callId.isEmpty {
            Task {
                await Self.markCallDeclinedIfRinging(callId: callId)
            }
        }
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        lock.lock()
        let callType = callTypeByUUID.values.first ?? "audio"
        lock.unlock()

        // This is the system handoff for a CallKit answer from the lock screen.
        // We configure the session here, but never activate it ourselves.
        configureAudioSession(audioSession, type: callType)
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        ChatSoundEffects.shared.stopCallRing()
    }

    private func configureAudioSessionForCall(type: String) {
        configureAudioSession(AVAudioSession.sharedInstance(), type: type)
    }

    private func configureAudioSession(_ audioSession: AVAudioSession, type: String) {
        let mode: AVAudioSession.Mode = type.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "video" ? .videoChat : .voiceChat
        do {
            try audioSession.setCategory(.playAndRecord, mode: mode, options: [.allowBluetooth])
        } catch {
            #if DEBUG
            print("CallKit audio session configuration failed: \(error.localizedDescription)")
            #endif
        }
    }

    private static func markCallDeclinedIfRinging(callId: String) async {
        let ref = Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .document(callId)
        do {
            let snap = try await ref.getDocument()
            guard snap.exists, let data = snap.data() else { return }
            let status = ((data["status"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard status == "ringing" else { return }

            let currentUid = AuthService.shared.currentUser?.uid
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let participantIds = (data["participantIds"] as? [String] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let isGroupFlag = data["isGroup"] as? Bool ?? false
            let isGroup = isGroupFlag || participantIds.count > 2
            guard !currentUid.isEmpty else { return }

            await CallSessionWriter.decline(callId: callId, uid: currentUid, isGroup: isGroup)
        } catch {
            #if DEBUG
            print("CallKit decline Firestore update skipped: \(error.localizedDescription)")
            #endif
        }
    }
}
