import Foundation

/// Mobile-money beneficiary and payout metadata aligned with
/// `mobileMoneyCurrencyMap` in `my-firebase-functions/src/index.ts` so country names
/// match `canonicalMobileMoneyCountry` on the server.
struct MobileMoneyCountryProfile: Hashable {
    let country: String
    let dialCode: String
    let currency: String
    let networks: [String]

    /// Curated defaults (networks / UX) for high-traffic corridors.
    static let africanDefaults: [MobileMoneyCountryProfile] = [
        .init(country: "Ghana", dialCode: "+233", currency: "GHS", networks: ["MTN", "AirtelTigo", "Telecel"]),
        .init(country: "Uganda", dialCode: "+256", currency: "UGX", networks: ["MTN", "Airtel"]),
        .init(country: "Kenya", dialCode: "+254", currency: "KES", networks: ["M-Pesa", "Airtel Money"]),
        .init(country: "Rwanda", dialCode: "+250", currency: "RWF", networks: ["MTN", "Airtel"]),
        .init(country: "Tanzania", dialCode: "+255", currency: "TZS", networks: ["M-Pesa", "Airtel Money", "Tigo Pesa", "HaloPesa"]),
        .init(country: "Nigeria", dialCode: "+234", currency: "NGN", networks: ["MTN", "Airtel", "Glo", "9mobile"]),
        .init(country: "Cameroon", dialCode: "+237", currency: "XAF", networks: ["MTN", "Orange"]),
        .init(country: "Cote d'Ivoire", dialCode: "+225", currency: "XOF", networks: ["MTN", "Orange", "Moov"]),
        .init(country: "Senegal", dialCode: "+221", currency: "XOF", networks: ["Orange", "Free", "Expresso"]),
        .init(country: "South Africa", dialCode: "+27", currency: "ZAR", networks: ["Vodacom", "MTN", "Airtel"])
    ]

    /// Keys and ISO 4217 codes must stay in sync with Cloud Functions `mobileMoneyCurrencyMap`.
    private static let walletCurrencyByCountry: [String: String] = [
        "Algeria": "DZD",
        "Angola": "AOA",
        "Benin": "XOF",
        "Botswana": "BWP",
        "Burkina Faso": "XOF",
        "Burundi": "BIF",
        "Cabo Verde": "CVE",
        "Cameroon": "XAF",
        "Central African Republic": "XAF",
        "Chad": "XAF",
        "Comoros": "KMF",
        "Cote d'Ivoire": "XOF",
        "Democratic Republic of the Congo": "CDF",
        "Djibouti": "DJF",
        "Egypt": "EGP",
        "Equatorial Guinea": "XAF",
        "Eritrea": "ERN",
        "Eswatini": "SZL",
        "Ethiopia": "ETB",
        "Gabon": "XAF",
        "Gambia": "GMD",
        "Ghana": "GHS",
        "Guinea": "GNF",
        "Guinea-Bissau": "XOF",
        "Kenya": "KES",
        "Lesotho": "LSL",
        "Liberia": "LRD",
        "Libya": "LYD",
        "Madagascar": "MGA",
        "Malawi": "MWK",
        "Mali": "XOF",
        "Mauritania": "MRU",
        "Mauritius": "MUR",
        "Morocco": "MAD",
        "Mozambique": "MZN",
        "Namibia": "NAD",
        "Niger": "XOF",
        "Nigeria": "NGN",
        "Republic of the Congo": "XAF",
        "Rwanda": "RWF",
        "Sao Tome and Principe": "STN",
        "Senegal": "XOF",
        "Seychelles": "SCR",
        "Sierra Leone": "SLL",
        "Somalia": "SOS",
        "South Africa": "ZAR",
        "South Sudan": "SSP",
        "Sudan": "SDG",
        "Tanzania": "TZS",
        "Togo": "XOF",
        "Tunisia": "TND",
        "Uganda": "UGX",
        "Zambia": "ZMW",
        "Zimbabwe": "ZWL"
    ]

