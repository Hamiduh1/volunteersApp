import Foundation

enum CountryDirectory {
    static let globalCountries: [String] = buildGlobalCountries()
    private static let globalCountrySet: Set<String> = Set(globalCountries)
    private static let globalCountryByLowercased: [String: String] = {
        var map: [String: String] = [:]
        map.reserveCapacity(globalCountries.count)
        for country in globalCountries {
            map[country.lowercased()] = country
        }
        return map
    }()
    static let countryCurrencyMap: [String: String] = buildCountryCurrencyMap()
    private static let uniqueCountryByCurrencyCode: [String: String] = buildUniqueCountryByCurrencyCode()
    static let supportedBankCountries: [String] = buildSupportedBankCountries()
    static let stripeSupportedPayoutCountries: [String] = buildStripeSupportedPayoutCountries()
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

    /// General bank destination picker for provider-based payouts. This is intentionally broader than Stripe payout
    /// markets because provider-hosted rails like Afriex can still use bank destinations where Stripe Connect is unavailable.
    private static let providerBankDestinationRegionCodes: Set<String> = Set(Locale.isoRegionCodes)

    /// Stripe Connect country availability crosschecked against Stripe's current docs on May 31, 2026.
    /// Source: https://docs.stripe.com/connect/how-connect-works
    private static let stripeSupportedPayoutRegionCodes: Set<String> = [
        "AE", "AG", "AL", "AM", "AR", "AT", "AU", "BA", "BE", "BG", "BH", "BJ", "BN", "BO", "BS",
        "BW", "CA", "CH", "CI", "CL", "CO", "CR", "CY", "CZ", "DE", "DK", "DO", "EC", "EE", "EG",
        "ES", "ET", "FI", "FR", "GB", "GH", "GM", "GR", "GT", "GY", "HK", "HU", "IE", "IL", "IS",
        "IT", "JM", "JO", "JP", "KE", "KH", "KR", "KW", "LC", "LK", "LT", "LU", "LV", "MA", "MC",
        "MD", "MG", "MK", "MN", "MO", "MT", "MU", "MX", "NA", "NG", "NL", "NO", "NZ", "OM", "PA",
        "PE", "PH", "PK", "PL", "PT", "PY", "QA", "RO", "RS", "RW", "SA", "SE", "SG", "SI", "SK",
        "SN", "SV", "TH", "TN", "TR", "TT", "TW", "TZ", "US", "UY", "UZ", "VN", "ZA"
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

        if globalCountrySet.contains(trimmed) {
            return trimmed
        }

        if let exactCaseInsensitive = globalCountryByLowercased[trimmed.lowercased()] {
            return exactCaseInsensitive
        }

        let uppercased = trimmed.uppercased()
        if let currencyMappedCountry = uniqueCountryByCurrencyCode[uppercased] {
            return currencyMappedCountry
        }

        if let localized = localizedCountryName(forRegionCode: trimmed),
           globalCountrySet.contains(localized) {
            return localized
        }

        return nil
    }

    private static let isoRegionCodeSet: Set<String> = Set(Locale.isoRegionCodes)

    /// Current-locale display name → ISO2. Built once — never scan
    /// `Locale.isoRegionCodes` per Send Money / flag render.
    private static let currentLocaleRegionCodeByName: [String: String] = {
        let locale = Locale.current
        var map: [String: String] = [:]
        map.reserveCapacity(Locale.isoRegionCodes.count)
        for regionCode in Locale.isoRegionCodes {
            if let name = locale.localizedString(forRegionCode: regionCode) {
                map[normalizedCountryKey(name)] = regionCode
                map[name] = regionCode
            }
        }
        return map
    }()

    static func regionCode(forCountryName rawCountry: String?) -> String? {
        guard let trimmed = rawCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        let normalized = trimmed.uppercased()
        if isoRegionCodeSet.contains(normalized) {
            return normalized
        }

        let key = normalizedCountryKey(trimmed)
        if let english = englishRegionCodeByName[key] {
            return english
        }
        if let current = currentLocaleRegionCodeByName[key]
            ?? currentLocaleRegionCodeByName[trimmed] {
            return current
        }

        if let canonical = canonicalGlobalCountry(from: trimmed) {
            let canonicalKey = normalizedCountryKey(canonical)
            if let english = englishRegionCodeByName[canonicalKey] {
                return english
            }
            if let current = currentLocaleRegionCodeByName[canonicalKey]
                ?? currentLocaleRegionCodeByName[canonical] {
                return current
            }
        }

        return nil
    }

