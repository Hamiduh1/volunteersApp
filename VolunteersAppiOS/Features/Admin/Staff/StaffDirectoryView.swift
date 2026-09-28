import SwiftUI
import Combine

enum StaffManagementAction: String, Identifiable {
    case activate
    case onHold = "on_hold"
    case disable
    case revoke

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activate: return "Restore staff access"
        case .onHold: return "Put on hold"
        case .disable: return "Disable account"
        case .revoke: return "Remove staff access"
        }
    }

    var confirmationTitle: String {
        switch self {
        case .activate: return "Restore staff access?"
        case .onHold: return "Put staff on hold?"
        case .disable: return "Disable this staff account?"
        case .revoke: return "Remove staff access?"
        }
    }

    var confirmationMessage: String {
        switch self {
        case .activate:
            return "This restores the staff role and console access for the selected account."
        case .onHold:
            return "This pauses staff access without deleting the underlying user account."
        case .disable:
            return "This disables sign-in and removes staff privileges until the account is restored."
        case .revoke:
            return "This removes staff privileges and returns the account to its non-staff role."
        }
    }

    var isDestructive: Bool {
        self != .activate
    }
}

@MainActor
final class StaffDirectoryViewModel: ObservableObject {
    @Published private(set) var staffUsers: [StaffDirectoryUserRecord] = []
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    @Published var newJuniorEmail = ""
    @Published var adminGrantEmail = ""
    @Published var searchQuery = ""
    @Published var isAddingJunior = false
    @Published var isGrantingAdmin = false
    @Published private(set) var updatingStaffId: String?

    private let repository = OwnerAdminRepository()

    var filteredStaffUsers: [StaffDirectoryUserRecord] {
        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return staffUsers }
        return staffUsers.filter { staff in
            staff.username.lowercased().contains(cleanQuery)
                || staff.email.lowercased().contains(cleanQuery)
                || staff.phone.lowercased().contains(cleanQuery)
                || staff.staffRole.lowercased().contains(cleanQuery)
                || staff.staffOnboardingStatus.lowercased().contains(cleanQuery)
                || staff.currentRole.lowercased().contains(cleanQuery)
        }
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            staffUsers = try await repository.listStaffAccounts(query: nil, limit: 220)
                .sorted { lhs, rhs in
                    if lhs.staffRole.lowercased() == rhs.staffRole.lowercased() {
                        return lhs.username.lowercased() < rhs.username.lowercased()
                    }
                    return lhs.staffRole.lowercased() < rhs.staffRole.lowercased()
                }
            statusMessage = staffUsers.isEmpty ? "No staff accounts found." : "Loaded \(staffUsers.count) staff account(s)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func addJuniorStaff(currentUserRole: AppUserRole) async {
        let cleanEmail = newJuniorEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard currentUserRole == .owner || currentUserRole == .admin else {
            errorMessage = "Only owner or admin accounts can grant staff-console access."
            return
        }
        guard !cleanEmail.isEmpty else {
            errorMessage = "Email is required."
            return
        }
        guard isValidEmail(cleanEmail) else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard !isAddingJunior else { return }

        isAddingJunior = true
        errorMessage = nil
        statusMessage = nil
        defer { isAddingJunior = false }

