import SwiftUI
import UIKit

struct NotificationSettingsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel: NotificationSettingsViewModel
    @Environment(\.openURL) private var openURL

    init(user: AppSessionUser) {
        self.user = user
        _viewModel = StateObject(wrappedValue: NotificationSettingsViewModel(uid: user.uid))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                systemSettingsCard
                pushSetupCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                if viewModel.isLoading && viewModel.settings == nil {
                    loadingCard
                } else if let settings = viewModel.settings {
                    VStack(spacing: 10) {
                        ForEach(NotificationSettingField.allCases) { field in
                            settingCard(field: field, settings: settings)
                        }
                    }
                } else {
                    emptyCard("Notification settings are unavailable right now.")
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
        .navigationTitle("Preferences")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.refresh()
            await viewModel.checkPushSetup()
        }
        .refreshable {
            await viewModel.refresh()
            await viewModel.checkPushSetup()
        }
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
        supportHero(
            title: "Notification Controls",
            subtitle: "Pick which in-app alerts you want to receive across profile, events, live sessions, and MindLoom.",
            icon: "bell.badge.fill",
            tint: .indigo
        )
    }

    @ViewBuilder
    private var pushSetupCard: some View {
        supportCard(tint: .teal) {
            Text("Social Inbox Push")
                .font(.subheadline.weight(.semibold))

            Text("Checks whether this iPhone and the server are ready for call rings and message alerts when the app is closed. VoIP lock-screen calls require a physical iPhone (not the simulator).")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let diagnostics = viewModel.pushDiagnostics {
                VStack(alignment: .leading, spacing: 8) {
                    pushCheckRow(
                        title: "iPhone notifications allowed",
                        ok: diagnostics.systemNotificationsAuthorized
                    )
                    pushCheckRow(
                        title: "FCM token on server",
                        ok: diagnostics.device.hasFcmToken
                    )
                    pushCheckRow(
                        title: "VoIP token on server (lock-screen calls)",
                        ok: diagnostics.device.hasApnsVoipToken
                    )
                    pushCheckRow(
                        title: "Device VoIP token is sandbox (Xcode debug)",
                        ok: diagnostics.device.apnsVoipUsesSandbox == diagnostics.server.apnsSandbox
                    )
                    pushCheckRow(
                        title: "Server VoIP APNs configured",
                        ok: diagnostics.server.apnsVoipReady
                    )
                    if diagnostics.server.apnsSandbox {
                        Text("Server APNs: sandbox (development builds)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Server APNs: production (TestFlight / App Store)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if diagnostics.device.apnsVoipUsesSandbox != diagnostics.server.apnsSandbox {
                        Text("VoIP sandbox mismatch — lock-screen rings may fail until you use a matching build or the server retries the alternate gateway.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if !diagnostics.hints.isEmpty {
                        Divider()
                        ForEach(Array(diagnostics.hints.enumerated()), id: \.offset) { _, hint in
                            Text("• \(hint)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else if viewModel.isCheckingPushSetup {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking push setup...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task { await viewModel.checkPushSetup() }
            } label: {
                Label(
                    viewModel.isCheckingPushSetup ? "Checking..." : "Check push setup",
                    systemImage: "antenna.radiowaves.left.and.right"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(viewModel.isCheckingPushSetup)
        }
    }

    @ViewBuilder
    private func pushCheckRow(title: String, ok: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(title)
                .font(.caption.weight(.medium))
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var systemSettingsCard: some View {
        supportCard(tint: .blue) {
            Text("iPhone Permission")
                .font(.subheadline.weight(.semibold))

            Text("These switches manage app preferences. If alerts are blocked at the iPhone level, open Settings and allow notifications for Volunteers App.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            } label: {
                Label("Open iPhone Settings", systemImage: "gearshape.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var loadingCard: some View {
        supportCard(tint: .indigo) {
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading notification settings...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func settingCard(field: NotificationSettingField, settings: NotificationSettingsRecord) -> some View {
        supportCard(tint: .indigo) {
            Toggle(
                isOn: Binding(
                    get: { settings.value(for: field) },
                    set: { enabled in
                        Task { await viewModel.toggle(field, enabled: enabled) }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(field.title)
                        .font(.subheadline.weight(.semibold))
                    Text(field.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(.indigo)
            .disabled(viewModel.updatingFields.contains(field.rawValue) || viewModel.isLoading)
        }
    }

    @ViewBuilder
    private func emptyCard(_ message: String) -> some View {
        supportCard(tint: .gray) {
            Label(message, systemImage: "bell.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func supportHero(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color
    ) -> some View {
        supportCard(tint: tint) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
