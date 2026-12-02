import AVFoundation
import Foundation

private final class RecordingPianoAudioOutput: PianoMelodyAudioOutput {
    let voiceCount = PianoMelodyMixBudget.maximumPolyphony

    var isReady = false
    var failNextPrepare = false
    var failNextPlay = false
    private(set) var prepareCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var playEvents: [
        (midiNote: UInt8, voiceIndex: Int, frameLength: AVAudioFrameCount, firstSample: Float)
    ] = []

    func prepare(with format: AVAudioFormat) -> Bool {
        prepareCallCount += 1
        if failNextPrepare {
            failNextPrepare = false
            isReady = false
            return false
        }
        isReady = true
        return true
    }

    func play(_ buffer: AVAudioPCMBuffer, midiNote: UInt8, voiceIndex: Int) -> Bool {
        guard isReady else {
            return false
        }
        if failNextPlay {
            failNextPlay = false
            return false
        }
        playEvents.append((
            midiNote: midiNote,
            voiceIndex: voiceIndex,
            frameLength: buffer.frameLength,
            firstSample: buffer.floatChannelData?[0][0] ?? .nan
        ))
        return true
    }

    func stop() {
        stopCallCount += 1
        isReady = false
    }
}

private enum OfflinePianoRenderer {
    private struct NoteEvent {
        let startFrame: Int
        let samples: [Float]
    }

    static func frameCount(noteCount: Int, noteInterval: Double) -> Int {
        let noteSpan = Double(noteCount) * noteInterval
        let duration = noteSpan + PianoMelodySynthesis.noteDuration
        return Int((duration * PianoMelodySynthesis.sampleRate).rounded(.up))
    }

    static func interleavedStereo(
        cycles: Int,
        noteInterval: Double,
        noteLimit: Int? = nil
    ) -> [Float] {
        let notes = PianoMelodySequence.midiNotes
        let sampleRate = PianoMelodySynthesis.sampleRate
        let totalNoteCount = min(notes.count * cycles, noteLimit ?? Int.max)
        let frameCount = frameCount(
            noteCount: totalNoteCount,
            noteInterval: noteInterval
        )
        let samplesByNote = Dictionary(
            uniqueKeysWithValues: Set(notes).map {
                ($0, PianoMelodySynthesis.noteSamples(midiNote: $0))
            }
        )
        let intervalFrames = Int((noteInterval * sampleRate).rounded())
        var eventsByVoice = [[NoteEvent]](
            repeating: [],
            count: PianoMelodyMixBudget.maximumPolyphony
        )

        for noteIndex in 0..<totalNoteCount {
            let midiNote = notes[noteIndex % notes.count]
            guard let note = samplesByNote[midiNote] else {
                continue
            }
            let voice = noteIndex % eventsByVoice.count
            eventsByVoice[voice].append(NoteEvent(
                startFrame: noteIndex * intervalFrames,
                samples: note
            ))
        }

        var mono = [Float](repeating: 0, count: frameCount)
        var activeEventIndices = [Int](
            repeating: -1,
            count: eventsByVoice.count
        )
        for frame in mono.indices {
            var mixed: Float = 0
            for voice in eventsByVoice.indices {
                let events = eventsByVoice[voice]
                while activeEventIndices[voice] + 1 < events.count,
                      events[activeEventIndices[voice] + 1].startFrame <= frame {
                    activeEventIndices[voice] += 1
                }

                let eventIndex = activeEventIndices[voice]
                guard eventIndex >= 0 else {
                    continue
                }
                let event = events[eventIndex]
                let offset = frame - event.startFrame
                if event.samples.indices.contains(offset) {
                    mixed += event.samples[offset]
                }
            }
            mono[frame] = mixed * PianoMelodyMixBudget.masterMixerVolume
        }

        var stereo: [Float] = []
        stereo.reserveCapacity(frameCount * 2)
        for sample in mono {
            stereo.append(sample)
            stereo.append(sample)
        }
        return stereo
    }