        do {
            try await repository.addSupportAssociate(email: cleanEmail)
            newJuniorEmail = ""
            await refresh()
            statusMessage = "Staff-console access granted for \(cleanEmail)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func grantAdminAccess(ownerId: String, currentUserRole: AppUserRole) async {
        let cleanEmail = adminGrantEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard currentUserRole == .owner else {
            errorMessage = "Only the owner account can grant admin dashboard access."
            return
        }
        guard !cleanEmail.isEmpty else {
            errorMessage = "Admin email is required."
            return
        }
        guard isValidEmail(cleanEmail) else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard !isGrantingAdmin else { return }

        isGrantingAdmin = true
        errorMessage = nil
        statusMessage = nil
        defer { isGrantingAdmin = false }

        do {
            _ = try await repository.grantAdminAccess(ownerId: ownerId, email: cleanEmail)
            adminGrantEmail = ""
            await refresh()
            statusMessage = "Admin dashboard access granted for \(cleanEmail). Their staff menu should refresh automatically."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func perform(action: StaffManagementAction, for staff: StaffDirectoryUserRecord) async {
        guard updatingStaffId == nil else { return }

        updatingStaffId = staff.id
        errorMessage = nil
        statusMessage = nil
        defer { updatingStaffId = nil }

        do {
            let message = try await repository.updateStaffAccountStatus(
                userId: staff.id,
                action: action.rawValue
            )
            await refresh()
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func isValidEmail(_ value: String) -> Bool {
        let pattern = "^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$"
        return value.range(of: pattern, options: .regularExpression) != nil
    }
}

struct StaffDirectoryView: View {
    let currentUser: AppSessionUser
    @StateObject private var viewModel = StaffDirectoryViewModel()
    @State private var pendingAction: StaffManagementAction?
    @State private var pendingStaff: StaffDirectoryUserRecord?

    private var canManageStaff: Bool {
        currentUser.role == .owner || currentUser.role == .admin
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message = viewModel.errorMessage, !message.isEmpty {
                banner(tone: .error, message: message)
            } else if let status = viewModel.statusMessage, !status.isEmpty {
                banner(tone: .success, message: status)
            }

            if canManageStaff {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Staff controls")
                        .font(.subheadline.weight(.semibold))
                    Text(currentUser.role == .owner
                         ? "Owners can grant admin dashboard access or staff-console access. Admins can only manage associate and support roles."
                         : "Admins can add and manage junior staff. Owner-level accounts stay protected.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("Search staff by name, email, role, or status", text: $viewModel.searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if currentUser.role == .owner {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Grant admin dashboard access")
                            .font(.subheadline.weight(.semibold))
                        Text("Admins can open the dashboard, manage other lower-level staff, and use the broader operations controls.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        TextField("admin@example.com", text: $viewModel.adminGrantEmail)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            Task {
                                await viewModel.grantAdminAccess(
                                    ownerId: currentUser.uid,
                                    currentUserRole: currentUser.role
                                )
                            }
                        } label: {
                            if viewModel.isGrantingAdmin {
                                ProgressView()
                                    .tint(.white)
                                    .frame(maxWidth: .infinity)
                            } else {
                                Label("Grant admin dashboard access", systemImage: "person.crop.circle.badge.checkmark")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(viewModel.isGrantingAdmin || viewModel.adminGrantEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Grant staff-console access")
                        .font(.subheadline.weight(.semibold))
                    Text("Associates and support staff can open Staff Console tools, but they do not get the admin dashboard.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("staff@example.com", text: $viewModel.newJuniorEmail)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        Task { await viewModel.addJuniorStaff(currentUserRole: currentUser.role) }
                    } label: {
                        if viewModel.isAddingJunior {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("Grant staff-console access", systemImage: "person.badge.plus")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(viewModel.isAddingJunior || viewModel.newJuniorEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Text("Staff management is restricted to admins.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider().opacity(0.6)

            HStack {
                Text("Registered staff")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if viewModel.filteredStaffUsers.isEmpty, !viewModel.isLoading {
                Text("No staff accounts to display.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.filteredStaffUsers) { staff in
                        staffRow(staff)
                    }
                }
            }
        }
        .task { await viewModel.refresh() }
        .confirmationDialog(
            pendingAction?.confirmationTitle ?? "Confirm staff update",
            isPresented: Binding(
                get: { pendingAction != nil && pendingStaff != nil },
                set: { presented in
                    if !presented {
                        pendingAction = nil
                        pendingStaff = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let pendingAction {
                Button(pendingAction.title, role: pendingAction.isDestructive ? .destructive : nil) {
                    guard let pendingStaff else { return }
                    let action = pendingAction
                    self.pendingAction = nil
                    self.pendingStaff = nil
                    Task { await viewModel.perform(action: action, for: pendingStaff) }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingAction = nil
                pendingStaff = nil
            }
        } message: {
            if let pendingAction, let pendingStaff {
                Text("\(pendingStaff.username): \(pendingAction.confirmationMessage)")
            }
        }
    }

    private enum BannerTone {
        case success
        case error

        var icon: String { self == .success ? "checkmark.seal.fill" : "xmark.octagon.fill" }
        var accent: Color { self == .success ? .green : .red }
        var fill: Color { (self == .success ? Color.green : Color.red).opacity(0.10) }
        var stroke: Color { (self == .success ? Color.green : Color.red).opacity(0.20) }
    }

    @ViewBuilder
    private func banner(tone: BannerTone, message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tone.icon)
                .foregroundStyle(tone.accent)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tone.fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tone.stroke, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func staffRow(_ staff: StaffDirectoryUserRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(staff.username)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(staff.email.isEmpty ? "No email" : staff.email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    roleBadge(staff.staffRole)
                    statusBadge(staff.staffOnboardingStatus)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                detailLine("Wallet", value: "\(staff.walletCurrency.uppercased()) \(String(format: "%.2f", staff.walletBalance))")
                detailLine("Profile", value: displayTitle(for: staff.profileStatus))
                detailLine("Support access", value: staff.supportAccess ? "Enabled" : "Off")
                if normalized(staff.currentRole) != normalized(staff.staffRole) {
                    detailLine("Current account role", value: displayTitle(for: staff.currentRole))
                }
            }

            if canManageStaff && staff.canManage {
                HStack {
                    Spacer()
                    if viewModel.updatingStaffId == staff.id {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Menu {
                            ForEach(availableActions(for: staff), id: \.id) { action in
                                Button(role: action.isDestructive ? .destructive : nil) {
                                    pendingStaff = staff
                                    pendingAction = action
                                } label: {
                                    Label(action.title, systemImage: icon(for: action))
                                }
                            }
                        } label: {
                            Label("Manage", systemImage: "ellipsis.circle")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.purple.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func roleBadge(_ rawRole: String) -> some View {
        Text(displayTitle(for: rawRole))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
    }

    private func statusBadge(_ status: String) -> some View {
        let normalizedStatus = normalized(status)
        let accent: Color = {
            switch normalizedStatus {
            case "active":
                return .green
            case "on_hold":
                return .orange
            case "disabled":
                return .red
            default:
                return .gray
            }
        }()

        return Text(displayTitle(for: status))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(accent.opacity(0.12)))
    }

    @ViewBuilder
    private func detailLine(_ title: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(title + ":")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func availableActions(for staff: StaffDirectoryUserRecord) -> [StaffManagementAction] {
        switch normalized(staff.staffOnboardingStatus) {
        case "active":
            return [.onHold, .disable, .revoke]
        case "on_hold":
            return [.activate, .disable, .revoke]
        case "disabled":
            return [.activate, .onHold, .revoke]
        case "revoked":
            return [.activate]
        default:
            return [.activate, .onHold, .disable, .revoke]
        }
    }

    private func icon(for action: StaffManagementAction) -> String {
        switch action {
        case .activate: return "checkmark.circle"
        case .onHold: return "pause.circle"
        case .disable: return "slash.circle"
        case .revoke: return "person.crop.circle.badge.minus"
        }
    }

    private func normalized(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
    }

    private func displayTitle(for rawValue: String) -> String {
        let clean = normalized(rawValue)
        switch clean {
        case "support_associate":
            return "Support Associate"
        case "on_hold":
            return "On Hold"
        default:
            return clean.isEmpty ? "Unknown" : clean.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
