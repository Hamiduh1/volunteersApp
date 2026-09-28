import Foundation
import Combine

@MainActor
final class ForgotPasswordViewModel: ObservableObject {
    @Published var email = ""
    @Published var isLoading = false
    @Published var resendCooldownSeconds = 0
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    private var resendCooldownTask: Task<Void, Never>?

    deinit {
        resendCooldownTask?.cancel()
    }

    func sendResetLink() async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanEmail.isEmpty else {
            errorMessage = "Email is required."
            return
        }
        guard cleanEmail.contains("@") else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard resendCooldownSeconds == 0 else {
            statusMessage = "Please wait \(resendCooldownSeconds)s before requesting another reset email."
            return
        }

        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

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
