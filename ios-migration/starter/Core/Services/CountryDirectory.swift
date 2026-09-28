import Foundation

enum CountryDirectory {
    static let globalCountries: [String] = buildGlobalCountries()
    static let countryCurrencyMap: [String: String] = buildCountryCurrencyMap()
    static let supportedBankCountries: [String] = buildSupportedBankCountries()
    static let defaultGlobalCountry: String = {
        canonicalGlobalCountry(from: Locale.current.region?.identifier)
            ?? canonicalGlobalCountry(from: Locale.current.regionCode)
            ?? "United States"
    }()
    static let defaultSupportedBankCountry: String = {
        if let current = canonicalGlobalCountry(from: Locale.current.region?.identifier),
           supportedBankCountries.contains(current) {
            return current
        }
        if let current = canonicalGlobalCountry(from: Locale.current.regionCode),
           supportedBankCountries.contains(current) {
            return current
        }
        return supportedBankCountries.first ?? "United States"
    }()

    private static let supportedBankRegionCodes: Set<String> = [
        "AE", "AG", "AL", "AM", "AR", "AT", "AU", "BA", "BE", "BG", "BH", "BJ", "BN", "BO", "BS",
        "BW", "CA", "CH", "CI", "CL", "CO", "CR", "CY", "CZ", "DE", "DK", "DO", "EC", "EE", "EG",
        "ES", "ET", "FI", "FR", "GB", "GH", "GM", "GR", "GT", "GY", "HK", "HU", "IE", "IL", "IS",
        "IT", "JM", "JO", "JP", "KE", "KH", "KR", "KW", "LC", "LK", "LT", "LU", "LV", "MA", "MC",
        "MD", "MG", "MK", "MN", "MO", "MT", "MU", "MX", "NA", "NG", "NL", "NO", "NZ", "OM", "PA",
        "PE", "PH", "PK", "PL", "PT", "PY", "QA", "RO", "RS", "RW", "SA", "SE", "SG", "SI", "SK",
        "SN", "SV", "TH", "TN", "TR", "TT", "TW", "TZ", "UG", "US", "UY", "UZ", "VN", "ZA"
    ]

    static func localizedCountryName(forRegionCode regionCode: String?) -> String? {
        guard let trimmed = regionCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        let normalized = trimmed.uppercased()
        return Locale.current.localizedString(forRegionCode: normalized)
    }

    static func canonicalGlobalCountry(from rawCountry: String?) -> String? {
        guard let trimmed = rawCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        if globalCountries.contains(trimmed) {
            return trimmed
        }

        let lowered = trimmed.lowercased()
        if let exactCaseInsensitive = globalCountries.first(where: { $0.lowercased() == lowered }) {
            return exactCaseInsensitive
        }

        if let localized = localizedCountryName(forRegionCode: trimmed),
           globalCountries.contains(localized) {
            return localized
        }

        return nil
    }

    static func regionCode(forCountryName rawCountry: String?) -> String? {
        guard let trimmed = rawCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        let normalized = trimmed.uppercased()
        if Locale.isoRegionCodes.contains(normalized) {
            return normalized
        }

        guard let canonical = canonicalGlobalCountry(from: trimmed) else {
            return nil
        }

        let locale = Locale.current
        return Locale.isoRegionCodes.first { regionCode in
            locale.localizedString(forRegionCode: regionCode) == canonical
        }
    }

    static func currencyCode(forCountryName rawCountry: String?) -> String? {
        guard let canonical = canonicalGlobalCountry(from: rawCountry) else {
            return nil
        }
        return countryCurrencyMap[canonical]
    }

    static func isSupportedBankCountry(_ rawCountry: String?) -> Bool {
        guard let canonical = canonicalGlobalCountry(from: rawCountry) else {
            return false
        }
        return supportedBankCountries.contains(canonical)
    }

    private static func buildGlobalCountries() -> [String] {
        var results = Set<String>()
        let locale = Locale.current

        for regionCode in Locale.isoRegionCodes {
            if let localized = locale.localizedString(forRegionCode: regionCode),
               !localized.isEmpty {
                results.insert(localized)
            }
        }

        return results.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func buildCountryCurrencyMap() -> [String: String] {
        var results: [String: String] = [:]
        let displayLocale = Locale.current

        for regionCode in Locale.isoRegionCodes {
            let localeIdentifier = Locale.identifier(fromComponents: [NSLocale.Key.countryCode.rawValue: regionCode])
            let regionLocale = NSLocale(localeIdentifier: localeIdentifier)
            guard let currencyCode = regionLocale.object(forKey: .currencyCode) as? String,
                  !currencyCode.isEmpty,
                  let localized = displayLocale.localizedString(forRegionCode: regionCode),
                  !localized.isEmpty else {
                continue
            }

            results[localized] = currencyCode.uppercased()
        }

        if results["United States"] == nil {
            results["United States"] = "USD"
        }

        return results
    }

    private static func buildSupportedBankCountries() -> [String] {
        let locale = Locale.current
        let countries = supportedBankRegionCodes.compactMap { regionCode in
            locale.localizedString(forRegionCode: regionCode)
        }
        return Array(Set(countries)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
