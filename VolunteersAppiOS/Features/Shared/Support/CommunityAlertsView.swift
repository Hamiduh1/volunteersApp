import SwiftUI

struct CommunityAlertsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel: CommunityAlertsViewModel

    init(user: AppSessionUser) {
        self.user = user
        _viewModel = StateObject(wrappedValue: CommunityAlertsViewModel(uid: user.uid))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if viewModel.isLoading && viewModel.alerts.isEmpty {
                    supportCard(tint: .teal) {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading community alerts...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if viewModel.alerts.isEmpty {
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
                        ForEach(viewModel.alerts) { alert in
                            Button {
                                handleAlertTap(alert)
                            } label: {
                                alertCard(alert)
                            }
                            .buttonStyle(.plain)
                            .disabled(!alert.routesToLiveSession)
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
        .navigationTitle("Community Alerts")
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
                Image(systemName: "megaphone.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.teal)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.teal.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Community Alerts")
                        .font(.headline.weight(.semibold))
                    Text("Stay informed about invitation updates, stream notices, and community-level announcements.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func alertCard(_ alert: CommunityAlertRecord) -> some View {
        supportCard(tint: alert.routesToLiveSession ? .pink : .teal) {
            Text(alert.title)
                .font(.subheadline.weight(.semibold))

            Text(alert.description)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Text(alert.source.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.teal.opacity(0.12)))

                if alert.routesToLiveSession {
                    Label("Watch Live", systemImage: "play.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.pink)
                }

                Spacer()

                Text(alert.timestamp, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func handleAlertTap(_ alert: CommunityAlertRecord) {
        guard alert.routesToLiveSession else { return }
        let sessionId = (alert.liveSessionId ?? alert.referenceId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionId.isEmpty else { return }

        var userInfo: [AnyHashable: Any] = [
            "type": "liveStream",
            "sessionId": sessionId,
            "referenceId": sessionId,
        ]
        if let actorId = alert.actorId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !actorId.isEmpty {
            userInfo["hostId"] = actorId
            userInfo["actorId"] = actorId
        }
        NotificationCenter.default.post(
            name: .liveSessionOpenRequested,
            object: nil,
            userInfo: userInfo
        )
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
