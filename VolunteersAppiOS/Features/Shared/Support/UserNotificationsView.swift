import SwiftUI

struct UserNotificationsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel: UserNotificationsViewModel

    init(user: AppSessionUser) {
        self.user = user
        _viewModel = StateObject(wrappedValue: UserNotificationsViewModel(uid: user.uid))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if viewModel.isLoading && viewModel.notifications.isEmpty {
                    supportCard(tint: .teal) {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading notifications...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if viewModel.notifications.isEmpty {
                    supportCard(tint: .gray) {
                        Label(
                            viewModel.statusMessage ?? "You're all caught up.",
                            systemImage: "bell.slash"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach(viewModel.notifications) { notification in
                            Button {
                                Task { await viewModel.handleTap(notification) }
                            } label: {
                                notificationCard(notification)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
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
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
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
    private var heroCard: some View {
        supportCard(tint: .teal) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "tray.full.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.teal)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.teal.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Notification Inbox")
                        .font(.headline.weight(.semibold))
                    Text("Tap a live or MindLoom alert to jump straight into the stream.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if viewModel.unreadCount > 0 {
                    Text("\(viewModel.unreadCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.red))
                }
            }
        }
    }

    @ViewBuilder
    private func notificationCard(_ notification: UserNotificationRecord) -> some View {
        supportCard(tint: accentColor(for: notification)) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: iconName(for: notification))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor(for: notification))
                    .frame(width: 30, height: 30)
                    .background(
                        Circle().fill(
                            accentColor(for: notification).opacity(0.14)
                        )
                    )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(notification.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 8)

                        if !notification.isRead {
                            Circle()
                                .fill(Color.teal)
                                .frame(width: 8, height: 8)
                        }
                    }

                    if !notification.body.isEmpty {
                        Text(notification.body)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }

                    HStack(spacing: 8) {
                        Text(notification.type.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.teal.opacity(0.12)))

                        if notification.routesToLiveSession {
                            Label("Watch", systemImage: "play.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.pink)
                        } else if notification.routesToDatingHub {
                            Label("Open", systemImage: "heart.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.red)
                        }

                        Spacer()

                        if let createdAt = notification.createdAt {
                            Text(createdAt, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .opacity(notification.isRead ? 0.88 : 1)
    }

    private func iconName(for notification: UserNotificationRecord) -> String {
        let normalized = notification.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "livestream":
            return "dot.radiowaves.left.and.right"
        case "jokespost":
            return "sparkles.tv"
        case "dating_like":
            return "heart.fill"
        case "dating_super_like":
            return "star.fill"
        case "dating_match", "blind_date_match":
            return "heart.circle.fill"
        case "dating_comment":
            return "text.bubble.fill"
        case "blind_date_invite":
            return "envelope.badge.fill"
        case "blind_date_partner_joined":
            return "sparkles"
        default:
            return "bell.fill"
        }
    }

    private func accentColor(for notification: UserNotificationRecord) -> Color {
        if notification.routesToLiveSession { return .pink }
        if notification.routesToDatingHub { return .red }
        return .teal
    }

    @ViewBuilder
    private func supportCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
    }
}
