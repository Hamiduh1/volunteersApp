import Foundation
import Combine

@MainActor
final class SignUpViewModel: ObservableObject {
    @Published var name = ""
    @Published var email = ""
    @Published var selectedRole = "volunteer"
    @Published var country = CountryDirectory.defaultGlobalCountry
    @Published var phoneNumber = ""
    @Published var companyName = ""
    @Published var birthDate = Calendar.current.date(byAdding: .year, value: -18, to: Date()) ?? Date()
    @Published var password = ""
    @Published var confirmPassword = ""

    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    let roleOptions: [LoginRoleOption] = [
        LoginRoleOption(id: "volunteer", label: "Volunteer", value: "volunteer"),
        LoginRoleOption(id: "organizer", label: "Organizer", value: "organizer"),
        LoginRoleOption(id: "employer", label: "Employer", value: "employer")
    ]

    let countryOptions: [String] = CountryDirectory.globalCountries

    var requiresCompanyName: Bool {
        selectedRole == "organizer" || selectedRole == "employer"
    }

    var requiresAgeVerification: Bool {
        selectedRole == "volunteer"
    }

    func signUp() async {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanPhone = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCompany = companyName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanName.isEmpty else {
            errorMessage = "Full name is required."
            return
        }
        guard !cleanEmail.isEmpty else {
            errorMessage = "Email is required."
            return
        }
        guard cleanEmail.contains("@") else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard !cleanPhone.isEmpty else {
            errorMessage = "Phone number is required."
            return
        }
        guard let normalizedPhone = AuthPhoneNumber.normalizeForStorage(cleanPhone) else {
            errorMessage = AuthPhoneNumber.validationMessage()
            return
        }
        guard let canonicalCountry = CountryDirectory.canonicalGlobalCountry(from: country) else {
            errorMessage = "Select a valid country."
            return
        }
        guard password.count >= 6 else {
            errorMessage = "Password must be at least 6 characters."
            return
        }
        guard password == confirmPassword else {
            errorMessage = "Passwords do not match."
            return
        }
        guard roleOptions.contains(where: { $0.value == selectedRole }) else {
            errorMessage = "Unsupported account type selected."
            return
        }
        if requiresCompanyName && cleanCompany.isEmpty {
            errorMessage = selectedRole == "organizer"
                ? "Organization name is required."
                : "Company name is required."
            return
        }
        if requiresAgeVerification {
            let cutoffDate = Calendar.current.date(byAdding: .year, value: -18, to: Date()) ?? Date()
            if birthDate > cutoffDate {
                errorMessage = "You must be 18 years or older to register as a volunteer."
                return
            }
        }

        let role = AppUserRole(rawRole: selectedRole)
        guard role != .unknown else {
            errorMessage = "Invalid account role."
            return
        }

        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            let username = cleanName
                .lowercased()
                .replacingOccurrences(of: " ", with: "_")
            let signUpResult = try await AuthService.shared.signUp(
                email: cleanEmail,
                password: password,
                name: cleanName,
                username: username,
                phoneNumber: normalizedPhone,
                country: canonicalCountry,
                companyName: requiresCompanyName ? cleanCompany : nil,
                birthDate: requiresAgeVerification ? birthDate : nil,
                role: role
            )

            email = cleanEmail
            country = canonicalCountry
            phoneNumber = normalizedPhone
            if signUpResult.verificationEmailSent {
                statusMessage = signUpResult.verificationStatusMessage
                    ?? "Account created. Check your email for the 6-digit verification code."
            } else {
                statusMessage = "Account created, but we couldn't send the verification email yet."
                errorMessage = signUpResult.verificationStatusMessage
                    ?? "Tap Enter verification code, then resend the email from that screen."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
