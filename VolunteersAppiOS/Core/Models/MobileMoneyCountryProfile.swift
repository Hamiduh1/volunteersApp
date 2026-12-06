import Foundation

/// Mobile-money beneficiary and payout metadata aligned with
/// `mobileMoneyCurrencyMap` in `my-firebase-functions/src/index.ts` so country names
/// match `canonicalMobileMoneyCountry` on the server.
struct MobileMoneyCountryProfile: Hashable {
    let country: String
    let dialCode: String
    let currency: String
    let networks: [String]

    private static let genericNetworkKey = "mobilemoney"
    private static let significantLeadingZeroDialDigits: Set<String> = ["225"]

    // v2 drops routes that are not in the confirmed commercial mobile-money list.
    private static let liveCorridorCountriesDefaultsKey = "mobile_money_live_corridor_countries_v2"
    private static let mobileMoneyDepositCountriesDefaultsKey = "mobile_money_deposit_countries_v1"
    private static let mobileMoneyDepositComingSoonCountriesDefaultsKey = "mobile_money_deposit_coming_soon_countries_v1"
    private static let bankPayoutCountriesDefaultsKey = "mobile_money_bank_payout_countries_v1"
    private static let swiftPayoutCountriesDefaultsKey = "mobile_money_swift_payout_countries_v1"
    /// Aligned to Afriex payout support docs. Coming-soon and bank-only corridors
    /// remain in the full metadata map for future rollout.
    private static let defaultLiveCorridorCountries = [
        "Benin",
        "Botswana",
        "Cameroon",
        "Cote d'Ivoire",
        "Ethiopia",
        "Gambia",
        "Ghana",
        "Guinea",
        "Kenya",
        "Madagascar",
        "Malawi",
        "Mozambique",
        "Republic of the Congo",
        "Rwanda",
        "Senegal",
        "Sierra Leone",
        "Tanzania",
        "Uganda",
        "Zambia"
    ]

    /// Aligned to Afriex official supported-currencies docs on 2026-07-18.
    /// This list is for Afriex mobile-money collection/deposit only, not payout.
    private static let defaultMobileMoneyDepositCountries = [
        "Benin",
        "Cameroon",
        "Cote d'Ivoire",
        "Ethiopia",
        "Kenya",
        "Tanzania",
        "Uganda"
    ]

    /// Published collection routes that are not live yet. They are shown as
    /// status only and must never be sent to the mobile-money collection API.
    private static let defaultMobileMoneyDepositComingSoonCountries = [
        "Burkina Faso",
        "Republic of the Congo",
        "Gabon",
        "Ghana",
        "Malawi",
        "Mozambique",
        "Rwanda",
        "Sierra Leone",
        "Zambia"
    ]

    /// Official Afriex bank-account payout countries currently wired in-app.
    /// USD SWIFT coverage is broader, but requires extra recipient address/invoice
    /// fields before it should be exposed as a normal bank payout route.
    private static let defaultBankPayoutCountries = [
        "Austria",
        "Belgium",
        "Bulgaria",
        "Cameroon",
        "China",
        "Croatia",
        "Cyprus",
        "Czech Republic",
        "Cote d'Ivoire",
        "Denmark",
        "Egypt",
        "Estonia",
        "Ethiopia",
        "Finland",
        "France",
        "Ghana",
        "Germany",
        "Greece",
        "Hungary",
        "India",
        "Ireland",
        "Italy",
        "Kenya",
        "Latvia",
        "Lithuania",
        "Luxembourg",
        "Malta",
        "Netherlands",
        "Nigeria",
        "Norway",
        "Pakistan",
        "Poland",
        "Portugal",
        "Romania",
        "Rwanda",
        "Senegal",
        "Slovakia",
        "Slovenia",
        "South Africa",
        "Spain",
        "Sweden",
        "Uganda",
        "Ukraine",
        "United Kingdom",
        "United States"
    ]

