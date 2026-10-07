import SwiftUI

struct UserDirectoryView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = UserDirectoryViewModel()
    @State private var showAIAssistant = false
    @State private var pendingBlockUser: DirectoryUserRecord?

    private var spotlightUsers: [DirectoryUserRecord] {
        let invited = viewModel.filteredUsers.filter { viewModel.sentInvitationUserIds.contains($0.uid) }
        let available = viewModel.filteredUsers.filter { !viewModel.sentInvitationUserIds.contains($0.uid) }
        return Array((invited + available).prefix(6))
    }

    private var heroAvatarUsers: [DirectoryUserRecord] {
        Array(spotlightUsers.prefix(3))
    }

    private var directorySections: [DirectorySectionGroup] {
        let grouped = Dictionary(grouping: viewModel.filteredUsers) { user in
            directorySectionKey(for: user)
        }

        return grouped.keys.sorted().map { key in
            let users = (grouped[key] ?? []).sorted { lhs, rhs in
                if lhs.name != rhs.name {
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
                return lhs.username.localizedCaseInsensitiveCompare(rhs.username) == .orderedAscending
            }
            return DirectorySectionGroup(title: key, users: users)
        }
    }

    private var handleCount: Int {
        viewModel.filteredUsers.filter { !$0.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var emailCount: Int {
        viewModel.filteredUsers.filter { !$0.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var phoneCount: Int {
        viewModel.filteredUsers.filter { !$0.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                searchCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                spotlightSection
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
        .task {
            viewModel.startObservers(currentUser: user)
            await viewModel.refresh(currentUser: user)
        }
        .onDisappear {
            viewModel.stopObservers()
        }
        .onChange(of: viewModel.searchQuery) { _, _ in
            viewModel.scheduleSearch()
        }
        .refreshable { await viewModel.refresh(currentUser: user) }
        .sheet(isPresented: $showAIAssistant) {
            NavigationStack {
                AIAssistantView(context: .chatInbox)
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
        ZStack {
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

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("People Hub")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.88))
                        Text("Find and connect with active members")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Browse the directory like a living member collection and start conversations faster.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.88))
                    }

                    Spacer(minLength: 8)

                    if !heroAvatarUsers.isEmpty {
                        heroAvatarCluster
                    }
                }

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
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Search People Hub")
                        .font(.headline.weight(.semibold))
                    Spacer()
                    if viewModel.isSearching {
                        ProgressView()
                            .controlSize(.small)
                    }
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterSummaryPill(title: "Handles", value: "\(handleCount)", icon: "at")
                        filterSummaryPill(title: "Email", value: "\(emailCount)", icon: "envelope.fill")
                        filterSummaryPill(title: "Phone", value: "\(phoneCount)", icon: "phone.fill")
                        filterSummaryPill(title: "Invited", value: "\(viewModel.sentInvitationUserIds.count)", icon: "paperplane.fill")
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }

    @ViewBuilder
    private var spotlightSection: some View {
        if !spotlightUsers.isEmpty {
            DirectoryCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Member Spotlight")
                                .font(.headline.weight(.semibold))
                            Text("Featured members for quick outreach.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text("\(spotlightUsers.count)")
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

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(spotlightUsers) { directoryUser in
                                spotlightCard(directoryUser)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var directorySection: some View {
        DirectoryCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Browse Directory")
                            .font(.headline.weight(.semibold))
                        Text("Compact A-Z member list.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                    LazyVStack(spacing: 16) {
                        ForEach(directorySections) { section in
                            directorySectionCard(section)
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
                .foregroundStyle(.indigo)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.indigo.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.indigo.opacity(0.20), lineWidth: 1)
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
            Text(
                cleanQuery.isEmpty
                    ? "Invite people to join and they will appear here."
                    : (cleanQuery.count >= 2
                        ? "Try a different search term or check spelling."
                        : "Type at least 2 characters to search the full directory.")
            )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var heroAvatarCluster: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: -14) {
                ForEach(Array(heroAvatarUsers.reversed())) { directoryUser in
                    avatar(for: directoryUser, size: 48, emphasized: true)
                }
            }

            Text("\(viewModel.filteredUsers.count) members live")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        }
    }

    @ViewBuilder
    private func spotlightCard(_ directoryUser: DirectoryUserRecord) -> some View {
        let isSent = viewModel.isInvitationSent(for: directoryUser.uid)
        let isSending = viewModel.isSendingInvitation(for: directoryUser.uid)
        let isBlocking = viewModel.isBlocking(for: directoryUser.uid)
        let identity = primaryIdentityText(for: directoryUser)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                avatar(for: directoryUser, size: 54)

                VStack(alignment: .leading, spacing: 5) {
                    Text(directoryUser.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    if !identity.isEmpty {
                        Text(identity)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                collectionStatusBadge(isSent: isSent)
            }

            identityCollectionRow(for: directoryUser)

            Button {
                Task { await viewModel.sendInvitation(to: directoryUser, currentUser: user) }
            } label: {
                HStack(spacing: 8) {
                    if isSending {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: isSent ? "checkmark.circle.fill" : "paperplane.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(isSent ? "Sent" : "Invite")
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSent ? Color.indigo.opacity(0.14) : Color.blue.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke((isSent ? Color.indigo : Color.blue).opacity(0.18), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(isSent || isSending || isBlocking)
            .foregroundStyle(isSent ? .indigo : .blue)
        }
        .frame(width: 220, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(.secondarySystemBackground),
                            Color(.systemBackground)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(Color.blue.opacity(0.08))
                .frame(width: 56, height: 56)
                .offset(x: 14, y: -16)
        }
    }

    @ViewBuilder
    private func directorySectionCard(_ section: DirectorySectionGroup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(section.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.blue)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(Color.blue.opacity(0.10))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("Members")
                        .font(.subheadline.weight(.semibold))
                    Text("\(section.users.count) in this collection")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            LazyVStack(spacing: 10) {
                ForEach(section.users) { directoryUser in
                    directoryRow(directoryUser)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.05), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func directoryRow(_ directoryUser: DirectoryUserRecord) -> some View {
        let isSent = viewModel.isInvitationSent(for: directoryUser.uid)
        let isSending = viewModel.isSendingInvitation(for: directoryUser.uid)
        let isBlocking = viewModel.isBlocking(for: directoryUser.uid)
        let identity = primaryIdentityText(for: directoryUser)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                avatar(for: directoryUser, size: 50)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .center, spacing: 8) {
                                Text(directoryUser.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                collectionStatusBadge(isSent: isSent)
                            }
                            if !identity.isEmpty {
                                Text(identity)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 0)
                    }

                    identityCollectionRow(for: directoryUser)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.sendInvitation(to: directoryUser, currentUser: user) }
                } label: {
                    HStack(spacing: 6) {
                        if isSending {
                            ProgressView().controlSize(.small)
                        } else if isSent {
                            Image(systemName: "checkmark.circle.fill")
                        } else {
                            Image(systemName: "paperplane.fill")
                        }

                        Text(isSent ? "Sent" : "Invite")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSent ? .indigo : .blue)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSent ? Color.indigo.opacity(0.14) : Color.blue.opacity(0.12))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke((isSent ? Color.indigo : Color.blue).opacity(0.18), lineWidth: 1)
                )
                .disabled(isSent || isSending || isBlocking)
                .accessibilityLabel(isSent ? "Invitation sent" : "Invite")

                Spacer(minLength: 0)

                Menu {
                    Button(role: .destructive) {
                        pendingBlockUser = directoryUser
                    } label: {
                        if isBlocking {
                            Label("Blocking…", systemImage: "hourglass")
                        } else {
                            Label("Block user", systemImage: "hand.raised.fill")
                        }
                    }
                    .disabled(isBlocking || isSending)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        )
                        .overlay(
                            Circle()
                                .stroke(Color.black.opacity(0.06), lineWidth: 1)
                        )
                }
                .accessibilityLabel("More actions")
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(.systemBackground),
                            Color(.secondarySystemBackground).opacity(0.95)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(Color.blue.opacity(0.05))
                .frame(width: 44, height: 44)
                .offset(x: 12, y: -12)
        }
    }

    private func primaryIdentityText(for user: DirectoryUserRecord) -> String {
        let cleanUsername = user.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = user.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = user.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanUsername.isEmpty { return cleanUsername }
        if !cleanEmail.isEmpty { return maskedEmail(cleanEmail) }
        if !cleanPhone.isEmpty { return maskedPhone(cleanPhone) }
        return ""
    }

    private func maskedEmail(_ raw: String) -> String {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = email.firstIndex(of: "@") else { return email }
        let namePart = String(email[..<at])
        let domainPart = String(email[email.index(after: at)...])
        let visiblePrefix = String(namePart.prefix(1))
        let masked = visiblePrefix + String(repeating: "•", count: max(0, min(6, namePart.count - 1)))
        return "\(masked)@\(domainPart)"
    }

    private func maskedPhone(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter { "0123456789".contains($0) }
        guard digits.count >= 4 else { return trimmed }
        let last4 = String(digits.suffix(4))
        return "••• ••• \(last4)"
    }

    private func directoryIdentityItems(for user: DirectoryUserRecord) -> [DirectoryIdentityItem] {
        var items: [DirectoryIdentityItem] = []
        let cleanEmail = user.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = user.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleanEmail.isEmpty {
            items.append(DirectoryIdentityItem(text: maskedEmail(cleanEmail), icon: "envelope.fill", tint: .teal))
        }
        if !cleanPhone.isEmpty {
            items.append(DirectoryIdentityItem(text: maskedPhone(cleanPhone), icon: "phone.fill", tint: .indigo))
        }

        return items
    }

    @ViewBuilder
    private func identityCollectionRow(for user: DirectoryUserRecord) -> some View {
        let items = directoryIdentityItems(for: user)
        if !items.isEmpty {
            HStack(spacing: 6) {
                ForEach(items) { item in
                    identityChip(item)
                }
            }
        }
    }

    @ViewBuilder
    private func identityChip(_ item: DirectoryIdentityItem) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.icon)
                .font(.caption2.weight(.bold))
            Text(item.text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(item.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(item.tint.opacity(0.11))
        )
    }

    @ViewBuilder
    private func filterSummaryPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.blue)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(Color.blue.opacity(0.08))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.blue.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func collectionStatusBadge(isSent: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: isSent ? "checkmark.seal.fill" : "sparkles")
                .font(.caption2.weight(.bold))
            Text(isSent ? "Connected" : "Live")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(isSent ? .indigo : Color.blue)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill((isSent ? Color.indigo : Color.blue).opacity(0.12))
        )
    }

    private func directorySectionKey(for user: DirectoryUserRecord) -> String {
        let cleanName = user.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleanName.first else { return "#" }
        let key = String(first).uppercased()
        return key.rangeOfCharacter(from: .letters) == nil ? "#" : key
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
    private func avatar(for user: DirectoryUserRecord, size: CGFloat, emphasized: Bool = false) -> some View {
        let cleanURL = user.profileImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.19, green: 0.48, blue: 0.83),
                            Color(red: 0.16, green: 0.70, blue: 0.74)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let url = URL(string: cleanURL), !cleanURL.isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        Text(initials(for: user.name))
                            .font(.system(size: size * 0.32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
            } else {
                Text(initials(for: user.name))
                    .font(.system(size: size * 0.32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(Color.white.opacity(emphasized ? 0.65 : 0.20), lineWidth: emphasized ? 2 : 1)
        )
        .shadow(color: Color.black.opacity(emphasized ? 0.16 : 0.08), radius: emphasized ? 10 : 4, x: 0, y: 4)
    }

    private func initials(for name: String) -> String {
        let parts = name
            .split(separator: " ")
            .prefix(2)
            .map { String($0.prefix(1)).uppercased() }
        let joined = parts.joined()
        return joined.isEmpty ? "U" : joined
    }
}

private struct DirectorySectionGroup: Identifiable {
    let title: String
    let users: [DirectoryUserRecord]

    var id: String { title }
}

private struct DirectoryIdentityItem: Identifiable {
    let text: String
    let icon: String
    let tint: Color

    var id: String { "\(icon)|\(text)" }
}

private struct DirectorySkeletonList: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<4, id: \.self) { _ in
                skeletonRow
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var skeletonRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 180, height: 12)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 150, height: 10)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 78, height: 24)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 124, height: 24)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 88, height: 24)
            }

            HStack {
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 116, height: 34)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 82, height: 34)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 20, style: .continuous)))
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
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemBackground),
                        Color(.secondarySystemBackground).opacity(0.92)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 6)
    }
}
