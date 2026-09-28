import SwiftUI
import FirebaseFirestore
import FirebaseCore

struct BlockedUsersView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = BlockedUsersViewModel()
    @State private var pendingUnblockUser: BlockedUserRecord?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                contentCard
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
        .navigationTitle("Blocked Users")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .confirmationDialog(
            pendingUnblockUser == nil ? "Unblock User" : "Unblock \(pendingUnblockUser?.name ?? "User")?",
            isPresented: Binding(
                get: { pendingUnblockUser != nil },
                set: { if !$0 { pendingUnblockUser = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let blockedUser = pendingUnblockUser {
                Button("Unblock \(blockedUser.name)") {
                    pendingUnblockUser = nil
                    Task { await viewModel.unblock(blockedUser, currentUser: user) }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingUnblockUser = nil
            }
        } message: {
            Text("Unblocking makes this member visible in your directory and group picks again.")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        supportHero(
            title: "Blocked Members",
            subtitle: "Use this safety control to review people you have hidden from your directory and group-pick surfaces.",
            icon: "hand.raised.slash.fill",
            tint: .red
        )
    }

    @ViewBuilder
    private var contentCard: some View {
        supportCard(tint: .red) {
            HStack {
                Text("Safety Controls")
                    .font(.headline.weight(.semibold))
                Spacer()
                Text("\(viewModel.blockedUsers.count) blocked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if viewModel.isLoading && viewModel.blockedUsers.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading blocked users...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if viewModel.blockedUsers.isEmpty {
                emptyCard
            } else {
                VStack(spacing: 10) {
                    ForEach(viewModel.blockedUsers) { blockedUser in
                        blockedUserRow(blockedUser)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "hand.raised")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("You have not blocked anyone yet.")
                .font(.subheadline.weight(.semibold))
            Text("If you block someone from the user directory, they will appear here so you can review or unblock them later.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func blockedUserRow(_ blockedUser: BlockedUserRecord) -> some View {
        let isUnblocking = viewModel.isUnblocking(blockedUser.blockedUid)

        HStack(spacing: 12) {
            avatar(urlString: blockedUser.profileImageUrl)

            VStack(alignment: .leading, spacing: 4) {
                Text(blockedUser.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(primaryIdentityText(for: blockedUser))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let createdAt = blockedUser.createdAt?.dateValue() {
                    Text("Blocked \(createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            Button {
                pendingUnblockUser = blockedUser
            } label: {
                if isUnblocking {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Unblocking")
                    }
                } else {
                    Label("Unblock", systemImage: "arrow.uturn.backward.circle")
                }
            }
            .buttonStyle(.bordered)
            .tint(.blue)
            .disabled(isUnblocking)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.red.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.red.opacity(0.16), lineWidth: 1)
        )
    }

    private func primaryIdentityText(for blockedUser: BlockedUserRecord) -> String {
        if !blockedUser.email.isEmpty { return blockedUser.email }
        if !blockedUser.username.isEmpty { return "@\(blockedUser.username)" }
        if !blockedUser.phoneNumber.isEmpty { return blockedUser.phoneNumber }
        return "Community member"
    }

    @ViewBuilder
    private func avatar(urlString: String?) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Image(systemName: "person.fill")
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 46, height: 46)
            .clipShape(Circle())
        } else {
            Image(systemName: "person.fill")
                .resizable()
                .scaledToFit()
                .padding(7)
                .frame(width: 46, height: 46)
                .foregroundStyle(.secondary)
                .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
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
    private func supportHero(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color
    ) -> some View {
        supportCard(tint: tint) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