    /// Afriex USD SWIFT coverage reference. Keep separate from active bank
    /// payout countries because SWIFT requires extra recipient/invoice fields.
    private static let defaultSwiftPayoutCountries = [
        "Algeria",
        "Argentina",
        "Australia",
        "Austria",
        "Bangladesh",
        "Belgium",
        "Benin",
        "Botswana",
        "Brazil",
        "Bulgaria",
        "Burkina Faso",
        "Cameroon",
        "Canada",
        "Central African Republic",
        "Chile",
        "China",
        "Colombia",
        "Cote d'Ivoire",
        "Croatia",
        "Cyprus",
        "Czech Republic",
        "Democratic Republic of the Congo",
        "Denmark",
        "Egypt",
        "Estonia",
        "Ethiopia",
        "Finland",
        "France",
        "Gabon",
        "Gambia",
        "Germany",
        "Ghana",
        "Gibraltar",
        "Greece",
        "Guinea",
        "Guinea-Bissau",
        "Haiti",
        "Hong Kong SAR",
        "Hungary",
        "India",
        "Indonesia",
        "Ireland",
        "Italy",
        "Japan",
        "Kenya",
        "Kuwait",
        "Latvia",
        "Liechtenstein",
        "Lithuania",
        "Luxembourg",
        "Madagascar",
        "Malawi",
        "Malaysia",
        "Mali",
        "Malta",
        "Mexico",
        "Morocco",
        "Mozambique",
        "Namibia",
        "Netherlands",
        "New Zealand",
        "Niger",
        "Nigeria",
        "Norway",
        "Pakistan",
        "Peru",
        "Philippines",
        "Poland",
        "Portugal",
        "Qatar",
        "Republic of the Congo",
        "Romania",
        "Russia",
        "Rwanda",
        "Saudi Arabia",
        "Senegal",
        "Sierra Leone",
        "Singapore",
        "Slovakia",
        "Slovenia",
        "South Africa",
        "South Korea",
        "South Sudan",
        "Spain",
        "Sweden",
        "Switzerland",
        "Tanzania",
        "Thailand",
        "Togo",
        "Tunisia",
        "Turkey",
        "Uganda",
        "Ukraine",
        "United Arab Emirates",
        "United Kingdom",
        "United States",
        "Uruguay",
        "Vietnam",
        "Zambia",
        "Zimbabwe"
    ].sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    /// Provider-confirmed local BANK_ACCOUNT routes. Bank payout support must
    /// still come from `bankPayoutCountries`; the bank list itself is fetched
    /// from Afriex rather than bundled in the app.
    private static let defaultBankInstitutionListCountries = [
        "Egypt",
        "Ghana",
        "Kenya",
        "Nigeria",
        "South Africa"
    ].sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    // v2 prevents an installed app from retaining the former NG/GH-only list
    // while the refreshed provider configuration is loading.
    private static let bankInstitutionListCountriesDefaultsKey = "mobile_money_bank_institution_list_countries_v2"

