import Foundation
import CryptoKit
import LocalAuthentication
import Security

struct WalletSecurityStatus {
    let hasPasscode: Bool
    let biometricsAvailable: Bool
    let biometricsEnabled: Bool
    let biometricLabel: String
    let deviceOwnerAuthenticationAvailable: Bool
    let remainingAttempts: Int
    let lockoutEndsAt: Date?
}

enum WalletPasscodeVerificationResult {
    case success
    case failure(remainingAttempts: Int)
    case locked(until: Date)
}

enum WalletSecurityServiceError: LocalizedError {
    case invalidUser
    case invalidPasscode
    case keychainFailure(OSStatus)
    case biometricsUnavailable
    case deviceAuthenticationUnavailable
    case authenticationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidUser:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Transfer security is unavailable because the signed-in account is missing." :
                "Wallet security is unavailable because the signed-in account is missing."
        case .invalidPasscode:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Use a 6-digit numeric transfer passcode." :
                "Use a 6-digit numeric wallet passcode."
        case .keychainFailure:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Transfer security could not be saved on this device right now." :
                "Wallet security could not be saved on this device right now."
        case .biometricsUnavailable:
            return "Face ID or Touch ID is not available on this device."
        case .deviceAuthenticationUnavailable:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "This device cannot verify transfer access right now." :
                "This device cannot verify wallet access right now."
        case .authenticationFailed(let message):
            return message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Transfer verification failed." :
                    "Wallet verification failed.")
                : message
        }
    }
}

final class WalletSecurityService {
    static let shared = WalletSecurityService()

    private let defaults = UserDefaults.standard
    private let keychainService = "com.volunteersapp.wallet.security"
    private let hashPepper = "wallet-security-v1"
    private let maxFailedAttempts = 5
    private let lockoutDuration: TimeInterval = 5 * 60
    private let unlockSessionDuration: TimeInterval = 10 * 60

    private init() {}

    func status(for uid: String) -> WalletSecurityStatus {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPasscode = (try? storedPasscodePayload(for: cleanUid)) != nil
        let lockoutEndsAt = currentLockoutExpiration(for: cleanUid)
        let localAuthenticationChecksEnabled = canUseLocalAuthenticationAPIs

        let biometricContext = LAContext()
        let biometricsAvailable: Bool
        if localAuthenticationChecksEnabled {
            var biometricError: NSError?
            biometricsAvailable = biometricContext.canEvaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                error: &biometricError
            )
        } else {
            biometricsAvailable = false
        }

        let deviceContext = LAContext()
        let deviceOwnerAuthenticationAvailable: Bool
        if localAuthenticationChecksEnabled {
            var deviceError: NSError?
            deviceOwnerAuthenticationAvailable = deviceContext.canEvaluatePolicy(
                .deviceOwnerAuthentication,
                error: &deviceError
            )
        } else {
            deviceOwnerAuthenticationAvailable = false
        }

