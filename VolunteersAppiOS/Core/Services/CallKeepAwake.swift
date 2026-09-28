import UIKit

/// Prevents auto-lock and proximity blanking while a voice/video call UI is active.
@MainActor
enum CallKeepAwake {
    private static var holdCount = 0
    private static var refreshTimer: Timer?

    static func begin() {
        holdCount += 1
        apply()
        startRefreshTimerIfNeeded()
    }

    static func end() {
        guard holdCount > 0 else { return }
        holdCount -= 1
        guard holdCount == 0 else { return }
        refreshTimer?.invalidate()
        refreshTimer = nil
        UIApplication.shared.isIdleTimerDisabled = false
        UIDevice.current.isProximityMonitoringEnabled = false
    }

    private static func apply() {
        UIApplication.shared.isIdleTimerDisabled = true
        // Agora / CallKit may re-enable proximity; keep the display on during video calls.
        UIDevice.current.isProximityMonitoringEnabled = false
    }

    private static func startRefreshTimerIfNeeded() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 20, repeats: true) { _ in
            Task { @MainActor in
                guard holdCount > 0 else { return }
                apply()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }
}
