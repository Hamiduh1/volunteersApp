import Foundation
import FirebaseAppCheck

enum AppCheckPreflight {
    /// - Parameter forcingRefresh: Use `true` before sensitive writes (e.g. Storage) so a fresh App Check token is attached when enforcement is on.
    static func ensureTokenReady(forcingRefresh: Bool = false) async throws {
        do {
            try await requestToken(forcingRefresh: forcingRefresh)
        } catch {
            if forcingRefresh {
                throw error
            }
            try await requestToken(forcingRefresh: true)
        }
    }

    private static func requestToken(forcingRefresh: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            AppCheck.appCheck().token(forcingRefresh: forcingRefresh) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
