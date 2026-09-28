import SwiftUI

struct SupportConsoleView: View {
    let user: AppSessionUser
    let embedded: Bool
    @StateObject private var viewModel = SupportConsoleViewModel()

    init(user: AppSessionUser, embedded: Bool = false) {
        self.user = user
        self.embedded = embedded
        _viewModel = StateObject(wrappedValue: SupportConsoleViewModel())
    }

    private var isAdmin: Bool {
        user.role == .owner || user.role == .admin
    }

    private var roleResponsibilitiesScreenKey: String {
        isAdmin
            ? AdminRoleResponsibilitiesScreenKey.SUPPORT_CONSOLE_ADMIN
            : AdminRoleResponsibilitiesScreenKey.SUPPORT_CONSOLE_ASSOCIATE
    }

    private var roleResponsibilitiesGuide: AdminRoleResponsibilitiesGuide {
        if isAdmin {
            return AdminRoleResponsibilitiesGuide(
                roleTitle: "Support Console Admin",
                mission: "Oversee account support, staff access, and high-risk user investigations.",
                responsibilities: [
                    "Authorize sensitive account lookups and staff access changes.",
                    "Coordinate with payouts, KYC, and moderation on escalated cases.",
                    "Verify audit trails before sharing or changing user-critical data.",
                    "Keep support workflows aligned with policy and privacy standards."
                ],
                escalationRule: "Escalate legal, fraud, or account-takeover incidents immediately."
            )
        }

        return AdminRoleResponsibilitiesGuide(
            roleTitle: "Support Associate",
            mission: "Resolve user support cases accurately while protecting account privacy.",
            responsibilities: [
                "Verify account ownership before opening sensitive details.",
                "Document complaints, transactions, and next actions clearly.",
                "Escalate payouts, KYC, or moderation overlaps to the correct queue.",
                "Avoid policy exceptions without admin approval."
            ],
            escalationRule: "Escalate failed verification or suspected fraud immediately."
        )
    }

    var body: some View {
        Group {
            if embedded {
                consoleContent
            } else {
                NavigationStack {
                    consoleContent
                }
            }
        }
    }

    @ViewBuilder
    private var consoleContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                AdminConsoleHeroCard(
                    eyebrow: "Support Operations",
                    title: "Support Console",
                    subtitle: "Search users, verify access, review complaints, and inspect recent wallet activity.",
                    badge: isAdmin ? "Admin" : "Associate",
                    badgeIcon: "lifepreserver.fill"
                )

                AdminRoleResponsibilitiesCard(
                    screenKey: roleResponsibilitiesScreenKey,
                    fallbackGuide: roleResponsibilitiesGuide
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    AdminInfoBanner(message: status, icon: "checkmark.seal.fill", accent: .green)
                }

                searchCard

                if isAdmin {
                    addAssociateCard
                }

                usersCard

                if viewModel.selectedUser != nil {
                    selectedUserCard
                }