        return WalletSecurityStatus(
            hasPasscode: hasPasscode,
            biometricsAvailable: biometricsAvailable,
            biometricsEnabled: biometricsAvailable && defaults.bool(forKey: biometricsDefaultsKey(for: cleanUid)),
            biometricLabel: biometricsAvailable ? biometryLabel(for: biometricContext.biometryType) : "Biometrics",
            deviceOwnerAuthenticationAvailable: deviceOwnerAuthenticationAvailable,
            remainingAttempts: max(0, maxFailedAttempts - failedAttemptCount(for: cleanUid)),
            lockoutEndsAt: lockoutEndsAt
        )
    }

    func savePasscode(_ passcode: String, for uid: String, biometricsEnabled: Bool) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPasscode = normalizedPasscode(passcode)

        guard !cleanUid.isEmpty else {
            throw WalletSecurityServiceError.invalidUser
        }
        guard normalizedPasscode.count == 6 else {
            throw WalletSecurityServiceError.invalidPasscode
        }

        let salt = try randomSalt()
        let digest = passcodeDigest(
            passcode: normalizedPasscode,
            uid: cleanUid,
            salt: salt
        )
        let payload = "\(salt):\(digest)"
        try storePasscodePayload(payload, for: cleanUid)
        defaults.set(biometricsEnabled, forKey: biometricsDefaultsKey(for: cleanUid))
        // Reset lockout after a successful create/reset so a new PIN is usable immediately.
        setFailedAttemptCount(0, for: cleanUid)
        clearLockoutExpiration(for: cleanUid)
    }

    func verifyPasscodeAttempt(_ passcode: String, for uid: String) -> WalletPasscodeVerificationResult {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPasscode = normalizedPasscode(passcode)

        guard !cleanUid.isEmpty, normalizedPasscode.count == 6 else {
            return .failure(remainingAttempts: max(0, maxFailedAttempts - failedAttemptCount(for: cleanUid)))
        }

        if let lockoutEndsAt = currentLockoutExpiration(for: cleanUid) {
            return .locked(until: lockoutEndsAt)
        }

        guard let payload = try? storedPasscodePayload(for: cleanUid) else {
            return .failure(remainingAttempts: max(0, maxFailedAttempts - failedAttemptCount(for: cleanUid)))
        }

        let parts = payload.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            return .failure(remainingAttempts: max(0, maxFailedAttempts - failedAttemptCount(for: cleanUid)))
        }

        let salt = parts[0]
        let expectedDigest = parts[1]
        let actualDigest = passcodeDigest(
            passcode: normalizedPasscode,
            uid: cleanUid,
            salt: salt
        )

        guard actualDigest == expectedDigest else {
            let nextFailedCount = failedAttemptCount(for: cleanUid) + 1
            if nextFailedCount >= maxFailedAttempts {
                let lockoutEndsAt = Date().addingTimeInterval(lockoutDuration)
                setLockoutExpiration(lockoutEndsAt, for: cleanUid)
                setFailedAttemptCount(0, for: cleanUid)
                return .locked(until: lockoutEndsAt)
            }

            setFailedAttemptCount(nextFailedCount, for: cleanUid)
            return .failure(remainingAttempts: max(0, maxFailedAttempts - nextFailedCount))
        }

        setFailedAttemptCount(0, for: cleanUid)
        clearLockoutExpiration(for: cleanUid)
        return .success
    }

    func setBiometricsEnabled(_ enabled: Bool, for uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        defaults.set(enabled, forKey: biometricsDefaultsKey(for: cleanUid))
    }

    func clearPasscode(for uid: String) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else {
            throw WalletSecurityServiceError.invalidUser
        }

        let status = SecItemDelete(keychainQuery(for: cleanUid) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WalletSecurityServiceError.keychainFailure(status)
        }
        defaults.removeObject(forKey: biometricsDefaultsKey(for: cleanUid))
        expireUnlockSession(for: cleanUid)
    }

    func markUnlockSessionActive(for uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        let expiry = Date().addingTimeInterval(unlockSessionDuration)
        defaults.set(expiry, forKey: unlockSessionDefaultsKey(for: cleanUid))
    }

    func hasValidUnlockSession(for uid: String) -> Bool {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return false }
        guard let expiry = defaults.object(forKey: unlockSessionDefaultsKey(for: cleanUid)) as? Date else {
            return false
        }
        // This check is used while SwiftUI composes wallet controls. Keep it read-only so
        // an expired session cannot mutate persistence during a view update transaction.
        return expiry > Date()
    }

    func expireUnlockSession(for uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        defaults.removeObject(forKey: unlockSessionDefaultsKey(for: cleanUid))
    }

    func authenticateWithBiometrics(reason: String) async throws {
        guard canUseLocalAuthenticationAPIs else {
            throw WalletSecurityServiceError.biometricsUnavailable
        }

        let context = LAContext()
        context.localizedFallbackTitle = "Use Wallet Passcode"

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            throw WalletSecurityServiceError.biometricsUnavailable
        }

        do {
            try await evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                reason: reason,
                context: context
            )
        } catch {
            throw mappedAuthenticationError(error)
        }
    }

    func authenticateWithDeviceOwnerCheck(reason: String) async throws {
        guard canUseLocalAuthenticationAPIs else {
            throw WalletSecurityServiceError.deviceAuthenticationUnavailable
        }

        let context = LAContext()
        context.localizedFallbackTitle = ""

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw WalletSecurityServiceError.deviceAuthenticationUnavailable
        }

        do {
            try await evaluatePolicy(
                .deviceOwnerAuthentication,
                reason: reason,
                context: context
            )
        } catch {
            throw mappedAuthenticationError(error)
        }
    }

    func normalizedPasscode(_ input: String) -> String {
        String(input.filter(\.isNumber).prefix(6))
    }

    private var canUseLocalAuthenticationAPIs: Bool {
        let keys = ["NSFaceIDUsageDescription", "Privacy - Face ID Usage Description"]
        for key in keys {
            if let usageDescription = Bundle.main.object(forInfoDictionaryKey: key) as? String,
               !usageDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        // GENERATE_INFOPLIST_FILE merges INFOPLIST_KEY_NSFaceIDUsageDescription into the
        // runtime Info.plist; if present under any known key, biometrics may be used.
        if Bundle.main.infoDictionary?["NSFaceIDUsageDescription"] is String {
            return true
        }
        return false
    }

    private func biometricsDefaultsKey(for uid: String) -> String {
        "wallet.security.biometrics.\(uid)"
    }

    private func failedAttemptsDefaultsKey(for uid: String) -> String {
        "wallet.security.failedAttempts.\(uid)"
    }

    private func lockoutDefaultsKey(for uid: String) -> String {
        "wallet.security.lockoutUntil.\(uid)"
    }

    private func unlockSessionDefaultsKey(for uid: String) -> String {
        "wallet.security.unlockSession.\(uid)"
    }

    private func biometryLabel(for biometryType: LABiometryType) -> String {
        switch biometryType {
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        default:
            return "Biometrics"
        }
    }

    private func keychainQuery(for uid: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "wallet-passcode-\(uid)"
        ]
    }

    private func failedAttemptCount(for uid: String) -> Int {
        defaults.integer(forKey: failedAttemptsDefaultsKey(for: uid))
    }

    private func setFailedAttemptCount(_ count: Int, for uid: String) {
        defaults.set(max(0, count), forKey: failedAttemptsDefaultsKey(for: uid))
    }

    private func currentLockoutExpiration(for uid: String) -> Date? {
        guard let lockoutDate = defaults.object(forKey: lockoutDefaultsKey(for: uid)) as? Date else {
            return nil
        }
        if lockoutDate <= Date() {
            clearLockoutExpiration(for: uid)
            return nil
        }
        return lockoutDate
    }

    private func setLockoutExpiration(_ date: Date, for uid: String) {
        defaults.set(date, forKey: lockoutDefaultsKey(for: uid))
    }

    private func clearLockoutExpiration(for uid: String) {
        defaults.removeObject(forKey: lockoutDefaultsKey(for: uid))
    }

    private func storedPasscodePayload(for uid: String) throws -> String? {
        guard !uid.isEmpty else { return nil }

        var query = keychainQuery(for: uid)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data,
                  let value = String(data: data, encoding: .utf8),
                  !value.isEmpty else {
                return nil
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            throw WalletSecurityServiceError.keychainFailure(status)
        }
    }

    private func storePasscodePayload(_ payload: String, for uid: String) throws {
        let data = Data(payload.utf8)
        var createQuery = keychainQuery(for: uid)
        createQuery[kSecValueData as String] = data
        createQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let createStatus = SecItemAdd(createQuery as CFDictionary, nil)
        if createStatus == errSecSuccess {
            return
        }
        guard createStatus == errSecDuplicateItem else {
            throw WalletSecurityServiceError.keychainFailure(createStatus)
        }

        let updateStatus = SecItemUpdate(
            keychainQuery(for: uid) as CFDictionary,
            [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ] as CFDictionary
        )
        guard updateStatus == errSecSuccess else {
            throw WalletSecurityServiceError.keychainFailure(updateStatus)
        }
    }

    private func randomSalt() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw WalletSecurityServiceError.keychainFailure(status)
        }
        return Data(bytes).base64EncodedString()
    }

    private func passcodeDigest(passcode: String, uid: String, salt: String) -> String {
        let input = "\(uid)|\(salt)|\(passcode)|\(hashPepper)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func evaluatePolicy(
        _ policy: LAPolicy,
        reason: String,
        context: LAContext
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: error ?? WalletSecurityServiceError.authenticationFailed("Wallet verification failed."))
                }
            }
        }
    }

    private func mappedAuthenticationError(_ error: Error) -> WalletSecurityServiceError {
        let nsError = error as NSError
        if nsError.domain == LAError.errorDomain,
           let code = LAError.Code(rawValue: nsError.code) {
            switch code {
            case .userCancel, .systemCancel, .appCancel:
                return .authenticationFailed(
                    WalletProductReleasePolicy.isTransactionOnlyRelease ?
                        "Transfer verification was cancelled." :
                        "Wallet verification was cancelled."
                )
            case .biometryLockout:
                return .authenticationFailed(
                    WalletProductReleasePolicy.isTransactionOnlyRelease ?
                        "Biometrics are locked. Use your transfer passcode or device passcode." :
                        "Biometrics are locked. Use your wallet passcode or device passcode."
                )
            case .authenticationFailed:
                return .authenticationFailed(
                    WalletProductReleasePolicy.isTransactionOnlyRelease ?
                        "Transfer verification failed. Try again." :
                        "Wallet verification failed. Try again."
                )
            default:
                break
            }
        }

        let message = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return .authenticationFailed(message)
    }
}
