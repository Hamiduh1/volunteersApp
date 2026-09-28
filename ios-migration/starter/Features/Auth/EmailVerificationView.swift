import SwiftUI

struct EmailVerificationView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: SessionManager
    @StateObject private var viewModel = EmailVerificationViewModel()
    @State private var phoneOtpCode = ""
    @State private var showResend = false
    @State private var showPhoneOtp = false
    private let prefilledEmail: String

    init(prefilledEmail: String = "") {
        self.prefilledEmail = prefilledEmail
    }

    var body: some View {
        let isBusy = viewModel.isLoading || viewModel.isResending || viewModel.isRequestingPhoneOtp || viewModel.isVerifyingPhoneOtp

        ZStack {
            AuthModernBackground()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    AuthHeroCard {
                        VStack(spacing: 10) {
                            AuthBrandHeader(logoSize: 56, titleColor: .white)
                            Text("Verify your account")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Enter the latest 6-digit email code, or verify by phone OTP.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.82))
                        }
                        .frame(maxWidth: .infinity)
                    }

                    AuthModernCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Why verification?")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Once confirmed, the app restores your saved role automatically and routes you to the correct dashboard.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.78))
                        }
                    }

                    if let errorMessage = viewModel.errorMessage {
                        AuthModernBanner(tone: .error, message: errorMessage)
                    }

                    if let infoMessage = viewModel.infoMessage {
                        AuthModernBanner(tone: .info, message: infoMessage)
                    }

                    if viewModel.verificationSuccess {
                        AuthModernBanner(
                            tone: .success,
                            message: AuthService.shared.currentUser == nil
                                ? "Verification completed. Please sign in."
                                : "Verification completed. Opening your dashboard..."
                        )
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
                                title: "6-digit verification code",
                                systemImage: "number",
                                text: $viewModel.code,
                                keyboardType: .numberPad,
                                textContentType: .oneTimeCode,
                                isSecure: false,
                                submitLabel: .done
                            )

                            Text("Open the latest verification email and enter the 6-digit code.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.68))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    AuthModernCard {
                        VStack(alignment: .leading, spacing: 10) {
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
                                Button(
                                    viewModel.resendCooldownSeconds > 0
                                        ? "Resend email (\(viewModel.resendCooldownSeconds)s)"
                                        : (viewModel.isResending ? "Sending..." : "Resend verification email")
                                ) {
                                    Task { await viewModel.resendVerificationEmail() }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.yellow)
                                .disabled(isBusy || viewModel.resendCooldownSeconds > 0)
                            }

                            Divider().overlay(Color.white.opacity(0.16))

                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) { showPhoneOtp.toggle() }
                            } label: {
                                HStack {
                                    Text("Verify by phone OTP")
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
                                        Task { await viewModel.requestPhoneOtp() }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.white.opacity(0.90))
                                    .disabled(isBusy || viewModel.phoneOtpCooldownSeconds > 0)

                                    if let maskedPhone = viewModel.maskedPhoneForOtp, !maskedPhone.isEmpty {
                                        Text("SMS code will be sent to \(maskedPhone)")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.70))
                                    }

                                    AuthModernTextField(
                                        title: "6-digit SMS code",
                                        systemImage: "message.fill",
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
                                        Task {
                                            await viewModel.verifyPhoneOtp(code: phoneOtpCode)
                                            if viewModel.verificationSuccess, AuthService.shared.currentUser != nil {
                                                await session.refreshCurrentUserState()
                                            }
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.yellow)
                                    .disabled(isBusy || phoneOtpCode.count != 6)
                                }
                            }
                        }
                    }

                    if AuthService.shared.currentUser != nil {
                        Button(role: .destructive) {
                            Task { try? AuthService.shared.signOut() }
                        } label: {
                            AuthModernTertiaryButtonLabel(title: "Sign out and use another account", systemImage: "rectangle.portrait.and.arrow.right", compact: false)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                    }

                    if viewModel.verificationSuccess, AuthService.shared.currentUser == nil {
                        Button {
                            dismiss()
                        } label: {
                            AuthModernTextButtonLabel(title: "Back to sign in", systemImage: "chevron.left")
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 120)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                AuthModernPrimaryButton(
                    title: viewModel.isLoading ? "Verifying..." : "Verify Code",
                    isLoading: viewModel.isLoading,
                    isDisabled: isBusy
                ) {
                    Task {
                        await viewModel.verifyCode()
                        if viewModel.verificationSuccess, AuthService.shared.currentUser != nil {
                            await session.refreshCurrentUserState()
                        }
                    }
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
        .navigationTitle("Verify")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.refreshSessionState(prefilledEmail: prefilledEmail)
        }
    }
}
