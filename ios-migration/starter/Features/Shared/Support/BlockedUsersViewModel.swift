import Foundation
import Combine

@MainActor
final class BlockedUsersViewModel: ObservableObject {
    @Published private(set) var blockedUsers: [BlockedUserRecord] = []
    @Published private(set) var unblockingUserIds: Set<String> = []
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = UserSafetyRepository()

    func refresh(uid: String) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            blockedUsers = try await repository.fetchBlockedUsers(uid: uid)
            statusMessage = blockedUsers.isEmpty
                ? "No blocked users yet."
                : "Loaded \(blockedUsers.count) blocked user(s)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func unblock(_ blockedUser: BlockedUserRecord, currentUser: AppSessionUser) async {
        guard !unblockingUserIds.contains(blockedUser.blockedUid) else { return }
        unblockingUserIds.insert(blockedUser.blockedUid)
        defer { unblockingUserIds.remove(blockedUser.blockedUid) }

        errorMessage = nil
        statusMessage = nil

        do {
            try await repository.unblockUser(blockerUid: currentUser.uid, blockedUid: blockedUser.blockedUid)
            blockedUsers.removeAll { $0.blockedUid == blockedUser.blockedUid }
            statusMessage = "\(blockedUser.name) unblocked."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isUnblocking(_ uid: String) -> Bool {
        unblockingUserIds.contains(uid)
    }
}
