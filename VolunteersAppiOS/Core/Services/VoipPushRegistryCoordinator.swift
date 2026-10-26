import Foundation
import PushKit

extension Notification.Name {
    /// Posted when PushKit issues or refreshes the device VoIP token (`VoipPushRegistryCoordinator`).
    static let voipPushTokenUpdated = Notification.Name("VoipPushTokenUpdated")
}

/// Registers for **PushKit** VoIP pushes so the app can wake in the background and drive **CallKit**
/// before the user opens a banner notification.
final class VoipPushRegistryCoordinator: NSObject, PKPushRegistryDelegate {
    static let shared = VoipPushRegistryCoordinator()

    private var registry: PKPushRegistry?

    private override init() {
        super.init()
    }

    func startIfAvailable() {
        guard registry == nil else { return }
        // Main queue is the most reliable place to own PushKit registration.
        let reg = PKPushRegistry(queue: .main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        registry = reg
    }

    /// PushKit usually emits `didUpdate` only once per install. Re-read the cached token after sign-in.
    func republishCachedVoipToken() {
        guard let registry else { return }
        guard let tokenData = registry.pushToken(for: .voIP), !tokenData.isEmpty else { return }
        let hex = tokenData.map { String(format: "%02x", $0) }.joined()
        guard hex.count >= 32 else { return }
        NotificationCenter.default.post(
            name: .voipPushTokenUpdated,
            object: nil,
            userInfo: ["token": hex]
        )
    }

    // MARK: - PKPushRegistryDelegate

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let hex = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .voipPushTokenUpdated,
                object: nil,
                userInfo: ["token": hex]
            )
        }
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .voipPushTokenUpdated,
                object: nil,
                userInfo: ["token": ""]
            )
        }
    }

    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        guard type == .voIP else {
            completion()
            return
        }

        // Apple requires reporting to CallKit before calling completion.
        IncomingPushDispatchCoordinator.handleRemotePayload(
            payload.dictionaryPayload,
            isVoipPush: true,
            completion: completion
        )
    }
}