    /// E.164 country calling codes (digits only, no "+") for supported countries.
    private static let dialDigitsByCountry: [String: String] = [
        "Algeria": "213",
        "Angola": "244",
        "Benin": "229",
        "Botswana": "267",
        "Burkina Faso": "226",
        "Burundi": "257",
        "Cabo Verde": "238",
        "Cameroon": "237",
        "Central African Republic": "236",
        "Chad": "235",
        "Comoros": "269",
        "Cote d'Ivoire": "225",
        "Democratic Republic of the Congo": "243",
        "Djibouti": "253",
        "Egypt": "20",
        "Equatorial Guinea": "240",
        "Eritrea": "291",
        "Eswatini": "268",
        "Ethiopia": "251",
        "Gabon": "241",
        "Gambia": "220",
        "Ghana": "233",
        "Guinea": "224",
        "Guinea-Bissau": "245",
        "Kenya": "254",
        "Lesotho": "266",
        "Liberia": "231",
        "Libya": "218",
        "Madagascar": "261",
        "Malawi": "265",
        "Mali": "223",
        "Mauritania": "222",
        "Mauritius": "230",
        "Morocco": "212",
        "Mozambique": "258",
        "Namibia": "264",
        "Niger": "227",
        "Nigeria": "234",
        "Republic of the Congo": "242",
        "Rwanda": "250",
        "Sao Tome and Principe": "239",
        "Senegal": "221",
        "Seychelles": "248",
        "Sierra Leone": "232",
        "Somalia": "252",
        "South Africa": "27",
        "South Sudan": "211",
        "Sudan": "249",
        "Tanzania": "255",
        "Togo": "228",
        "Tunisia": "216",
        "Uganda": "256",
        "Zambia": "260",
        "Zimbabwe": "263"
    ]

    /// Sorted list for pickers (register beneficiary, add mobile money, etc.).
    static let supportedBeneficiaryCountries: [String] = walletCurrencyByCountry.keys.sorted {
        $0.localizedStandardCompare($1) == .orderedAscending
    }

    static let africanCountries: [String] = supportedBeneficiaryCountries

    /// Full African country list for UI dropdowns (includes unsupported corridors).
    /// This helps users find the right country even when payouts are not yet enabled.
    static let allAfricanCountries: [String] = [
        "Algeria",
        "Angola",
        "Benin",
        "Botswana",
        "Burkina Faso",
        "Burundi",
        "Cabo Verde",
        "Cameroon",
        "Central African Republic",
        "Chad",
        "Comoros",
        "Cote d'Ivoire",
        "Democratic Republic of the Congo",
        "Djibouti",
        "Egypt",
        "Equatorial Guinea",
        "Eritrea",
        "Eswatini",
        "Ethiopia",
        "Gabon",
        "Gambia",
        "Ghana",
        "Guinea",
        "Guinea-Bissau",
        "Kenya",
        "Lesotho",
        "Liberia",
        "Libya",
        "Madagascar",
        "Malawi",
        "Mali",
        "Mauritania",
        "Mauritius",
        "Morocco",
        "Mozambique",
        "Namibia",
        "Niger",
        "Nigeria",
        "Republic of the Congo",
        "Rwanda",
        "Sao Tome and Principe",
        "Senegal",
        "Seychelles",
        "Sierra Leone",
        "Somalia",
        "South Africa",
        "South Sudan",
        "Sudan",
        "Tanzania",
        "Togo",
        "Tunisia",
        "Uganda",
        "Zambia",
        "Zimbabwe"
    ].sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    /// Fills missing `country -> ISO 4217` entries for server-aligned beneficiary country names.
    /// `CountryDirectory` uses `Locale` display names, which may not match picker strings (e.g. apostrophe variants).
    static func mergeSupportedCurrencies(into map: inout [String: String]) {
        for (country, currency) in walletCurrencyByCountry where !currency.isEmpty {
            if map[country] == nil {
                map[country] = currency
            }
        }
    }

    static func profile(for country: String) -> MobileMoneyCountryProfile? {
        if let curated = africanDefaults.first(where: { $0.country == country }) {
            return curated
        }
        guard let currency = walletCurrencyByCountry[country] else { return nil }
        guard let digits = dialDigitsByCountry[country], !digits.isEmpty else { return nil }
        let dial = "+\(digits)"
        return MobileMoneyCountryProfile(
            country: country,
            dialCode: dial,
            currency: currency,
            networks: ["Mobile Money"]
        )
    }

    /// Infer canonical country name from digits (E.164 or national number with country code prefix).
    static func inferCountry(fromPhoneDigits raw: String) -> String? {
        let digits = raw.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }

        let ranked = dialDigitsByCountry.map { (country: $0.key, code: $0.value) }
            .sorted { lhs, rhs in
                if lhs.code.count != rhs.code.count {
                    return lhs.code.count > rhs.code.count
                }
                if lhs.code == rhs.code {
                    return lhs.country.count > rhs.country.count
                }
                return lhs.country.localizedStandardCompare(rhs.country) == .orderedAscending
            }

        for entry in ranked where digits.hasPrefix(entry.code) {
            return entry.country
        }
        return nil
    }
}
