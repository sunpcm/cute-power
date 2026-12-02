import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ description: String) {
    if !condition() {
        fputs("失败：\(description)\n", stderr)
        exit(1)
    }
    print("通过：\(description)")
}

private func waitUntil(
    timeout: TimeInterval = 2,
    _ condition: () -> Bool
) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return condition()
}

private func pumpMainRunLoop(
    timeout: TimeInterval = 1,
    until condition: () -> Bool
) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if condition() {
            return true
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    } while Date() < deadline
    return condition()
}

private final class PhraseRecorder {
    private let lock = NSLock()
    private var recordedGestures: [PianoPhraseGesture] = []
    private var recordedMainThreadFlags: [Bool] = []

    var gestures: [PianoPhraseGesture] {
        lock.lock()
        defer { lock.unlock() }
        return recordedGestures
    }

    var mainThreadFlags: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return recordedMainThreadFlags
    }

    func record(_ gesture: PianoPhraseGesture) {
        lock.lock()
        recordedGestures.append(gesture)
        recordedMainThreadFlags.append(Thread.isMainThread)
        lock.unlock()
    }
}

private final class RecordingPianoPlayer: PianoMelodyPlaying {
    private let lock = NSLock()
    private var recordedEvents: [String] = []
    private var recordedFactoryRanOnMainThread: Bool?
    private var gestureForNextPlay: PianoPhraseGesture?
    private let prepareDelay: TimeInterval
    private let playDelay: TimeInterval
    private let stopDelay: TimeInterval

    init(
        prepareDelay: TimeInterval = 0,
        playDelay: TimeInterval = 0,
        stopDelay: TimeInterval = 0
    ) {
        self.prepareDelay = prepareDelay
        self.playDelay = playDelay
        self.stopDelay = stopDelay
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedEvents
    }

    var factoryRanOnMainThread: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return recordedFactoryRanOnMainThread
    }

    var nextGesture: PianoPhraseGesture? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return gestureForNextPlay
        }
        set {
            lock.lock()
            gestureForNextPlay = newValue
            lock.unlock()
        }
    }

    func recordFactoryThread() {
        lock.lock()
        recordedFactoryRanOnMainThread = Thread.isMainThread
        lock.unlock()
    }

    @discardableResult
    func prepare() -> Bool {
        Thread.sleep(forTimeInterval: prepareDelay)
        append("prepare")
        return true
    }

    @discardableResult
    func playNextNote() -> PianoPhraseGesture? {
        Thread.sleep(forTimeInterval: playDelay)
        append("play")
        lock.lock()
        defer { lock.unlock() }
        return gestureForNextPlay
    }

    func stop() {
        Thread.sleep(forTimeInterval: stopDelay)
        append("stop")
    }

    private func append(_ event: String) {
        lock.lock()
        recordedEvents.append(event)
        lock.unlock()
    }
}

@main
enum PianoMelodyControllerTests {
    static func main() {
        testSlowPreparationAndConstructionStayOffMainThread()
        testStopInvalidatesQueuedOldNotesAndResumesInOrder()
        testPhraseCallbackUsesMainThread()
        testNilPhraseDoesNotCallCallback()
        testDisableReenableRejectsQueuedOldPhrase()
        print("piano-melody-controller-tests: PASS")
    }

    private static func testSlowPreparationAndConstructionStayOffMainThread() {
        let fake = RecordingPianoPlayer(prepareDelay: 0.25)
        let controller = PianoMelodyController(label: "controller-tests.slow") {
            Thread.sleep(forTimeInterval: 0.2)
            fake.recordFactoryThread()
            return fake
        }

        let activationStart = ProcessInfo.processInfo.systemUptime
        controller.setActive(true)
        let activationElapsed = ProcessInfo.processInfo.systemUptime - activationStart
        expect(activationElapsed < 0.05, "慢速构造和预热不会阻塞启用调用")

        let playStart = ProcessInfo.processInfo.systemUptime
        controller.play()
        let playElapsed = ProcessInfo.processInfo.systemUptime - playStart
        expect(playElapsed < 0.05, "物理键播放登记不会阻塞输入线程")
        expect(
            waitUntil { fake.events.contains("play") },
            "排队中的首次播放最终执行"
        )
        expect(fake.factoryRanOnMainThread == false, "播放器构造运行在专用队列")
        expect(
            fake.events == ["prepare", "play"],
            "预热完成后才按 FIFO 播放"
        )

        let stopStart = ProcessInfo.processInfo.systemUptime
        controller.stopAndWait()
        let stopElapsed = ProcessInfo.processInfo.systemUptime - stopStart
        expect(stopElapsed < 0.05, "退出同步关停在播放器已空闲时保持轻量")
        expect(fake.events.last == "stop", "退出前最终关停音频输出")
    }

