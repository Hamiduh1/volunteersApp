import Foundation
import Combine
import FirebaseFirestore
import FirebaseCore

@MainActor
final class UserDirectoryViewModel: ObservableObject {
    @Published var searchQuery: String = ""
    @Published private(set) var allUsers: [DirectoryUserRecord] = []
    @Published private(set) var blockedUsers: [BlockedUserRecord] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var sendingInvitationUserIds: Set<String> = []
    @Published private(set) var sentInvitationUserIds: Set<String> = []
    @Published private(set) var blockingUserIds: Set<String> = []
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = ChatRepository()
    private let safetyRepository = UserSafetyRepository()

    var filteredUsers: [DirectoryUserRecord] {
        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return allUsers }
        return allUsers.filter { user in
            user.name.lowercased().contains(cleanQuery)
                || user.email.lowercased().contains(cleanQuery)
                || user.username.lowercased().contains(cleanQuery)
                || user.phoneNumber.lowercased().contains(cleanQuery)
        }
    }

    var blockedUserCount: Int {
        blockedUsers.count
    }

    func refresh(currentUser: AppSessionUser) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let visibleUsersTask = repository.fetchDirectoryUsers(currentUid: currentUser.uid)
            let loadedBlockedUsers = (try? await safetyRepository.fetchBlockedUsers(uid: currentUser.uid)) ?? []
            allUsers = try await visibleUsersTask
            blockedUsers = sortedBlockedUsers(loadedBlockedUsers)
            statusMessage = blockedUsers.isEmpty
                ? "Loaded \(allUsers.count) users."
                : "Loaded \(allUsers.count) users. \(blockedUsers.count) blocked hidden."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func sendInvitation(to recipient: DirectoryUserRecord, currentUser: AppSessionUser) async {
        guard !sentInvitationUserIds.contains(recipient.uid) else { return }
        guard !sendingInvitationUserIds.contains(recipient.uid) else { return }
        sendingInvitationUserIds.insert(recipient.uid)
        defer { sendingInvitationUserIds.remove(recipient.uid) }

        errorMessage = nil
        statusMessage = nil

        do {
            try await repository.sendDirectoryChatInvitation(sender: currentUser, recipient: recipient)
            sentInvitationUserIds.insert(recipient.uid)
            statusMessage = "Chat invitation sent!"
        } catch {
            let raw = AppErrorMapper.message(from: error)
            if raw == "This user is not available for invitations." {
                errorMessage = "Invitation couldn’t be delivered. The recipient may not be accepting invitations right now."
            } else if raw.hasPrefix("Unblock ") && raw.contains(" before sending a chat invitation.") {
                errorMessage = "Unblock this user before sending an invitation."
            } else if raw == "You cannot invite yourself." {
                errorMessage = "You can’t invite yourself."
            } else {
                errorMessage = raw
            }
        }
    }

    func block(_ recipient: DirectoryUserRecord, currentUser: AppSessionUser) async {
        guard !blockingUserIds.contains(recipient.uid) else { return }
        guard !blockedUsers.contains(where: { $0.blockedUid == recipient.uid }) else { return }
        blockingUserIds.insert(recipient.uid)
        defer { blockingUserIds.remove(recipient.uid) }

        errorMessage = nil
        statusMessage = nil

        do {
            let blockedRecord = try await safetyRepository.blockUser(blocker: currentUser, blocked: recipient)
            allUsers.removeAll { $0.uid == recipient.uid }
            blockedUsers.removeAll { $0.blockedUid == recipient.uid }
            blockedUsers = sortedBlockedUsers(blockedUsers + [blockedRecord])
            sentInvitationUserIds.remove(recipient.uid)
            statusMessage = "\(recipient.name) blocked. They are now hidden from your directory and group picks."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isInvitationSent(for userId: String) -> Bool {
        sentInvitationUserIds.contains(userId)
    }

    func isSendingInvitation(for userId: String) -> Bool {
        sendingInvitationUserIds.contains(userId)
    }

    func isBlocking(for userId: String) -> Bool {
        blockingUserIds.contains(userId)
    }

    private func sortedBlockedUsers(_ source: [BlockedUserRecord]) -> [BlockedUserRecord] {
        source.sorted { lhs, rhs in
            let left = lhs.createdAt?.dateValue() ?? .distantPast
            let right = rhs.createdAt?.dateValue() ?? .distantPast
            if left != right {
                return left > right
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
