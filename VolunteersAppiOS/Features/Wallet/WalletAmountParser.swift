import Foundation

/// Parses user-typed money amounts. `.decimalPad` shows a comma as the decimal key in many
/// corridor locales (French, Portuguese), so "12,50" must mean 12.5 rather than 1250.
enum WalletAmountParser {
    static func parse(_ text: String, locale: Locale = .current) -> Double {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for separator in [" ", "\u{00A0}", "\u{202F}", "'", "’"] {
            cleaned = cleaned.replacingOccurrences(of: separator, with: "")
        }
        guard !cleaned.isEmpty else { return 0 }

        let lastComma = cleaned.lastIndex(of: ",")
        let lastDot = cleaned.lastIndex(of: ".")
        let normalized: String
        switch (lastComma, lastDot) {
        case let (comma?, dot?):
            // Both present: the right-most one is the decimal separator.
            normalized = comma > dot
                ? cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                : cleaned.replacingOccurrences(of: ",", with: "")
        case let (comma?, nil):
            let commaCount = cleaned.filter { $0 == "," }.count
            let fractionDigits = cleaned.distance(from: cleaned.index(after: comma), to: cleaned.endIndex)
            let localeUsesCommaDecimal = locale.decimalSeparator == ","
            if commaCount == 1 && (localeUsesCommaDecimal || fractionDigits != 3) {
                normalized = cleaned.replacingOccurrences(of: ",", with: ".")
            } else {
                normalized = cleaned.replacingOccurrences(of: ",", with: "")
            }
        case (nil, _?):
            let dotCount = cleaned.filter { $0 == "." }.count
            normalized = dotCount > 1 ? cleaned.replacingOccurrences(of: ".", with: "") : cleaned
        case (nil, nil):
            normalized = cleaned
        }

        guard let value = Double(normalized), value.isFinite, value > 0 else { return 0 }
        return value
    }
}