    static func wavData(
        cycles: Int,
        noteInterval: Double,
        noteLimit: Int? = nil
    ) -> Data {
        let samples = interleavedStereo(
            cycles: cycles,
            noteInterval: noteInterval,
            noteLimit: noteLimit
        )
        let channels: UInt16 = 2
        let bitsPerSample: UInt16 = 16
        let bytesPerSample = UInt32(bitsPerSample / 8)
        let dataSize = UInt32(samples.count) * bytesPerSample
        let byteRate = UInt32(PianoMelodySynthesis.sampleRate)
            * UInt32(channels)
            * bytesPerSample
        let blockAlign = channels * (bitsPerSample / 8)

        var data = Data(capacity: 44 + Int(dataSize))
        data.appendASCII("RIFF")
        data.appendLittleEndian(UInt32(36) + dataSize)
        data.appendASCII("WAVE")
        data.appendASCII("fmt ")
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(channels)
        data.appendLittleEndian(UInt32(PianoMelodySynthesis.sampleRate))
        data.appendLittleEndian(byteRate)
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitsPerSample)
        data.appendASCII("data")
        data.appendLittleEndian(dataSize)

        data.reserveCapacity(44 + Int(dataSize))
        for sample in samples {
            let clamped = min(1, max(-1, sample))
            let value = Int16((clamped * Float(Int16.max)).rounded())
            data.appendLittleEndian(value)
        }
        return data
    }
}

private extension Data {
    mutating func appendASCII(_ string: String) {
        append(contentsOf: string.utf8)
    }

    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) {
            append(contentsOf: $0)
        }
    }
}

@main
enum PianoMelodyTests {
    private static let expectedNotes: [UInt8] = [
        60, 60, 67, 67, 69, 69, 67,
        65, 65, 64, 64, 62, 62, 60,
        67, 67, 65, 65, 64, 64, 62,
        67, 67, 65, 65, 64, 64, 62,
        60, 60, 67, 67, 69, 69, 67,
        65, 65, 64, 64, 62, 62, 60,
    ]

    static func main() throws {
        let options = try parseOptions()
        try testCompleteSequenceAndLoop()
        try testPhraseGesturesAndLoop()
        try testPlayFailureDoesNotConsumePhraseGesture()
        try testRapidRepeatedNotesAndBoundedVoices()
        try testEnvelopeAndTailSilence()
        try testStopIsImmediateAndResettable()
        try testPrepareFailureRecovers()
        try testPrepareWarmsDeviceAndIdleRelease()
        try testIdleStopPreservesSequence()
        try testIdleAndStopPreservePhraseGestureSemantics()
        try testMixBudgetLeavesHeadroom()
        try testOfflineWAVUsesSharedSource()

        if let exportURL = options.exportURL {
            let wav = OfflinePianoRenderer.wavData(
                cycles: options.cycles,
                noteInterval: options.noteInterval
            )
            try wav.write(to: exportURL, options: .atomic)
            let checksum = fnv1a(wav)
            print(String(
                format: "WAV: %@ (%d bytes, %d cycle(s), checksum 0x%016llx)",
                exportURL.path,
                wav.count,
                options.cycles,
                checksum
            ))
        }

        print("piano-melody-tests: PASS")
    }

    private static func testCompleteSequenceAndLoop() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(audioOutput: output)
        require(output.prepareCallCount == 0, "init does not prepare the output")
        require(player.prepare(), "device and material warm-up succeeds")
        require(output.prepareCallCount == 1, "prepare opens audio output on the controller queue")
        require(output.isReady, "warm output is ready before the first key")

        for _ in expectedNotes {
            player.playNextNote()
        }

        require(expectedNotes.count == 42, "the melody contains exactly 42 key presses")
        require(
            output.playEvents.map(\.midiNote) == expectedNotes,
            "all 42 notes follow the complete Twinkle Twinkle sequence"
        )
        require(output.prepareCallCount == 1, "one prepared output serves the whole sequence")

