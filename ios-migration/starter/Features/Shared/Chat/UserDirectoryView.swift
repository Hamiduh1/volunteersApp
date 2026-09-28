import SwiftUI

struct UserDirectoryView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = UserDirectoryViewModel()
    @State private var showAIAssistant = false
    @State private var pendingBlockUser: DirectoryUserRecord?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                searchCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                directorySection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("User Directory")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAIAssistant = true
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
        .task { await viewModel.refresh(currentUser: user) }
        .refreshable { await viewModel.refresh(currentUser: user) }
        .sheet(isPresented: $showAIAssistant) {
            NavigationStack {
                AIAssistantView()
                    .navigationTitle("AI Assistant")
                    .navigationBarTitleDisplayMode(.inline)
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
        .confirmationDialog(
            pendingBlockUser == nil ? "Block User" : "Block \(pendingBlockUser?.name ?? "User")?",
            isPresented: Binding(
                get: { pendingBlockUser != nil },
                set: { if !$0 { pendingBlockUser = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let selectedUser = pendingBlockUser {
                Button("Block \(selectedUser.name)", role: .destructive) {
                    pendingBlockUser = nil
                    Task { await viewModel.block(selectedUser, currentUser: user) }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingBlockUser = nil
            }
        } message: {
            Text("Blocking hides this member from your directory and group picks. You can unblock them later from Profile.")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.10, green: 0.24, blue: 0.46),
                            Color(red: 0.14, green: 0.42, blue: 0.65),
                            Color(red: 0.11, green: 0.56, blue: 0.78)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 14) {
                Text("People Hub")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Find and connect with active members")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Invite users to start conversations and grow your network.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        statPill(title: "Total", value: "\(viewModel.allUsers.count)", icon: "person.2.fill")
                        statPill(title: "Visible", value: "\(viewModel.filteredUsers.count)", icon: "line.3.horizontal.decrease.circle")
                        statPill(title: "Blocked", value: "\(viewModel.blockedUserCount)", icon: "hand.raised.slash.fill")
                        statPill(title: "Invites", value: "\(viewModel.sentInvitationUserIds.count)", icon: "paperplane.fill")
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(18)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var searchCard: some View {
        DirectoryCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Search Directory")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    Text("\(viewModel.filteredUsers.count) shown")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(
                        "Search name, email, username, or phone",
                        text: $viewModel.searchQuery
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    if !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            viewModel.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
            }
        }
    }

    @ViewBuilder
    private var directorySection: some View {
        DirectoryCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Directory")
                        .font(.headline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text("\(viewModel.filteredUsers.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        )
                }

                if viewModel.isLoading && viewModel.filteredUsers.isEmpty {
                    DirectorySkeletonList()
                } else if viewModel.filteredUsers.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.filteredUsers) { directoryUser in
                            directoryRow(directoryUser)
                        }
                    }
                }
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
    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.2.slash")
                .font(.title2)
                .foregroundStyle(.secondary)
            let cleanQuery = viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            Text(cleanQuery.isEmpty ? "No users available." : "No match found for \"\(cleanQuery)\"")
                .font(.headline.weight(.semibold))
            Text(cleanQuery.isEmpty ? "Invite people to join and they will appear here." : "Try a different search term.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func directoryRow(_ directoryUser: DirectoryUserRecord) -> some View {
        let isSent = viewModel.isInvitationSent(for: directoryUser.uid)
        let isSending = viewModel.isSendingInvitation(for: directoryUser.uid)
        let isBlocking = viewModel.isBlocking(for: directoryUser.uid)

        HStack(spacing: 12) {
            avatar(urlString: directoryUser.profileImageUrl)

            VStack(alignment: .leading, spacing: 5) {
                Text(directoryUser.name)
                    .font(.headline)
                    .lineLimit(1)

                Text(primaryIdentityText(for: directoryUser))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    identityChip(
                        directoryUser.username.isEmpty ? "Member" : "@\(directoryUser.username)",
                        tint: .blue
                    )
                    if !directoryUser.phoneNumber.isEmpty {
                        identityChip("Phone", tint: .mint)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                Button {
                    Task { await viewModel.sendInvitation(to: directoryUser, currentUser: user) }
                } label: {
                    if isSending {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Sending")
                        }
                    } else {
                        Label(
                            isSent ? "Sent" : "Invite",
                            systemImage: isSent ? "checkmark.circle.fill" : "paperplane.fill"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(isSent ? .green : .blue)
                .disabled(isSent || isSending || isBlocking)

                Button(role: .destructive) {
                    pendingBlockUser = directoryUser
                } label: {
                    if isBlocking {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Blocking")
                        }
                    } else {
                        Label("Block", systemImage: "hand.raised.fill")
                    }
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(isBlocking || isSending)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    private func primaryIdentityText(for user: DirectoryUserRecord) -> String {
        // Prefer non-sensitive identifiers in the directory.
        if !user.username.isEmpty { return "@\(user.username)" }
        if !user.email.isEmpty { return maskedEmail(user.email) }
        if !user.phoneNumber.isEmpty { return maskedPhone(user.phoneNumber) }
        return "Community member"
    }

    private func maskedEmail(_ raw: String) -> String {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = email.firstIndex(of: "@") else { return email.isEmpty ? "" : "Hidden email" }
        let namePart = String(email[..<at])
        let domainPart = String(email[email.index(after: at)...])
        let visiblePrefix = String(namePart.prefix(1))
        let masked = visiblePrefix + String(repeating: "•", count: max(0, min(6, namePart.count - 1)))
        return "\(masked)@\(domainPart)"
    }

    private func maskedPhone(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter { "0123456789".contains($0) }
        guard digits.count >= 4 else { return trimmed.isEmpty ? "" : "Hidden phone" }
        let last4 = String(digits.suffix(4))
        return "••• ••• \(last4)"
    }

    @ViewBuilder
    private func identityChip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(tint.opacity(0.12))
            )
    }

    @ViewBuilder
    private func statPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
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
}

private struct DirectorySkeletonList: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { _ in
                skeletonRow
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var skeletonRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 180, height: 12)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 220, height: 10)
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 999, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 84, height: 20)
                    RoundedRectangle(cornerRadius: 999, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 56, height: 20)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 14, style: .continuous)))
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(18))
            .offset(x: isAnimating ? width * 1.2 : -width * 1.2)
            .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: isAnimating)
        }
        .allowsHitTesting(false)
        .blendMode(.plusLighter)
    }
}

private struct DirectoryCard<Content: View>: View {
    @ViewBuilder private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }
}
