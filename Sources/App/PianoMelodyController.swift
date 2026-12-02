import Foundation

protocol PianoMelodyPlaying: AnyObject {
    @discardableResult
    func prepare() -> Bool
    @discardableResult
    func playNextNote() -> PianoPhraseGesture?
    func stop()
}

/// 把所有可能与音频硬件交互的工作放到同一条串行队列。
///
/// 状态代号在队列外同步递增：关停后排队的旧按键会在真正执行前失效，
/// 新状态仍按 setActive/play 的调用顺序进入队列，不会异步乱序。
final class PianoMelodyController {
    private let queue: DispatchQueue
    private let playerFactory: () -> PianoMelodyPlaying
    private let stateLock = NSLock()
    private var generation: UInt64 = 0
    private var desiredActive = false

    /// 只在串行队列内访问。
    private var player: PianoMelodyPlaying?

    init(
        label: String,
        playerFactory: @escaping () -> PianoMelodyPlaying
    ) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        self.playerFactory = playerFactory
    }

    func setActive(_ active: Bool) {
        stateLock.lock()
        guard desiredActive != active else {
            stateLock.unlock()
            return
        }
        desiredActive = active
        generation &+= 1
        let transition = generation
        stateLock.unlock()

        if active {
            queue.async { [weak self] in
                self?.prepareIfCurrent(transition)
            }
        } else {
            queue.async { [weak self] in
                self?.performStop()
            }
        }
    }

    /// 只登记一次播放，不在调用线程等待构造、预热或重试。
    func play(onPhrase: ((PianoPhraseGesture) -> Void)? = nil) {
        stateLock.lock()
        guard desiredActive else {
            stateLock.unlock()
            return
        }
        let currentTransition = generation
        stateLock.unlock()

        queue.async { [weak self] in
            self?.performPlay(ifCurrent: currentTransition, onPhrase: onPhrase)
        }
    }

    /// 正常暂停和关闭音效使用此入口，调用线程不会等待音频设备。
    func stop() {
        setActive(false)
    }

    /// 仅供应用退出使用。最后一项 stop 同步执行，确保进程结束前发出关停。
    func stopAndWait() {
        stateLock.lock()
        desiredActive = false
        generation &+= 1
        stateLock.unlock()

        queue.sync {
            player?.stop()
        }
    }

    private func prepareIfCurrent(_ transition: UInt64) {
        guard isCurrent(transition) else { return }
        let player = ensurePlayer()

        guard isCurrent(transition) else {
            player.stop()
            return
        }

        _ = player.prepare()
        if !isCurrent(transition) {
            player.stop()
        }
    }

    private func performPlay(
        ifCurrent transition: UInt64,
        onPhrase: ((PianoPhraseGesture) -> Void)?
    ) {
        guard isCurrent(transition) else { return }
        let player = ensurePlayer()

        guard isCurrent(transition) else {
            player.stop()
            return
        }

        // 首次和音频设备空闲后的 prepare 由 Core 的 playNextNote() 负责，
        // 这里只保证它在专用串行队列上执行。
        guard let gesture = player.playNextNote(),
              let onPhrase else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrent(transition) else { return }
            onPhrase(gesture)
        }
    }

    private func performStop() {
        player?.stop()
    }

    private func ensurePlayer() -> PianoMelodyPlaying {
        if let player {
            return player
        }
        let player = playerFactory()
        self.player = player
        return player
    }

    private func isCurrent(_ transition: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return desiredActive && generation == transition
    }
}
