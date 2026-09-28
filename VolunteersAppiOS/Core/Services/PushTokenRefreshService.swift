import Foundation
import FirebaseMessaging

/// Re-publishes cached push tokens so the signed-in account regains server routing even when
/// Firebase/PushKit do not emit a fresh callback on this launch.
enum PushTokenRefreshService {
    static func republishCurrentPushTokens() async {
        await republishCurrentFcmTokenIfAvailable()
        republishCurrentVoipTokenIfAvailable()
    }

    static func republishCurrentFcmTokenIfAvailable() async {
        let token = await fetchCurrentFcmToken()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else { return }
        NotificationCenter.default.post(
            name: .fcmTokenUpdated,
            object: nil,
            userInfo: ["token": token]
        )
    }

    static func republishCurrentVoipTokenIfAvailable() {
        VoipPushRegistryCoordinator.shared.republishCachedVoipToken()
    }

    private static func fetchCurrentFcmToken() async -> String? {
        await withCheckedContinuation { continuation in
            Messaging.messaging().token { token, error in
                #if DEBUG
                if let error {
                    print("FCM token fetch failed: \(error.localizedDescription)")
                }
                #endif
                continuation.resume(returning: token)
            }
        }
    }
}
