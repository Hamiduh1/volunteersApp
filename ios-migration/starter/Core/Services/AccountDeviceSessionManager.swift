import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

/// Maintains the one-active-phone lease shared with Android.
enum AccountDeviceSessionManager {
    private static let preferencesKey = "account_device_session.installation_device_id"
    private static let securityCollection = "account_security"
    private static let activeDeviceDocument = "active_device"

    private static var watchedUserId: String?
    private static var deviceListener: ListenerRegistration?

    nonisolated static func currentInstallationId() -> String {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: preferencesKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: preferencesKey)
        return generated
    }

    /// Claims this installation after an interactive sign-in.
    static func claimCurrentDeviceSession() async throws {
        guard let userId = Auth.auth().currentUser?.uid,
              !userId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(
                domain: "AccountDeviceSessionManager",
                code: 401,
                userInfo: [NSLocalizedDescriptionKey: "You must be signed in to secure this device."]
            )
        }

        _ = try await FunctionsService.shared.callMap(
            function: .claimAccountDeviceSession,
            data: [
                "deviceId": currentInstallationId(),
                "platform": "ios",
            ]
        )
        watchActiveDevice(userId: userId)
    }

    /// Verifies a restored login without silently taking over another phone.
    @discardableResult
    static func ensureCurrentDeviceSession() async throws -> Bool {
        guard let userId = Auth.auth().currentUser?.uid,
              !userId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        let snapshot = try await Firestore.firestore()
            .collection("users")
            .document(userId)
            .collection(securityCollection)
            .document(activeDeviceDocument)
            .getDocument()
        let activeDevice = (snapshot.get("deviceId") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if activeDevice.isEmpty {
            try await claimCurrentDeviceSession()
            return true
        }
        if activeDevice != currentInstallationId() {
            try? Auth.auth().signOut()
            stopWatching()
            return false
        }
        watchActiveDevice(userId: userId)
        return true
    }

    /// Clears this phone's lease on voluntary logout.
    static func releaseCurrentDeviceSession() async {
        guard Auth.auth().currentUser?.uid != nil else {
            stopWatching()
            return
        }
        do {
            _ = try await FunctionsService.shared.callMap(
                function: .releaseAccountDeviceSession,
                data: ["deviceId": currentInstallationId()]
            )
        } catch {
            print("AccountDeviceSessionManager: release failed: \(error.localizedDescription)")
        }
        stopWatching()
    }

    private static func watchActiveDevice(userId: String) {
        if watchedUserId == userId, deviceListener != nil { return }
        stopWatching()
        watchedUserId = userId
        deviceListener = Firestore.firestore()
            .collection("users")
            .document(userId)
            .collection(securityCollection)
            .document(activeDeviceDocument)
            .addSnapshotListener { snapshot, error in
                if let error {
                    print("AccountDeviceSessionManager: listen failed: \(error.localizedDescription)")
                    return
                }
                if snapshot?.metadata.isFromCache == true { return }
                let activeDevice = (snapshot?.get("deviceId") as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !activeDevice.isEmpty, activeDevice != currentInstallationId() {
                    try? Auth.auth().signOut()
                    stopWatching()
                }
            }
    }

    private static func stopWatching() {
        deviceListener?.remove()
        deviceListener = nil
        watchedUserId = nil
    }
}
