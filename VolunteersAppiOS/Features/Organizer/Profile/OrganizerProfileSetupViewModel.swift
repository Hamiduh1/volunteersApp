import Foundation
import Combine

@MainActor
final class OrganizerProfileSetupViewModel: ObservableObject {
    @Published var name = ""
    @Published var email = ""
    @Published var organizationName = ""
    @Published var bio = ""
    @Published var location = ""
    @Published var phoneNumber = ""
    @Published var country = CountryDirectory.defaultGlobalCountry
    @Published var isPhoneVerified = false
    @Published var profileImageUrl: String?
    @Published var isLoading = false
    @Published var isSaving = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = OrganizerRepository()
    private let profileRepository = ProfileRepository()
    private var savedPhoneNumber = ""

    func refresh(uid: String) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            let profile = try await repository.fetchOrganizerProfileSetup(uid: uid)
            name = profile.name
            email = profile.email
            organizationName = profile.organizationName
            bio = profile.bio
            location = profile.location
            phoneNumber = profile.phoneNumber
            savedPhoneNumber = profile.phoneNumber
            country = profile.country.isEmpty ? CountryDirectory.defaultGlobalCountry : profile.country
            isPhoneVerified = profile.isPhoneVerified
            profileImageUrl = profile.profileImageUrl
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func save(uid: String) async {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOrg = organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            errorMessage = "Name is required."
            return
        }
        guard !cleanOrg.isEmpty else {
            errorMessage = "Organization name is required."
            return
        }

        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPhone.isEmpty, AuthPhoneNumber.normalizeForStorage(cleanPhone) == nil {
            errorMessage = AuthPhoneNumber.validationMessage()
            return
        }

        let cleanCountry = country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CountryDirectory.canonicalGlobalCountry(from: cleanCountry) != nil else {
            errorMessage = "Select a supported country."
            return
        }

        isSaving = true
        errorMessage = nil
        statusMessage = nil
        defer { isSaving = false }

        do {
            try await repository.saveOrganizerProfileSetup(
                uid: uid,
                name: cleanName,
                organizationName: cleanOrg,
                bio: bio,
                location: location
            )
            try await profileRepository.saveProfile(
                uid: uid,
                name: cleanName,
                username: cleanName,
                phoneNumber: phoneNumber,
                country: country
            )
            savedPhoneNumber = phoneNumber
            statusMessage = phoneChangedAfterVerification()
                ? "Organizer profile saved. Verify your new phone number from the login screen if SMS verification is required."
                : "Organizer profile saved."
            NotificationCenter.default.post(
                name: .userProfileDidUpdate,
                object: nil,
                userInfo: ["uid": uid]
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func phoneChangedAfterVerification() -> Bool {
        guard isPhoneVerified else { return false }
        let before = AuthPhoneNumber.normalizeForStorage(savedPhoneNumber) ?? savedPhoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = AuthPhoneNumber.normalizeForStorage(phoneNumber) ?? phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        return !before.isEmpty && before != after
    }
}

