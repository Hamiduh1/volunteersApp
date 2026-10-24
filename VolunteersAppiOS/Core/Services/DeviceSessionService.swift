import Foundation

struct ActiveDeviceSessionClaim: Equatable {
    let requiresConfirmation: Bool
}

enum DeviceSessionService {
    static func claimCurrentPhone(replaceExisting: Bool) async throws -> ActiveDeviceSessionClaim {
        let response = try await FunctionsService.shared.callMap(
            function: .claimActiveDeviceSession,
            data: [
                "deviceId": DeviceSessionIdentity.identifier,
                "platform": "ios",
                "replaceExisting": replaceExisting
            ],
            requiresAppCheck: true
        )
        let requiresConfirmation = (response["requiresConfirmation"] as? Bool) == true
        return ActiveDeviceSessionClaim(requiresConfirmation: requiresConfirmation)
    }

    static func releaseCurrentPhone() async {
        _ = try? await FunctionsService.shared.callMap(
            function: .releaseActiveDeviceSession,
            data: ["deviceId": DeviceSessionIdentity.identifier],
            requiresAppCheck: true
        )
    }
}
