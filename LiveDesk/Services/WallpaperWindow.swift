import AVFoundation
import AppKit

private final class WallpaperHostView: NSView {
    let playerLayer = AVPlayerLayer()
    let imageLayer = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        layer = root
        for sublayer in [playerLayer, imageLayer] {
            sublayer.frame = bounds
            sublayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            sublayer.isHidden = true
            root.addSublayer(sublayer)
        }
        imageLayer.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

private extension MediaScaling {
    var contentsGravity: CALayerContentsGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit: return .resizeAspect
        case .stretch: return .resize
        case .center: return .center
        }
    }
}

/// A borderless window that sits between the system wallpaper and the desktop icons and shows
/// an image or a looping video. The system wallpaper is left alone, so it stays free for the
/// lock screen.
@MainActor
final class WallpaperWindow {
    private let window: NSWindow
    private let host = WallpaperHostView(frame: .zero)
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private(set) var itemID: UUID?
    private var isPlaying = false
    /// The image and decode size currently loaded, so a scaling change only reloads when needed.
    private var imageKey: String?

    init(screen: NSScreen) {
        // A panel, not a window: AppKit ignores panels when it decides whether the app has
        // visible windows, so the main window still opens at launch and on a Dock click.
        let panel = NSPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        // Hiding the app (⌘H) must not take the wallpaper away.
        panel.canHide = false
        window = panel
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host

        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        host.playerLayer.player = player
        move(to: screen)
    }

    /// False when other windows hide the desktop completely, e.g. behind a maximized window.
    var isVisibleOnScreen: Bool { window.occlusionState.contains(.visible) }

    func move(to screen: NSScreen) {
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: true)
        }
        window.orderBack(nil)
    }

    func show(_ item: MediaItem, scaling: MediaScaling, muted: Bool, volume: Double) {
        switch item.kind {
        case .video: showVideo(item, scaling: scaling, muted: muted, volume: volume)
        case .image: showImage(item, scaling: scaling)
        }
    }

    private func showVideo(_ item: MediaItem, scaling: MediaScaling, muted: Bool, volume: Double) {
        host.playerLayer.videoGravity = scaling.videoGravity
        player.isMuted = muted
        player.volume = Float(volume)
        guard itemID != item.id else { return }
        itemID = item.id
        imageKey = nil
        host.imageLayer.isHidden = true
        host.imageLayer.contents = nil
        host.playerLayer.isHidden = false
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: item.fileURL))
        if isPlaying { player.play() }
    }

    private func showImage(_ item: MediaItem, scaling: MediaScaling) {
        let scale = window.backingScaleFactor
        host.imageLayer.contentsGravity = scaling.contentsGravity
        host.imageLayer.contentsScale = scale
        // Centered images keep their own size; the others never need more pixels than the screen.
        let maxPixel = scaling == .center ? 0 : Int(max(window.frame.width, window.frame.height) * scale)
        let key = "\(item.id.uuidString)|\(maxPixel)"
        guard imageKey != key else { return }
        if itemID != item.id {
            itemID = item.id
            looper = nil
            player.removeAllItems()
            host.playerLayer.isHidden = true
            host.imageLayer.contents = nil
            host.imageLayer.isHidden = false
        }
        imageKey = key
        Task {
            let image = await MediaProbe.frame(of: item, maxPixel: maxPixel)
            guard imageKey == key else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.imageLayer.contents = image
            CATransaction.commit()
        }
    }

    func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        if playing { player.play() } else { player.pause() }
    }

    func close() {
        player.pause()
        looper = nil
        player.removeAllItems()
        window.orderOut(nil)
        window.close()
    }
}
