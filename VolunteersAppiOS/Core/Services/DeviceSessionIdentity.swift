import Foundation
import Security

/// A private, per-installation identifier used only to enforce one active phone per account.
enum DeviceSessionIdentity {
    private static let service = "com.softsolutionstechnologies.volunteersapp.device-session"
    private static let account = "active-device-id"
    private static let fallbackKey = "deviceSessionIdentityFallback"

    static let identifier: String = loadOrCreateIdentifier()

    private static func loadOrCreateIdentifier() -> String {
        if let existing = readKeychain(), !existing.isEmpty {
            return existing
        }

        let generated = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        if writeKeychain(generated) {
            return generated
        }

        // Keychain can be unavailable on managed or restricted test devices.
        // A stable local fallback still prevents accidental multi-phone routing.
        if let existing = UserDefaults.standard.string(forKey: fallbackKey), !existing.isEmpty {
            return existing
        }
        UserDefaults.standard.set(generated, forKey: fallbackKey)
        return generated
    }

    private static func readKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    private static func writeKeychain(_ value: String) -> Bool {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess { return true }
        guard status == errSecDuplicateItem else { return false }
        let lookup: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        return SecItemUpdate(lookup as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
    }
}
