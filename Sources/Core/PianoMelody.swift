import AVFoundation
import Foundation

struct PianoMelodySequence {
    static let midiNotes: [UInt8] = [
        60, 60, 67, 67, 69, 69, 67,
        65, 65, 64, 64, 62, 62, 60,
        67, 67, 65, 65, 64, 64, 62,
        67, 67, 65, 65, 64, 64, 62,
        60, 60, 67, 67, 69, 69, 67,
        65, 65, 64, 64, 62, 62, 60,
    ]

    private(set) var nextIndex = 0

    var currentNote: UInt8 {
        Self.midiNotes[nextIndex]
    }

    mutating func advance() {
        nextIndex = (nextIndex + 1) % Self.midiNotes.count
    }

    mutating func reset() {
        nextIndex = 0
    }
}

enum PianoMelodyMixBudget {
    static let notePeak: Float = 0.48
    static let maximumPolyphony = 4
    static let masterMixerVolume: Float = 0.44
    static let worstCaseMixedPeak = notePeak
        * Float(maximumPolyphony)
        * masterMixerVolume
    static let headroom = 1 - worstCaseMixedPeak
}

enum PianoMelodySynthesis {
    static let sampleRate: Double = 44_100
    static let noteDuration: Double = 1.1

    static func noteSamples(midiNote: UInt8) -> [Float] {
        let frameCount = Int((sampleRate * noteDuration).rounded())
        let frequency = 440.0 * pow(2.0, (Double(midiNote) - 69.0) / 12.0)
        var samples = [Float](repeating: 0, count: frameCount)
        var noiseState = UInt64(midiNote) &* 6_364_136_223_846_793_005 &+ 1
        var peak = 0.0

        for frame in 0..<frameCount {
            let time = Double(frame) / sampleRate
            let attack = min(1.0, time / 0.0045)
            let attackShape = attack * attack * (3.0 - 2.0 * attack)
            let decay = exp(-time * (2.55 + Double(midiNote - 60) * 0.035))
            let releaseStart = noteDuration - 0.055
            let release: Double
            if time > releaseStart {
                let progress = min(1.0, (time - releaseStart) / 0.055)
                release = 0.5 + 0.5 * cos(.pi * progress)
            } else {
                release = 1.0
            }

            var tone = 0.0
            for harmonic in 1...6 {
                let order = Double(harmonic)
                let inharmonicFrequency = frequency * order
                    * sqrt(1.0 + 0.00028 * order * order)
                let harmonicDecay = exp(-time * 0.52 * order)
                let amplitude = 0.72 / pow(order, 1.65)
                let phase = 2.0 * Double.pi * inharmonicFrequency * time
                    + 0.018 * sin(2.0 * Double.pi * 0.7 * time)
                tone += amplitude * harmonicDecay * sin(phase)
            }

            noiseState = noiseState &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            let noise = (Double(noiseState >> 40) / Double(1 << 24)) * 2.0 - 1.0
            let hammer = noise * 0.048 * exp(-time * 82.0)
            let body = tone * attackShape * decay * release
            let sample = body + hammer * attackShape
            samples[frame] = Float(sample)
            peak = max(peak, abs(sample))
        }

        guard peak > 0 else {
            return samples
        }

        let normalization = Double(PianoMelodyMixBudget.notePeak) / peak
        for frame in samples.indices {
            samples[frame] = Float(Double(samples[frame]) * normalization)
        }
        return samples
    }
}

protocol PianoMelodyAudioOutput: AnyObject {
    var voiceCount: Int { get }
    var isReady: Bool { get }
    func prepare(with format: AVAudioFormat) -> Bool
    func play(_ buffer: AVAudioPCMBuffer, midiNote: UInt8, voiceIndex: Int) -> Bool
    func stop()
}

final class SystemPianoMelodyAudioOutput: PianoMelodyAudioOutput {
    let voiceCount = PianoMelodyMixBudget.maximumPolyphony

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []

    var isReady: Bool {
        engine?.isRunning == true
    }

    func prepare(with format: AVAudioFormat) -> Bool {
        stop()

        let newEngine = AVAudioEngine()
        var newPlayers: [AVAudioPlayerNode] = []
        for _ in 0..<voiceCount {
            let player = AVAudioPlayerNode()
            newEngine.attach(player)
            newEngine.connect(player, to: newEngine.mainMixerNode, format: format)
            newPlayers.append(player)
        }
        newEngine.mainMixerNode.outputVolume = PianoMelodyMixBudget.masterMixerVolume
        newEngine.prepare()

        do {
            try newEngine.start()
        } catch {
            newEngine.stop()
            return false
        }

        engine = newEngine
        players = newPlayers
        return true
    }

    func play(_ buffer: AVAudioPCMBuffer, midiNote: UInt8, voiceIndex: Int) -> Bool {
        guard isReady,
              players.indices.contains(voiceIndex),
              buffer.frameLength > 0 else {
            return false
        }

        let player = players[voiceIndex]
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
        return true
    }

    func stop() {
        engine?.mainMixerNode.outputVolume = 0
        for player in players {
            player.stop()
        }
        engine?.stop()
        players.removeAll(keepingCapacity: false)
        engine = nil
    }
}