        player.playNextNote()
        require(output.playEvents.last?.midiNote == expectedNotes[0], "note 43 loops to note one")
    }

    private static func testPhraseGesturesAndLoop() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(audioOutput: output)
        require(player.prepare(), "phrase gesture test starts from a warm output")

        let expectedGestures = expectedNotes.indices.map { index -> PianoPhraseGesture? in
            switch index {
            case 6:
                return .halfPeek
            case 13:
                return .nod
            default:
                return nil
            }
        }
        var actualGestures: [PianoPhraseGesture?] = []
        for _ in 0..<(expectedNotes.count * 2) {
            actualGestures.append(player.playNextNote())
        }

        require(
            actualGestures == expectedGestures + expectedGestures,
            "only successful notes 7 and 14 emit phrase gestures in every cycle"
        )
        require(output.playEvents.count == 84, "two full phrase cycles play exactly 84 notes")
    }

    private static func testPlayFailureDoesNotConsumePhraseGesture() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(audioOutput: output)
        require(player.prepare(), "play failure test starts from a warm output")

        for noteIndex in 0..<6 {
            require(
                player.playNextNote() == nil,
                "note \(noteIndex + 1) before the phrase checkpoint stays quiet"
            )
        }
        let successfulPlayCount = output.playEvents.count
        output.failNextPlay = true

        require(
            player.playNextNote() == nil,
            "a failed audio output play never reports a phrase gesture"
        )
        require(
            output.playEvents.count == successfulPlayCount,
            "a failed audio output play emits no note event"
        )
        require(
            player.playNextNote() == .halfPeek,
            "retrying the failed note still reports the seventh-note gesture"
        )
        require(
            output.playEvents.last?.midiNote == expectedNotes[6],
            "retrying the failed note plays the seventh melody note"
        )

        for noteIndex in 7..<13 {
            require(
                player.playNextNote() == nil,
                "note \(noteIndex + 1) after the first checkpoint stays quiet"
            )
        }
        require(
            player.playNextNote() == .nod,
            "the fourteenth successful note reports nod"
        )
    }

    private static func testRapidRepeatedNotesAndBoundedVoices() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(audioOutput: output)
        require(player.prepare(), "rapid-note test starts from a warm active output")
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<120 {
            player.playNextNote()
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        require(output.playEvents.count == 120, "120 rapid presses produce 120 play events")
        require(
            output.playEvents[0].midiNote == output.playEvents[1].midiNote,
            "the opening repeated C is scheduled as two same-note hits"
        )
        require(
            output.playEvents[0].voiceIndex != output.playEvents[1].voiceIndex,
            "a rapid same-note repeat uses a different voice"
        )
        require(
            output.playEvents.allSatisfy { (0..<output.voiceCount).contains($0.voiceIndex) },
            "every scheduled voice stays inside the fixed polyphony pool"
        )
        require(
            Set(output.playEvents.map(\.voiceIndex)) == Set(0..<output.voiceCount),
            "all four voice slots are available"
        )
        require(
            output.playEvents.allSatisfy { $0.frameLength > 0 },
            "every event uses a non-empty reusable PCM buffer"
        )
        require(
            output.prepareCallCount == 1,
            "120 rapid presses reuse the single prepared audio output"
        )
        print(String(format: "Rapid scheduling: 120 prepared notes in %.4f sec", elapsed))
    }

    private static func testEnvelopeAndTailSilence() throws {
        let samples = PianoMelodySynthesis.noteSamples(midiNote: 60)
        let sampleRate = PianoMelodySynthesis.sampleRate
        let middleRange = Int(0.22 * sampleRate)..<Int(0.34 * sampleRate)
        let tailRange = (samples.count - Int(0.008 * sampleRate))..<samples.count
        let middleRMS = rms(samples, range: middleRange)
        let tailRMS = rms(samples, range: tailRange)
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }

        require(abs(samples[0]) < 1e-7, "the first PCM sample begins at silence")
        require(
            peak > 0.4 && peak <= PianoMelodyMixBudget.notePeak + 0.001,
            "the reusable PCM is normalized to the declared per-note peak"
        )
        require(middleRMS > 0.02, "the piano body remains audible after the hammer")
        require(tailRMS < middleRMS * 0.02, "the final release window decays near silence")
        require(abs(samples.last ?? 1) < 1e-7, "the final sample is silent")

        let repeated = PianoMelodySynthesis.noteSamples(midiNote: 60)
        require(fnv1a(samples) == fnv1a(repeated), "pure PCM generation is reproducible")
        require(
            fnv1a(samples) == 0xd6b7d38376d66f87,
            "the reviewed C4 PCM fixture checksum remains stable"
        )
        print(
            String(
                format: "PCM samples: first=%.9f middle=%.9f tail=%.9f checksum=0x%016llx",
                samples[0],
                samples[middleRange.lowerBound],
                samples[tailRange.lowerBound],
                fnv1a(samples)
            )
        )
    }

    private static func testStopIsImmediateAndResettable() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(audioOutput: output)
        player.playNextNote()
        player.playNextNote()
        require(output.isReady, "play prepares output when no warm-up was requested")
        require(output.playEvents.count == 2, "two notes are scheduled before stop")

        player.stop()

        require(output.stopCallCount == 1, "stop immediately calls the audio output")
        require(!output.isReady, "stop clears the output engine")

        player.playNextNote()
        require(output.playEvents.last?.voiceIndex == 0, "playback restarts at the first voice")
        require(output.playEvents.last?.midiNote == expectedNotes[0], "playback restarts at C")
    }

    private static func testPrepareFailureRecovers() throws {
        let output = RecordingPianoAudioOutput()
        output.failNextPrepare = true
        var currentTime = 100.0
        let player = PianoMelodyPlayer(
            audioOutput: output,
            now: { currentTime }
        )

        require(!player.prepare(), "a failed explicit prepare reports failure")
        require(output.prepareCallCount == 1, "the first prepare attempts to open output")
        require(output.playEvents.isEmpty, "a failed prepare does not pretend to play")

        player.playNextNote()
        require(output.prepareCallCount == 1, "an immediate next press respects retry backoff")
        require(output.playEvents.isEmpty, "backoff failure does not consume or play a note")

        currentTime += PianoMelodyPlayer.audioFailureRetryDelay + 0.01
        player.playNextNote()
        require(output.prepareCallCount == 2, "a later press retries output preparation once")
        require(
            output.playEvents.last?.midiNote == expectedNotes[0],
            "failed presses preserve the first melody note"
        )
    }

    private static func testPrepareWarmsDeviceAndIdleRelease() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(
            audioOutput: output,
            idleStopDelay: 0.04
        )
        require(
            PianoMelodyPlayer.defaultIdleStopDelay == 30,
            "production warm output remains available for a thirty-second idle window"
        )
        require(player.prepare(), "prepare warms finite PCM and opens audio output")
        require(output.prepareCallCount == 1, "prepare opens output without waiting for a key")
        require(output.isReady, "prepared output is immediately ready")
        require(
            waitUntil(timeout: 0.5) { output.stopCallCount == 1 },
            "successful prepare schedules an idle release"
        )
        require(!output.isReady, "idle release closes a prepared but unused output")

        player.playNextNote()
        require(
            output.playEvents.last?.midiNote == expectedNotes[0],
            "warming and releasing output does not advance the melody"
        )
    }

    private static func testIdleStopPreservesSequence() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(
            audioOutput: output,
            idleStopDelay: 0.4
        )
        require(player.prepare(), "prepare succeeds before the extension test")
        require(output.isReady, "prepared output is ready")

        Thread.sleep(forTimeInterval: 0.15)
        player.playNextNote()
        require(output.playEvents.last?.midiNote == expectedNotes[0], "first note plays before idle")
        Thread.sleep(forTimeInterval: 0.15)
        require(
            output.stopCallCount == 0,
            "each played note reschedules the idle release window"
        )

        require(
            waitUntil(timeout: 0.6) { output.stopCallCount == 1 },
            "idle work stops the audio output after the extended window"
        )
        require(!output.isReady, "idle work releases the output device")

        player.playNextNote()
        require(
            output.playEvents.last?.midiNote == expectedNotes[1],
            "idle stop preserves the next melody position"
        )
        require(output.prepareCallCount == 2, "playback reopens output after idle release")
    }

    private static func testIdleAndStopPreservePhraseGestureSemantics() throws {
        let output = RecordingPianoAudioOutput()
        let player = PianoMelodyPlayer(
            audioOutput: output,
            idleStopDelay: 0.08
        )
        require(player.prepare(), "idle gesture test prepares the output")

        for noteIndex in 0..<6 {
            require(
                player.playNextNote() == nil,
                "pre-idle note \(noteIndex + 1) emits no phrase gesture"
            )
        }
        require(
            waitUntil(timeout: 0.6) { output.stopCallCount == 1 },
            "idle release stops the output before the seventh note"
        )
        require(
            player.playNextNote() == .halfPeek,
            "idle release preserves the seventh-note phrase position"
        )

        player.stop()
        for noteIndex in 0..<6 {
            require(
                player.playNextNote() == nil,
                "post-stop note \(noteIndex + 1) starts a fresh phrase cycle"
            )
        }
        require(
            player.playNextNote() == .halfPeek,
            "explicit stop resets phrase progress to the seventh note"
        )
    }

    private static func testMixBudgetLeavesHeadroom() throws {
        require(
            PianoMelodyMixBudget.worstCaseMixedPeak <= 0.9,
            "four simultaneous note peaks leave at least ten percent mix headroom"
        )
        require(
            PianoMelodyMixBudget.headroom >= 0.1,
            "the declared mix headroom is measurable"
        )
        print(
            String(
                format: "Mix budget: peak=%.3f voices=%d mixer=%.3f worst=%.3f headroom=%.3f",
                PianoMelodyMixBudget.notePeak,
                PianoMelodyMixBudget.maximumPolyphony,
                PianoMelodyMixBudget.masterMixerVolume,
                PianoMelodyMixBudget.worstCaseMixedPeak,
                PianoMelodyMixBudget.headroom
            )
        )
    }

    private static func testOfflineWAVUsesSharedSource() throws {
        let noteInterval = 0.38
        let wav = OfflinePianoRenderer.wavData(
            cycles: 1,
            noteInterval: noteInterval
        )
        let bytes = [UInt8](wav)
        require(String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF", "WAV starts with RIFF")
        require(String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE", "WAV declares WAVE")
        require(String(bytes: bytes[12..<16], encoding: .ascii) == "fmt ", "WAV has fmt chunk")
        require(String(bytes: bytes[36..<40], encoding: .ascii) == "data", "WAV has data chunk")
        require(uint16LE(bytes, at: 20) == 1, "WAV uses PCM")
        require(uint16LE(bytes, at: 22) == 2, "WAV uses stereo")
        require(uint32LE(bytes, at: 24) == 44_100, "WAV uses the synthesis sample rate")
        require(uint16LE(bytes, at: 34) == 16, "WAV uses 16-bit samples")

        let expectedDataSize = OfflinePianoRenderer.frameCount(
            noteCount: PianoMelodySequence.midiNotes.count,
            noteInterval: noteInterval
        ) * 2 * 2
        require(uint32LE(bytes, at: 40) == UInt32(expectedDataSize), "WAV data size matches samples")
        require(wav.count == 44 + expectedDataSize, "WAV contains exactly one data chunk")

        let decoded = try decodePCM16Stereo(wav)
        let intervalFrames = Int(
            (noteInterval * PianoMelodySynthesis.sampleRate).rounded()
        )
        let checkpoints: [(name: String, noteIndex: Int)] = [
            ("first", 0),
            ("repeated", 1),
            ("middle", 21),
            ("last", 41),
        ]
        var checkpointEnergies: [String] = []
        for checkpoint in checkpoints {
            let startFrame = checkpoint.noteIndex * intervalFrames
                + Int(0.006 * PianoMelodySynthesis.sampleRate)
            let energy = stereoRMS(
                decoded,
                startFrame: startFrame,
                duration: 0.08
            )
            require(
                energy > 0.002,
                "\(checkpoint.name) note is audible after its WAV start"
            )
            checkpointEnergies.append(String(format: "%@=%.5f", checkpoint.name, energy))
        }
        require(decoded.first == 0, "WAV has no pre-roll energy before the first note")
        require(
            stereoRMS(
                decoded,
                startFrame: decoded.count / 2 - Int(0.02 * PianoMelodySynthesis.sampleRate),
                duration: 0.02
            ) < 1e-5,
            "WAV ends in a silent tail"
        )

        let gappedWAV = OfflinePianoRenderer.wavData(
            cycles: 1,
            noteInterval: 1.4,
            noteLimit: 3
        )
        let gapped = try decodePCM16Stereo(gappedWAV)
        let gappedIntervalFrames = Int(
            (1.4 * PianoMelodySynthesis.sampleRate).rounded()
        )
        require(
            stereoRMS(
                gapped,
                startFrame: gappedIntervalFrames - Int(0.22 * PianoMelodySynthesis.sampleRate),
                duration: 0.16
            ) < 1e-5,
            "a long note interval produces a measurable silent pause"
        )
        require(
            stereoRMS(
                gapped,
                startFrame: gappedIntervalFrames + Int(0.006 * PianoMelodySynthesis.sampleRate),
                duration: 0.08
            ) > 0.002,
            "energy resumes exactly after the sampled pause boundary"
        )
        print("WAV energy checkpoints: \(checkpointEnergies.joined(separator: " "))")
    }

    private static func decodePCM16Stereo(_ data: Data) throws -> [Float] {
        let bytes = [UInt8](data)
        guard bytes.count >= 44,
              String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
              String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE",
              String(bytes: bytes[36..<40], encoding: .ascii) == "data",
              uint16LE(bytes, at: 22) == 2,
              uint16LE(bytes, at: 34) == 16 else {
            throw TestFailure("invalid PCM16 stereo WAV")
        }
        let dataSize = Int(uint32LE(bytes, at: 40))
        guard bytes.count == 44 + dataSize, dataSize % 4 == 0 else {
            throw TestFailure("invalid WAV data length")
        }

        let frameCount = dataSize / 4
        var samples = [Float](repeating: 0, count: frameCount * 2)
        for frame in 0..<frameCount {
            let offset = 44 + frame * 4
            samples[frame * 2] = Float(int16LE(bytes, at: offset)) / Float(Int16.max)
            samples[frame * 2 + 1] = Float(int16LE(bytes, at: offset + 2)) / Float(Int16.max)
        }
        return samples
    }

    private static func stereoRMS(
        _ samples: [Float],
        startFrame: Int,
        duration: Double
    ) -> Double {
        let frameCount = Int((duration * PianoMelodySynthesis.sampleRate).rounded())
        let firstFrame = max(0, startFrame)
        let lastFrame = min(samples.count / 2, firstFrame + frameCount)
        guard firstFrame < lastFrame else {
            return 0
        }

        var sum = 0.0
        for frame in firstFrame..<lastFrame {
            let sample = Double(samples[frame * 2])
            sum += sample * sample
        }
        return sqrt(sum / Double(lastFrame - firstFrame))
    }

    private static func parseOptions() throws -> (
        exportURL: URL?,
        cycles: Int,
        noteInterval: Double
    ) {
        var arguments = Array(CommandLine.arguments.dropFirst())
        var exportURL: URL?
        var cycles = 1
        var noteInterval = 0.38

        while !arguments.isEmpty {
            let argument = arguments.removeFirst()
            switch argument {
            case "--export-wav":
                guard !arguments.isEmpty else {
                    throw TestFailure("--export-wav requires a path")
                }
                exportURL = URL(fileURLWithPath: arguments.removeFirst())
            case "--cycles":
                guard let value = arguments.first, let parsed = Int(value), (1...32).contains(parsed) else {
                    throw TestFailure("--cycles must be an integer from 1 through 32")
                }
                cycles = parsed
                arguments.removeFirst()
            case "--note-interval":
                guard let value = arguments.first,
                      let parsed = Double(value),
                      parsed.isFinite,
                      (0.2...2.0).contains(parsed) else {
                    throw TestFailure("--note-interval must be a value from 0.2 through 2.0")
                }
                noteInterval = parsed
                arguments.removeFirst()
            case "--help", "-h":
                print(
                    "Usage: piano-melody-tests.sh "
                        + "[--export-wav PATH] [--cycles 1...32] "
                        + "[--note-interval 0.2...2.0]"
                )
                exit(0)
            default:
                throw TestFailure("unknown argument: \(argument)")
            }
        }
        return (exportURL, cycles, noteInterval)
    }

    private static func rms(_ samples: [Float], range: Range<Int>) -> Double {
        guard !range.isEmpty else {
            return 0
        }
        let sum = range.reduce(0.0) {
            $0 + Double(samples[$1]) * Double(samples[$1])
        }
        return sqrt(sum / Double(range.count))
    }

    private static func fnv1a(_ samples: [Float]) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { bytes in
                for byte in bytes {
                    hash ^= UInt64(byte)
                    hash &*= 1_099_511_628_211
                }
            }
        }
        return hash
    }

    private static func fnv1a(_ data: Data) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private static func uint16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func int16LE(_ bytes: [UInt8], at offset: Int) -> Int16 {
        Int16(bitPattern: uint16LE(bytes, at: offset))
    }

    private static func uint32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}

private func waitUntil(
    timeout: TimeInterval,
    condition: () -> Bool
) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    repeat {
        if condition() {
            return true
        }
        Thread.sleep(forTimeInterval: 0.005)
    } while ProcessInfo.processInfo.systemUptime < deadline
    return condition()
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

private func require(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}
