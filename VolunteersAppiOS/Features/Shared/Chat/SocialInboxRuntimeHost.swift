import SwiftUI

/// Keeps Social Inbox realtime plumbing alive for every signed-in role, even when
/// the user is on employer/organizer dashboards and has not opened Social Inbox.
struct SocialInboxRuntimeHost: View {
    @EnvironmentObject private var session: SessionManager
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task {
                await session.ensureRealtimeSocialInboxReady()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await session.ensureRealtimeSocialInboxReady() }
            }
    }
}
