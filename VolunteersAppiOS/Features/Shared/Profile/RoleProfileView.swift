import SwiftUI

struct RoleProfileView: View {
    let user: AppSessionUser

    @StateObject private var viewModel = RoleProfileViewModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let profile = viewModel.profile {
                        header(profile: profile)
                    } else if viewModel.isLoading {
                        ProgressView("Loading profile...")
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        Text("Profile data unavailable.")
                            .foregroundStyle(.secondary)
                    }
                }

                if let profile = viewModel.profile {
                    Section("Account") {
                        row(title: "Name", value: profile.displayName)
                        row(title: "Email", value: profile.email)
                        row(title: "Role", value: roleTitle(profile.role))
                        row(title: "Phone", value: profile.phone ?? "Not provided")
                        row(title: "Location", value: profile.location ?? "Not provided")
                        row(title: "UID", value: profile.uid)
                    }
                }

                Section("Support & Legal") {
                    NavigationLink("Support Center") { SupportCenterView() }
                    NavigationLink("AI Assistant") { AIAssistantView() }
                    NavigationLink("Privacy Policy") { PrivacyPolicyView() }
                    NavigationLink("Terms & Conditions") { TermsAndConditionsView() }
                }

                Section {
                    Button("Sign Out", role: .destructive) {
                        do {
                            try AuthService.shared.signOut()
                        } catch {
                            viewModel.errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .navigationTitle("Profile")
            .task(id: user.uid) {
                await viewModel.load(user: user)
            }
            .refreshable {
                await viewModel.load(user: user)
            }
            .alert("Profile Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "Unknown error")
            }
        }
    }

    private func header(profile: RoleProfileData) -> some View {
        HStack(spacing: 12) {
            avatar(urlString: profile.profileImageURL)

            VStack(alignment: .leading, spacing: 4) {
                Text(profile.displayName)
                    .font(.headline)
                Text(profile.email)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(roleTitle(profile.role))
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func avatar(urlString: String?) -> some View {
        if let urlString, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .foregroundStyle(.secondary)
        }
    }

    private func row(title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func roleTitle(_ role: AppUserRole) -> String {
        role.rawValue
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}
