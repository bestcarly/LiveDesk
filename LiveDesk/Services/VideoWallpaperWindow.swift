import AVFoundation
import AppKit

private final class PlayerHostView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = playerLayer
        playerLayer.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// A borderless window that sits between the system wallpaper and the desktop icons.
@MainActor
final class VideoWallpaperWindow {
    private let window: NSWindow
    private let host = PlayerHostView(frame: .zero)
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private(set) var itemID: UUID?
    private var isPlaying = false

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
        host.playerLayer.videoGravity = scaling.videoGravity
        player.isMuted = muted
        player.volume = Float(volume)
        guard itemID != item.id else { return }
        itemID = item.id
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: item.fileURL))
        if isPlaying { player.play() }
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
