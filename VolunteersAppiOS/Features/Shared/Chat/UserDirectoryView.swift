import SwiftUI

struct UserDirectoryView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = UserDirectoryViewModel()
    @State private var showAIAssistant = false
    @State private var pendingBlockUser: DirectoryUserRecord?
    @State private var filter: DirectoryFilter = .all
    @State private var toastDismissTask: Task<Void, Never>?

    private var cleanQuery: String {
        viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleUsers: [DirectoryUserRecord] {
        let users = viewModel.filteredUsers
        switch filter {
        case .all:
            return users
        case .notInvited:
            return users.filter { !viewModel.isInvitationSent(for: $0.uid) }
        case .invited:
            return users.filter { viewModel.isInvitationSent(for: $0.uid) }
        }
    }

    private var suggestedUsers: [DirectoryUserRecord] {
        guard filter == .all, cleanQuery.isEmpty else { return [] }
        return Array(viewModel.filteredUsers.filter { !viewModel.isInvitationSent(for: $0.uid) }.prefix(10))
    }

    private var directorySections: [DirectorySectionGroup] {
        let grouped = Dictionary(grouping: visibleUsers) { directorySectionKey(for: $0) }
        return grouped.keys.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return lhs < rhs
        }.map { key in
            let users = (grouped[key] ?? []).sorted { lhs, rhs in
                if lhs.name != rhs.name {
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
                return lhs.username.localizedCaseInsensitiveCompare(rhs.username) == .orderedAscending
            }
            return DirectorySectionGroup(title: key, users: users)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                header

                if !suggestedUsers.isEmpty {
                    suggestedSection
                }

                if viewModel.isLoading && viewModel.filteredUsers.isEmpty {
                    DirectorySkeletonList()
                } else if visibleUsers.isEmpty {
                    emptyState
                } else {
                    ForEach(directorySections) { section in
                        Section {
                            sectionRows(section)
                        } header: {
                            sectionHeader(section)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .overlay(alignment: .bottom) { toast }
        .animation(.snappy(duration: 0.25), value: viewModel.statusMessage)
        .navigationTitle("User Directory")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAIAssistant = true
                } label: {
                    Image(systemName: "sparkles")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(ChatPalette.brand)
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
            toastDismissTask?.cancel()
        }
        .onChange(of: viewModel.searchQuery) { _, _ in
            viewModel.scheduleSearch()
        }
        .onChange(of: viewModel.statusMessage) { _, newValue in
            scheduleToastDismiss(for: newValue)
        }
        .sensoryFeedback(.success, trigger: viewModel.sentInvitationUserIds.count)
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

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchField

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DirectoryFilter.allCases) { option in
                        filterChip(option)
                    }
                }
            }

            Text(summaryText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }

    private var summaryText: String {
        let count = viewModel.filteredUsers.count
        var parts = [cleanQuery.isEmpty ? "\(count) \(count == 1 ? "member" : "members")" : "\(count) found"]
        if viewModel.blockedUserCount > 0 {
            parts.append("\(viewModel.blockedUserCount) blocked hidden")
        }
        return parts.joined(separator: " · ")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            TextField("Search name, username, email or phone", text: $viewModel.searchQuery)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if viewModel.isSearching {
                ProgressView()
                    .controlSize(.small)
            } else if !cleanQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func filterChip(_ option: DirectoryFilter) -> some View {
        let isSelected = filter == option
        return Button {
            withAnimation(.snappy(duration: 0.2)) { filter = option }
        } label: {
            HStack(spacing: 5) {
                Text(option.title)
                Text("\(count(for: option))")
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                    .contentTransition(.numericText())
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? ChatPalette.brand : Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func count(for option: DirectoryFilter) -> Int {
        let users = viewModel.filteredUsers
        switch option {
        case .all:
            return users.count
        case .notInvited:
            return users.filter { !viewModel.isInvitationSent(for: $0.uid) }.count
        case .invited:
            return users.filter { viewModel.isInvitationSent(for: $0.uid) }.count
        }
    }

    // MARK: - Suggested

    private var suggestedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Say hi")
                .font(.subheadline.weight(.semibold))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(suggestedUsers) { directoryUser in
                        suggestedBubble(directoryUser)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func suggestedBubble(_ directoryUser: DirectoryUserRecord) -> some View {
        let isSending = viewModel.isSendingInvitation(for: directoryUser.uid)
        let isBlocking = viewModel.isBlocking(for: directoryUser.uid)

        return VStack(spacing: 6) {
            ChatAvatarView(name: directoryUser.name, urlString: directoryUser.profileImageUrl, size: 56)
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        Task { await viewModel.sendInvitation(to: directoryUser, currentUser: user) }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(ChatPalette.brand)
                            if isSending {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white)
                            } else {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending || isBlocking)
                    .offset(x: 2, y: 2)
                    .accessibilityLabel("Invite \(directoryUser.name)")
                }

            Text(firstName(of: directoryUser.name))
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .frame(width: 64)
        .contextMenu { memberMenu(for: directoryUser) }
    }

    // MARK: - Directory list

    private func sectionHeader(_ section: DirectorySectionGroup) -> some View {
        Text(section.title)
            .font(.footnote.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.systemGroupedBackground))
            .accessibilityAddTraits(.isHeader)
    }

    private func sectionRows(_ section: DirectorySectionGroup) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(section.users.enumerated()), id: \.element.id) { index, directoryUser in
                directoryRow(directoryUser)
                if index < section.users.count - 1 {
                    Divider()
                        .padding(.leading, 68)
                }
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func directoryRow(_ directoryUser: DirectoryUserRecord) -> some View {
        let identity = primaryIdentityText(for: directoryUser)

        return HStack(spacing: 12) {
            ChatAvatarView(name: directoryUser.name, urlString: directoryUser.profileImageUrl, size: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(directoryUser.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if !identity.isEmpty {
                    Text(identity)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            inviteButton(for: directoryUser)

            Menu {
                memberMenu(for: directoryUser)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More actions for \(directoryUser.name)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu { memberMenu(for: directoryUser) }
    }

    private func inviteButton(for directoryUser: DirectoryUserRecord) -> some View {
        let isSent = viewModel.isInvitationSent(for: directoryUser.uid)
        let isSending = viewModel.isSendingInvitation(for: directoryUser.uid)
        let isBlocking = viewModel.isBlocking(for: directoryUser.uid)

        return Button {
            Task { await viewModel.sendInvitation(to: directoryUser, currentUser: user) }
        } label: {
            Group {
                if isSending {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                        .frame(width: 44)
                } else if isSent {
                    Label("Sent", systemImage: "checkmark")
                } else {
                    Text("Invite")
                }
            }
            .font(.caption.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(isSent ? Color.secondary : Color.white)
            .background(
                Capsule(style: .continuous)
                    .fill(isSent ? Color(.tertiarySystemFill) : ChatPalette.brand)
            )
        }
        .buttonStyle(.plain)
        .disabled(isSent || isSending || isBlocking)
        .accessibilityLabel(isSent ? "Invitation sent to \(directoryUser.name)" : "Invite \(directoryUser.name)")
    }

    @ViewBuilder
    private func memberMenu(for directoryUser: DirectoryUserRecord) -> some View {
        let isSent = viewModel.isInvitationSent(for: directoryUser.uid)
        let isSending = viewModel.isSendingInvitation(for: directoryUser.uid)
        let isBlocking = viewModel.isBlocking(for: directoryUser.uid)

        if !isSent {
            Button {
                Task { await viewModel.sendInvitation(to: directoryUser, currentUser: user) }
            } label: {
                Label("Send chat invite", systemImage: "paperplane")
            }
            .disabled(isSending || isBlocking)
        }
        Button(role: .destructive) {
            pendingBlockUser = directoryUser
        } label: {
            if isBlocking {
                Label("Blocking…", systemImage: "hourglass")
            } else {
                Label("Block user", systemImage: "hand.raised")
            }
        }
        .disabled(isBlocking || isSending)
    }

    // MARK: - States

    private var emptyState: some View {
        let title: String
        let message: String
        if !cleanQuery.isEmpty {
            title = "No match for \"\(cleanQuery)\""
            message = cleanQuery.count >= 2
                ? "Try a different name or check the spelling."
                : "Type at least 2 characters to search the full directory."
        } else if filter == .invited {
            title = "No invites yet"
            message = "People you invite to chat show up here."
        } else if filter == .notInvited, !viewModel.filteredUsers.isEmpty {
            title = "You've invited everyone"
            message = "Check Chats for people who accepted."
        } else {
            title = "No members yet"
            message = "Invite people to join and they'll appear here."
        }

        return ContentUnavailableView {
            Label(title, systemImage: cleanQuery.isEmpty ? "person.2" : "magnifyingglass")
        } description: {
            Text(message)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }

    @ViewBuilder
    private var toast: some View {
        if let message = viewModel.statusMessage, !message.isEmpty {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule(style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { viewModel.statusMessage = nil }
        }
    }

    private func scheduleToastDismiss(for message: String?) {
        toastDismissTask?.cancel()
        guard let message, !message.isEmpty else { return }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, viewModel.statusMessage == message else { return }
            withAnimation(.easeOut(duration: 0.25)) { viewModel.statusMessage = nil }
        }
    }

    // MARK: - Helpers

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
        return "••• ••• \(digits.suffix(4))"
    }

    private func firstName(of name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? (clean.isEmpty ? "Member" : clean)
    }

    private func directorySectionKey(for user: DirectoryUserRecord) -> String {
        let cleanName = user.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleanName.first else { return "#" }
        let key = String(first).uppercased()
        return key.rangeOfCharacter(from: .letters) == nil ? "#" : key
    }
}

private enum DirectoryFilter: String, CaseIterable, Identifiable {
    case all
    case notInvited
    case invited

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .notInvited: return "Not invited"
        case .invited: return "Invited"
        }
    }
}

private struct DirectorySectionGroup: Identifiable {
    let title: String
    let users: [DirectoryUserRecord]

    var id: String { title }
}

private struct DirectorySkeletonList: View {
    @State private var isPulsing = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { index in
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 140, height: 11)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.quaternarySystemFill))
                            .frame(width: 96, height: 9)
                    }
                    Spacer(minLength: 0)
                    Capsule(style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: 60, height: 28)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                if index < 5 {
                    Divider().padding(.leading, 68)
                }
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(isPulsing ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: isPulsing)
        .onAppear { isPulsing = true }
        .accessibilityHidden(true)
    }
}
