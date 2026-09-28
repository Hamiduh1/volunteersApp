import Foundation
import FirebaseAuth
import FirebaseAppCheck
import FirebaseFunctions

final class FunctionsService {
    static let shared = FunctionsService()
    private init() {}

    private let functions = Functions.functions(region: "us-central1")
    private let authRetryLimit = 3

    func call(
        function: CallableFunction,
        data: [String: Any]? = nil,
        requiresAppCheck: Bool = false
    ) async throws -> Any? {
        let attempts = requiresAppCheck ? authRetryLimit : 1
        var lastError: Error?

        for attempt in 0..<attempts {
            if requiresAppCheck {
                // Match Android parity by refreshing App Check and Auth tokens before
                // protected callables, then retrying on UNAUTHENTICATED.
                try await ensureAppCheckTokenReady(forceRefresh: attempt > 0)
                try await ensureAuthTokenReady(forceRefresh: attempt > 0)
            }

            do {
                if let data {
                    return try await functions.httpsCallable(function.rawValue).call(data).data
                }
                return try await functions.httpsCallable(function.rawValue).call().data
            } catch {
                lastError = error
                let shouldRetry = requiresAppCheck
                    && attempt < attempts - 1
                    && isRetryableUnauthenticatedCallableError(error)
                if shouldRetry {
                    continue
                }
                throw error
            }
        }

        throw lastError ?? NSError(
            domain: "FunctionsService",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Callable request failed."]
        )
    }

    func callMap(
        function: CallableFunction,
        data: [String: Any]? = nil,
        requiresAppCheck: Bool = false
    ) async throws -> [String: Any] {
        let result = try await call(
            function: function,
            data: data,
            requiresAppCheck: requiresAppCheck
        )
        return Self.unwrapCallablePayload(result)
    }

    private func ensureAppCheckTokenReady(forceRefresh: Bool = false) async throws {
        do {
            let token = try await fetchAppCheckToken(forcingRefresh: forceRefresh)
            if !token.isEmpty {
                return
            }
        } catch {
            if forceRefresh {
                throw error
            }
        }

        let refreshed = try await fetchAppCheckToken(forcingRefresh: true)
        guard !refreshed.isEmpty else {
            throw NSError(
                domain: "FunctionsService",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "App Check verification failed."]
            )
        }
    }

    private func ensureAuthTokenReady(forceRefresh: Bool = false) async throws {
        guard let user = Auth.auth().currentUser else { return }
        if forceRefresh {
            do {
                _ = try await fetchAuthToken(for: user, forcingRefresh: true)
                return
            } catch {
                let nsError = error as NSError
                let authInternal =
                    nsError.domain == AuthErrorDomain ||
                    nsError.domain == "FIRAuthInternalErrorDomain"
                if authInternal {
                    try? await user.reload()
                    _ = try await fetchAuthToken(for: user, forcingRefresh: false)
                    return
                }
                throw error
            }
        }

        do {
            _ = try await fetchAuthToken(for: user, forcingRefresh: false)
            return
        } catch {
            let nsError = error as NSError
            let authInternal =
                nsError.domain == AuthErrorDomain ||
                nsError.domain == "FIRAuthInternalErrorDomain"
            guard authInternal else {
                throw error
            }
        }

        do {
            _ = try await fetchAuthToken(for: user, forcingRefresh: true)
            return
        } catch {
            let nsError = error as NSError
            let authInternal =
                nsError.domain == AuthErrorDomain ||
                nsError.domain == "FIRAuthInternalErrorDomain"
            if authInternal {
                try? await user.reload()
                _ = try await fetchAuthToken(for: user, forcingRefresh: false)
                return
            }
            throw error
        }
    }

    private func fetchAppCheckToken(forcingRefresh: Bool) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            AppCheck.appCheck().token(forcingRefresh: forcingRefresh) { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token?.token ?? "")
                }
            }
        }
    }

    private func fetchAuthToken(for user: User, forcingRefresh: Bool) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            user.getIDTokenForcingRefresh(forcingRefresh) { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token ?? "")
                }
            }
        }
    }

    private func isRetryableUnauthenticatedCallableError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == FunctionsErrorDomain,
           let code = FunctionsErrorCode(rawValue: nsError.code) {
            return code == .unauthenticated
        }

        let description = nsError.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return description.contains("unauthenticated") || description.contains("auth token")
    }

    /// Firebase Callable `data` is often `[String: Any]`, but some SDK / bridging paths surface
    /// `[AnyHashable: Any]` or a nested `data` / `result` envelope. Normalize before parsing
    /// (parity with Android `FunctionsClient` expectations on flat maps).
    private static func jsonObjectAsStringKeyDict(_ value: Any?) -> [String: Any] {
        guard let value else { return [:] }
        if let dict = value as? [String: Any] {
            return dict
        }
        if let dict = value as? [AnyHashable: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (key, val) in dict {
                if let stringKey = key as? String {
                    out[stringKey] = val
                } else if let nsKey = key as? NSString {
                    out[nsKey as String] = val
                }
            }
            return out
        }
        return [:]
    }

    private static func unwrapCallablePayload(_ value: Any?) -> [String: Any] {
        var dict = jsonObjectAsStringKeyDict(value)
        for _ in 0..<5 {
            if dict.isEmpty { return [:] }
            if let nested = dict["data"] {
                let inner = jsonObjectAsStringKeyDict(nested)
                if !inner.isEmpty {
                    dict = inner
                    continue
                }
            }
            if let nested = dict["result"] {
                let inner = jsonObjectAsStringKeyDict(nested)
                if !inner.isEmpty {
                    dict = inner
                    continue
                }
            }
            break
        }
        return dict
    }
}
