import Foundation

extension Notification.Name {
    static let userProfileDidUpdate = Notification.Name("VolunteersApp.userProfileDidUpdate")
    /// Posted after wallet balance, pending holds, or payout state changes (withdraw, cash-out, transfer settle).
    static let walletFinancialStateDidChange = Notification.Name("VolunteersApp.walletFinancialStateDidChange")
}

enum WalletFinancialStateNotifications {
    static func postDidChange(uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        NotificationCenter.default.post(
            name: .walletFinancialStateDidChange,
            object: nil,
            userInfo: ["uid": cleanUid]
        )
    }
}
