import Foundation
import Combine
import FirebaseFirestore
import FirebaseCore

@MainActor
final class UserDirectoryViewModel: ObservableObject {
    @Published var searchQuery: String = ""
    @Published private(set) var allUsers: [DirectoryUserRecord] = []
    @Published private(set) var searchResults: [DirectoryUserRecord] = []
    @Published private(set) var blockedUsers: [BlockedUserRecord] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isSearching: Bool = false
    @Published private(set) var sendingInvitationUserIds: Set<String> = []
    @Published private(set) var sentInvitationUserIds: Set<String> = []
    @Published private(set) var blockingUserIds: Set<String> = []
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = ChatRepository()
    private let safetyRepository = UserSafetyRepository()
    private var sentInvitationsListener: ListenerRegistration?
    private var searchTask: Task<Void, Never>?
    private var currentUser: AppSessionUser?

    var filteredUsers: [DirectoryUserRecord] {
        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else { return allUsers }

        let lowered = cleanQuery.lowercased()
        func matches(_ user: DirectoryUserRecord) -> Bool {
            user.name.lowercased().contains(lowered)
                || user.email.lowercased().contains(lowered)
                || user.username.lowercased().contains(lowered)
                || user.phoneNumber.lowercased().contains(lowered)
        }

        if cleanQuery.count >= 2 {
            var merged: [String: DirectoryUserRecord] = [:]
            for user in searchResults where matches(user) {
                merged[user.uid] = user
            }
            for user in allUsers where matches(user) {
                merged[user.uid] = user
            }
            return sortDirectoryUsers(merged.values)
        }

        return sortDirectoryUsers(allUsers.filter(matches))
    }

    var blockedUserCount: Int {
        blockedUsers.count
    }

    func startObservers(currentUser: AppSessionUser) {
        self.currentUser = currentUser
        stopObservers()

        sentInvitationsListener = repository.observeSentDirectoryInvitations(senderUid: currentUser.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let recipientIds):
                    self.sentInvitationUserIds = recipientIds
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }
    }

    func stopObservers() {
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
        searchTask?.cancel()
        searchTask = nil
    }

    func scheduleSearch() {
        searchTask?.cancel()
        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanQuery.count >= 2, let currentUser else {
            searchResults = []
            isSearching = false
            return
        }

        let querySnapshot = cleanQuery
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isSearching = true
            defer { isSearching = false }

            let results = await repository.searchDirectoryUsers(
                currentUid: currentUser.uid,
                query: querySnapshot
            )
            guard !Task.isCancelled else { return }
            guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == querySnapshot else { return }
            searchResults = results
        }
    }

    func refresh(currentUser: AppSessionUser) async {
        self.currentUser = currentUser
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            async let visibleUsersTask = repository.fetchDirectoryUsers(currentUid: currentUser.uid)
            async let sentInvitesTask = repository.fetchSentDirectoryInvitations(senderUid: currentUser.uid)
            let loadedBlockedUsers = (try? await safetyRepository.fetchBlockedUsers(uid: currentUser.uid)) ?? []
            allUsers = try await visibleUsersTask
            sentInvitationUserIds = try await sentInvitesTask
            blockedUsers = sortedBlockedUsers(loadedBlockedUsers)
            statusMessage = blockedUsers.isEmpty
                ? "Loaded \(allUsers.count) users."
                : "Loaded \(allUsers.count) users. \(blockedUsers.count) blocked hidden."
            scheduleSearch()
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
            searchResults.removeAll { $0.uid == recipient.uid }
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

    private func sortDirectoryUsers(_ users: some Sequence<DirectoryUserRecord>) -> [DirectoryUserRecord] {
        users.sorted { lhs, rhs in
            let leftName = lhs.name.lowercased()
            let rightName = rhs.name.lowercased()
            if leftName != rightName {
                return leftName < rightName
            }
            return lhs.username.lowercased() < rhs.username.lowercased()
        }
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

    private func isPermissionDenied(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied")
            || message.contains("insufficient permissions")
            || message.contains("missing or insufficient permissions")
    }
}
