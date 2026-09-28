import Foundation
import Combine

@MainActor
final class AccountSecurityViewModel: ObservableObject {
    @Published var isSendingReset = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    let deleteAccountURLString = "mailto:support@softsolutionstech.com?subject=Account%20Deletion%20Request"
    let deleteAccountContact = "support@softsolutionstech.com"

    var deleteAccountURL: URL? {
        URL(string: deleteAccountURLString)
    }

    func sendPasswordReset(email: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty else {
            errorMessage = "Email is required."
            return
        }

        isSendingReset = true
        errorMessage = nil
        defer { isSendingReset = false }

        do {
            try await AuthService.shared.sendPasswordReset(email: cleanEmail)
            statusMessage = "Password reset email sent to \(cleanEmail)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
