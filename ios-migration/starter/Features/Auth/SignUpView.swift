import SwiftUI

struct SignUpView: View {
    @StateObject private var viewModel = SignUpViewModel()

    private var roleBinding: Binding<String> {
        Binding(
            get: { viewModel.selectedRole },
            set: { viewModel.selectedRole = $0 }
        )
    }

    var body: some View {
        ZStack {
            AuthModernBackground()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    AuthHeroCard {
                        VStack(spacing: 10) {
                            AuthBrandHeader(logoSize: 60, titleColor: .white)
                            Text("Create your account")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Fast signup — then we’ll route you automatically after sign-in.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.82))
                        }
                        .frame(maxWidth: .infinity)
                    }

                    AuthModernCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Account type")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)

                            Picker("Account type", selection: roleBinding) {
                                ForEach(viewModel.roleOptions) { option in
                                    Text(option.label).tag(option.value)
                                }
                            }
                            .pickerStyle(.segmented)

                            Text("Public registration supports Volunteer, Organizer, and Employer accounts. Staff roles are assigned internally.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.70))
                        }
                    }

                    AuthModernCard {
                        VStack(spacing: 12) {
                            AuthModernTextField(
                                title: "Full name",
                                systemImage: "person.fill",
                                text: $viewModel.name,
                                keyboardType: .default,
                                textContentType: .name,
                                isSecure: false,
                                submitLabel: .next
                            )

                            AuthModernTextField(
                                title: "Email address",
                                systemImage: "envelope.fill",
                                text: $viewModel.email,
                                keyboardType: .emailAddress,
                                textContentType: .emailAddress,
                                isSecure: false,
                                submitLabel: .next
                            )

                            CountrySelectionField(
                                title: "Country",
                                selection: $viewModel.country,
                                options: viewModel.countryOptions,
                                searchPrompt: "Search all countries"
                            )

                            AuthModernTextField(
                                title: "Phone number (+ country code)",
                                systemImage: "phone.fill",
                                text: $viewModel.phoneNumber,
                                keyboardType: .phonePad,
                                textContentType: .telephoneNumber,
                                isSecure: false,
                                submitLabel: .next
                            )

                            if viewModel.requiresCompanyName {
                                AuthModernTextField(
                                    title: viewModel.selectedRole == "organizer" ? "Organization name" : "Company name",
                                    systemImage: "building.2.fill",
                                    text: $viewModel.companyName,
                                    keyboardType: .default,
                                    textContentType: .organizationName,
                                    isSecure: false,
                                    submitLabel: .next
                                )
                            }

                            if viewModel.requiresAgeVerification {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Date of birth (18+)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.90))

                                    DatePicker(
                                        "",
                                        selection: $viewModel.birthDate,
                                        in: ...Date(),
                                        displayedComponents: .date
                                    )
                                    .datePickerStyle(.compact)
                                    .labelsHidden()
                                    .tint(.yellow)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: AuthModernStyle.fieldCornerRadius, style: .continuous)
                                        .fill(Color.black.opacity(0.25))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: AuthModernStyle.fieldCornerRadius, style: .continuous)
                                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                                )
                            }

                            AuthModernTextField(
                                title: "Password",
                                systemImage: "lock.fill",
                                text: $viewModel.password,
                                keyboardType: .default,
                                textContentType: .newPassword,
                                isSecure: true,
                                submitLabel: .next
                            )

                            AuthModernTextField(
                                title: "Confirm password",
                                systemImage: "lock.fill",
                                text: $viewModel.confirmPassword,
                                keyboardType: .default,
                                textContentType: .newPassword,
                                isSecure: true,
                                submitLabel: .done
                            )
                        }
                    }

                    Text("Use an international phone number such as +256..., +1..., or 0044... so SMS OTP can be delivered correctly.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.64))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let errorMessage = viewModel.errorMessage {
                        AuthModernBanner(tone: .error, message: errorMessage)
                    }

                    if let statusMessage = viewModel.statusMessage {
                        AuthModernBanner(tone: .success, message: statusMessage)

                        NavigationLink {
                            EmailVerificationView(prefilledEmail: viewModel.email)
                        } label: {
                            AuthModernTertiaryButtonLabel(title: "Enter verification code", systemImage: "number")
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 14) {
                        NavigationLink { LoginView() } label: {
                            AuthModernTextButtonLabel(title: "Back to login", systemImage: "chevron.left")
                        }
                        .buttonStyle(.plain)

                        NavigationLink { ForgotPasswordView() } label: {
                            AuthModernTextButtonLabel(title: "Forgot password", systemImage: "key.fill")
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)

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
                    title: viewModel.isLoading ? "Creating account..." : "Create Account",
                    isLoading: viewModel.isLoading,
                    isDisabled: viewModel.isLoading
                ) {
                    Task { await viewModel.signUp() }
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
        .navigationTitle("Create Account")
        .navigationBarTitleDisplayMode(.inline)
    }
}