    private static let englishRegionCodeByName: [String: String] = {
        let english = Locale(identifier: "en_US")
        var map: [String: String] = [:]
        map.reserveCapacity(Locale.isoRegionCodes.count + 40)
        for regionCode in Locale.isoRegionCodes {
            if let name = english.localizedString(forRegionCode: regionCode) {
                map[normalizedCountryKey(name)] = regionCode
            }
        }
        let aliases: [String: String] = [
            "cote d'ivoire": "CI", "ivory coast": "CI",
            "congo": "CG", "republic of the congo": "CG", "republic of congo": "CG", "congo brazzaville": "CG",
            "democratic republic of the congo": "CD", "democratic republic of congo": "CD",
            "dr congo": "CD", "drc": "CD", "congo kinshasa": "CD", "congo (drc)": "CD",
            "hong kong": "HK", "hong kong sar": "HK", "macau": "MO", "macao": "MO",
            "uae": "AE", "united arab emirates": "AE",
            "turkey": "TR", "turkiye": "TR",
            "czech republic": "CZ", "czechia": "CZ",
            "uk": "GB", "united kingdom": "GB", "great britain": "GB",
            "usa": "US", "united states of america": "US",
            "south korea": "KR", "russia": "RU", "vietnam": "VN", "laos": "LA",
            "eswatini": "SZ", "swaziland": "SZ", "cabo verde": "CV", "cape verde": "CV",
            "the gambia": "GM", "the bahamas": "BS", "north macedonia": "MK",
            "myanmar": "MM", "burma": "MM", "palestine": "PS",
            "sao tome and principe": "ST", "bosnia and herzegovina": "BA"
        ]
        for (alias, regionCode) in aliases {
            map[alias] = regionCode
        }
        return map
    }()

    private static func normalizedCountryKey(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "&", with: "and")
            .replacingOccurrences(of: " - ", with: " ")
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Flag emoji for a country name or ISO2 region (e.g. "Uganda" / "UG" → 🇺🇬).
    static func flagEmoji(forCountryName rawCountry: String?) -> String {
        guard let regionCode = regionCode(forCountryName: rawCountry),
              regionCode.count == 2 else {
            return "🌐"
        }
        let base: UInt32 = 127397
        var scalars = String.UnicodeScalarView()
        for scalar in regionCode.uppercased().unicodeScalars {
            guard let mapped = UnicodeScalar(base + scalar.value) else { continue }
            scalars.append(mapped)
        }
        let flag = String(scalars)
        return flag.isEmpty ? "🌐" : flag
    }

    static func countryDisplayLabel(forCountryName rawCountry: String?) -> String? {
        guard let trimmed = rawCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return canonicalGlobalCountry(from: trimmed) ?? trimmed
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

    static func isStripeSupportedPayoutCountry(_ rawCountry: String?) -> Bool {
        guard let canonical = canonicalGlobalCountry(from: rawCountry) else {
            return false
        }
        return stripeSupportedPayoutCountries.contains(canonical)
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

    private static func buildUniqueCountryByCurrencyCode() -> [String: String] {
        var grouped: [String: [String]] = [:]
        for (country, currency) in countryCurrencyMap where !currency.isEmpty {
            grouped[currency.uppercased(), default: []].append(country)
        }

        var unique: [String: String] = [:]
        for (currency, countries) in grouped where countries.count == 1 {
            unique[currency] = countries[0]
        }
        return unique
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
        let countries = providerBankDestinationRegionCodes.compactMap { regionCode in
            locale.localizedString(forRegionCode: regionCode)
        }
        return Array(Set(countries)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func buildStripeSupportedPayoutCountries() -> [String] {
        let locale = Locale.current
        let countries = stripeSupportedPayoutRegionCodes.compactMap { regionCode in
            locale.localizedString(forRegionCode: regionCode)
        }
        return Array(Set(countries)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