                if viewModel.details != nil {
                    accountDetailsCard
                    complaintsCard
                    transactionsCard
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Support Console")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.loadUsers() }
        .refreshable { await viewModel.loadUsers() }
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
    private var searchCard: some View {
        AdminSectionCard(
            title: "Search Users",
            subtitle: "Find accounts by name, email, or phone",
            icon: "magnifyingglass.circle.fill",
            accent: .blue
        ) {
            HStack(spacing: 10) {
                AdminSearchField(placeholder: "Name, email, phone", text: $viewModel.query)

                Button {
                    Task { await viewModel.loadUsers() }
                } label: {
                    if viewModel.isLoadingUsers {
                        ProgressView()
                            .frame(width: 26, height: 26)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.headline.weight(.semibold))
                            .frame(width: 26, height: 26)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(viewModel.isLoadingUsers)
                .accessibilityLabel("Search users")
            }

            AdminSearchField(placeholder: "Filter loaded users", text: $viewModel.userFilterQuery)

            Picker("Role", selection: $viewModel.userRoleFilter) {
                ForEach(SupportUserRoleFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.menu)

            Text("Showing \(viewModel.filteredUsers.count) of \(viewModel.users.count) users")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var addAssociateCard: some View {
        AdminSectionCard(
            title: "Grant Staff Access",
            subtitle: "Support console only — not the admin dashboard",
            icon: "person.badge.plus.fill",
            accent: AdminDesign.configAccent
        ) {
            TextField("Staff email", text: $viewModel.associateEmail)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if !viewModel.associateEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let validation = viewModel.associateEmailValidationMessage,
               !validation.isEmpty {
                AdminInfoBanner(message: validation, icon: "exclamationmark.triangle.fill", accent: .orange)
            }

            Button {
                Task { await viewModel.addAssociate() }
            } label: {
                Label("Grant Access", systemImage: "person.badge.plus")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AdminDesign.configAccent)
            .disabled(!viewModel.canAddAssociate)
        }
    }

    @ViewBuilder
    private var usersCard: some View {
        AdminSectionCard(
            title: "Users",
            subtitle: "Select an account to inspect details",
            icon: "person.2.fill",
            accent: .blue
        ) {
            if viewModel.isLoadingUsers && viewModel.filteredUsers.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading users...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else if viewModel.filteredUsers.isEmpty {
                AdminEmptyState(
                    icon: "person.crop.circle.badge.questionmark",
                    title: "No users found",
                    message: "Try a different search or filter."
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.filteredUsers) { item in
                        let selected = viewModel.selectedUser?.id == item.id
                        Button {
                            viewModel.selectUser(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.username)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Text(item.email)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    AdminStatusBadge(item.role, accent: .blue)
                                    Text("\(item.walletCurrency) \(String(format: "%.2f", item.walletBalance))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selected ? Color.blue.opacity(0.10) : Color(.secondarySystemGroupedBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(selected ? Color.blue.opacity(0.22) : Color.blue.opacity(0.12), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var selectedUserCard: some View {
        if let selected = viewModel.selectedUser {
            AdminSectionCard(
                title: "Selected User",
                subtitle: "Verify identity before opening sensitive details",
                icon: "person.crop.circle.badge.checkmark",
                accent: .teal
            ) {
                Text(selected.username)
                    .font(.subheadline.weight(.semibold))
                Text(selected.email)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !isAdmin {
                    TextField("Verify email", text: $viewModel.verificationEmail)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    TextField("Verify phone", text: $viewModel.verificationPhone)
                        .keyboardType(.phonePad)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await viewModel.loadDetails(canBypassVerification: isAdmin) }
                    } label: {
                        if viewModel.isLoadingDetails {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity)
                        } else {
                            Text(isAdmin ? "Open Account Detail" : "Verify & Open Account")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(viewModel.isLoadingDetails)

                    Button {
                        viewModel.clearSelection()
                    } label: {
                        Text("Clear")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private var accountDetailsCard: some View {
        if let details = viewModel.details {
            AdminSectionCard(
                title: "Account Details",
                subtitle: "Wallet and provider verification flags",
                icon: "doc.text.fill",
                accent: AdminDesign.operationsAccent
            ) {
                detailRow("User ID", details.userId)
                detailRow("Role", details.role)
                detailRow("Email", details.email)
                detailRow("Phone", details.phone)
                detailRow("Wallet", "\(details.walletCurrency) \(String(format: "%.2f", details.walletBalance))")
                detailRow("Payouts Enabled", details.payoutsEnabled ? "Yes" : "No")
                detailRow("Charges Enabled", details.chargesEnabled ? "Yes" : "No")
                detailRow("Details Submitted", details.detailsSubmitted ? "Yes" : "No")
            }
        }
    }

    @ViewBuilder
    private var complaintsCard: some View {
        if viewModel.details != nil {
            AdminSectionCard(
                title: "Complaints",
                subtitle: "\(min(viewModel.filteredComplaints.count, 40)) shown",
                icon: "exclamationmark.bubble.fill",
                accent: AdminDesign.moderationAccent
            ) {
                AdminSearchField(placeholder: "Filter complaints", text: $viewModel.complaintsQuery)

                if viewModel.filteredComplaints.isEmpty {
                    AdminEmptyState(
                        icon: "bubble.left.and.bubble.right",
                        title: "No complaints",
                        message: "No complaints found for this account."
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.filteredComplaints.prefix(40)) { complaint in
                            AdminQueueItemCard(accent: AdminDesign.moderationAccent) {
                                Text(complaint.reason)
                                    .font(.subheadline.weight(.semibold))
                                Text("Reporter: \(complaint.reporterDisplayName ?? "Unknown")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let eventName = complaint.eventName, !eventName.isEmpty {
                                    Text("Event: \(eventName)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if let at = complaint.timestamp {
                                    Text(at.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private var transactionsCard: some View {
        if viewModel.details != nil {
            AdminSectionCard(
                title: "Recent Transactions",
                subtitle: "Wallet activity for the selected account",
                icon: "list.bullet.rectangle.fill",
                accent: .green
            ) {
                Picker("Status", selection: $viewModel.transactionFilter) {
                    ForEach(SupportTransactionFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.menu)

                AdminSearchField(placeholder: "Filter transactions", text: $viewModel.transactionsQuery)

                if viewModel.filteredTransactions.isEmpty {
                    AdminEmptyState(
                        icon: "arrow.left.arrow.right",
                        title: "No transactions",
                        message: "No transactions match this filter."
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.filteredTransactions.prefix(60)) { tx in
                            AdminQueueItemCard(accent: .green) {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(tx.title)
                                            .font(.subheadline.weight(.semibold))
                                        HStack(spacing: 6) {
                                            AdminStatusBadge(tx.type, accent: .blue)
                                            AdminStatusBadge(tx.status)
                                        }
                                        if let time = tx.timestamp {
                                            Text(time.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Text(String(format: "%.2f", tx.amount))
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                        }
                    }
                }
            }
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }
}
