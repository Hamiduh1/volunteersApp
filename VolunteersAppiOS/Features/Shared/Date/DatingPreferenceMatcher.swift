import Foundation

enum DatingPreferenceMatcher {
    static func acceptsGender(_ lookingFor: DatingLookingFor, profileGender: String) -> Bool {
        let normalizedGender = profileGender.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch lookingFor {
        case .everyone:
            return true
        case .men:
            return normalizedGender == DatingGender.male.rawValue
        case .women:
            return normalizedGender == DatingGender.female.rawValue
        }
    }

    static func isDatingLoopCompatible(
        viewerGender: DatingGender,
        viewerLookingFor: DatingLookingFor,
        profileGender: String,
        profileLookingFor: String
    ) -> Bool {
        guard acceptsGender(viewerLookingFor, profileGender: profileGender) else {
            return false
        }
        let otherLookingFor = DatingLookingFor(rawValue: profileLookingFor.uppercased()) ?? .everyone
        return acceptsGender(otherLookingFor, profileGender: viewerGender.rawValue)
    }

    static func isBlindDateCompatible(
        viewerLookingFor: DatingLookingFor,
        profileGender: String
    ) -> Bool {
        acceptsGender(viewerLookingFor, profileGender: profileGender)
    }
}
