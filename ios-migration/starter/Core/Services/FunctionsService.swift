import Foundation
import FirebaseAppCheck
import FirebaseFunctions

final class FunctionsService {
    static let shared = FunctionsService()
    private init() {}

    private let functions = Functions.functions(region: "us-central1")

    func call(
        function: CallableFunction,
        data: [String: Any]? = nil,
        requiresAppCheck: Bool = false
    ) async throws -> Any? {
        if requiresAppCheck {
            try await ensureAppCheckTokenReady()
        }
        if let data {
            return try await functions.httpsCallable(function.rawValue).call(data).data
        }
        return try await functions.httpsCallable(function.rawValue).call().data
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

    private func ensureAppCheckTokenReady() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            AppCheck.appCheck().token(forcingRefresh: false) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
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
