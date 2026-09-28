import SwiftUI

struct AccountSecurityView: View {
    let email: String
    @StateObject private var viewModel = AccountSecurityViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                securityActionsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.38)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Security Center")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        supportCard(tint: .pink) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.pink)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.pink.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Protect Your Account")
                        .font(.headline.weight(.semibold))
                    Text("Manage account recovery and keep your login credentials secure.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var securityActionsCard: some View {
        supportCard(tint: .pink) {
            HStack {
                Text("Account Email")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(email.isEmpty ? "No email on file" : email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Button {
                Task { await viewModel.sendPasswordReset(email: email) }
            } label: {
                if viewModel.isSendingReset {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                } else {
                    Label(
                        viewModel.resendCooldownSeconds > 0
                            ? "Send Password Reset Email (\(viewModel.resendCooldownSeconds)s)"
                            : "Send Password Reset Email",
                        systemImage: "envelope.badge.fill"
                    )
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.pink)
            .disabled(viewModel.isSendingReset || viewModel.resendCooldownSeconds > 0 || email.isEmpty)

            Text("You will receive a secure reset link at your account email.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Text("Account Deletion")
                .font(.subheadline.weight(.semibold))

            Text("To permanently request account removal, email support and include your account email.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let deleteAccountURL = viewModel.deleteAccountURL {
                Link(destination: deleteAccountURL) {
                    Label("Email Support For Account Deletion", systemImage: "trash.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)

                Text(viewModel.deleteAccountContact)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func supportCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
    }
}
