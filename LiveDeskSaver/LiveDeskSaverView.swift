import AVFoundation
import ScreenSaver
import os

private let log = Logger(subsystem: "com.bestcarly.LiveDesk", category: "Saver")

/// Process-wide view of whether the system is really showing the screen saver.
///
/// On macOS 14+ the `legacyScreenSaver` host keeps every view it ever created alive, restarts
/// all of them whenever it creates a new one, does not reliably call `stopAnimation()` and
/// reports `isPreview == false` for the System Settings preview. The view therefore cannot
/// trust its own lifecycle and derives what to do from the signals below instead.
private enum SaverSession {
    static let changed = Notification.Name("LiveDeskSaverSessionChanged")
    private static let settingsBundleID = "com.apple.systempreferences"
    private static let engineBundleID = "com.apple.ScreenSaver.Engine"

    /// `didstart` was received and no `willstop` since.
    private static var started = false
    /// `willstop` was received; the lock state is ignored until the screen has been unlocked,
    /// so the video does not restart behind the password prompt.
    private static var dismissed = false
    private static var installed = false
    /// Creation time of the newest view. Older views are leftovers of earlier presentations.
    static var newestCreation = Date.distantPast
    static weak var audioOwner: LiveDeskSaverView?

    static func install() {
        guard !installed else { return }
        installed = true
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            forName: Notification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main
        ) { _ in
            started = true
            dismissed = false
            NotificationCenter.default.post(name: changed, object: nil)
        }
        for name in ["com.apple.screensaver.willstop", "com.apple.screensaver.didstop"] {
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                started = false
                dismissed = true
                NotificationCenter.default.post(name: changed, object: nil)
            }
        }
    }

    /// True while the saver is on screen. The host is often launched after `didstart` was
    /// posted, so the notification alone is not enough: the session is also reported as locked
    /// for as long as the saver runs (even when no password is required), and a manual start
    /// runs ScreenSaverEngine.
    static var isShowing: Bool {
        if started { return true }
        let locked = screenIsLocked
        let engine = isRunning(engineBundleID)
        if dismissed {
            if locked || engine { return false }
            dismissed = false
        }
        return locked || engine
    }

    /// True while System Settings is frontmost, i.e. its preview may be visible.
    static var settingsIsFront: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID)
            .contains { $0.isActive }
    }

    private static var screenIsLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}

@objc(LiveDeskSaverView)
final class LiveDeskSaverView: ScreenSaverView {
    private enum Mode: String { case saver, settings, idle }

    private let playerLayer = AVPlayerLayer()
    private let messageLayer = CATextLayer()
    private let clockLayer = CATextLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var playlist: [URL] = []
    private var index = 0
    private var config = SaverConfig()
    private var observers: [NSObjectProtocol] = []
    private var itemObservers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var mode = Mode.idle
    private var idleTicks = 0
    private let created = Date()
    private let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    deinit {
        timer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }

    private func setUp() {
        animationTimeInterval = 1
        wantsLayer = true
        guard let root = layer else { return }
        root.backgroundColor = NSColor.black.cgColor

        playerLayer.frame = bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        root.addSublayer(playerLayer)

        for text in [messageLayer, clockLayer] {
            text.contentsScale = window?.backingScaleFactor ?? 2
            text.foregroundColor = NSColor.white.cgColor
            text.isHidden = true
            root.addSublayer(text)
        }
        messageLayer.alignmentMode = .center
        messageLayer.isWrapped = true
        clockLayer.alignmentMode = .right
        clockLayer.shadowOpacity = 0.6
        clockLayer.shadowRadius = 8
        clockLayer.shadowOffset = .zero

        SaverSession.install()
        SaverSession.newestCreation = created
        observers.append(NotificationCenter.default.addObserver(
            forName: SaverSession.changed, object: nil, queue: .main
        ) { [weak self] _ in
            self?.evaluate()
        })
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.evaluate() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Also retires the views of earlier presentations right away.
        NotificationCenter.default.post(name: SaverSession.changed, object: nil)
    }

