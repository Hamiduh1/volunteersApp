import Foundation
import FirebaseAuth

enum PushTokenRegistrationService {
    /// Clears FCM + VoIP routing for the signed-in user before Firebase Auth sign-out.
    static func clearServerTokensBeforeSignOut() async {
        guard Auth.auth().currentUser != nil else { return }
        do {
            _ = try await FunctionsService.shared.callMap(
                function: .registerUserPushTokens,
                data: [
                    "fcmToken": "",
                    "apnsVoipToken": "",
                    "deviceId": DeviceSessionIdentity.identifier,
                    "platform": "ios",
                ],
                requiresAppCheck: true
            )
        } catch {
            #if DEBUG
            print("Push token clear before sign-out failed: \(error.localizedDescription)")
            #endif
        }
    }

    static func clearServerVoipToken() async {
        guard Auth.auth().currentUser != nil else { return }
        do {
            _ = try await FunctionsService.shared.callMap(
                function: .registerUserPushTokens,
                data: [
                    "apnsVoipToken": "",
                    "deviceId": DeviceSessionIdentity.identifier,
                    "platform": "ios",
                ],
                requiresAppCheck: true
            )
        } catch {
            #if DEBUG
            print("VoIP token clear failed: \(error.localizedDescription)")
            #endif
        }
    }
}
