import Foundation
import Combine

@MainActor
final class AccountSecurityViewModel: ObservableObject {
    @Published var isSendingReset = false
    @Published var resendCooldownSeconds = 0
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    let deleteAccountURLString = "mailto:support@softsolutionstech.com?subject=Account%20Deletion%20Request"
    let deleteAccountContact = "support@softsolutionstech.com"

    var deleteAccountURL: URL? {
        URL(string: deleteAccountURLString)
    }

    private var resendCooldownTask: Task<Void, Never>?

    deinit {
        resendCooldownTask?.cancel()
    }

    func sendPasswordReset(email: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty else {
            errorMessage = "Email is required."
            return
        }
        guard resendCooldownSeconds == 0 else {
            statusMessage = "Please wait \(resendCooldownSeconds)s before requesting another reset email."
            return
        }

        isSendingReset = true
        errorMessage = nil
        defer { isSendingReset = false }

        do {
            try await AuthService.shared.sendPasswordReset(email: cleanEmail)
            startCooldown(45)
            statusMessage = "If an account exists for \(cleanEmail), a password reset link has been sent. Use only the newest email."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func startCooldown(_ seconds: Int) {
        let safeSeconds = max(0, seconds)
        resendCooldownTask?.cancel()
        resendCooldownSeconds = safeSeconds
        guard safeSeconds > 0 else { return }

        resendCooldownTask = Task { [weak self] in
            guard let self else { return }
            var remaining = safeSeconds
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                remaining -= 1
                await MainActor.run {
                    self.resendCooldownSeconds = remaining
                }
            }
        }
    }
}
