import SwiftUI
import FirebaseCore

enum SocialInboxTab: String, CaseIterable, Identifiable {
    case chats
    case invitations
    case calls

    var id: String { rawValue }
}

struct ConversationsListView: View {
    let user: AppSessionUser
    @EnvironmentObject private var session: SessionManager
    @StateObject private var viewModel = ConversationsListViewModel()
    @StateObject private var callsViewModel = CallHistoryViewModel()
    @AppStorage("community.socialInbox.selectedTab") private var selectedTabRaw = SocialInboxTab.chats.rawValue
    @State private var showCreateGroupSheet = false
    @State private var showAIAssistant = false
    @State private var groupMemberQuery = ""

    var body: some View {
        inboxList
            .scrollContentBackground(.hidden)
            .background(inboxBackground)
            .listStyle(.insetGrouped)
            .navigationTitle("Social Inbox")
            .toolbar { inboxToolbar }
            .task {
                await refreshInbox()
                viewModel.startLiveUpdates(user: user)
                await session.ensureRealtimeSocialInboxReady()
            }
            .refreshable {
                await refreshInbox()
            }
            .sheet(item: $viewModel.routeToConversation) { route in
                NavigationStack {
                    ConversationDetailView(user: user, conversationId: route.id)
                }
            }
            .sheet(isPresented: $showCreateGroupSheet, onDismiss: resetCreateGroupSheet) {
                NavigationStack {
                    createGroupSheet
                }
            }
            .sheet(isPresented: $showAIAssistant) {
                aiAssistantSheet
            }
            .alert("Error", isPresented: errorAlertBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(activeErrorMessage ?? "Unknown error")
            }
            .onChange(of: selectedTabRaw) { _, _ in
                refreshCallsIfNeeded()
            }
    }

    private var inboxList: some View {
        List {
            inboxListContent
        }
    }

    @ViewBuilder
    private var inboxListContent: some View {
        if selectedTab != .calls {
            inboxHeroListSection
        }
        inboxControlsListSection
        inboxStatusListSections
        if selectedTab != .calls {
            inboxSpotlightListSection
        }
        selectedTabListSection
    }

