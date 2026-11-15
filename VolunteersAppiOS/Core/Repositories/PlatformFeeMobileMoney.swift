import Foundation

/// A verified mobile money method that can pay a first-party fee (ad listing, Blind Date pass).
struct PlatformFeeMobileMoneyOption {
    let methodId: String?
    /// e.g. "MTN •••4821", or why mobile money can't be used.
    let label: String
    /// e.g. "≈ GHS 152.40", from live provider pricing.
    let localEstimate: String?

    var isAvailable: Bool { methodId != nil }
}

enum PlatformFeeMobileMoney {
    enum Kind: String {
        case sponsoredAd = "SPONSORED_AD"
        case blindDateJoin = "BLIND_DATE_JOIN"
        case blindDateRejoin = "BLIND_DATE_REJOIN"
    }

    static func fetchOption(kind: Kind, hasVerifiedMethod: Bool) async -> PlatformFeeMobileMoneyOption {
        let unavailable = hasVerifiedMethod
            ? "Mobile money is not available for this payment yet"
            : "Add verified mobile money in Payment Methods"
        guard let response = try? await FunctionsService.shared.callMap(
            function: .getPlatformFeeMobileMoneyOptions,
            data: ["kind": kind.rawValue],
            requiresAppCheck: true
        ), (response["enabled"] as? Bool) == true else {
            return PlatformFeeMobileMoneyOption(methodId: nil, label: unavailable, localEstimate: nil)
        }
        let methods = (response["methods"] as? [[String: Any]]) ?? []
        guard let method = methods.first(where: { ($0["eligible"] as? Bool) == true }),
              let methodId = (method["id"] as? String)?.nonEmpty else {
            let reason = methods.compactMap { ($0["reason"] as? String)?.nonEmpty }.first
            return PlatformFeeMobileMoneyOption(methodId: nil, label: reason ?? unavailable, localEstimate: nil)
        }
        let network = ((method["network"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let last4 = ((method["last4"] as? String) ?? "").filter(\.isNumber)
        let label = [network.isEmpty ? "Mobile money" : network, last4.isEmpty ? nil : "•••\(last4)"]
            .compactMap { $0 }
            .joined(separator: " ")
        var estimate: String?
        if let amount = (method["estimatedLocalAmount"] as? NSNumber)?.doubleValue,
           let currency = (method["currency"] as? String)?.nonEmpty {
            estimate = "≈ " + amount.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
        }
        return PlatformFeeMobileMoneyOption(methodId: methodId, label: label, localEstimate: estimate)
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
