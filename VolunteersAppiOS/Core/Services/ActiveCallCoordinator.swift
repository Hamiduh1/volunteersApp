import Foundation
import Combine

/// Presents `ChatCallView` from the app root so calls survive navigation
/// (employer/organizer drawer routes, wallet security gates, popping Social Inbox, etc.).
@MainActor
final class ActiveCallCoordinator: ObservableObject {
    enum PresentationMode: Equatable {
        case fullScreen
        case minimized
    }

    static let shared = ActiveCallCoordinator()

    @Published private(set) var activeCall: ChatCallDescriptor?
    @Published private(set) var presentationMode: PresentationMode = .fullScreen
    @Published private(set) var incomingPromptActive = false
    @Published private(set) var isConnectingIncomingCall = false
    @Published private(set) var callKitRingingCallId: String?

    /// Sessions this device already hung up. A stale `ringing`/`accepted` document (for example
    /// when the end write was rejected) must never pull the user back into that call.
    private var endedCallIds: [String: Date] = [:]
    private let endedCallMemory: TimeInterval = 6 * 60 * 60

    private init() {}

    func recordCallEnded(callId: String) {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let now = Date()
        endedCallIds = endedCallIds.filter { now.timeIntervalSince($0.value) < endedCallMemory }
        endedCallIds[clean] = now
    }

    func hasEnded(callId: String) -> Bool {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endedAt = endedCallIds[clean] else { return false }
        return Date().timeIntervalSince(endedAt) < endedCallMemory
    }

    func markIncomingCallConnecting() {
        isConnectingIncomingCall = true
        callKitRingingCallId = nil
    }

    func markCallKitRinging(callId: String) {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        callKitRingingCallId = clean
    }

    func clearCallKitRinging(callId: String? = nil) {
        guard let callId else {
            callKitRingingCallId = nil
            return
        }
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        if callKitRingingCallId == clean {
            callKitRingingCallId = nil
        }
    }

    /// Repeated Firestore/CallKit updates for the same session must not reopen
    /// a minimized call or replace the reachability result captured at dial time.
    @discardableResult
    func present(_ call: ChatCallDescriptor) -> Bool {
        let cleanCallId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty else { return false }
        guard !hasEnded(callId: cleanCallId) else { return false }
        guard !LiveRoomActivity.isHostBroadcasting else { return false }
        if let existingCall = activeCall,
           existingCall.id.trimmingCharacters(in: .whitespacesAndNewlines) != cleanCallId {
            return false
        }

        let isSameCall = activeCall?.id.trimmingCharacters(in: .whitespacesAndNewlines) == cleanCallId
        incomingPromptActive = false
        isConnectingIncomingCall = false
        callKitRingingCallId = nil
        if isSameCall {
            return true
        }

        presentationMode = .fullScreen
        activeCall = call
        return true
    }

    func minimize() {
        guard hasActiveCall else { return }
        presentationMode = .minimized
    }

    func expand() {
        guard hasActiveCall else { return }
        presentationMode = .fullScreen
    }

    func setIncomingPromptActive(_ active: Bool) {
        incomingPromptActive = active
    }

    func dismissIfMatching(callId: String) {
        let clean = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if activeCall?.id.trimmingCharacters(in: .whitespacesAndNewlines) == clean {
            activeCall = nil
            presentationMode = .fullScreen
        }
    }

    func dismiss() {
        activeCall = nil
        presentationMode = .fullScreen
        incomingPromptActive = false
        isConnectingIncomingCall = false
        callKitRingingCallId = nil
    }

    var hasActiveCall: Bool {
        guard let activeCall else { return false }
        return !activeCall.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isMinimized: Bool {
        hasActiveCall && presentationMode == .minimized
    }

    /// Wallet tabs present their own full-screen security gate on app wake; defer that while call UI is up.
    var blocksWalletSecurityGate: Bool {
        isCallFlowActive
    }

    /// Minimized calls remain active without taking over app navigation.
    var isCallFlowActive: Bool {
        (hasActiveCall && !isMinimized)
            || incomingPromptActive
            || isConnectingIncomingCall
            || callKitRingingCallId != nil
    }
}