    private static func testStopInvalidatesQueuedOldNotesAndResumesInOrder() {
        let fake = RecordingPianoPlayer(playDelay: 0.02)
        let controller = PianoMelodyController(label: "controller-tests.cancel") {
            fake.recordFactoryThread()
            return fake
        }

        controller.setActive(true)
        expect(
            waitUntil { fake.events.contains("prepare") },
            "测试前完成预热"
        )

        let enqueueStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<80 {
            controller.play()
        }
        let enqueueElapsed = ProcessInfo.processInfo.systemUptime - enqueueStart
        expect(enqueueElapsed < 0.05, "连续按键只登记任务，不在输入线程播放")

        controller.setActive(false)
        expect(
            waitUntil { fake.events.contains("stop") },
            "关停按 FIFO 执行"
        )
        let playedAtStop = fake.events.filter { $0 == "play" }.count
        expect(playedAtStop < 80, "关停使大量排队旧音失效")

        Thread.sleep(forTimeInterval: 0.1)
        let playedAfterWait = fake.events.filter { $0 == "play" }.count
        expect(playedAfterWait == playedAtStop, "关停结束后不再回放旧队列")

        controller.setActive(true)
        expect(
            waitUntil(timeout: 1) {
                fake.events.filter { $0 == "prepare" }.count == 2
            },
            "恢复后重新预热"
        )
        controller.play()
        expect(
            waitUntil(timeout: 1) {
                fake.events.filter { $0 == "play" }.count == playedAtStop + 1
            },
            "恢复后可以再次播放"
        )

        let events = fake.events
        let lastStop = events.lastIndex(of: "stop")
        let lastPrepare = events.lastIndex(of: "prepare")
        if let lastStop, let lastPrepare {
            expect(lastStop < lastPrepare, "重新启用严格排在关停之后")
        } else {
            expect(false, "恢复流程包含完整关停和预热")
        }

        controller.stopAndWait()
    }

    private static func testPhraseCallbackUsesMainThread() {
        let fake = RecordingPianoPlayer()
        let controller = PianoMelodyController(label: "controller-tests.phrase-main") {
            fake
        }
        let recorder = PhraseRecorder()

        controller.setActive(true)
        expect(
            waitUntil { fake.events.contains("prepare") },
            "乐句回调测试前完成预热"
        )
        fake.nextGesture = .halfPeek
        let playStart = ProcessInfo.processInfo.systemUptime
        controller.play(onPhrase: recorder.record)
        let playElapsed = ProcessInfo.processInfo.systemUptime - playStart
        expect(playElapsed < 0.05, "登记乐句播放不会阻塞输入线程")
        expect(
            pumpMainRunLoop { recorder.gestures == [.halfPeek] },
            "真实成功音符的乐句探头最终送达"
        )
        expect(
            recorder.mainThreadFlags == [true],
            "乐句探头只在主线程交付"
        )

        controller.stopAndWait()
    }

    private static func testNilPhraseDoesNotCallCallback() {
        let fake = RecordingPianoPlayer()
        let controller = PianoMelodyController(label: "controller-tests.phrase-nil") {
            fake
        }
        let recorder = PhraseRecorder()

        controller.setActive(true)
        expect(
            waitUntil { fake.events.contains("prepare") },
            "静音乐句测试前完成预热"
        )
        fake.nextGesture = nil
        controller.play(onPhrase: recorder.record)
        expect(
            waitUntil { fake.events.filter { $0 == "play" }.count == 1 },
            "普通音符仍正常执行播放"
        )
        _ = pumpMainRunLoop(timeout: 0.15) { !recorder.gestures.isEmpty }
        expect(recorder.gestures.isEmpty, "普通成功音符不会误发乐句探头")

        controller.stopAndWait()
    }

    private static func testDisableReenableRejectsQueuedOldPhrase() {
        let fake = RecordingPianoPlayer()
        let controller = PianoMelodyController(label: "controller-tests.phrase-stale") {
            fake
        }
        let recorder = PhraseRecorder()

        controller.setActive(true)
        expect(
            waitUntil { fake.events.contains("prepare") },
            "过期回调测试前完成首次预热"
        )
        fake.nextGesture = .nod
        controller.play(onPhrase: recorder.record)
        expect(
            waitUntil { fake.events.filter { $0 == "play" }.count == 1 },
            "旧乐句已进入待主线程交付状态"
        )
        expect(recorder.gestures.isEmpty, "未泵主线程前旧乐句尚未交付")

        controller.setActive(false)
        controller.setActive(true)
        expect(
            !pumpMainRunLoop(timeout: 0.3) { !recorder.gestures.isEmpty },
            "关停再启用后拒绝上一代排队乐句"
        )
        expect(
            waitUntil(timeout: 1) {
                fake.events.filter { $0 == "prepare" }.count == 2
            },
            "重新启用完成新一代预热"
        )

        fake.nextGesture = .halfPeek
        controller.play(onPhrase: recorder.record)
        expect(
            pumpMainRunLoop { recorder.gestures == [.halfPeek] },
            "新一代乐句只交付自己的探头"
        )

        controller.stopAndWait()
    }
}
