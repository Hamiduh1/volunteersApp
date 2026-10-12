import Combine
import Foundation

@MainActor
final class UserNotificationsViewModel: ObservableObject {
    @Published private(set) var notifications: [UserNotificationRecord] = []
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let uid: String
    private let repository = UserNotificationsRepository()

    init(uid: String) {
        self.uid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var unreadCount: Int {
        notifications.filter { !$0.isRead }.count
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            notifications = try await repository.fetchNotifications(uid: uid)
            statusMessage = notifications.isEmpty ? "No notifications yet." : nil
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func handleTap(_ notification: UserNotificationRecord) async {
        if !notification.isRead {
            try? await repository.markRead(uid: uid, notificationId: notification.id)
            if let index = notifications.firstIndex(where: { $0.id == notification.id }) {
                let existing = notifications[index]
                notifications[index] = UserNotificationRecord(
                    id: existing.id,
                    type: existing.type,
                    title: existing.title,
                    body: existing.body,
                    actorId: existing.actorId,
                    referenceId: existing.referenceId,
                    isRead: true,
                    createdAt: existing.createdAt
                )
            }
        }

        if notification.routesToDatingHub {
            NotificationCenter.default.post(
                name: .datingHubOpenRequested,
                object: nil,
                userInfo: ["type": notification.type]
            )
            return
        }

        guard notification.routesToLiveSession else { return }
        var userInfo: [AnyHashable: Any] = [
            "type": notification.type,
        ]
        if let actorId = notification.actorId {
            userInfo["actorId"] = actorId
        }
        if let referenceId = notification.referenceId {
            userInfo["referenceId"] = referenceId
        }
        let normalizedType = notification.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedType == "livestream", let referenceId = notification.referenceId {
            userInfo["sessionId"] = referenceId
        }
        NotificationCenter.default.post(
            name: .liveSessionOpenRequested,
            object: nil,
            userInfo: userInfo
        )
    }
}
