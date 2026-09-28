import Foundation

/// Reads client-side keys from the merged app `Info.plist` (supplied via xcconfig → build settings → Info.plist).
enum ClientRuntimeConfig {
    private static func plistString(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Google Maps / Places style key (also mirrored to `GMSApiKey` for the Maps SDK when linked).
    static var mapsAPIKey: String { plistString("MAPS_API_KEY") }

    /// Google AI / Gemini client key.
    static var geminiAPIKey: String { plistString("GEMINI_API_KEY") }

    /// Public Agora App ID (RTC engine initialization).
    static var agoraAppId: String { plistString("AGORA_APP_ID") }
}
