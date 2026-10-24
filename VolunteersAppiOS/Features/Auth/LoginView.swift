import SwiftUI

struct LoginView: View {
    @StateObject private var viewModel = LoginViewModel()
    @State private var phoneOtpCode = ""
    @State private var showPhoneOtp = false
    @State private var showResend = false

    var body: some View {
        ZStack {
            AuthModernBackground()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    AuthHeroCard {
                        VStack(spacing: 10) {
                            AuthBrandHeader(logoSize: 64, titleColor: .white)
                            Text("Welcome back")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Sign in once — we’ll open the right dashboard automatically.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.82))
                        }
                        .frame(maxWidth: .infinity)
                    }

                    AuthModernCard {
                        VStack(spacing: 12) {
                            AuthModernTextField(
                                title: "Email address",
                                systemImage: "envelope.fill",
                                text: $viewModel.email,
                                keyboardType: .emailAddress,
                                textContentType: .emailAddress,
                                isSecure: false,
                                submitLabel: .next
                            )

                            AuthModernTextField(
                                title: "Password",
                                systemImage: "lock.fill",
                                text: $viewModel.password,
                                keyboardType: .default,
                                textContentType: .password,
                                isSecure: true,
                                submitLabel: .go
                            )
                        }
                    }

                    if let errorMessage = viewModel.errorMessage {
                        AuthModernBanner(tone: .error, message: errorMessage)
                    }

                    if let infoMessage = viewModel.infoMessage {
                        AuthModernBanner(tone: .info, message: infoMessage)
                    }

                    AuthModernCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Need help signing in?")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                            }

                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) { showResend.toggle() }
                            } label: {
                                HStack {
                                    Text("Resend verification email")
                                    Spacer()
                                    Image(systemName: showResend ? "chevron.up" : "chevron.down")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.90))
                            }
                            .buttonStyle(.plain)

                            if showResend {
                                VStack(alignment: .leading, spacing: 10) {
                                    Button(
                                        viewModel.resendCooldownSeconds > 0
                                            ? "Resend verification email (\(viewModel.resendCooldownSeconds)s)"
                                            : (viewModel.isResendingVerification ? "Sending..." : "Resend verification email")
                                    ) {
                                        Task { await viewModel.resendVerificationEmail() }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.white.opacity(0.85))
                                    .disabled(
                                        viewModel.isLoading ||
                                            viewModel.isResendingVerification ||
                                            viewModel.resendCooldownSeconds > 0
                                    )

                                    Text("If sign-in says not verified, use email code verification or phone OTP verification.")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.70))
                                }
                            }

                            Divider().overlay(Color.white.opacity(0.16))

                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) { showPhoneOtp.toggle() }
                            } label: {
                                HStack {
                                    Text("Phone OTP verification")
                                    Spacer()
                                    Image(systemName: showPhoneOtp ? "chevron.up" : "chevron.down")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.90))
                            }
                            .buttonStyle(.plain)

                            if showPhoneOtp {
                                VStack(alignment: .leading, spacing: 10) {
                                    Button(
                                        viewModel.phoneOtpCooldownSeconds > 0
                                            ? "Send phone OTP (\(viewModel.phoneOtpCooldownSeconds)s)"
                                            : (viewModel.isRequestingPhoneOtp ? "Sending..." : "Send phone OTP")
                                    ) {
                                        Task { await viewModel.requestPhoneVerificationOtp() }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.white.opacity(0.85))
                                    .disabled(
                                        viewModel.isLoading ||
                                            viewModel.isResendingVerification ||
                                            viewModel.isRequestingPhoneOtp ||
                                            viewModel.isVerifyingPhoneOtp ||
                                            viewModel.phoneOtpCooldownSeconds > 0
                                    )

                                    if let maskedPhone = viewModel.maskedPhoneForOtp, !maskedPhone.isEmpty {
                                        Text("Latest phone used: \(maskedPhone)")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.70))
                                    }

                                    AuthModernTextField(
                                        title: "6-digit OTP code",
                                        systemImage: "number",
                                        text: Binding(
                                            get: { phoneOtpCode },
                                            set: { newValue in
                                                phoneOtpCode = String(newValue.filter(\.isNumber).prefix(6))
                                            }
                                        ),
                                        keyboardType: .numberPad,
                                        textContentType: .oneTimeCode,
                                        isSecure: false,
                                        submitLabel: .done
                                    )

                                    Button(viewModel.isVerifyingPhoneOtp ? "Verifying..." : "Verify phone OTP") {
                                        Task { await viewModel.verifyPhoneVerificationOtp(code: phoneOtpCode) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.yellow)
                                    .disabled(
                                        viewModel.isLoading ||
                                            viewModel.isResendingVerification ||
                                            viewModel.isRequestingPhoneOtp ||
                                            viewModel.isVerifyingPhoneOtp ||
                                            phoneOtpCode.count != 6
                                    )
                                }
                            }
                        }
                    }

                    HStack(spacing: 14) {
                        NavigationLink { ForgotPasswordView() } label: {
                            AuthModernTextButtonLabel(title: "Forgot password", systemImage: "key.fill")
                        }
                        .buttonStyle(.plain)

                        NavigationLink { SignUpView() } label: {
                            AuthModernTextButtonLabel(title: "Create account", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)

                    NavigationLink { EmailVerificationView() } label: {
                        AuthModernTertiaryButtonLabel(title: "Enter verification code", systemImage: "number")
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 2) {
                        Text("LVCA")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.60))
                        Text("Local Volunteers Coordination Application")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.52))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 120)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                AuthModernPrimaryButton(
                    title: viewModel.isLoading ? "Signing in..." : "Sign In",
                    isLoading: viewModel.isLoading,
                    isDisabled: viewModel.isLoading
                        || viewModel.isResendingVerification
                        || viewModel.isRequestingPhoneOtp
                        || viewModel.isVerifyingPhoneOtp
                ) {
                    Task { await viewModel.signIn() }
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
        .navigationTitle("Sign In")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Signed in on another phone", isPresented: $viewModel.showOtherPhoneConfirmation) {
            Button("Log out other phone", role: .destructive) {
                Task { await viewModel.confirmOtherPhoneSignOut() }
            }
            Button("Keep other phone signed in", role: .cancel) {
                viewModel.keepOtherPhoneSignedIn()
            }
        } message: {
            Text("For your privacy, this account can be active on one phone at a time. Do you want to sign out the other phone and continue here?")
        }
    }
}
