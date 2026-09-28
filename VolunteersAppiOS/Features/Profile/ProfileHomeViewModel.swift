import Foundation
import Combine

@MainActor
final class ProfileHomeViewModel: ObservableObject {
    @Published private(set) var profile = UserProfileRecord(
        uid: "",
        email: "",
        name: "",
        username: "",
        phoneNumber: "",
        country: CountryDirectory.defaultGlobalCountry,
        profileImageUrl: nil,
        role: "",
        isEmailVerified: false
    )

    @Published var name = ""
    @Published var username = ""
    @Published var phoneNumber = ""
    @Published var country = CountryDirectory.defaultGlobalCountry
    @Published var profileImageUrl: String?

    @Published var isLoading = false
    @Published var isSaving = false
    @Published var isUploadingImage = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = ProfileRepository()
    private var activeUid = ""

    func prepareForAccount(uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanUid != activeUid else { return }
        activeUid = cleanUid
        profile = UserProfileRecord(
            uid: cleanUid,
            email: "",
            name: "",
            username: "",
            phoneNumber: "",
            country: CountryDirectory.defaultGlobalCountry,
            profileImageUrl: nil,
            role: "",
            isEmailVerified: false
        )
        name = ""
        username = ""
        phoneNumber = ""
        country = CountryDirectory.defaultGlobalCountry
        profileImageUrl = nil
        statusMessage = nil
        errorMessage = nil
    }

    func refresh(uid: String) async {
        prepareForAccount(uid: uid)
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await repository.fetchProfile(uid: uid)
            profile = fetched
            name = fetched.name
            username = fetched.username
            phoneNumber = fetched.phoneNumber
            country = fetched.country.isEmpty ? CountryDirectory.defaultGlobalCountry : fetched.country
            profileImageUrl = fetched.profileImageUrl
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func save(uid: String) async {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            errorMessage = "Name is required."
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
        defer { isSaving = false }

        do {
            try await repository.saveProfile(
                uid: uid,
                name: name,
                username: username,
                phoneNumber: phoneNumber,
                country: country
            )
            statusMessage = "Profile saved."
            let fetched = try await repository.fetchProfile(uid: uid, preferServer: true)
            profile = fetched
            name = fetched.name
            username = fetched.username
            phoneNumber = fetched.phoneNumber
            country = fetched.country.isEmpty ? CountryDirectory.defaultGlobalCountry : fetched.country
            profileImageUrl = fetched.profileImageUrl
            NotificationCenter.default.post(
                name: .userProfileDidUpdate,
                object: nil,
                userInfo: ["uid": uid]
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func uploadProfileImage(uid: String, jpegData: Data) async {
        isUploadingImage = true
        errorMessage = nil
        defer { isUploadingImage = false }

        do {
            let url = try await repository.uploadProfileImage(uid: uid, jpegData: jpegData)
            profileImageUrl = url
            statusMessage = "Profile image updated."
            await refresh(uid: uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