final class PianoMelodyPlayer {
    static let audioFailureRetryDelay: TimeInterval = 1
    static let maximumAudioFailureRetryDelay: TimeInterval = 30
    static let defaultIdleStopDelay: TimeInterval = 30

    private let lock = NSLock()
    private let audioOutput: PianoMelodyAudioOutput
    private let idleStopDelay: TimeInterval
    private let now: () -> TimeInterval
    private var cachedFormat: AVAudioFormat?
    private var cachedBuffers: [UInt8: AVAudioPCMBuffer]?
    private var sequence = PianoMelodySequence()
    private var nextVoiceIndex = 0
    private var nextAudioPrepareAttempt: TimeInterval = 0
    private var consecutiveAudioPrepareFailures = 0
    private var idleStopWorkItem: DispatchWorkItem?
    private var playbackGeneration: UInt64 = 0

    convenience init() {
        self.init(
            audioOutput: SystemPianoMelodyAudioOutput(),
            idleStopDelay: Self.defaultIdleStopDelay,
            now: { ProcessInfo.processInfo.systemUptime }
        )
    }

    init(
        audioOutput: PianoMelodyAudioOutput,
        idleStopDelay: TimeInterval = PianoMelodyPlayer.defaultIdleStopDelay,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.audioOutput = audioOutput
        self.idleStopDelay = max(0.01, idleStopDelay)
        self.now = now
    }

    deinit {
        stop()
    }

    @discardableResult
    func prepare() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        nextAudioPrepareAttempt = 0
        consecutiveAudioPrepareFailures = 0
        guard let materials = prepareMaterialsLocked() else {
            return false
        }
        if !audioOutput.isReady,
           !audioOutput.prepare(with: materials.format) {
            registerAudioPrepareFailure(at: now())
            return false
        }
        scheduleIdleStopLocked()
        return true
    }

    @discardableResult
    func playNextNote() -> PianoPhraseGesture? {
        lock.lock()
        defer { lock.unlock() }

        guard let materials = prepareMaterialsLocked() else {
            return nil
        }
        if !audioOutput.isReady {
            let currentTime = now()
            guard currentTime >= nextAudioPrepareAttempt else {
                return nil
            }
            guard audioOutput.prepare(with: materials.format) else {
                registerAudioPrepareFailure(at: currentTime)
                return nil
            }
            consecutiveAudioPrepareFailures = 0
            nextAudioPrepareAttempt = 0
        }

        let midiNote = sequence.currentNote
        let voiceIndex = nextVoiceIndex
        guard let buffer = materials.buffers[midiNote],
              audioOutput.play(buffer, midiNote: midiNote, voiceIndex: voiceIndex) else {
            scheduleIdleStopLocked()
            return nil
        }

        let gesture: PianoPhraseGesture?
        switch sequence.nextIndex {
        case 6:
            gesture = .halfPeek
        case 13:
            gesture = .nod
        default:
            gesture = nil
        }
        sequence.advance()
        nextVoiceIndex = (nextVoiceIndex + 1) % audioOutput.voiceCount
        scheduleIdleStopLocked()
        return gesture
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }

        cancelIdleStopLocked()
        audioOutput.stop()
        sequence.reset()
        nextVoiceIndex = 0
        nextAudioPrepareAttempt = 0
        consecutiveAudioPrepareFailures = 0
    }

    private func prepareMaterialsLocked() -> (
        format: AVAudioFormat,
        buffers: [UInt8: AVAudioPCMBuffer]
    )? {
        if let cachedFormat, let cachedBuffers {
            return (cachedFormat, cachedBuffers)
        }

        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: PianoMelodySynthesis.sampleRate,
            channels: 2
        ) else {
            return nil
        }

        var buffers: [UInt8: AVAudioPCMBuffer] = [:]
        for midiNote in Set(PianoMelodySequence.midiNotes) {
            let samples = PianoMelodySynthesis.noteSamples(midiNote: midiNote)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(samples.count)
            ) else {
                continue
            }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            guard let channels = buffer.floatChannelData else {
                continue
            }
            for frame in samples.indices {
                channels[0][frame] = samples[frame]
                channels[1][frame] = samples[frame]
            }
            buffers[midiNote] = buffer
        }

        cachedFormat = format
        cachedBuffers = buffers
        return (format, buffers)
    }

    private func scheduleIdleStopLocked() {
        cancelIdleStopLocked()
        playbackGeneration &+= 1
        let generation = playbackGeneration
        let workItem = DispatchWorkItem { [weak self] in
            self?.stopAfterIdle(generation: generation)
        }
        idleStopWorkItem = workItem
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + idleStopDelay,
            execute: workItem
        )
    }

    private func stopAfterIdle(generation: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == playbackGeneration else {
            return
        }
        idleStopWorkItem = nil
        audioOutput.stop()
    }

    private func cancelIdleStopLocked() {
        playbackGeneration &+= 1
        idleStopWorkItem?.cancel()
        idleStopWorkItem = nil
    }

    private func registerAudioPrepareFailure(at currentTime: TimeInterval) {
        consecutiveAudioPrepareFailures += 1
        let exponent = min(consecutiveAudioPrepareFailures - 1, 5)
        let delay = min(
            Self.maximumAudioFailureRetryDelay,
            Self.audioFailureRetryDelay * pow(2, Double(exponent))
        )
        nextAudioPrepareAttempt = currentTime + delay
    }
}
