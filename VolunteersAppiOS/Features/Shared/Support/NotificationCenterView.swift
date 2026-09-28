import SwiftUI

enum NotificationCenterSection: String, CaseIterable, Identifiable {
    case inbox
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox:
            return "Inbox"
        case .settings:
            return "Settings"
        }
    }
}

struct NotificationCenterView: View {
    let user: AppSessionUser
    @State private var selectedSection: NotificationCenterSection = .inbox

    var body: some View {
        VStack(spacing: 0) {
            Picker("Notification section", selection: $selectedSection) {
                ForEach(NotificationCenterSection.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            switch selectedSection {
            case .inbox:
                UserNotificationsView(user: user)
            case .settings:
                NotificationSettingsView(user: user)
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
    }
}
