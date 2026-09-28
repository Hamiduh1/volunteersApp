import SwiftUI

struct AuthLaunchView: View {
    var body: some View {
        ZStack {
            AuthModernBackground()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    header
                        .padding(.top, 10)

                    AuthModernCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("One sign-in, auto-routed")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("After you sign in, the app reads your saved profile role and opens the correct dashboard automatically.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.78))

                            HStack(spacing: 8) {
                                roleChip("Volunteer")
                                roleChip("Organizer")
                                roleChip("Employer")
                            }
                            .padding(.top, 4)
                        }
                    }

                    VStack(spacing: 10) {
                        NavigationLink {
                            LoginView()
                        } label: {
                            AuthModernPrimaryButtonLabel(title: "Sign In")
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            SignUpView()
                        } label: {
                            AuthModernSecondaryButtonLabel(title: "Create Account", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.plain)

                        Text("Public sign up supports Volunteer, Organizer, and Employer accounts. Staff roles are assigned internally.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 12) {
                            NavigationLink {
                                EmailVerificationView()
                            } label: {
                                AuthModernTertiaryButtonLabel(title: "Verify Email", systemImage: "checkmark.seal")
                            }
                            .buttonStyle(.plain)

                            NavigationLink {
                                ForgotPasswordView()
                            } label: {
                                AuthModernTertiaryButtonLabel(title: "Forgot Password", systemImage: "key.fill")
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                    }
                    .padding(.top, 2)

                    footer
                        .padding(.top, 6)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var header: some View {
        VStack(spacing: 10) {
            BrandSymbolView(
                assetName: BrandAsset.appLogo,
                fallbackSystemName: "person.3.sequence.fill",
                size: 84,
                useTemplate: false
            )

            Text("Volunteers App")
                .font(.system(size: 30, weight: .black, design: .rounded))
                .foregroundStyle(.white)

            Text("Local Volunteers Coordination Application (LVCA)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.80))
                .multilineTextAlignment(.center)

            Text("Connect volunteers, organizers, and employers in one coordinated loop.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.74))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func roleChip(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.12))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
            .foregroundStyle(.white.opacity(0.92))
    }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 4) {
            Text("SoftSolutions Technologies LLC")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.60))
            Text("Secure auth • Role-aware routing • One shared account")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.50))
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}
