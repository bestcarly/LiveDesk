import AVFoundation
import ScreenSaver

@objc(LiveDeskSaverView)
final class LiveDeskSaverView: ScreenSaverView {
    private let playerLayer = AVPlayerLayer()
    private let messageLayer = CATextLayer()
    private let clockLayer = CATextLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var playlist: [URL] = []
    private var index = 0
    private var config = SaverConfig()
    private var observers: [NSObjectProtocol] = []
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
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            DistributedNotificationCenter.default().removeObserver($0)
        }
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

        loadContent()

        // The host keeps instances alive after the saver is dismissed on macOS 14+, and does not
        // reliably call stopAnimation(), so playback has to be stopped from this notification.
        let willStop = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screensaver.willstop"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.tearDown()
        }
        observers.append(willStop)
    }

    private func loadContent() {
        if let stored = SaverStore.load() {
            config = stored.config
            playlist = SaverStore.mediaURLs(for: stored.config, in: stored.directory)
            if config.shuffle { playlist.shuffle() }
        }
        guard !playlist.isEmpty else {
            showMessage("尚未选择视频\n请打开 LiveDesk，在“屏幕保护”中添加视频")
            return
        }

        let player = AVQueuePlayer()
        player.isMuted = config.muted || isPreview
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
            let ended = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
            ) { [weak self] note in
                guard let self, let item = note.object as? AVPlayerItem,
                      item === self.player?.currentItem else { return }
                self.advance()
            }
            observers.append(ended)
        }
        clockLayer.isHidden = !config.showClock
    }

    private func advance() {
        guard let player, !playlist.isEmpty else { return }
        index = (index + 1) % playlist.count
        player.replaceCurrentItem(with: AVPlayerItem(url: playlist[index]))
        player.play()
    }

    private func tearDown() {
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
        player?.play()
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