    /// Views created within this window of the newest one belong to the same presentation
    /// (one view per display).
    private var isCurrent: Bool {
        created >= SaverSession.newestCreation.addingTimeInterval(-3)
    }

    private func evaluate() {
        let visible = isCurrent && min(bounds.width, bounds.height) >= 32
        let next: Mode
        if !visible {
            next = .idle
        } else if SaverSession.isShowing {
            next = .saver
        } else if SaverSession.settingsIsFront {
            next = .settings
        } else {
            next = .idle
        }
        if next != mode {
            log.info("mode \(self.mode.rawValue, privacy: .public) -> \(next.rawValue, privacy: .public)")
            mode = next
        }

        guard mode != .idle else {
            // Dismissed, or a preview whose window is gone: stop decoding and release the audio.
            player?.pause()
            idleTicks += 1
            if idleTicks >= 3 || !isCurrent { tearDown() }
            return
        }
        idleTicks = 0
        if player == nil { loadContent() }
        guard let player else { return }

        // Sound only while the saver itself is on screen, and from one display only.
        var audible = mode == .saver && !config.muted
        if audible {
            if let owner = SaverSession.audioOwner, owner !== self, owner.mode == .saver {
                audible = false
            } else {
                SaverSession.audioOwner = self
            }
        }
        if player.isMuted == audible { player.isMuted = !audible }
        // A video that cannot be opened never ends, so skip it here.
        if playlist.count > 1, player.currentItem?.status == .failed { advance() }
        if player.rate == 0 { player.play() }
    }

    private func loadContent() {
        playlist = []
        index = 0
        if let stored = SaverStore.load() {
            config = stored.config
            playlist = SaverStore.mediaURLs(for: stored.config, in: stored.directory)
            if config.shuffle { playlist.shuffle() }
        }
        clockLayer.isHidden = !config.showClock
        guard !playlist.isEmpty else {
            showMessage("尚未选择视频\n请打开 LiveDesk，在“屏幕保护”中添加视频")
            return
        }
        messageLayer.isHidden = true

        let player = AVQueuePlayer()
        player.isMuted = true
        player.volume = Float(config.volume)
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = config.scaling.videoGravity
        self.player = player

        if playlist.count == 1 {
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: playlist[0]))
        } else {
            player.actionAtItemEnd = .pause
            player.replaceCurrentItem(with: AVPlayerItem(url: playlist[0]))
            // A video that fails part-way moves on like one that ended.
            let names: [Notification.Name] = [.AVPlayerItemDidPlayToEndTime, .AVPlayerItemFailedToPlayToEndTime]
            itemObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    guard let self, let item = note.object as? AVPlayerItem,
                          item === self.player?.currentItem else { return }
                    self.advance()
                }
            }
        }
    }

    private func advance() {
        guard let player, !playlist.isEmpty else { return }
        index = (index + 1) % playlist.count
        player.replaceCurrentItem(with: AVPlayerItem(url: playlist[index]))
        player.play()
    }

    private func tearDown() {
        guard player != nil else { return }
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemObservers = []
        player?.pause()
        player?.removeAllItems()
        looper = nil
        playerLayer.player = nil
        player = nil
    }

    private func showMessage(_ text: String) {
        messageLayer.string = text
        messageLayer.isHidden = false
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = min(bounds.width, bounds.height)
        messageLayer.fontSize = max(11, scale / 28)
        messageLayer.frame = CGRect(
            x: bounds.width * 0.1, y: bounds.midY - scale / 10,
            width: bounds.width * 0.8, height: scale / 5)
        clockLayer.fontSize = max(12, scale / 9)
        clockLayer.frame = CGRect(
            x: 0, y: scale / 18,
            width: bounds.width - scale / 14, height: scale / 7)
        CATransaction.commit()
    }

    override func startAnimation() {
        super.startAnimation()
        evaluate()
    }

    override func stopAnimation() {
        super.stopAnimation()
        player?.pause()
    }

    override func animateOneFrame() {
        guard config.showClock, !clockLayer.isHidden else { return }
        let text = clockFormatter.string(from: Date())
        if clockLayer.string as? String != text {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            clockLayer.string = text
            CATransaction.commit()
        }
    }

    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
    }
}
