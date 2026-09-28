import Combine
import Foundation

@MainActor
final class LiveBroadcastPrecheckViewModel: ObservableObject {
    @Published private(set) var results: [LiveBroadcastCheckResult] = []
    @Published private(set) var isRunning = false
    @Published private(set) var canProceed = false
    @Published private(set) var showCameraPreview = false

    func runChecks() async {
        isRunning = true
        defer { isRunning = false }

        results = LiveBroadcastCheckKind.allCases.map { kind in
            LiveBroadcastCheckResult(id: kind, title: kind.title, state: .running)
        }

        let completed = await LiveBroadcastPrecheckService.runAllChecks()
        results = completed
        canProceed = completed.allSatisfy { $0.state.isPassed }
        showCameraPreview = LiveBroadcastPrecheckService.cameraIsAuthorized()
    }
}
