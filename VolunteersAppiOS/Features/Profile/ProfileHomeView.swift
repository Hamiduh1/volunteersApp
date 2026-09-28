import SwiftUI
import PhotosUI
import UIKit

struct ProfileHomeView: View {
    let user: AppSessionUser
    private let embedded: Bool
    @StateObject private var viewModel = ProfileHomeViewModel()
    @State private var selectedPhotoItem: PhotosPickerItem?

    init(user: AppSessionUser, embedded: Bool = false) {
        self.user = user
        self.embedded = embedded
    }

    var body: some View {
        Group {
            if embedded {
                profileContent
            } else {
                NavigationStack {
                    profileContent
                }
            }
        }
    }

    @ViewBuilder
    private var profileContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                identityCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                profileDetailsCard
                privacySupportCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.42)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AIAssistantView(context: .profile)
                } label: {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                .accessibilityLabel("AI Assistant")
            }
        }
        .task(id: user.uid) { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .onChange(of: selectedPhotoItem) { newValue in
            guard let newValue else { return }
            Task {
                if let data = try? await newValue.loadTransferable(type: Data.self) {
                    let imageData: Data
                    if let uiImage = UIImage(data: data),
                       let jpeg = uiImage.jpegData(compressionQuality: 0.85) {
                        imageData = jpeg
                    } else {
                        imageData = data
                    }
                    await viewModel.uploadProfileImage(uid: user.uid, jpegData: imageData)
                }
            }
        }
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
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("Volunteer Profile")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Manage your account")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Update your identity details and access privacy and support tools.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(18)

            Text(roleText)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(.white)
                .padding(12)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var identityCard: some View {
        profileCard(tint: .blue) {
            HStack(alignment: .top, spacing: 14) {
                avatarView
                    .frame(width: 78, height: 78)

                VStack(alignment: .leading, spacing: 5) {
                    Text(displayName)
                        .font(.headline.weight(.semibold))
                    Text(profileEmail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Role: \(roleText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            PhotosPicker(
                selection: $selectedPhotoItem,
                matching: .images,
                preferredItemEncoding: .automatic
            ) {
                if viewModel.isUploadingImage {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Uploading image...")
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Label("Change Profile Photo", systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .tint(.blue)
        }
    }

    @ViewBuilder
    private var profileDetailsCard: some View {
        profileCard(tint: .teal) {
            Text("Profile Details")
                .font(.headline.weight(.semibold))

            modernField("Name", text: $viewModel.name, icon: "person.fill")
            modernField("Username", text: $viewModel.username, icon: "at")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            modernField("Phone Number", text: $viewModel.phoneNumber, icon: "phone.fill")
                .keyboardType(.phonePad)
            countryField

            Text("Your country helps activate hosted wallet and payout features.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("Phone must use an international format, for example +1..., +256..., or 0044...")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                Task { await viewModel.save(uid: user.uid) }
            } label: {
                if viewModel.isSaving {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Save Profile")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .disabled(viewModel.isSaving)
        }
    }

    @ViewBuilder
    private var privacySupportCard: some View {
        profileCard(tint: .indigo) {
            Text("Privacy & Support")
                .font(.headline.weight(.semibold))

            supportNavRow(
                title: "Notification Settings",
                subtitle: "Choose alerts you want to receive.",
                icon: "bell.badge.fill",
                tint: .indigo
            ) {
                NotificationSettingsView(user: user)
            }

            supportNavRow(
                title: "Community Alerts",
                subtitle: "Review platform and community notices.",
                icon: "megaphone.fill",
                tint: .teal
            ) {
                CommunityAlertsView(user: user)
            }

            supportNavRow(
                title: "Blocked Users",
                subtitle: "Review and unblock hidden members.",
                icon: "hand.raised.slash.fill",
                tint: .red
            ) {
                BlockedUsersView(user: user)
            }

            supportNavRow(
                title: "Privacy Policy",
                subtitle: "See how your information is managed.",
                icon: "hand.raised.fill",
                tint: .orange
            ) {
                PrivacyPolicyView()
            }

            supportNavRow(
                title: "Terms & Conditions",
                subtitle: "Read platform use rules and expectations.",
                icon: "doc.text.fill",
                tint: .purple
            ) {
                TermsAndConditionsView()
            }

            supportNavRow(
                title: "Support Center",
                subtitle: "Contact support by phone, email, or chat.",
                icon: "person.2.badge.gearshape.fill",
                tint: .blue
            ) {
                SupportCenterView()
            }

            supportNavRow(
                title: "Security Center",
                subtitle: "Password reset and account safety actions.",
                icon: "lock.shield.fill",
                tint: .pink
            ) {
                AccountSecurityView(email: profileEmail)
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
    private var countryField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "globe.europe.africa.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 20)
                Text("Country")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            CountrySelectionField(
                title: "Country",
                selection: $viewModel.country,
                options: CountryDirectory.globalCountries,
                searchPrompt: "Search country"
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func profileCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }

    @ViewBuilder
    private func modernField(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.blue)
                .frame(width: 20)
            TextField(title, text: text)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func supportNavRow<Destination: View>(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(tint.opacity(0.14)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var avatarView: some View {
        if let urlString = viewModel.profileImageUrl ?? viewModel.profile.profileImageUrl,
           let url = URL(string: urlString),
           !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                case .failure:
                    avatarPlaceholder
                case .empty:
                    ZStack {
                        Circle().fill(Color.gray.opacity(0.25))
                        ProgressView()
                    }
                @unknown default:
                    avatarPlaceholder
                }
            }
            .clipShape(Circle())
        } else {
            avatarPlaceholder
        }
    }

    @ViewBuilder
    private var avatarPlaceholder: some View {
        ZStack {
            Circle().fill(Color.gray.opacity(0.2))
            BrandSymbolView(
                assetName: BrandAsset.avatarPlaceholder,
                fallbackSystemName: "person.fill",
                size: 28,
                tint: .secondary
            )
        }
    }

    private var displayName: String {
        if !viewModel.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.name
        }
        if !viewModel.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return viewModel.username
        }
        return user.email ?? user.uid
    }

    private var profileEmail: String {
        if viewModel.profile.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return user.email ?? ""
        }
        return viewModel.profile.email
    }

    private var effectiveRole: AppUserRole {
        let source = viewModel.profile.role.isEmpty ? user.role.rawValue : viewModel.profile.role
        return AppUserRole(rawRole: source)
    }

    private var roleText: String {
        let mapped = effectiveRole == .unknown ? (viewModel.profile.role.isEmpty ? user.role.rawValue : viewModel.profile.role) : effectiveRole.rawValue
        return mapped.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
