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
    @StateObject private var viewModel = ConversationsListViewModel()
    @StateObject private var callsViewModel = CallHistoryViewModel()
    @State private var selectedTab: SocialInboxTab = .chats
    @State private var showCreateGroupSheet = false
    @State private var showAIAssistant = false
    @State private var groupMemberQuery = ""

    var body: some View {
        List {
            Section {
                inboxHeroSection
            }

            Section {
                Picker("Inbox", selection: $selectedTab) {
                    Text("Chats").tag(SocialInboxTab.chats)
                    Text("Invitations (\(viewModel.pendingInvitationCount))").tag(SocialInboxTab.invitations)
                    Text("Calls (\(callsViewModel.missedCount) missed)").tag(SocialInboxTab.calls)
                }
                .pickerStyle(.segmented)
                .tint(inboxAccentColor)

                SocialInboxSearchBar(selectedTab: selectedTab, chatQuery: $viewModel.query, callsQuery: $callsViewModel.query)

                if selectedTab == .invitations {
                    Picker("Invitation Status", selection: $viewModel.invitationFilter) {
                        ForEach(InvitationStatusFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(inboxAccentColor)
                }

                if selectedTab == .calls {
                    Picker("Type", selection: $callsViewModel.selectedFilter) {
                        ForEach(CallHistoryFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(inboxAccentColor)

                    Picker("Direction", selection: $callsViewModel.directionFilter) {
                        ForEach(CallDirectionFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Text(countSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let status = viewModel.statusMessage, !status.isEmpty {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let status = callsViewModel.statusMessage, !status.isEmpty, selectedTab == .calls {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            switch selectedTab {
            case .chats:
                chatsSection
            case .invitations:
                invitationsSection
            case .calls:
                callsSection
            }
        }
        .scrollContentBackground(.hidden)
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
        .listStyle(.insetGrouped)
        .navigationTitle("Social Inbox")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAIAssistant = true
                } label: {
                    Image(systemName: "sparkles")
                }
            }
        }
        .task {
            async let conv = viewModel.refresh(user: user)
            async let calls = callsViewModel.refresh(user: user)
            async let contacts = viewModel.refreshGroupContacts(user: user)
            _ = await (conv, calls, contacts)
        }
        .refreshable {
            async let conv = viewModel.refresh(user: user)
            async let calls = callsViewModel.refresh(user: user)
            async let contacts = viewModel.refreshGroupContacts(user: user)
            _ = await (conv, calls, contacts)
        }
        .sheet(item: $viewModel.routeToConversation) { route in
            NavigationStack {
                ConversationDetailView(user: user, conversationId: route.id)
            }
        }
        .sheet(isPresented: $showCreateGroupSheet, onDismiss: {
            groupMemberQuery = ""
            viewModel.resetCreateGroupDraft()
        }) {
            NavigationStack {
                createGroupSheet
            }
        }
        .sheet(isPresented: $showAIAssistant) {
            NavigationStack {
                AIAssistantView()
                    .navigationTitle("AI Assistant")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .alert("Error", isPresented: Binding(
            get: { activeErrorMessage != nil },
            set: { if !$0 { clearErrors() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(activeErrorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var inboxHeroSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Messages")
                        .font(.title3.weight(.semibold))
                    Text("Stay connected across chats, invitations, and calls.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)
            }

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
    private var groupChatsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Group Chats")
                        .font(.headline)
                    Text("Create a group, invite members, and start audio or video calls.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "person.3.sequence.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)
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
            .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.blue.opacity(0.18), lineWidth: 1)
        )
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
            groupChatsCard

            if viewModel.isLoading && viewModel.filteredConversations.isEmpty {
                SocialInboxSkeletonList()
            } else if viewModel.filteredConversations.isEmpty {
                SocialInboxEmptyState(
                    title: "No conversations yet",
                    subtitle: "Start a chat from the directory or accept an invitation to begin.",
                    systemImage: "bubble.left.and.bubble.right.fill"
                )
            } else {
                ForEach(viewModel.filteredConversations) { conversation in
                    chatRow(conversation)
                }
            }
        }
    }

    @ViewBuilder
    private var invitationsSection: some View {
        Section("Invitations") {
            if viewModel.isLoading && viewModel.filteredInvitations.isEmpty {
                SocialInboxSkeletonList()
            } else if viewModel.filteredInvitations.isEmpty {
                SocialInboxEmptyState(
                    title: "No invitations found",
                    subtitle: "Invitations from other users and features will show up here.",
                    systemImage: "envelope.open.fill"
                )
            } else {
                ForEach(viewModel.filteredInvitations) { invite in
                    let invitationId = invite.id ?? (invite.senderId ?? "")
                    let isUpdating = viewModel.updatingInvitationIds.contains(invitationId)
                    let source = (invite.source ?? "chat").replacingOccurrences(of: "_", with: " ")
                    let sourceStyle = invitationSourceStyle(source)
                    let statusStyle = invitationStatusStyle(invite.status)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(invite.senderName ?? invite.inviterName ?? "Unknown Sender")
                                .font(.headline)
                            Spacer()
                            statusBadge(statusStyle.title, tint: statusStyle.tint, background: statusStyle.background)
                        }

                        if let email = invite.senderEmail, !email.isEmpty {
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        statusBadge(sourceStyle.title, tint: sourceStyle.tint, background: sourceStyle.background)

                        if let context = invite.context, !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(context)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if (invite.status ?? "pending").lowercased() == "pending" {
                            HStack(spacing: 8) {
                                Button("Accept") {
                                    Task { await viewModel.acceptInvitation(invite, user: user) }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(isUpdating)

                                Button("Decline") {
                                    Task { await viewModel.declineInvitation(invite, user: user) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(isUpdating)

                                if isUpdating {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(statusStyle.background.opacity(0.45))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(statusStyle.tint.opacity(0.28), lineWidth: 1)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var callsSection: some View {
        Section("Calls") {
            if callsViewModel.isLoading && callsViewModel.filteredCallLogs.isEmpty {
                SocialInboxSkeletonList()
            } else if callsViewModel.filteredCallLogs.isEmpty {
                SocialInboxEmptyState(
                    title: "No call records yet",
                    subtitle: "When you place or receive calls, they’ll appear here.",
                    systemImage: "phone.fill"
                )
            } else {
                ForEach(callsViewModel.filteredCallLogs) { call in
                    callRow(call)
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
        let channelStyle = isGroup
            ? StatusStyle(title: "Group", tint: .blue, background: Color.blue.opacity(0.12), iconName: "person.3.fill")
            : StatusStyle(title: "Direct", tint: .teal, background: Color.teal.opacity(0.12), iconName: "person.fill")

        VStack(alignment: .leading, spacing: 10) {
            NavigationLink {
                ConversationDetailView(user: user, conversationId: conversationId)
            } label: {
                HStack(spacing: 10) {
                    avatar(
                        urlString: isGroup ? conversation.groupPhotoUrl : conversation.otherParticipantProfilePicUrl,
                        fallback: isGroup ? "person.3.fill" : "person.circle.fill"
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(name)
                                .font(.headline)
                                .lineLimit(1)
                            statusBadge(channelStyle.title, tint: channelStyle.tint, background: channelStyle.background)
                        }
                        if let lastCall = formattedLastCall(conversation) {
                            let callStyle = callStatusStyle(conversation.lastCallStatus)
                            HStack(spacing: 5) {
                                Image(systemName: callStyle.iconName)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(callStyle.tint)
                                Text(lastCall)
                                    .font(.caption2)
                                    .foregroundStyle(callStyle.tint)
                                    .lineLimit(1)
                            }
                        } else {
                            Text("Open conversation")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let ts = conversation.lastMessageTimestamp?.dateValue() {
                        Text(ts.formatted(date: .omitted, time: .shortened))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color(.tertiarySystemFill))
                            )
                    }
                }
            }
            .disabled(conversationId.isEmpty)

            HStack(spacing: 8) {
                Button {
                    Task {
                        await viewModel.startCall(
                            conversation: conversation,
                            user: user,
                            isVideo: false
                        )
                    }
                } label: {
                    Label(isAudioLoading ? "Calling..." : (isGroup ? "Voice" : "Call"), systemImage: "phone")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.teal)
                .disabled(conversationId.isEmpty || isAudioLoading || isVideoLoading)

                Button {
                    Task {
                        await viewModel.startCall(
                            conversation: conversation,
                            user: user,
                            isVideo: true
                        )
                    }
                } label: {
                    Label(isVideoLoading ? "Starting..." : "Video", systemImage: "video")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(conversationId.isEmpty || isAudioLoading || isVideoLoading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.blue.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.blue.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func callRow(_ call: CallLogRecord) -> some View {
        let isVideo = (call.type ?? call.callType ?? "").lowercased() == "video"
        let isGroup = call.isGroupCall ?? call.isGroup ?? false
        let canRedial = !(call.chatId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(call.peerUid?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let isRedialLoading = viewModel.isInitiatingCall(conversationId: call.chatId, isVideo: isVideo)
        let statusStyle = callStatusStyle(call.status)
        let directionStyle = callDirectionStyle(call.direction)
        let icon = isVideo ? "video.fill" : "phone.fill"

        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(statusStyle.tint)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(call.peerName ?? (isGroup ? "Group Call" : "Unknown user"))
                        .font(.headline)
                    if isGroup {
                        Text("GROUP")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.blue.opacity(0.14)))
                            .foregroundStyle(.blue)
                    }
                }
                HStack(spacing: 6) {
                    statusBadge(directionStyle.title, tint: directionStyle.tint, background: directionStyle.background)
                    statusBadge(statusStyle.title, tint: statusStyle.tint, background: statusStyle.background)
                    statusBadge(isVideo ? "Video" : "Voice", tint: .indigo, background: Color.indigo.opacity(0.12))
                }
                Text(callSummary(call))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let startedAt = call.startedAt?.dateValue() {
                Text(startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    await viewModel.startCallFromLog(
                        conversationId: call.chatId,
                        peerUid: call.peerUid,
                        user: user,
                        isVideo: isVideo
                    )
                }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(isRedialLoading || !canRedial)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func avatar(urlString: String?, fallback: String) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Image(systemName: fallback)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(Circle())
        } else {
            Image(systemName: fallback)
                .resizable()
                .scaledToFit()
                .padding(6)
                .frame(width: 44, height: 44)
                .foregroundStyle(.secondary)
                .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
        }
    }

    @ViewBuilder
    private var createGroupSheet: some View {
        List {
            Section("Group Details") {
                TextField("Group name", text: $viewModel.groupNameDraft)
                TextField("Initial message (optional)", text: $viewModel.groupMessageDraft, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section("Select Members") {
                TextField("Search contacts", text: $groupMemberQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if viewModel.isLoadingGroupContacts && filteredGroupContacts.isEmpty {
                    ProgressView("Loading contacts...")
                } else if filteredGroupContacts.isEmpty {
                    Text("No contacts found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredGroupContacts) { member in
                        Button {
                            viewModel.toggleGroupMember(member.uid)
                        } label: {
                            HStack(spacing: 10) {
                                avatar(urlString: member.profileImageUrl, fallback: "person.circle.fill")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(member.name)
                                        .font(.subheadline.weight(.semibold))
                                    if !member.email.isEmpty {
                                        Text(member.email)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: viewModel.selectedGroupMemberIds.contains(member.uid) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(viewModel.selectedGroupMemberIds.contains(member.uid) ? .green : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !viewModel.selectedGroupMembers.isEmpty {
                Section("Selected (\(viewModel.selectedGroupMembers.count))") {
                    ForEach(viewModel.selectedGroupMembers) { member in
                        Text(member.name)
                    }
                }
            }
        }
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
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(background))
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
            return StatusStyle(title: "Received", tint: .green, background: Color.green.opacity(0.14), iconName: "checkmark.circle.fill")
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
            return StatusStyle(title: "Received", tint: .green, background: Color.green.opacity(0.14), iconName: "arrow.down.left")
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
            return StatusStyle(title: "Received", tint: .green, background: Color.green.opacity(0.14), iconName: "checkmark.circle.fill")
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
            return "Showing \(callsViewModel.filteredCallLogs.count) of \(callsViewModel.callLogs.count) calls"
        }
    }

    private var activeErrorMessage: String? {
        viewModel.errorMessage ?? callsViewModel.errorMessage
    }

    private func clearErrors() {
        viewModel.errorMessage = nil
        callsViewModel.errorMessage = nil
    }

    private func formattedLastCall(_ conversation: ChatConversationRecord) -> String? {
        let status = (conversation.lastCallStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let type = (conversation.lastCallType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !status.isEmpty || !type.isEmpty else { return nil }

        let normalizedType = type.isEmpty ? "call" : type
        let scopePrefix = conversation.isGroupChat ? "Group " : ""
        if let timestamp = conversation.lastCallTimestamp?.dateValue() {
            return "\(scopePrefix)\(normalizedType.capitalized) \(status.capitalized) - \(timestamp.formatted(date: .omitted, time: .shortened))"
        }
        return "\(scopePrefix)\(normalizedType.capitalized) \(status.capitalized)"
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
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct SocialInboxEmptyState: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.title2.weight(.bold))
                .foregroundStyle(.secondary)

            Text(title)
                .font(.headline.weight(.semibold))

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 6)
    }
}

private struct SocialInboxSkeletonList: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { _ in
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
