import SwiftUI

struct AppRouterView: View {
    @EnvironmentObject var session: SessionManager

    var body: some View {
        switch session.state {
        case .loading:
            BrandedLaunchLoadingView()
        case .signedOut:
            NavigationStack {
                AuthLaunchView()
            }
        case .verificationRequired(let pendingVerification):
            NavigationStack {
                EmailVerificationView(prefilledEmail: pendingVerification.email ?? "")
            }
        case .signedIn(let user):
            ZStack {
                roleHomeView(for: user)
                SocialInboxRuntimeHost()
            }
            .id(user.uid)
        case .error(let message):
            VStack(spacing: 12) {
                Text("Session Error")
                    .font(.headline)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Retry") {
                    session.retryFailedBootstrap()
                }
                .buttonStyle(.borderedProminent)
                Button("Sign Out") {
                    try? AuthService.shared.signOut()
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
    }

    @ViewBuilder
    private func roleHomeView(for user: AppSessionUser) -> some View {
        switch user.role {
        case .volunteer, .user, .agent:
            VolunteerHomeTabView(user: user)
        case .owner, .admin, .associate:
            VolunteerHomeTabView(user: user)
        case .organizer:
            OrganizerHomeTabView(user: user)
        case .employer:
            EmployerHomeTabView(user: user)
        case .support, .supportAssociate:
            VolunteerHomeTabView(user: user)
        case .unknown:
            Text("Role is unknown. Please contact support.")
                .padding()
        }
    }
}

private struct BrandedLaunchLoadingView: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.13, blue: 0.20),
                    Color(red: 0.12, green: 0.20, blue: 0.30)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 14) {
                BrandSymbolView(
                    assetName: BrandAsset.appLogo,
                    fallbackSystemName: "person.3.sequence.fill",
                    size: 108,
                    useTemplate: false
                )
                Text("Volunteers App")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                ProgressView("Loading dashboard...")
                    .tint(.white)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(24)
        }
    }
}