    /// Curated defaults aligned to the provider institution labels used by the live send flow.
    static let africanDefaults: [MobileMoneyCountryProfile] = [
        .init(country: "Benin", dialCode: "+229", currency: "XOF", networks: ["MTN", "Moov"]),
        .init(country: "Botswana", dialCode: "+267", currency: "BWP", networks: ["Mascom"]),
        .init(country: "Burkina Faso", dialCode: "+226", currency: "XOF", networks: ["Orange", "Moov"]),
        .init(country: "Cameroon", dialCode: "+237", currency: "XAF", networks: ["MTN", "Orange"]),
        .init(country: "Central African Republic", dialCode: "+236", currency: "XAF", networks: ["Airtel", "Orange"]),
        .init(country: "Cote d'Ivoire", dialCode: "+225", currency: "XOF", networks: ["MTN", "Orange", "Moov", "Wave"]),
        .init(country: "Democratic Republic of the Congo", dialCode: "+243", currency: "CDF", networks: ["Free", "Halotel", "Zamtel"]),
        .init(country: "Egypt", dialCode: "+20", currency: "EGP", networks: ["Vodafone", "Airtel"]),
        .init(country: "Ethiopia", dialCode: "+251", currency: "ETB", networks: ["Telebirr", "M-Pesa"]),
        .init(country: "Gabon", dialCode: "+241", currency: "XAF", networks: ["Airtel", "Moov"]),
        .init(country: "Gambia", dialCode: "+220", currency: "GMD", networks: ["Africell"]),
        .init(country: "Ghana", dialCode: "+233", currency: "GHS", networks: ["Airtel", "MTN"]),
        .init(country: "Guinea", dialCode: "+224", currency: "GNF", networks: ["MTN", "Orange"]),
        .init(country: "Guinea-Bissau", dialCode: "+245", currency: "XOF", networks: ["MTN", "Orange"]),
        .init(country: "Kenya", dialCode: "+254", currency: "KES", networks: ["Safaricom", "Airtel"]),
        .init(country: "Madagascar", dialCode: "+261", currency: "MGA", networks: ["Orange", "Airtel", "Mvola"]),
        .init(country: "Malawi", dialCode: "+265", currency: "MWK", networks: ["TNM", "Airtel"]),
        .init(country: "Mali", dialCode: "+223", currency: "XOF", networks: ["Orange", "Malitel", "Telecel"]),
        .init(country: "Morocco", dialCode: "+212", currency: "MAD", networks: ["Orange", "Inwi"]),
        .init(country: "Mozambique", dialCode: "+258", currency: "MZN", networks: ["Vodacom"]),
        .init(country: "Niger", dialCode: "+227", currency: "XOF", networks: ["Airtel", "Moov", "Orange"]),
        .init(country: "Nigeria", dialCode: "+234", currency: "NGN", networks: ["Airtel", "MTN", "PalmPay"]),
        .init(country: "Republic of the Congo", dialCode: "+242", currency: "XAF", networks: ["Airtel", "MTN"]),
        .init(country: "Rwanda", dialCode: "+250", currency: "RWF", networks: ["MTN", "Airtel"]),
        .init(country: "Senegal", dialCode: "+221", currency: "XOF", networks: ["Orange", "Wave", "FreeMoney"]),
        .init(country: "Sierra Leone", dialCode: "+232", currency: "SLE", networks: ["Orange", "Africell"]),
        .init(country: "South Sudan", dialCode: "+211", currency: "SSP", networks: ["MTN", "M-Gurush"]),
        .init(country: "Tanzania", dialCode: "+255", currency: "TZS", networks: ["Vodacom", "Tigo", "Airtel"]),
        .init(country: "Togo", dialCode: "+228", currency: "XOF", networks: ["Togocell", "Moov"]),
        .init(country: "Uganda", dialCode: "+256", currency: "UGX", networks: ["MTN", "Airtel"]),
        .init(country: "Zambia", dialCode: "+260", currency: "ZMW", networks: ["MTN", "Airtel"])
    ]

