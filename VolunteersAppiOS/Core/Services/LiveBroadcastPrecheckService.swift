import AVFoundation
import Foundation
import Network

enum LiveBroadcastCheckKind: String, CaseIterable, Identifiable {
    case camera
    case microphone
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera:
            return "Camera"
        case .microphone:
            return "Microphone"
        case .network:
            return "Internet"
        }
    }

    var systemImage: String {
        switch self {
        case .camera:
            return "video.fill"
        case .microphone:
            return "mic.fill"
        case .network:
            return "wifi"
        }
    }
}

enum LiveBroadcastCheckState: Equatable {
    case pending
    case running
    case passed(detail: String)
    case failed(detail: String)
    case needsSettings(detail: String)

    var isPassed: Bool {
        if case .passed = self { return true }
        return false
    }

    var detailText: String {
        switch self {
        case .pending:
            return "Waiting to check"
        case .running:
            return "Checking..."
        case .passed(let detail):
            return detail
        case .failed(let detail):
            return detail
        case .needsSettings(let detail):
            return detail
        }
    }
}

struct LiveBroadcastCheckResult: Identifiable {
    let id: LiveBroadcastCheckKind
    let title: String
    let state: LiveBroadcastCheckState
}

enum LiveStreamNetworkHealth: Equatable {
    case unknown
    case excellent
    case good
    case fair
    case poor

    var title: String {
        switch self {
        case .unknown:
            return "Checking"
        case .excellent:
            return "Excellent"
        case .good:
            return "Good"
        case .fair:
            return "Fair"
        case .poor:
            return "Poor"
        }
    }

    var icon: String {
        switch self {
        case .unknown:
            return "wifi.exclamationmark"
        case .excellent, .good:
            return "wifi"
        case .fair:
            return "wifi.slash"
        case .poor:
            return "exclamationmark.triangle.fill"
        }
    }

    var isDegraded: Bool {
        self == .fair || self == .poor
    }

    var warningMessage: String? {
        switch self {
        case .fair:
            return "Connection is unstable. Viewers may see buffering."
        case .poor:
            return "Poor connection. Move closer to Wi‑Fi or reduce video quality."
        default:
            return nil
        }
    }

    static func fromAgoraQuality(_ quality: Int) -> LiveStreamNetworkHealth {
        // AgoraNetworkQuality raw values: 0 unknown, 1 excellent, 2 good, 3 poor, 4 bad, 5 vbBad, 6 down
        switch quality {
        case 1:
            return .excellent
        case 2:
            return .good
        case 3:
            return .fair
        case 4, 5, 6:
            return .poor
        default:
            return .unknown
        }
    }
}

@MainActor
enum LiveBroadcastPrecheckService {
    static func runAllChecks() async -> [LiveBroadcastCheckResult] {
        async let camera = checkCamera()
        async let microphone = checkMicrophone()
        async let network = checkNetwork()
        return await [camera, microphone, network]
    }

    static func cameraIsAuthorized() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    static func checkCamera() async -> LiveBroadcastCheckResult {
        let kind = LiveBroadcastCheckKind.camera
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .passed(detail: "Camera access granted")
            )
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if granted {
                return LiveBroadcastCheckResult(
                    id: kind,
                    title: kind.title,
                    state: .passed(detail: "Camera access granted")
                )
            }
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .needsSettings(detail: "Camera access is required to go live.")
            )
        case .denied, .restricted:
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .needsSettings(detail: "Enable camera access in Settings.")
            )
        @unknown default:
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .failed(detail: "Camera status is unavailable.")
            )
        }
    }

    static func checkMicrophone() async -> LiveBroadcastCheckResult {
        let kind = LiveBroadcastCheckKind.microphone
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .passed(detail: "Microphone access granted")
            )
        case .notDetermined:
            let granted = await AVAudioApplication.requestRecordPermission()
            if granted {
                return LiveBroadcastCheckResult(
                    id: kind,
                    title: kind.title,
                    state: .passed(detail: "Microphone access granted")
                )
            }
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .needsSettings(detail: "Microphone access is required to go live.")
            )
        case .denied, .restricted:
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .needsSettings(detail: "Enable microphone access in Settings.")
            )
        @unknown default:
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .failed(detail: "Microphone status is unavailable.")
            )
        }
    }

    static func checkNetwork() async -> LiveBroadcastCheckResult {
        let kind = LiveBroadcastCheckKind.network
        let pathStatus = await currentNetworkPathStatus()
        guard pathStatus.isOnline else {
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .failed(detail: pathStatus.detail)
            )
        }

        if let latencyMs = await measureLatencyMilliseconds() {
            if latencyMs > 2_500 {
                return LiveBroadcastCheckResult(
                    id: kind,
                    title: kind.title,
                    state: .failed(detail: "Connection is too slow (\(latencyMs) ms). Try Wi‑Fi.")
                )
            }
            if latencyMs > 900 {
                return LiveBroadcastCheckResult(
                    id: kind,
                    title: kind.title,
                    state: .passed(detail: "Connected (\(latencyMs) ms, may buffer on cellular)")
                )
            }
            return LiveBroadcastCheckResult(
                id: kind,
                title: kind.title,
                state: .passed(detail: "Connected (\(latencyMs) ms)")
            )
        }

        return LiveBroadcastCheckResult(
            id: kind,
            title: kind.title,
            state: .passed(detail: pathStatus.detail)
        )
    }

    private static func currentNetworkPathStatus() async -> (isOnline: Bool, detail: String) {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "live.broadcast.precheck.network")
            let lock = NSLock()
            var didResume = false

            func resumeOnce(_ result: (Bool, String)) {
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                monitor.cancel()
                continuation.resume(returning: result)
            }

            monitor.pathUpdateHandler = { path in
                if path.status == .satisfied {
                    if path.isExpensive {
                        resumeOnce((true, "Connected on cellular"))
                    } else if path.usesInterfaceType(.wifi) {
                        resumeOnce((true, "Connected on Wi‑Fi"))
                    } else {
                        resumeOnce((true, "Connected"))
                    }
                } else {
                    resumeOnce((false, "No internet connection detected"))
                }
            }
            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 3) {
                resumeOnce((false, "Network check timed out. Try again."))
            }
        }
    }

    private static func measureLatencyMilliseconds() async -> Int? {
        guard let url = URL(string: "https://www.gstatic.com/generate_204") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5
        let started = Date()
        do {
            _ = try await URLSession.shared.data(for: request)
            return Int(Date().timeIntervalSince(started) * 1_000)
        } catch {
            return nil
        }
    }
}