    private var inboxHeroListSection: some View {
        Section {
            inboxHeroSection
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    private var inboxControlsListSection: some View {
        Section {
            inboxControlsCard
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var inboxStatusListSections: some View {
        if let status = viewModel.statusMessage, !status.isEmpty {
            Section {
                statusBanner(
                    message: status,
                    tint: selectedTab == .calls ? .blue : inboxAccentColor,
                    iconName: selectedTab == .calls ? "bubble.left.and.bubble.right.fill" : "checkmark.circle.fill"
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }

        if let status = callsViewModel.errorMessage, !status.isEmpty, selectedTab == .calls {
            Section {
                statusBanner(message: status, tint: .red, iconName: "phone.arrow.up.right.fill")
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var inboxSpotlightListSection: some View {
        Section {
            inboxSpotlightSection
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var selectedTabListSection: some View {
        switch selectedTab {
        case .chats:
            chatsSection
        case .invitations:
            invitationsSection
        case .calls:
            callsSection
        }
    }

    private var inboxControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SocialInboxTabSelector(
                selection: selectedTabBinding,
                pendingInvitationCount: viewModel.pendingInvitationCount,
                missedCallCount: callsViewModel.missedCount,
                accent: inboxAccentColor
            )
            SocialInboxSearchBar(selectedTab: selectedTab, chatQuery: $viewModel.query, callsQuery: $callsViewModel.query)
            inboxControlsFilters
            inboxControlsSummary
        }
        .padding(14)
        .background(inboxControlsBackground)
        .overlay(inboxControlsBorder)
    }

    @ViewBuilder
    private var inboxControlsFilters: some View {
        if selectedTab == .invitations {
            SocialInboxInvitationFilterBar(selection: $viewModel.invitationFilter, accent: inboxAccentColor)
        }
        if selectedTab == .calls {
            SocialInboxCallTypeFilterBar(selection: $callsViewModel.selectedFilter, accent: inboxAccentColor)
                .onAppear {
                    if callsViewModel.directionFilter != .all {
                        callsViewModel.directionFilter = .all
                    }
                }
        }
    }

    private var inboxControlsSummary: some View {
        HStack(alignment: .center, spacing: 10) {
            Label(filterSummary, systemImage: filterSummaryIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(inboxAccentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(inboxAccentColor.opacity(0.14)))
            Spacer(minLength: 0)
            Text(countSummary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inboxControlsBackground: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(inboxAccentColor.opacity(0.10))
                    .frame(width: 96, height: 96)
                    .offset(x: 24, y: -34)
            }
    }

    private var inboxControlsBorder: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(inboxAccentColor.opacity(0.16), lineWidth: 1)
    }

    private var inboxBackground: some View {
        LinearGradient(
            colors: [Color(.systemGroupedBackground), Color(.secondarySystemGroupedBackground).opacity(0.38)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ToolbarContentBuilder
    private var inboxToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showAIAssistant = true
            } label: {
                Image(systemName: "sparkles")
            }
            .accessibilityLabel("AI Assistant")
        }
    }

    private var aiAssistantSheet: some View {
        NavigationStack {
            AIAssistantView(context: .chatInbox)
                .navigationTitle("AI Assistant")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showAIAssistant = false }
                    }
                }
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { activeErrorMessage != nil },
            set: { if !$0 { clearErrors() } }
        )
    }

    private func resetCreateGroupSheet() {
        groupMemberQuery = ""
        viewModel.resetCreateGroupDraft()
    }

    private func refreshCallsIfNeeded() {
        guard selectedTab == .calls,
              callsViewModel.callLogs.isEmpty,
              !callsViewModel.isLoading else { return }
        Task { await callsViewModel.refresh(user: user) }
    }

    private func refreshInbox() async {
        await viewModel.refresh(user: user)
        Task {
            await callsViewModel.refresh(user: user)
        }
    }

    @ViewBuilder
    private var inboxHeroSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    heroPill(title: heroEyebrow, iconName: heroIconName)

                    Text(heroTitle)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(heroSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 10) {
                    SocialInboxAvatarStack(entries: heroAvatarEntries)

                    HStack(spacing: 6) {
                        Image(systemName: heroIconName)
                            .font(.caption.weight(.bold))
                        Text(heroCollectionLabel)
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(inboxAccentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(inboxAccentColor.opacity(0.12))
                    )
                }
            }

            HStack(spacing: 8) {
                heroMicroTag(title: heroMicroTagTitle, systemImage: heroMicroTagIcon, tint: inboxAccentColor)
                heroMicroTag(title: heroMicroTagSecondaryTitle, systemImage: "bolt.fill", tint: heroSecondaryTagTint)
            }

            Text(heroCollectionSummary)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                dashboardMetric(value: "\(viewModel.conversations.count)", label: "Chats", tint: .blue)
                dashboardMetric(value: "\(viewModel.pendingInvitationCount)", label: "Pending", tint: .orange)
                dashboardMetric(value: "\(callsViewModel.missedCount)", label: "Missed", tint: .red)
            }
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: inboxHeroGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(inboxAccentColor.opacity(0.22), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var inboxSpotlightSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(spotlightTitle)
                        .font(.headline.weight(.semibold))
                    Text(spotlightSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Label(spotlightBadgeTitle, systemImage: spotlightBadgeIcon)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(inboxAccentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(inboxAccentColor.opacity(0.12))
                    )
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(spotlightItems) { item in
                        SocialInboxSpotlightCard(item: item)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func dashboardMetric(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint.opacity(0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(tint.opacity(0.22), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func heroPill(title: String, iconName: String) -> some View {
        Label(title, systemImage: iconName)
            .font(.caption2.weight(.bold))
            .foregroundStyle(inboxAccentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(inboxAccentColor.opacity(0.14))
            )
    }

    @ViewBuilder
    private func heroMicroTag(title: String, systemImage: String, tint: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
            )
    }

    @ViewBuilder
    private var groupChatsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.blue.opacity(0.82), Color.teal.opacity(0.78)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 46, height: 46)
                    Image(systemName: "person.3.sequence.fill")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Group Chats")
                        .font(.headline)
                    Text("Build a circle, invite members, and launch voice or video sessions from one shared thread.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                compactMetaChip(
                    "\(viewModel.groupContacts.count) contacts ready",
                    tint: .blue,
                    background: Color.blue.opacity(0.12),
                    iconName: "person.crop.circle.badge.plus"
                )

                compactMetaChip(
                    "\(max(viewModel.selectedGroupMemberIds.count, 1)) seats in play",
                    tint: .teal,
                    background: Color.teal.opacity(0.12),
                    iconName: "square.stack.3d.up.fill"
                )
            }

            Button {
                if viewModel.groupContacts.isEmpty {
                    Task { await viewModel.refreshGroupContacts(user: user) }
                }
                showCreateGroupSheet = true
            } label: {
                Label("New Group", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BorderedProminentButtonStyle())
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.blue.opacity(0.08), Color(.secondarySystemBackground)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.blue.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: Color.blue.opacity(0.08), radius: 12, x: 0, y: 6)
    }

    private var searchField: some View {
        Group {
            switch selectedTab {
            case .calls:
                TextField("Search name, status, type", text: $callsViewModel.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            case .invitations:
                TextField("Search invitations", text: $viewModel.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            case .chats:
                TextField("Search chats", text: $viewModel.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
    }

    @ViewBuilder
    private var chatsSection: some View {
        Section("Chats") {
            SocialInboxSectionIntroCard(
                title: "Conversation Collections",
                subtitle: "Your direct lines and group circles stay organized here, with quick calls and live presence built in.",
                iconName: "bubble.left.and.bubble.right.fill",
                accent: .blue,
                secondaryAccent: .indigo
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            groupChatsCard
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if viewModel.isLoading && viewModel.filteredConversations.isEmpty {
                SocialInboxSkeletonList()
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if viewModel.filteredConversations.isEmpty {
                SocialInboxEmptyState(
                    title: "No conversations yet",
                    subtitle: "Start a chat from the directory or accept an invitation to begin.",
                    systemImage: "bubble.left.and.bubble.right.fill"
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }

        if !viewModel.filteredConversations.isEmpty {
            Section {
                ForEach(viewModel.filteredConversations) { conversation in
                    chatRow(conversation)
                        .listRowBackground(Color(.secondarySystemGroupedBackground))
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                        .alignmentGuide(.listRowSeparatorLeading) { dimensions in
                            dimensions[.leading] + 64
                        }
                }
            }
        }
    }

    @ViewBuilder
    private var invitationsSection: some View {
        Section("Invitations") {
            SocialInboxSectionIntroCard(
                title: "Request Review",
                subtitle: "Keep incoming invites compact, clear, and easy to act on without losing context.",
                iconName: "envelope.open.fill",
                accent: .orange,
                secondaryAccent: .pink
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if viewModel.isLoading && viewModel.filteredInvitations.isEmpty {
                SocialInboxSkeletonList()
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if viewModel.filteredInvitations.isEmpty {
                SocialInboxEmptyState(
                    title: "No invitations found",
                    subtitle: "Invitations from other users and features will show up here.",
                    systemImage: "envelope.open.fill"
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.filteredInvitations) { invite in
                    let invitationId = invite.id ?? (invite.senderId ?? "")
                    let isUpdating = viewModel.updatingInvitationIds.contains(invitationId)
                    let source = (invite.source ?? "chat").replacingOccurrences(of: "_", with: " ")
                    let sourceStyle = invitationSourceStyle(source)
                    let statusStyle = invitationStatusStyle(invite.status)
                    let senderName = invite.senderName ?? invite.inviterName ?? "Unknown Sender"
                    let inviteContext = invite.context?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            avatarBadge(
                                name: senderName,
                                urlString: invite.senderProfileImageUrl,
                                fallbackSystemImage: "person.crop.circle.fill",
                                accent: sourceStyle.tint,
                                size: 52
                            )

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(senderName)
                                        .font(.headline)
                                    Spacer()
                                    statusBadge(statusStyle.title, tint: statusStyle.tint, background: statusStyle.background, iconName: statusStyle.iconName)
                                }

                                if let email = invite.senderEmail, !email.isEmpty {
                                    Text(email)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                HStack(spacing: 8) {
                                    statusBadge(sourceStyle.title, tint: sourceStyle.tint, background: sourceStyle.background, iconName: sourceStyle.iconName)
                                    if let timestamp = invite.timestamp?.dateValue() {
                                        compactMetaChip(
                                            timestamp.formatted(date: .abbreviated, time: .shortened),
                                            tint: .secondary,
                                            background: Color(.tertiarySystemFill),
                                            iconName: "clock.fill"
                                        )
                                    }
                                }
                            }
                        }

                        if !inviteContext.isEmpty {
                            Text(inviteContext)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Label(invitationActionLabel(for: invite), systemImage: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        if viewModel.invitationShowsAcceptDecline(invite) {
                            HStack(spacing: 8) {
                                Button("Accept") {
                                    Task { await viewModel.acceptInvitation(invite, user: user) }
                                }
                                .buttonStyle(BorderedProminentButtonStyle())
                                .disabled(isUpdating)

                                Button("Decline") {
                                    Task { await viewModel.declineInvitation(invite, user: user) }
                                }
                                .buttonStyle(BorderedButtonStyle())
                                .disabled(isUpdating)

                                if isUpdating {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                        } else if viewModel.invitationShowsOpenChat(invite) {
                            Button("Open Chat") {
                                Task { await viewModel.openInvitationChat(invite, user: user) }
                            }
                            .buttonStyle(BorderedProminentButtonStyle())

                            Label(statusDetailLabel(for: invite), systemImage: statusStyle.iconName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        } else {
                            Label(statusDetailLabel(for: invite), systemImage: statusStyle.iconName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [statusStyle.background.opacity(0.75), Color(.secondarySystemBackground)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(statusStyle.tint.opacity(0.28), lineWidth: 1)
                    )
                    .shadow(color: statusStyle.tint.opacity(0.08), radius: 10, x: 0, y: 6)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
        }
    }

    @ViewBuilder
    private var callsSection: some View {
        Section("Recent") {
            if callsViewModel.isLoading && callsViewModel.filteredCallLogs.isEmpty {
                SocialInboxSkeletonList()
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if callsViewModel.filteredCallLogs.isEmpty {
                SocialInboxEmptyState(
                    title: "No call records yet",
                    subtitle: "When you place or receive calls, they’ll appear here.",
                    systemImage: "phone.fill"
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(callsViewModel.displayedCallGroups) { group in
                    callRow(group)
                        .listRowBackground(Color(.secondarySystemGroupedBackground))
                        .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 8))
                        .alignmentGuide(.listRowSeparatorLeading) { dimensions in
                            dimensions[.leading] + 61
                        }
                }

                if callsViewModel.hasMoreCallLogs {
                    Button {
                        callsViewModel.showMoreCalls()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "ellipsis.circle.fill")
                            Text("Show \(min(callsViewModel.remainingCallLogCount, CallHistoryViewModel.pageSize)) more")
                            Spacer()
                            Text("\(callsViewModel.filteredCallGroups.count) total")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
        }
    }

    @ViewBuilder
    private func chatRow(_ conversation: ChatConversationRecord) -> some View {
        let conversationId = conversation.id ?? ""
        let isGroup = conversation.isGroupChat
        let groupName = conversation.groupName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = conversation.otherParticipantName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = isGroup
            ? (groupName.isEmpty ? "Group Chat" : groupName)
            : (displayName.isEmpty ? "Conversation" : displayName)
        let isAudioLoading = viewModel.isInitiatingCall(conversationId: conversation.id, isVideo: false)
        let isVideoLoading = viewModel.isInitiatingCall(conversationId: conversation.id, isVideo: true)
        let canStartGroupCallFromList = !isGroup || conversation.activeParticipantIds.count >= 2

        let preview = viewModel.previewMessage(for: conversation)
        let isOtherOnline = (!isGroup) ? viewModel.isUserOnline(conversation.otherParticipantId) : false
        let lastSeen = (!isGroup) ? viewModel.lastActiveLabel(conversation.otherParticipantId) : nil
        let callFromListDisabledReason: String? = {
            if conversationId.isEmpty { return "Conversation is not available yet." }
            if !canStartGroupCallFromList { return "Add at least one other member to start a group call." }
            if isAudioLoading || isVideoLoading { return "A call is already starting." }
            return nil
        }()
        let callsDisabled = callFromListDisabledReason != nil

        NavigationLink {
            ConversationDetailView(user: user, conversationId: conversationId)
        } label: {
            chatRowLinkLabel(
                conversation: conversation,
                name: name,
                isGroup: isGroup,
                preview: preview,
                isOtherOnline: isOtherOnline,
                lastSeen: lastSeen,
                isCallStarting: isAudioLoading || isVideoLoading
            )
        }
        .disabled(conversationId.isEmpty)
        .accessibilityLabel(
            chatRowConversationLinkLabel(
                name: name,
                conversation: conversation,
                preview: preview,
                lastSeen: lastSeen
            )
        )
        .accessibilityHint("Opens this conversation. Swipe left or touch and hold for call options.")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                Task { await viewModel.startCall(conversation: conversation, user: user, isVideo: true) }
            } label: {
                Label("Video", systemImage: "video.fill")
            }
            .tint(.indigo)
            .disabled(callsDisabled)

            Button {
                Task { await viewModel.startCall(conversation: conversation, user: user, isVideo: false) }
            } label: {
                Label("Call", systemImage: "phone.fill")
            }
            .tint(ChatPalette.brand)
            .disabled(callsDisabled)
        }
        .contextMenu {
            Button {
                Task { await viewModel.startCall(conversation: conversation, user: user, isVideo: false) }
            } label: {
                Label(isGroup ? "Group voice call" : "Voice call", systemImage: "phone")
            }
            .disabled(callsDisabled)

            Button {
                Task { await viewModel.startCall(conversation: conversation, user: user, isVideo: true) }
            } label: {
                Label(isGroup ? "Group video call" : "Video call", systemImage: "video")
            }
            .disabled(callsDisabled)

            if let callFromListDisabledReason {
                Text(callFromListDisabledReason)
            }
        }
        .accessibilityAction(named: isGroup ? "Voice call with \(name)" : "Call \(name)") {
            guard !callsDisabled else { return }
            Task { await viewModel.startCall(conversation: conversation, user: user, isVideo: false) }
        }
        .accessibilityAction(named: "Video call with \(name)") {
            guard !callsDisabled else { return }
            Task { await viewModel.startCall(conversation: conversation, user: user, isVideo: true) }
        }
    }

    @ViewBuilder
    private func chatRowLinkLabel(
        conversation: ChatConversationRecord,
        name: String,
        isGroup: Bool,
        preview: ChatMessageRecord?,
        isOtherOnline: Bool,
        lastSeen: String?,
        isCallStarting: Bool
    ) -> some View {
        let hasUnread = isUnread(preview)
        let callLine = newerCallLine(conversation: conversation, preview: preview)
        let highlightsActivity = hasUnread || (callLine?.isMissedIncoming ?? false)
        let activityTint: Color = callLine?.isMissedIncoming == true ? .red : ChatPalette.brand

        HStack(spacing: 13) {
            ZStack(alignment: .bottomTrailing) {
                avatarBadge(
                    name: name,
                    urlString: isGroup ? conversation.groupPhotoUrl : conversation.otherParticipantProfilePicUrl,
                    fallbackSystemImage: isGroup ? "person.3.fill" : "person.circle.fill",
                    accent: isGroup ? .indigo : ChatPalette.brand,
                    size: 54
                )
                if isOtherOnline {
                    ChatOnlineDot(size: 14, ringColor: Color(.secondarySystemGroupedBackground))
                        .offset(x: 1, y: 1)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(name)
                        .font(.body.weight(hasUnread ? .bold : .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let timestamp = latestActivityDate(conversation: conversation, preview: preview) {
                        Text(ChatDateLabel.listTimestamp(for: timestamp))
                            .font(.caption.weight(highlightsActivity ? .semibold : .regular))
                            .foregroundStyle(highlightsActivity ? activityTint : Color.secondary)
                            .monospacedDigit()
                    }
                }

                HStack(alignment: .center, spacing: 6) {
                    chatRowPreviewLine(
                        conversation: conversation,
                        isGroup: isGroup,
                        preview: preview,
                        lastSeen: lastSeen,
                        callLine: callLine
                    )
                    Spacer(minLength: 4)
                    if isCallStarting {
                        ProgressView()
                            .controlSize(.mini)
                    } else if hasUnread {
                        Text("New")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(ChatPalette.brand))
                            .accessibilityLabel("Unread")
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func chatRowPreviewLine(
        conversation: ChatConversationRecord,
        isGroup: Bool,
        preview: ChatMessageRecord?,
        lastSeen: String?,
        callLine: ChatRowCallLine?
    ) -> some View {
        if let callLine {
            HStack(spacing: 5) {
                Image(systemName: callLine.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(callLine.tint)
                Text(callLine.text)
                    .foregroundStyle(callLine.isMissedIncoming ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
            .font(.subheadline)
        } else if let preview {
            let isMine = preview.senderId == user.uid
            let deleted = preview.isDeleted == true
            let text = (preview.messageText ?? preview.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let media = listMediaKind(for: preview)
            let senderFirstName = preview.senderDisplayName?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: " ")
                .first
                .map(String.init) ?? ""
            let prefix = (isGroup && !isMine && !senderFirstName.isEmpty) ? "\(senderFirstName): " : ""

            HStack(spacing: 4) {
                if isMine && !deleted {
                    ChatTicksView(
                        state: previewTickState(message: preview, conversation: conversation),
                        tint: .secondary,
                        height: 10
                    )
                }
                if deleted {
                    Image(systemName: "nosign")
                    Text(isMine ? "You deleted this message" : "This message was deleted")
                        .italic()
                        .lineLimit(1)
                } else {
                    if !prefix.isEmpty {
                        Text(prefix)
                            .foregroundStyle(.primary.opacity(0.75))
                    }
                    if let media {
                        Image(systemName: media.icon)
                    }
                    Text(text.isEmpty ? (media?.label ?? conversation.lastMessageText ?? "Open conversation") : text)
                        .lineLimit(1)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else {
            Text(lastSeen.map { "Last seen \($0)" } ?? (conversation.lastMessageText ?? "Open conversation"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func isUnread(_ preview: ChatMessageRecord?) -> Bool {
        guard let preview, preview.senderId != user.uid, preview.isDeleted != true else { return false }
        return preview.readBy?[user.uid] == nil
    }

    private func listMediaKind(for message: ChatMessageRecord) -> (icon: String, label: String)? {
        let type = [message.mediaType, message.messageType]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()
        if type.contains("image") { return ("camera.fill", "Photo") }
        if type.contains("video") { return ("video.fill", "Video") }
        if type.contains("audio") { return ("mic.fill", "Voice message") }
        return nil
    }

    private func previewTickState(message: ChatMessageRecord, conversation: ChatConversationRecord) -> ChatTickState {
        let otherUid = conversation.otherParticipantId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasOther = !otherUid.isEmpty
        if hasOther && message.readBy?[otherUid] != nil { return .read }
        let delivered = hasOther && message.deliveredTo?[otherUid] != nil
        if delivered || viewModel.isUserOnline(conversation.otherParticipantId) { return .delivered }
        return .sent
    }

    @ViewBuilder
    private func callRow(_ group: CallHistoryDisplayGroup) -> some View {
        let call = group.representative
        let isVideo = (call.type ?? call.callType ?? "").lowercased() == "video"
        let isGroup = call.isGroupCall ?? call.isGroup ?? false
        let chatId = call.chatId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasChatId = !chatId.isEmpty
        let hasPeerUid = !(call.peerUid?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let canRedial = hasChatId || (!isGroup && hasPeerUid)
        let isRedialLoading = viewModel.isInitiatingCallRedial(
            call: call,
            isVideo: isVideo,
            redialSourceId: group.id
        )
        let isDeleting = callsViewModel.isDeletingCallGroup(group)
        let matchingConversation = hasChatId
            ? viewModel.conversations.first { $0.id?.trimmingCharacters(in: .whitespacesAndNewlines) == chatId }
            : nil
        let photoUrl = isGroup
            ? matchingConversation?.groupPhotoUrl
            : matchingConversation?.otherParticipantProfilePicUrl

        CallActivityCard(
            call: call,
            missedCallCount: group.missedCallCount,
            photoUrl: photoUrl,
            canRedial: canRedial,
            isRedialLoading: isRedialLoading,
            isDeleting: isDeleting,
            onRedial: canRedial ? {
                Task {
                    await viewModel.startCallFromLog(
                        conversationId: call.chatId,
                        peerUid: call.peerUid,
                        peerName: call.peerName ?? call.groupName,
                        user: user,
                        isVideo: isVideo,
                        redialSourceId: group.id
                    )
                }
            } : nil,
            onOpenChat: hasChatId ? {
                viewModel.routeToConversation = ConversationRoute(id: chatId)
            } : nil,
            onDelete: {
                Task { await callsViewModel.deleteCallGroup(group, user: user) }
            }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task { await callsViewModel.deleteCallGroup(group, user: user) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(isDeleting)

            if hasChatId {
                Button {
                    viewModel.routeToConversation = ConversationRoute(id: chatId)
                } label: {
                    Label("Message", systemImage: "message.fill")
                }
                .tint(.indigo)
            }
        }
    }

    @ViewBuilder
    private func avatarBadge(
        name: String,
        urlString: String?,
        fallbackSystemImage: String,
        accent: Color,
        size: CGFloat = 44
    ) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    avatarFallback(name: name, fallbackSystemImage: fallbackSystemImage, accent: accent, size: size)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(accent.opacity(0.18), lineWidth: 1)
            )
        } else {
            avatarFallback(name: name, fallbackSystemImage: fallbackSystemImage, accent: accent, size: size)
        }
    }

    @ViewBuilder
    private func avatarFallback(
        name: String,
        fallbackSystemImage: String,
        accent: Color,
        size: CGFloat
    ) -> some View {
        let initials = avatarInitials(for: name)
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.82), accent.opacity(0.42)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if initials.isEmpty {
                Image(systemName: fallbackSystemImage)
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            Circle()
                .stroke(Color.white.opacity(0.3), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var createGroupSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SocialInboxSectionIntroCard(
                    title: "Start a Group Collection",
                    subtitle: "Name the room, seed the first message, and choose the people who should be part of the circle.",
                    iconName: "person.3.sequence.fill",
                    accent: .blue,
                    secondaryAccent: .teal
                )

                VStack(alignment: .leading, spacing: 12) {
                    Text("Group Details")
                        .font(.headline.weight(.semibold))

                    TextField("Group name", text: $viewModel.groupNameDraft)
                        .textInputAutocapitalization(.words)

                    TextField("Initial message (optional)", text: $viewModel.groupMessageDraft, axis: .vertical)
                        .lineLimit(2...4)
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.blue.opacity(0.14), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Select Members")
                            .font(.headline.weight(.semibold))
                        Spacer()
                        Text(viewModel.selectedGroupMembers.count < 2
                            ? "Pick at least 2"
                            : "\(viewModel.selectedGroupMembers.count) selected")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)

                        TextField("Search contacts", text: $groupMemberQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if !groupMemberQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                groupMemberQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )

                    if !viewModel.selectedGroupMembers.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(viewModel.selectedGroupMembers) { member in
                                    HStack(spacing: 8) {
                                        avatarBadge(
                                            name: member.name,
                                            urlString: member.profileImageUrl,
                                            fallbackSystemImage: "person.circle.fill",
                                            accent: ChatPalette.brand,
                                            size: 34
                                        )
                                        Text(member.name)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(ChatPalette.brand.opacity(0.12))
                                    )
                                }
                            }
                        }
                    }

                    if viewModel.isLoadingGroupContacts && filteredGroupContacts.isEmpty {
                        ProgressView("Loading contacts...")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if filteredGroupContacts.isEmpty {
                        Text("No contacts found.")
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(filteredGroupContacts) { member in
                                let isSelected = viewModel.selectedGroupMemberIds.contains(member.uid)
                                Button {
                                    viewModel.toggleGroupMember(member.uid)
                                } label: {
                                    HStack(spacing: 12) {
                                        avatarBadge(
                                            name: member.name,
                                            urlString: member.profileImageUrl,
                                            fallbackSystemImage: "person.circle.fill",
                                            accent: isSelected ? ChatPalette.brand : .blue,
                                            size: 46
                                        )

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(member.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)

                                            if !member.email.isEmpty {
                                                Text(member.email)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            } else if !member.username.isEmpty {
                                                Text(member.username)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer()

                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(isSelected ? ChatPalette.brand : .secondary)
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(isSelected ? ChatPalette.brand.opacity(0.10) : Color(.secondarySystemBackground))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke((isSelected ? ChatPalette.brand : Color.blue).opacity(0.16), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.blue.opacity(0.14), lineWidth: 1)
                )
            }
            .padding(16)
        }
        .scrollContentBackground(.hidden)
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
        .navigationTitle("New Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") {
                    showCreateGroupSheet = false
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        await viewModel.createGroup(user: user)
                        if viewModel.errorMessage == nil {
                            showCreateGroupSheet = false
                        }
                    }
                } label: {
                    if viewModel.isCreatingGroup {
                        ProgressView()
                    } else {
                        Text("Create")
                    }
                }
                .disabled(!viewModel.canCreateGroup)
            }
        }
    }

    private var filteredGroupContacts: [DirectoryUserRecord] {
        let cleanQuery = groupMemberQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return viewModel.groupContacts }
        return viewModel.groupContacts.filter { record in
            record.name.lowercased().contains(cleanQuery)
                || record.email.lowercased().contains(cleanQuery)
                || record.username.lowercased().contains(cleanQuery)
                || record.phoneNumber.lowercased().contains(cleanQuery)
        }
    }

    private var selectedTab: SocialInboxTab {
        get { SocialInboxTab(rawValue: selectedTabRaw) ?? .chats }
        nonmutating set { selectedTabRaw = newValue.rawValue }
    }

    private var selectedTabBinding: Binding<SocialInboxTab> {
        Binding(
            get: { selectedTab },
            set: { selectedTab = $0 }
        )
    }

    private var heroAvatarEntries: [SocialInboxAvatarEntry] {
        switch selectedTab {
        case .chats:
            let directEntries = viewModel.filteredConversations.prefix(4).map { conversation in
                let isGroup = conversation.isGroupChat
                let rawGroupName = (conversation.groupName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawDisplayName = (conversation.otherParticipantName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = isGroup
                    ? (rawGroupName.isEmpty ? "Group" : rawGroupName)
                    : (rawDisplayName.isEmpty ? "Member" : rawDisplayName)
                return SocialInboxAvatarEntry(
                    id: conversation.id ?? name,
                    title: name,
                    urlString: isGroup ? conversation.groupPhotoUrl : conversation.otherParticipantProfilePicUrl,
                    fallbackSystemImage: isGroup ? "person.3.fill" : "person.crop.circle.fill",
                    accent: isGroup ? .blue : .indigo
                )
            }
            return directEntries.isEmpty
                ? [SocialInboxAvatarEntry(id: "chat-default", title: "Chats", urlString: nil, fallbackSystemImage: "bubble.left.and.bubble.right.fill", accent: .blue)]
                : directEntries
        case .invitations:
            let inviteEntries = viewModel.filteredInvitations.prefix(4).map { invite in
                let name = (invite.senderName ?? invite.inviterName ?? "Invite")
                let sourceStyle = invitationSourceStyle(invite.source ?? "chat")
                return SocialInboxAvatarEntry(
                    id: invite.id ?? "\(name)-\((invite.senderId ?? "invite"))",
                    title: name,
                    urlString: invite.senderProfileImageUrl,
                    fallbackSystemImage: "envelope.open.fill",
                    accent: sourceStyle.tint
                )
            }
            return inviteEntries.isEmpty
                ? [SocialInboxAvatarEntry(id: "invite-default", title: "Invites", urlString: nil, fallbackSystemImage: "envelope.open.fill", accent: .orange)]
                : inviteEntries
        case .calls:
            let callEntries = callsViewModel.filteredCallLogs.prefix(4).map { call in
                let name = (call.peerName ?? call.groupName ?? "Call")
                let isVideo = ((call.type ?? call.callType ?? "").lowercased() == "video")
                return SocialInboxAvatarEntry(
                    id: call.id ?? "\(name)-\((call.chatId ?? call.peerUid ?? "call"))",
                    title: name,
                    urlString: nil,
                    fallbackSystemImage: isVideo ? "video.fill" : "phone.fill",
                    accent: isVideo ? .indigo : .red
                )
            }
            return callEntries.isEmpty
                ? [SocialInboxAvatarEntry(id: "call-default", title: "Calls", urlString: nil, fallbackSystemImage: "phone.fill", accent: .red)]
                : callEntries
        }
    }

    private var spotlightItems: [SocialInboxSpotlightItem] {
        switch selectedTab {
        case .chats:
            let groups = viewModel.conversations.filter { $0.isGroupChat }.count
            let direct = max(0, viewModel.conversations.count - groups)
            let liveNow = viewModel.conversations.filter {
                !$0.isGroupChat && viewModel.isUserOnline($0.otherParticipantId)
            }.count
            return [
                SocialInboxSpotlightItem(
                    id: "chat-direct",
                    title: "\(direct)",
                    subtitle: "Direct lines",
                    detail: "One-to-one threads ready for quick follow-up.",
                    accent: .blue,
                    secondaryAccent: .indigo,
                    systemImage: "person.2.fill"
                ),
                SocialInboxSpotlightItem(
                    id: "chat-groups",
                    title: "\(groups)",
                    subtitle: "Group circles",
                    detail: "Shared rooms for calls, planning, and ongoing updates.",
                    accent: .teal,
                    secondaryAccent: .blue,
                    systemImage: "person.3.sequence.fill"
                ),
                SocialInboxSpotlightItem(
                    id: "chat-live",
                    title: "\(liveNow)",
                    subtitle: "Live now",
                    detail: "People currently online and easiest to reach in the moment.",
                    accent: ChatPalette.brand,
                    secondaryAccent: .teal,
                    systemImage: "dot.radiowaves.left.and.right"
                )
            ]
        case .invitations:
            return [
                SocialInboxSpotlightItem(
                    id: "invite-pending",
                    title: "\(invitationCount(for: .pending))",
                    subtitle: "Pending",
                    detail: "Requests waiting for a yes or no.",
                    accent: .orange,
                    secondaryAccent: .pink,
                    systemImage: "clock.fill"
                ),
                SocialInboxSpotlightItem(
                    id: "invite-accepted",
                    title: "\(invitationCount(for: .accepted))",
                    subtitle: "Received",
                    detail: "Invites that already became active connections.",
                    accent: ChatPalette.brand,
                    secondaryAccent: .teal,
                    systemImage: "checkmark.circle.fill"
                ),
                SocialInboxSpotlightItem(
                    id: "invite-blind-date",
                    title: "\(blindDateInvitationCount)",
                    subtitle: "Blind date",
                    detail: "Higher-intent invites worth reviewing quickly.",
                    accent: .purple,
                    secondaryAccent: .pink,
                    systemImage: "sparkles"
                )
            ]
        case .calls:
            let videoCount = callsViewModel.callLogs.filter { (($0.type ?? $0.callType ?? "").lowercased() == "video") }.count
            let voiceCount = max(0, callsViewModel.callLogs.count - videoCount)
            return [
                SocialInboxSpotlightItem(
                    id: "call-missed",
                    title: "\(callsViewModel.missedCount)",
                    subtitle: "Missed",
                    detail: "Callbacks that need attention first.",
                    accent: .red,
                    secondaryAccent: .orange,
                    systemImage: "phone.down.fill"
                ),
                SocialInboxSpotlightItem(
                    id: "call-voice",
                    title: "\(voiceCount)",
                    subtitle: "Voice",
                    detail: "Audio calls logged across direct and group chats.",
                    accent: .blue,
                    secondaryAccent: .teal,
                    systemImage: "phone.fill"
                ),
                SocialInboxSpotlightItem(
                    id: "call-video",
                    title: "\(videoCount)",
                    subtitle: "Video",
                    detail: "Camera sessions ready for a quick redial.",
                    accent: .indigo,
                    secondaryAccent: .purple,
                    systemImage: "video.fill"
                )
            ]
        }
    }

    private var heroCollectionLabel: String {
        switch selectedTab {
        case .chats:
            return "Live threads"
        case .invitations:
            return "Reply queue"
        case .calls:
            return "Dial-back deck"
        }
    }

    private var heroCollectionSummary: String {
        switch selectedTab {
        case .chats:
            return "Your inbox is organized like a set of active conversation collections, so the people and rooms with momentum stay easiest to reopen."
        case .invitations:
            return "Incoming requests stay bundled into a smaller review surface, which makes it easier to decide quickly without the screen feeling noisy."
        case .calls:
            return "Call activity is grouped into a tight follow-up deck, with missed sessions and fast redial paths surfaced before older records."
        }
    }

    private var spotlightTitle: String {
        switch selectedTab {
        case .chats:
            return "Quick Signals"
        case .invitations:
            return "Decision Deck"
        case .calls:
            return "Redial Priorities"
        }
    }

    private var spotlightSubtitle: String {
        switch selectedTab {
        case .chats:
            return "A quick read on what is active before you drop into the list."
        case .invitations:
            return "Compact summaries for the requests most likely to convert into a conversation."
        case .calls:
            return "The clearest next moves before you open the full call log."
        }
    }

    private var spotlightBadgeTitle: String {
        switch selectedTab {
        case .chats:
            return "Curated"
        case .invitations:
            return "Actionable"
        case .calls:
            return "Fast follow-up"
        }
    }

    private var spotlightBadgeIcon: String {
        switch selectedTab {
        case .chats:
            return "square.stack.3d.up.fill"
        case .invitations:
            return "checkmark.message.fill"
        case .calls:
            return "phone.connection.fill"
        }
    }

    private var blindDateInvitationCount: Int {
        viewModel.invitations.filter { invitation in
            let source = (invitation.source ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return source == "blind date" || source == "blind_date"
        }.count
    }

    private func invitationCount(for filter: InvitationStatusFilter) -> Int {
        viewModel.invitations.filter { invitation in
            let status = (invitation.status ?? "pending")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch status {
            case "pending":
                return filter == .pending
            case "accepted", "received", "approved", "matched":
                return filter == .accepted
            case "declined", "rejected":
                return filter == .declined
            default:
                return filter == .all
            }
        }.count
    }

    private func invitationActionLabel(for invite: UserInvitationRecord) -> String {
        let source = invitationSourceStyle(invite.source ?? "chat").title
        if viewModel.invitationShowsAcceptDecline(invite) {
            return "Reply to this \(source.lowercased()) invitation here and open the conversation instantly once it is accepted."
        }
        return "This \(source.lowercased()) request has already moved through the inbox and now lives in your recent activity."
    }

    private func statusDetailLabel(for invite: UserInvitationRecord) -> String {
        let style = invitationStatusStyle(invite.status)
        switch style.title {
        case "Received":
            return "You already opened this connection."
        case "Declined":
            return "This request was declined and archived."
        case "Matched":
            return "This invitation became a match."
        default:
            return "This request is still active."
        }
    }

    private func avatarInitials(for name: String) -> String {
        let words = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
        let letters = words.prefix(2).compactMap { $0.first }
        return String(letters).uppercased()
    }

    private var inboxAccentColor: Color {
        switch selectedTab {
        case .chats:
            return .blue
        case .invitations:
            return .orange
        case .calls:
            return .red
        }
    }

    private var inboxHeroGradient: [Color] {
        switch selectedTab {
        case .chats:
            return [Color.blue.opacity(0.13), Color.teal.opacity(0.10)]
        case .invitations:
            return [Color.orange.opacity(0.14), Color.pink.opacity(0.10)]
        case .calls:
            return [Color.red.opacity(0.14), Color.indigo.opacity(0.10)]
        }
    }

    private struct StatusStyle {
        let title: String
        let tint: Color
        let background: Color
        let iconName: String
    }

    @ViewBuilder
    private func statusBadge(_ title: String, tint: Color, background: Color) -> some View {
        statusBadge(title, tint: tint, background: background, iconName: nil)
    }

    @ViewBuilder
    private func statusBadge(_ title: String, tint: Color, background: Color, iconName: String?) -> some View {
        HStack(spacing: 5) {
            if let iconName, !iconName.isEmpty {
                Image(systemName: iconName)
                    .font(.caption2.weight(.bold))
            }
            Text(title)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(background))
    }

    @ViewBuilder
    private func compactMetaChip(_ title: String, tint: Color, background: Color, iconName: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.caption2.weight(.semibold))
            Text(title)
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(background))
    }

    @ViewBuilder
    private func statusBanner(message: String, tint: Color, iconName: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(tint.opacity(0.12))
                )

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
    }

    private func invitationSourceStyle(_ source: String) -> StatusStyle {
        let normalized = source
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "blind date", "blind_date":
            return StatusStyle(title: "Blind Date", tint: .purple, background: Color.purple.opacity(0.12), iconName: "sparkles")
        case "legacy":
            return StatusStyle(title: "Legacy", tint: .gray, background: Color.gray.opacity(0.14), iconName: "clock.arrow.circlepath")
        default:
            return StatusStyle(title: "Chat", tint: .indigo, background: Color.indigo.opacity(0.12), iconName: "bubble.left.and.bubble.right.fill")
        }
    }

    private func invitationStatusStyle(_ rawStatus: String?) -> StatusStyle {
        let normalized = (rawStatus ?? "pending")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "accepted", "received", "approved":
            return StatusStyle(title: "Received", tint: ChatPalette.brand, background: ChatPalette.brand.opacity(0.14), iconName: "checkmark.circle.fill")
        case "declined", "rejected":
            return StatusStyle(title: "Declined", tint: .red, background: Color.red.opacity(0.14), iconName: "xmark.circle.fill")
        case "matched":
            return StatusStyle(title: "Matched", tint: .purple, background: Color.purple.opacity(0.14), iconName: "heart.fill")
        default:
            return StatusStyle(title: "Pending", tint: .orange, background: Color.orange.opacity(0.14), iconName: "clock.fill")
        }
    }

    private func callDirectionStyle(_ rawDirection: String?) -> StatusStyle {
        let normalized = (rawDirection ?? "unknown")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "incoming":
            return StatusStyle(title: "Received", tint: ChatPalette.brand, background: ChatPalette.brand.opacity(0.14), iconName: "arrow.down.left")
        case "outgoing":
            return StatusStyle(title: "Dialed", tint: .blue, background: Color.blue.opacity(0.14), iconName: "arrow.up.right")
        case "missed":
            return StatusStyle(title: "Missed", tint: .red, background: Color.red.opacity(0.14), iconName: "phone.down.fill")
        default:
            return StatusStyle(title: "Unknown", tint: .gray, background: Color.gray.opacity(0.14), iconName: "questionmark.circle")
        }
    }

    private func callStatusStyle(_ rawStatus: String?) -> StatusStyle {
        let normalized = (rawStatus ?? "unknown")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "received", "connected", "answered":
            return StatusStyle(title: "Received", tint: ChatPalette.brand, background: ChatPalette.brand.opacity(0.14), iconName: "checkmark.circle.fill")
        case "missed":
            return StatusStyle(title: "Missed", tint: .red, background: Color.red.opacity(0.14), iconName: "phone.down.fill")
        case "dialed", "outgoing":
            return StatusStyle(title: "Dialed", tint: .blue, background: Color.blue.opacity(0.14), iconName: "phone.arrow.up.right.fill")
        case "pending":
            return StatusStyle(title: "Pending", tint: .orange, background: Color.orange.opacity(0.14), iconName: "clock.fill")
        case "rejected", "declined", "failed":
            return StatusStyle(title: "Rejected", tint: .red, background: Color.red.opacity(0.14), iconName: "xmark.circle.fill")
        default:
            return StatusStyle(title: "Unknown", tint: .gray, background: Color.gray.opacity(0.14), iconName: "questionmark.circle")
        }
    }

    private var countSummary: String {
        switch selectedTab {
        case .chats:
            return "Showing \(viewModel.filteredConversations.count) of \(viewModel.conversations.count) chats"
        case .invitations:
            return "Showing \(viewModel.filteredInvitations.count) invitations"
        case .calls:
            return "Showing \(callsViewModel.displayedCallGroups.count) of \(callsViewModel.filteredCallGroups.count) call entries"
        }
    }

    private var heroEyebrow: String {
        switch selectedTab {
        case .chats:
            return "Social Inbox"
        case .invitations:
            return "Pending Replies"
        case .calls:
            return "Call Activity"
        }
    }

    private var heroTitle: String {
        switch selectedTab {
        case .chats:
            return "Keep conversations moving"
        case .invitations:
            return "Review invitations quickly"
        case .calls:
            return "Stay on top of call follow-ups"
        }
    }

    private var heroSubtitle: String {
        switch selectedTab {
        case .chats:
            return "Jump back into active chats, create groups, or start a voice or video call."
        case .invitations:
            return "Accept, decline, and track social requests without leaving the inbox."
        case .calls:
            return "Redial missed connections and reopen the related chat in one place."
        }
    }

    private var heroIconName: String {
        switch selectedTab {
        case .chats:
            return "bubble.left.and.bubble.right.fill"
        case .invitations:
            return "envelope.open.fill"
        case .calls:
            return "phone.arrow.up.right.fill"
        }
    }

    private var heroMicroTagTitle: String {
        switch selectedTab {
        case .chats:
            return "Fast follow-ups"
        case .invitations:
            return "Clear next steps"
        case .calls:
            return "Missed call focus"
        }
    }

    private var heroMicroTagIcon: String {
        switch selectedTab {
        case .chats:
            return "bolt.horizontal.fill"
        case .invitations:
            return "checkmark.message.fill"
        case .calls:
            return "phone.down.waves.left.and.right"
        }
    }

    private var heroMicroTagSecondaryTitle: String {
        switch selectedTab {
        case .chats:
            return "Group-ready"
        case .invitations:
            return "Review-ready"
        case .calls:
            return "Quick redial"
        }
    }

    private var heroSecondaryTagTint: Color {
        switch selectedTab {
        case .chats:
            return .teal
        case .invitations:
            return .pink
        case .calls:
            return .indigo
        }
    }

    private var filterSummary: String {
        switch selectedTab {
        case .chats:
            return "Chat focus"
        case .invitations:
            return viewModel.invitationFilter == .all ? "All invitations" : "\(viewModel.invitationFilter.title) only"
        case .calls:
            return "\(callsViewModel.selectedFilter.title) calls"
        }
    }

    private var filterSummaryIcon: String {
        switch selectedTab {
        case .chats:
            return "slider.horizontal.3"
        case .invitations:
            return "envelope.badge"
        case .calls:
            return "phone.badge.waveform"
        }
    }

    private var activeErrorMessage: String? {
        viewModel.errorMessage ?? callsViewModel.errorMessage
    }

    private func clearErrors() {
        viewModel.errorMessage = nil
        callsViewModel.errorMessage = nil
    }

    private func chatRowConversationLinkLabel(
        name: String,
        conversation: ChatConversationRecord,
        preview: ChatMessageRecord?,
        lastSeen: String?
    ) -> String {
        var pieces: [String] = [name]
        if let callLine = newerCallLine(conversation: conversation, preview: preview) {
            pieces.append(callLine.text)
        } else if let preview {
            let raw = (preview.messageText ?? preview.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                pieces.append(preview.senderId == user.uid ? "You: \(raw)" : raw)
            } else {
                pieces.append("Recent activity")
            }
        } else if let lastSeen {
            pieces.append("Last seen \(lastSeen)")
        } else {
            pieces.append("Open conversation")
        }
        if let ts = latestActivityDate(conversation: conversation, preview: preview) {
            pieces.append(ts.formatted(date: .omitted, time: .shortened))
        }
        return pieces.joined(separator: ". ")
    }

    private func lastMessageDate(conversation: ChatConversationRecord, preview: ChatMessageRecord?) -> Date? {
        let candidates = [conversation.lastMessageTimestamp?.dateValue(), preview?.timestamp?.dateValue()]
        return candidates.compactMap { $0 }.max()
    }

    private func latestActivityDate(conversation: ChatConversationRecord, preview: ChatMessageRecord?) -> Date? {
        let candidates = [
            lastMessageDate(conversation: conversation, preview: preview),
            conversation.lastCallTimestamp?.dateValue()
        ]
        return candidates.compactMap { $0 }.max()
    }

    /// The row previews the last call only when it happened after the last message.
    private func newerCallLine(conversation: ChatConversationRecord, preview: ChatMessageRecord?) -> ChatRowCallLine? {
        guard let callDate = conversation.lastCallTimestamp?.dateValue() else { return nil }
        if let messageDate = lastMessageDate(conversation: conversation, preview: preview), messageDate >= callDate {
            return nil
        }
        return ChatRowCallLine(conversation: conversation, currentUid: user.uid, callDate: callDate)
    }

    private func callSummary(_ call: CallLogRecord) -> String {
        let scope = (call.isGroupCall ?? call.isGroup ?? false) ? "Group" : "Direct"
        let directionRaw = (call.direction ?? "unknown")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let directionLabel: String
        switch directionRaw {
        case "incoming":
            directionLabel = "Received"
        case "outgoing":
            directionLabel = "Dialed"
        case "missed":
            directionLabel = "Missed"
        default:
            directionLabel = directionRaw.capitalized
        }

        let status = (call.status ?? "unknown")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
        let type = ((call.type ?? call.callType ?? "audio")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "video") ? "Video" : "Voice"
        return "\(scope) \(directionLabel) \(type) - \(status)"
    }
}

private struct SocialInboxAvatarEntry: Identifiable {
    let id: String
    let title: String
    let urlString: String?
    let fallbackSystemImage: String
    let accent: Color
}

private struct SocialInboxSpotlightItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let accent: Color
    let secondaryAccent: Color
    let systemImage: String
}

private struct SocialInboxAvatarStack: View {
    let entries: [SocialInboxAvatarEntry]

    var body: some View {
        HStack(spacing: -10) {
            ForEach(Array(entries.prefix(4).enumerated()), id: \.element.id) { index, entry in
                SocialInboxMiniAvatar(entry: entry)
                    .offset(y: index.isMultiple(of: 2) ? 0 : 8)
            }
        }
        .padding(.trailing, 6)
    }
}

private struct SocialInboxMiniAvatar: View {
    let entry: SocialInboxAvatarEntry

    var body: some View {
        Group {
            if let urlString = entry.urlString,
               let url = URL(string: urlString),
               !urlString.isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        fallbackAvatar
                    }
                }
            } else {
                fallbackAvatar
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(Color(.systemBackground), lineWidth: 2)
        )
    }

    private var fallbackAvatar: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [entry.accent.opacity(0.88), entry.accent.opacity(0.48)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Text(initials)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
        }
    }

    private var initials: String {
        let words = entry.title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
        let letters = words.prefix(2).compactMap { $0.first }
        if letters.isEmpty {
            return entry.fallbackSystemImage == "phone.fill" ? "C" : "M"
        }
        return String(letters).uppercased()
    }
}

private struct SocialInboxSpotlightCard: View {
    let item: SocialInboxSpotlightItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(item.subtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.accent)
                }

                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [item.accent.opacity(0.9), item.secondaryAccent.opacity(0.8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 38, height: 38)
                    Image(systemName: item.systemImage)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }

            Text(item.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 210, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [item.accent.opacity(0.10), Color(.secondarySystemBackground)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(item.accent.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: item.accent.opacity(0.08), radius: 10, x: 0, y: 5)
    }
}

private struct SocialInboxSectionIntroCard: View {
    let title: String
    let subtitle: String
    let iconName: String
    let accent: Color
    let secondaryAccent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.92), secondaryAccent.opacity(0.84)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 52, height: 52)

                Image(systemName: iconName)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(accent.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct SocialInboxSearchBar: View {
    let selectedTab: SocialInboxTab
    @Binding var chatQuery: String
    @Binding var callsQuery: String

    private var placeholder: String {
        switch selectedTab {
        case .chats: return "Search chats…"
        case .invitations: return "Search invitations…"
        case .calls: return "Search calls…"
        }
    }

    private var binding: Binding<String> {
        switch selectedTab {
        case .calls:
            return $callsQuery
        case .chats, .invitations:
            return $chatQuery
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField(placeholder, text: binding)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            if !binding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    binding.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct SocialInboxEmptyState: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.10))
                    .frame(width: 58, height: 58)

                Image(systemName: systemImage)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.blue)
            }

            Text(title)
                .font(.headline.weight(.semibold))

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}

private struct SocialInboxSkeletonList: View {
    @State private var isAnimating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { _ in
                skeletonRow
            }
        }
        .onAppear {
            if !reduceMotion {
                isAnimating = true
            }
        }
        .accessibilityHidden(true)
    }

    private var skeletonRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 180, height: 12)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 240, height: 10)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .overlay {
            if !reduceMotion {
                shimmerOverlay.mask(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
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