    private static let networkAliasesByCountry: [String: [String: String]] = [
        "Kenya": [
            "mpesa": "Safaricom",
            "safaricom": "Safaricom",
            "safaricommpesa": "Safaricom",
            "airtel": "Airtel",
            "airtelmoney": "Airtel",
            "airtelmobilemoney": "Airtel"
        ],
        "Tanzania": [
            "mpesa": "Vodacom",
            "vodacom": "Vodacom",
            "airtel": "Airtel",
            "airtelmoney": "Airtel",
            "airtelmobilemoney": "Airtel",
            "tigopesa": "Tigo",
            "tigo": "Tigo",
            "halopesa": "Halotel",
            "halotel": "Halotel"
        ],
        "Ghana": [
            "vodafone": "Vodafone",
            "telecel": "Vodafone",
            "telecelcash": "Vodafone"
        ],
        "Ethiopia": [
            "mpesa": "M-Pesa",
            "safaricom": "M-Pesa",
            "safaricommpesa": "M-Pesa"
        ],
        "Senegal": [
            "free": "FreeMoney",
            "freemoney": "FreeMoney"
        ],
        "Uganda": [
            "airtelmoney": "Airtel",
            "airtelmobilemoney": "Airtel",
            "mtnmobilemoney": "MTN"
        ]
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
        "Sierra Leone": "SLE",
        "Somalia": "SOS",
        "South Africa": "ZAR",
        "South Sudan": "SSP",
        "Sudan": "SDG",
        "Tanzania": "TZS",
        "Togo": "XOF",
        "Tunisia": "TND",
        "Uganda": "UGX",
        "Zambia": "ZMW",
        "Zimbabwe": "ZWL",
        "United States": "USD",
        "Austria": "EUR",
        "Belgium": "EUR",
        "Bulgaria": "EUR",
        "Croatia": "EUR",
        "Cyprus": "EUR",
        "Czech Republic": "EUR",
        "Denmark": "EUR",
        "Estonia": "EUR",
        "Finland": "EUR",
        "France": "EUR",
        "Germany": "EUR",
        "Greece": "EUR",
        "Hungary": "EUR",
        "Ireland": "EUR",
        "Italy": "EUR",
        "Latvia": "EUR",
        "Lithuania": "EUR",
        "Luxembourg": "EUR",
        "Malta": "EUR",
        "Netherlands": "EUR",
        "Norway": "EUR",
        "Poland": "EUR",
        "Portugal": "EUR",
        "Romania": "EUR",
        "Slovakia": "EUR",
        "Slovenia": "EUR",
        "Spain": "EUR",
        "Sweden": "EUR",
        "Ukraine": "EUR",
        "United Kingdom": "GBP",
        "China": "CNY",
        "India": "INR",
        "Pakistan": "PKR"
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
        "Pakistan": "92",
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

    /// Live remittance corridor list shown to customers today.
    /// Keep the full map below so blocked corridors remain ready for future rollout.
    static var liveCorridorCountries: [String] {
        guard UserDefaults.standard.object(forKey: liveCorridorCountriesDefaultsKey) != nil else {
            return defaultLiveCorridorCountries
        }
        let stored = UserDefaults.standard.stringArray(forKey: liveCorridorCountriesDefaultsKey) ?? []
        return normalizedLiveCorridorCountries(from: stored)
    }

    static var africanCountries: [String] {
        liveCorridorCountries
    }

    static var mobileMoneyDepositCountries: [String] {
        guard UserDefaults.standard.object(forKey: mobileMoneyDepositCountriesDefaultsKey) != nil else {
            return defaultMobileMoneyDepositCountries
        }
        let stored = UserDefaults.standard.stringArray(forKey: mobileMoneyDepositCountriesDefaultsKey) ?? []
        return normalizedKnownCountries(from: stored)
    }

    static var mobileMoneyDepositComingSoonCountries: [String] {
        guard UserDefaults.standard.object(forKey: mobileMoneyDepositComingSoonCountriesDefaultsKey) != nil else {
            return defaultMobileMoneyDepositComingSoonCountries
        }
        let stored = UserDefaults.standard.stringArray(forKey: mobileMoneyDepositComingSoonCountriesDefaultsKey) ?? []
        return normalizedKnownCountries(from: stored)
    }

    static func supportsMobileMoneyDeposit(in country: String) -> Bool {
        let depositCountries = mobileMoneyDepositCountries
        let fingerprint = depositCountries.joined(separator: "|")
        if cachedDepositFingerprint != fingerprint {
            cachedDepositCountryNames = Set(depositCountries)
            cachedDepositCountryRegions = Set(
                depositCountries.compactMap { CountryDirectory.regionCode(forCountryName: $0)?.uppercased() }
            )
            cachedDepositFingerprint = fingerprint
        }
        let canonical = normalizedKnownCountries(from: [country]).first
            ?? CountryDirectory.canonicalGlobalCountry(from: country)
            ?? country
        if cachedDepositCountryNames?.contains(canonical) == true {
            return true
        }
        if cachedDepositCountryNames?.contains(where: {
            $0.caseInsensitiveCompare(canonical) == .orderedSame
        }) == true {
            return true
        }
        guard let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased() else {
            return false
        }
        return cachedDepositCountryRegions?.contains(region) == true
    }

    static func mobileMoneyDepositUnavailableMessage(for country: String) -> String {
        let canonical = normalizedKnownCountries(from: [country]).first
            ?? CountryDirectory.canonicalGlobalCountry(from: country)
            ?? country
        return "Mobile money collection is coming soon for \(canonical). Use a charge-ready card or a verified US bank (ACH) instead."
    }

    static var bankPayoutCountries: [String] {
        guard UserDefaults.standard.object(forKey: bankPayoutCountriesDefaultsKey) != nil else {
            return defaultBankPayoutCountries
        }
        let stored = UserDefaults.standard.stringArray(forKey: bankPayoutCountriesDefaultsKey) ?? []
        return normalizedBankPayoutCountries(from: stored)
    }

    static var swiftPayoutCountries: [String] {
        guard UserDefaults.standard.object(forKey: swiftPayoutCountriesDefaultsKey) != nil else {
            return defaultSwiftPayoutCountries
        }
        let stored = UserDefaults.standard.stringArray(forKey: swiftPayoutCountriesDefaultsKey) ?? []
        return normalizedBankPayoutCountries(from: stored)
    }

    static var swiftOnlyPayoutCountries: [String] {
        let fingerprint = "\(bankPayoutCountries.joined(separator: "|"))||\(swiftPayoutCountries.joined(separator: "|"))"
        if cachedSwiftOnlyFingerprint == fingerprint, let cached = cachedSwiftOnlyPayoutCountries {
            return cached
        }
        let bankCountries = Set(bankPayoutCountries)
        let value = swiftPayoutCountries
            .filter { !bankCountries.contains($0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        cachedSwiftOnlyPayoutCountries = value
        cachedSwiftOnlyFingerprint = fingerprint
        return value
    }

    /// The complete bank-recipient country set. This intentionally combines the
    /// local-bank and SWIFT lists, but must never be used by the mobile-money flow.
    static var bankRecipientCountries: [String] {
        let fingerprint = "\(bankPayoutCountries.joined(separator: "|"))||\(swiftPayoutCountries.joined(separator: "|"))"
        if cachedBankRecipientFingerprint == fingerprint, let cached = cachedBankRecipientCountries {
            return cached
        }
        let value = Array(Set(bankPayoutCountries).union(swiftPayoutCountries))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        cachedBankRecipientCountries = value
        cachedBankRecipientFingerprint = fingerprint
        return value
    }

    /// O(1) membership for bank/SWIFT recipient country checks during Send Money renders.
    static var bankRecipientCountrySet: Set<String> {
        Set(bankRecipientCountries)
    }

    static var swiftOnlyPayoutCountrySet: Set<String> {
        Set(swiftOnlyPayoutCountries)
    }

    static var bankPayoutRegionCodeSet: Set<String> {
        let countries = bankPayoutCountries
        let fingerprint = countries.joined(separator: "|")
        if cachedBankPayoutRegionFingerprint == fingerprint,
           let cached = cachedBankPayoutRegionCodes {
            return cached
        }
        let value = Set(countries.compactMap { CountryDirectory.regionCode(forCountryName: $0)?.uppercased() })
        cachedBankPayoutRegionCodes = value
        cachedBankPayoutRegionFingerprint = fingerprint
        return value
    }

    static var bankRecipientRegionCodeSet: Set<String> {
        let countries = bankRecipientCountries
        let fingerprint = countries.joined(separator: "|")
        if cachedBankRecipientRegionFingerprint == fingerprint,
           let cached = cachedBankRecipientRegionCodes {
            return cached
        }
        let value = Set(countries.compactMap { CountryDirectory.regionCode(forCountryName: $0)?.uppercased() })
        cachedBankRecipientRegionCodes = value
        cachedBankRecipientRegionFingerprint = fingerprint
        return value
    }

    static var swiftOnlyPayoutRegionCodeSet: Set<String> {
        let countries = swiftOnlyPayoutCountries
        let fingerprint = countries.joined(separator: "|")
        if cachedSwiftOnlyRegionFingerprint == fingerprint,
           let cached = cachedSwiftOnlyRegionCodes {
            return cached
        }
        let value = Set(countries.compactMap { CountryDirectory.regionCode(forCountryName: $0)?.uppercased() })
        cachedSwiftOnlyRegionCodes = value
        cachedSwiftOnlyRegionFingerprint = fingerprint
        return value
    }

    static var liveCorridorRegionCodeSet: Set<String> {
        let countries = liveCorridorCountries
        let fingerprint = countries.joined(separator: "|")
        if cachedLiveCorridorRegionFingerprint == fingerprint,
           let cached = cachedLiveCorridorRegionCodes {
            return cached
        }
        let value = Set(countries.compactMap { CountryDirectory.regionCode(forCountryName: $0)?.uppercased() })
        cachedLiveCorridorRegionCodes = value
        cachedLiveCorridorRegionFingerprint = fingerprint
        return value
    }

    /// Countries that can load optional provider bank institution lists.
    static var bankInstitutionListCountries: [String] {
        guard UserDefaults.standard.object(forKey: bankInstitutionListCountriesDefaultsKey) != nil else {
            return defaultBankInstitutionListCountries
        }
        let stored = UserDefaults.standard.stringArray(forKey: bankInstitutionListCountriesDefaultsKey) ?? []
        return normalizedKnownCountries(from: stored)
    }

    static var preferredBankInstitutionCountry: String {
        preferredBankPayoutCountry
    }

    static var preferredBankPayoutCountry: String {
        if bankPayoutCountries.contains("United States") {
            return "United States"
        }
        return bankPayoutCountries.first ?? "United States"
    }

    static var preferredSwiftPayoutCountry: String {
        if swiftOnlyPayoutCountries.contains("Canada") {
            return "Canada"
        }
        return swiftOnlyPayoutCountries.first ?? swiftPayoutCountries.first ?? "Canada"
    }

    static var preferredLiveCorridorCountry: String {
        if liveCorridorCountries.contains("Uganda") {
            return "Uganda"
        }
        return liveCorridorCountries.first ?? "Uganda"
    }

    static var preferredMobileMoneyDepositCountry: String {
        if mobileMoneyDepositCountries.contains("Uganda") {
            return "Uganda"
        }
        return mobileMoneyDepositCountries.first ?? "Uganda"
    }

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

    @discardableResult
    static func updateLiveCorridorCountries(_ countries: [String]) -> [String] {
        // Persist the server list as-is (including empty) so a disabled rail
        // cannot reopen the full static catalog in the recipient country picker.
        let normalized = normalizedLiveCorridorCountries(from: countries)
        UserDefaults.standard.set(normalized, forKey: liveCorridorCountriesDefaultsKey)
        return normalized
    }

    @discardableResult
    static func updateMobileMoneyDepositCountries(_ countries: [String]) -> [String] {
        let normalized = normalizedKnownCountries(from: countries)
        UserDefaults.standard.set(normalized, forKey: mobileMoneyDepositCountriesDefaultsKey)
        return normalized
    }

    @discardableResult
    static func updateMobileMoneyDepositComingSoonCountries(_ countries: [String]) -> [String] {
        let normalized = normalizedKnownCountries(from: countries)
        UserDefaults.standard.set(normalized, forKey: mobileMoneyDepositComingSoonCountriesDefaultsKey)
        return normalized
    }

    @discardableResult
    static func updateBankPayoutCountries(_ countries: [String]) -> [String] {
        let normalized = normalizedBankPayoutCountries(from: countries)
        UserDefaults.standard.set(normalized, forKey: bankPayoutCountriesDefaultsKey)
        return normalized
    }

    @discardableResult
    static func updateSwiftPayoutCountries(_ countries: [String]) -> [String] {
        let normalized = normalizedBankPayoutCountries(from: countries)
        UserDefaults.standard.set(normalized, forKey: swiftPayoutCountriesDefaultsKey)
        return normalized
    }

    @discardableResult
    static func updateBankInstitutionListCountries(_ countries: [String]) -> [String] {
        let normalized = normalizedKnownCountries(from: countries)
        UserDefaults.standard.set(normalized, forKey: bankInstitutionListCountriesDefaultsKey)
        return normalized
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

    static func supportedNetworkOptions(for country: String) -> [String] {
        guard let profile = profile(for: country) else { return [] }
        return profile.networks.filter { normalizedNetworkKey($0) != genericNetworkKey }
    }

    static func requiresSpecificNetworkSelection(for country: String) -> Bool {
        !supportedNetworkOptions(for: country).isEmpty
    }

    static func canonicalNetwork(_ rawNetwork: String?, for country: String?) -> String? {
        guard let raw = rawNetwork?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        let resolvedCountry = country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalized = normalizedNetworkKey(raw)

        if !resolvedCountry.isEmpty, let profile = profile(for: resolvedCountry) {
            if let directMatch = profile.networks.first(where: { normalizedNetworkKey($0) == normalized }) {
                return directMatch
            }
            if let fuzzyDirectMatch = profile.networks.first(where: {
                let key = normalizedNetworkKey($0)
                return key.count >= 4 && (key.contains(normalized) || normalized.contains(key))
            }) {
                return fuzzyDirectMatch
            }
            if let aliasMatch = networkAliasesByCountry[profile.country]?[normalized] {
                return aliasMatch
            }
            if let fuzzyAliasMatch = networkAliasesByCountry[profile.country]?.first(where: { alias, _ in
                alias.count >= 4 && (normalized.contains(alias) || alias.contains(normalized))
            })?.value {
                return fuzzyAliasMatch
            }
        }

        return raw
    }

    static func isSupportedSpecificNetwork(_ rawNetwork: String?, for country: String?) -> Bool {
        guard let country = country?.trimmingCharacters(in: .whitespacesAndNewlines), !country.isEmpty else {
            return false
        }
        let supported = supportedNetworkOptions(for: country)
        guard !supported.isEmpty,
              let canonical = canonicalNetwork(rawNetwork, for: country) else {
            return false
        }
        return supported.contains { normalizedNetworkKey($0) == normalizedNetworkKey(canonical) }
    }

    /// Longest-prefix dial ranking. Built once — sorting this on every phone
    /// inference was freezing Send Money when recipient selection re-rendered
    /// funding pickers and the corridor summary on the main thread.
    private static let rankedDialEntries: [(country: String, code: String)] = {
        dialDigitsByCountry.map { (country: $0.key, code: $0.value) }
            .sorted { lhs, rhs in
                if lhs.code.count != rhs.code.count {
                    return lhs.code.count > rhs.code.count
                }
                if lhs.code == rhs.code {
                    return lhs.country.count > rhs.country.count
                }
                return lhs.country.localizedStandardCompare(rhs.country) == .orderedAscending
            }
    }()

    private static var cachedSwiftOnlyPayoutCountries: [String]?
    private static var cachedSwiftOnlyFingerprint: String?
    private static var cachedBankRecipientCountries: [String]?
    private static var cachedBankRecipientFingerprint: String?
    private static var cachedDepositCountryNames: Set<String>?
    private static var cachedDepositCountryRegions: Set<String>?
    private static var cachedDepositFingerprint: String?
    private static var cachedBankPayoutRegionCodes: Set<String>?
    private static var cachedBankPayoutRegionFingerprint: String?
    private static var cachedBankRecipientRegionCodes: Set<String>?
    private static var cachedBankRecipientRegionFingerprint: String?
    private static var cachedSwiftOnlyRegionCodes: Set<String>?
    private static var cachedSwiftOnlyRegionFingerprint: String?
    private static var cachedLiveCorridorRegionCodes: Set<String>?
    private static var cachedLiveCorridorRegionFingerprint: String?

    /// Infer canonical country name from digits (E.164 or national number with country code prefix).
    static func inferCountry(fromPhoneDigits raw: String) -> String? {
        let digits = raw.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }

        for entry in rankedDialEntries where digits.hasPrefix(entry.code) {
            return entry.country
        }
        return nil
    }

    static func normalizedNationalPhone(_ phone: String, dialCode: String) -> String {
        var digits = phone.filter(\.isNumber)
        let dialDigits = dialCode.filter(\.isNumber)
        guard !digits.isEmpty, !dialDigits.isEmpty else { return digits }
        if significantLeadingZeroDialDigits.contains(dialDigits) {
            if digits.hasPrefix(dialDigits) {
                let nationalDigits = String(digits.dropFirst(dialDigits.count))
                if nationalDigits.count == 9, !nationalDigits.hasPrefix("0") {
                    digits = "0\(nationalDigits)"
                }
            } else if digits.count == 9, !digits.hasPrefix("0") {
                digits = "0\(digits)"
            }
            return digits
        }
        guard digits.first == "0", !digits.hasPrefix(dialDigits) else { return digits }
        let stripped = digits.drop { $0 == "0" }
        return stripped.count >= 8 && stripped.count <= 15 ? String(stripped) : digits
    }

    private static func normalizedNetworkKey(_ raw: String) -> String {
        raw
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    static func e164Phone(phone: String, dialCode: String) -> String {
        let dialDigits = dialCode.filter(\.isNumber)
        let nationalDigits = normalizedNationalPhone(phone, dialCode: dialCode)
        guard !dialDigits.isEmpty else {
            return nationalDigits.isEmpty ? "" : "+\(nationalDigits)"
        }
        if nationalDigits.hasPrefix(dialDigits) {
            return "+\(nationalDigits)"
        }
        return "+\(dialDigits)\(nationalDigits)"
    }

    private static func normalizedLiveCorridorCountries(from candidates: [String]) -> [String] {
        let approvedCountries = Set(defaultLiveCorridorCountries)
        let approved = normalizedKnownCountries(from: candidates)
            .filter { approvedCountries.contains($0) }
        return approved
    }

    private static func countries(_ countries: [String], match country: String) -> Bool {
        let canonical = normalizedKnownCountries(from: [country]).first
            ?? CountryDirectory.canonicalGlobalCountry(from: country)
            ?? country
        let region = CountryDirectory.regionCode(forCountryName: canonical)?.uppercased()
        return countries.contains { candidate in
            candidate.caseInsensitiveCompare(canonical) == .orderedSame
                || (region != nil && CountryDirectory.regionCode(forCountryName: candidate)?.uppercased() == region)
        }
    }

    private static func normalizedKnownCountries(from candidates: [String]) -> [String] {
        let canonical = candidates.compactMap { candidate -> String? in
            if walletCurrencyByCountry[candidate] != nil {
                return candidate
            }
            return walletCurrencyByCountry.keys.first {
                $0.compare(candidate, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
        return Array(Set(canonical)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func normalizedBankPayoutCountries(from candidates: [String]) -> [String] {
        let canonical = candidates.compactMap { candidate -> String? in
            if walletCurrencyByCountry[candidate] != nil {
                return candidate
            }
            if let known = walletCurrencyByCountry.keys.first(where: {
                $0.compare(candidate, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }) {
                return known
            }
            return CountryDirectory.canonicalGlobalCountry(from: candidate)
        }
        return Array(Set(canonical)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
