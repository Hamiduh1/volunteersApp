import AVFoundation
import Foundation

@MainActor
final class ChatVoiceRecorder: NSObject, AVAudioRecorderDelegate {
    static let maximumDuration: TimeInterval = 120
    static let minimumDuration: TimeInterval = 0.8
    static let maximumBytes = 8 * 1024 * 1024

    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var recordingURL: URL?
    private var didFinishBecauseOfLimit = false
    private var onLimitReached: (() -> Void)?

    private(set) var elapsed: TimeInterval = 0
    private(set) var averagePower: Float = 0

    var isRecording: Bool { recorder?.isRecording == true }

    func requestMicrophoneAccess() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        }
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func start(onLimitReached: @escaping () -> Void) throws {
        cancel()
        self.onLimitReached = onLimitReached

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .spokenAudio,
            options: [.defaultToSpeaker, .allowBluetoothHFP]
        )
        try session.setActive(true, options: [])

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat_voice_\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            AVEncoderBitRateKey: 64_000
        ]

        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        recorder.isMeteringEnabled = true
        guard recorder.prepareToRecord(), recorder.record(forDuration: Self.maximumDuration) else {
            try? FileManager.default.removeItem(at: url)
            throw NSError(
                domain: "ChatVoiceRecorder",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not start a voice recording. Try again."]
            )
        }

        self.recorder = recorder
        recordingURL = url
        elapsed = 0
        averagePower = 0
        didFinishBecauseOfLimit = false
        startMetering()
    }

    func stop() -> (url: URL, duration: TimeInterval)? {
        let duration = max(recorder?.currentTime ?? 0, elapsed)
        recorder?.stop()
        stopMetering()
        deactivateSession()
        recorder = nil
        onLimitReached = nil

        guard let url = recordingURL else { return nil }
        recordingURL = nil
        elapsed = duration
        averagePower = 0
        return (url, duration)
    }

    func cancel() {
        recorder?.stop()
        stopMetering()
        deactivateSession()
        recorder = nil
        onLimitReached = nil
        elapsed = 0
        averagePower = 0
        if let recordingURL {
            try? FileManager.default.removeItem(at: recordingURL)
        }
        recordingURL = nil
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            guard self.recorder === recorder else { return }
            if recorder.currentTime >= Self.maximumDuration - 0.05 {
                self.didFinishBecauseOfLimit = true
                self.onLimitReached?()
            }
        }
    }

    private func startMetering() {
        stopMetering()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateMeters()
            }
        }
        RunLoop.main.add(meterTimer!, forMode: .common)
    }

    private func stopMetering() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func updateMeters() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        elapsed = recorder.currentTime
        averagePower = recorder.averagePower(forChannel: 0)
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}
