import Foundation

enum AuthPhoneNumber {
    static func normalizeForStorage(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // UI copy allows 0044…; treat that the same as +44… so OTP matches the profile phone.
        if trimmed.hasPrefix("+") || trimmed.hasPrefix("00") {
            return normalizeStoredInternational(trimmed)
        }

        let digits = trimmed.filter(\.isNumber)
        guard isValidDigitCount(digits) else { return nil }
        return "+\(digits)"
    }

    static func normalizeStoredInternational(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("+") {
            let digits = trimmed.filter(\.isNumber)
            guard isValidDigitCount(digits) else { return nil }
            return "+\(digits)"
        }

        if trimmed.hasPrefix("00") {
            let digits = trimmed.filter(\.isNumber)
            let internationalDigits = String(digits.dropFirst(2))
            guard isValidDigitCount(internationalDigits) else { return nil }
            return "+\(internationalDigits)"
        }

        return nil
    }

    static func validationMessage(fieldName: String = "Phone number") -> String {
        "\(fieldName) must include the international country code, for example +256..., +1..., or 0044..."
    }

    static func mask(_ phone: String) -> String {
        let digits = phone.filter(\.isNumber)
        guard !digits.isEmpty else { return "***" }
        if digits.count <= 4 { return "***\(digits)" }
        return "***\(digits.suffix(4))"
    }

    private static func isValidDigitCount(_ digits: String) -> Bool {
        (8...15).contains(digits.count)
    }
}
