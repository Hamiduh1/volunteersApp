import SwiftUI

struct ForgotPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ForgotPasswordViewModel()

    var body: some View {
        ZStack {
            AuthModernBackground()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    AuthHeroCard {
                        VStack(spacing: 10) {
                            AuthBrandHeader(logoSize: 56, titleColor: .white)
                            Text("Recover your account")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("We’ll email you a secure reset link.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.82))
                        }
                        .frame(maxWidth: .infinity)
                    }

                    AuthModernCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Reset link email")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Password reset works for Volunteer, Organizer, Employer, and staff accounts.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.76))

                            AuthModernTextField(
                                title: "Email address",
                                systemImage: "envelope.fill",
                                text: $viewModel.email,
                                keyboardType: .emailAddress,
                                textContentType: .emailAddress,
                                isSecure: false,
                                submitLabel: .send
                            )
                        }
                    }

                    if let errorMessage = viewModel.errorMessage {
                        AuthModernBanner(tone: .error, message: errorMessage)
                    }

                    if let statusMessage = viewModel.statusMessage {
                        AuthModernBanner(tone: .success, message: statusMessage)
                    }

                    Text("Password recovery uses the reset link sent to your email. It does not use the account verification code screen.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.64))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 14) {
                        Button {
                            dismiss()
                        } label: {
                            AuthModernTextButtonLabel(title: "Back to login", systemImage: "chevron.left")
                        }
                        .buttonStyle(.plain)

                        NavigationLink { SignUpView() } label: {
                            AuthModernTextButtonLabel(title: "Create account", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 120)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                AuthModernPrimaryButton(
                    title: viewModel.isLoading
                        ? "Sending..."
                        : (viewModel.resendCooldownSeconds > 0
                            ? "Send Reset Link (\(viewModel.resendCooldownSeconds)s)"
                            : "Send Reset Link"),
                    isLoading: viewModel.isLoading,
                    isDisabled: viewModel.isLoading || viewModel.resendCooldownSeconds > 0
                ) {
                    Task { await viewModel.sendResetLink() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.72)
            )
        }
        .navigationTitle("Forgot Password")
        .navigationBarTitleDisplayMode(.inline)
    }
}
