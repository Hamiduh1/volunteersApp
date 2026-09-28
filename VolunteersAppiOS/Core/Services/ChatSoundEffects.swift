import AVFoundation
import Foundation

/// In-app tones for chat/calls (no bundled mp3 — generates PCM WAV at runtime).
final class ChatSoundEffects {
    static let shared = ChatSoundEffects()

    private let lock = NSLock()
    private var ringPlayer: AVAudioPlayer?

    private init() {}

    // MARK: - Call ring (loops until `stopCallRing`)

    func startCallRing(isOutgoing: Bool) {
        stopCallRing()
        lock.lock()
        defer { lock.unlock() }

        activateCallRingSessionIfPossible()

        let data = isOutgoing ? Self.buildOutgoingRingbackWav() : Self.buildIncomingRingWav()
        guard let player = try? AVAudioPlayer(data: data) else { return }
        player.numberOfLoops = -1
        player.volume = isOutgoing ? 0.58 : 0.72
        player.prepareToPlay()
        player.play()
        ringPlayer = player
    }

    /// Call after Agora (or another subsystem) reconfigures `AVAudioSession`, while still waiting on the remote party.
    /// `forceRestart` reattaches the player after Agora changes the call route.
    func restartCallRingIfWaiting(
        isOutgoing: Bool,
        remoteStillMissing: Bool,
        forceRestart: Bool = false
    ) {
        guard remoteStillMissing else {
            stopCallRing()
            return
        }
        if !forceRestart, ringPlayer?.isPlaying == true { return }
        startCallRing(isOutgoing: isOutgoing)
    }

    func stopCallRing() {
        lock.lock()
        defer { lock.unlock() }
        ringPlayer?.stop()
        ringPlayer = nil
    }

    // MARK: - Message beep

    func playIncomingMessageBeep() {
        DispatchQueue.main.async {
            self.activateAmbientSessionIfPossible()
            let data = Self.buildMessageBeepWav()
            guard let player = try? AVAudioPlayer(data: data) else { return }
            player.volume = 0.42
            player.prepareToPlay()
            player.play()
        }
    }

    private func activateAmbientSessionIfPossible() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
        } catch {
            // Still attempt playback; ring/beep may work under the active session.
        }
    }

    /// Call ringback / fallback incoming ring must use a call-capable session (not `.ambient`).
    private func activateCallRingSessionIfPossible() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
            )
            try session.setActive(true, options: [])
        } catch {
            activateAmbientSessionIfPossible()
        }
    }

    // MARK: - WAV builders (mono 16-bit PCM)

    private static func buildOutgoingRingbackWav() -> Data {
        // US-style ringback: ~2s dual-tone (440+480 Hz), ~2s silence, repeat.
        let pattern = Self.dualToneCadence(
            sampleRate: 44_100,
            totalSeconds: 5.5,
            onSeconds: 2.0,
            offSeconds: 2.0,
            freqA: 440,
            freqB: 480,
            amplitude: 0.38
        )
        return makeWavData(samples: pattern, sampleRate: 44_100)
    }

    private static func buildIncomingRingWav() -> Data {
        // Slightly faster cadence so it feels like an “incoming handset” ring.
        let pattern = Self.dualToneCadence(
            sampleRate: 44_100,
            totalSeconds: 4.8,
            onSeconds: 1.25,
            offSeconds: 1.55,
            freqA: 425,
            freqB: 480,
            amplitude: 0.42
        )
        return makeWavData(samples: pattern, sampleRate: 44_100)
    }

    private static func buildMessageBeepWav() -> Data {
        let sr = 44_100.0
        let duration = 0.11
        let n = Int(duration * sr)
        var samples = [Int16]()
        samples.reserveCapacity(n)
        let frequency = 880.0
        let attack = sr * 0.012
        let release = sr * 0.028
        for i in 0..<n {
            let t = Double(i) / sr
            let env: Double
            if Double(i) < attack {
                env = Double(i) / max(attack, 1)
            } else if Double(n - i) < release {
                env = Double(n - i) / max(release, 1)
            } else {
                env = 1.0
            }
            let s = sin(2.0 * Double.pi * frequency * t) * 0.34 * env
            samples.append(Self.clipToInt16(s))
        }
        return makeWavData(samples: samples, sampleRate: 44_100)
    }

    private static func dualToneCadence(
        sampleRate: Double,
        totalSeconds: Double,
        onSeconds: Double,
        offSeconds: Double,
        freqA: Double,
        freqB: Double,
        amplitude: Double
    ) -> [Int16] {
        let totalSamples = Int(totalSeconds * sampleRate)
        let cycle = onSeconds + offSeconds
        var out = [Int16]()
        out.reserveCapacity(totalSamples)
        let twoPi = 2.0 * Double.pi
        for i in 0..<totalSamples {
            let t = Double(i) / sampleRate
            let phaseInCycle = t.truncatingRemainder(dividingBy: cycle)
            if phaseInCycle < onSeconds {
                let localT = phaseInCycle
                let a = sin(twoPi * freqA * localT) * 0.5
                let b = sin(twoPi * freqB * localT) * 0.5
                let s = (a + b) * amplitude
                out.append(clipToInt16(s))
            } else {
                out.append(0)
            }
        }
        return out
    }

    private static func clipToInt16(_ s: Double) -> Int16 {
        let v = max(-1.0, min(1.0, s))
        return Int16(v * Double(Int16.max))
    }

    private static func makeWavData(samples: [Int16], sampleRate: UInt32) -> Data {
        var data = Data()
        let numSamples = samples.count
        let byteRate = sampleRate * 2
        let dataChunkSize = UInt32(numSamples * 2)
        let riffChunkSize = 36 + dataChunkSize

        func appendASCII(_ s: String) {
            data.append(contentsOf: s.utf8)
        }
        func appendLE32(_ v: UInt32) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        func appendLE16(_ v: UInt16) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE32(riffChunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE32(16)
        appendLE16(1)
        appendLE16(1)
        appendLE32(sampleRate)
        appendLE32(byteRate)
        appendLE16(2)
        appendLE16(16)
        appendASCII("data")
        appendLE32(dataChunkSize)
        for s in samples {
            var le = s.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }
}
