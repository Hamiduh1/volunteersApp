import Foundation

/// Matches the APNs environment implied by the active code-sign entitlements.
/// Debug builds use `VolunteersAppiOS.entitlements` (`aps-environment` = development / sandbox).
/// Release builds use `VolunteersAppiOS-Release.entitlements` (`aps-environment` = production).
enum PushTokenEnvironment {
    /// VoIP device tokens from development entitlements use the sandbox APNs gateway.
    static var voipUsesSandbox: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static var voipUsesSandboxPayloadValue: Bool {
        voipUsesSandbox
    }
}
    
