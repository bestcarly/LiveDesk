import AppKit
import Combine
import SwiftUI

/// Applies a media item and tells the user what happened and what to do next. Shared by the
/// library's menus and the Finder services.
@MainActor
struct MediaCommands {
    let wallpaper: WallpaperEngine
    let screenSaver: ScreenSaverService
    let aerial: AerialLockScreenService
    let navigator: AppNavigator

    func setWallpaper(_ item: MediaItem, on display: DisplayInfo? = nil) {
        wallpaper.apply(item, to: display.map { [$0.id] })
        navigator.show(.wallpaperApplied(item, on: display?.name))
    }

    func togglePlaylist(_ item: MediaItem) {
        screenSaver.toggle(item)
        navigator.show(.playlistChanged(
            added: screenSaver.contains(item.id), needsApply: screenSaver.hasPendingChanges))
    }

    /// Makes the videos the whole screen saver playlist and publishes it right away.
    func setScreenSaver(_ items: [MediaItem]) {
        let videos = items.filter { $0.kind == .video }
        guard !videos.isEmpty else { return }
        screenSaver.state.playlist = videos.map(\.id)
        screenSaver.apply()
        navigator.show(.screenSaverSet(
            count: videos.count, error: screenSaver.lastError, isSelected: screenSaver.isSelectedInSystem))
    }

    /// Puts the video into the aerial that already carries the lock screen video. Choosing that
    /// aerial overwrites a system file, so it is left to the user on the lock screen page.
    func setLockScreenVideo(_ item: MediaItem) async {
        guard item.kind == .video, !aerial.isWorking else { return }
        aerial.reload()
        guard let carrier = aerial.replaced else {
            navigator.lockScreenCandidate = item.id
            navigator.go(to: .lockScreen)
            navigator.show(.lockScreenNeedsSetup)
            return
        }
        navigator.show(AppNotice(message: "正在把“\(item.title)”设为锁屏视频，需要转码，请稍候…"))
        await aerial.replace(carrier, with: item)
        navigator.show(.lockScreenVideoSet(
            error: aerial.lastError, carrier: carrier.name, isSelected: aerial.isSelectedAsWallpaper))
    }
}

/// The "用 LiveDesk …" items in Finder's context menu, declared under `NSServices` in Info.plist.
@MainActor
final class FinderServices: NSObject {
    private let env: AppEnvironment

    init(env: AppEnvironment) {
        self.env = env
    }

    @objc func setWallpaper(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle(pboard) { items, commands in
            if let item = items.first { commands.setWallpaper(item) }
        }
    }

    @objc func setScreenSaver(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle(pboard, only: .video) { items, commands in commands.setScreenSaver(items) }
    }

    @objc func setLockScreenVideo(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle(pboard, only: .video) { items, commands in
            if let item = items.first { await commands.setLockScreenVideo(item) }
        }
    }

    private func handle(
        _ pboard: NSPasteboard, only kind: MediaItem.Kind? = nil,
        _ action: @escaping ([MediaItem], MediaCommands) async -> Void
    ) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? [])
            .filter { url in MediaProbe.kind(of: url).map { kind == nil || $0 == kind } ?? false }
        Task {
            let items = await env.library.importReusingExisting(urls)
            guard !items.isEmpty else {
                present(AppNotice(
                    message: kind == .video ? "所选文件里没有可以使用的视频" : "所选文件不是图片或视频，或无法读取",
                    isProblem: true))
                return
            }
            // Every notice the action raises, including progress, is also shown outside the window.
            let notices = env.navigator.$notice.dropFirst().compactMap { $0 }
                .sink { self.present($0) }
            await action(items, env.commands)
            notices.cancel()
        }
    }

    /// The Finder is in front when a service runs, so the main window's banner would go unseen.
    private func present(_ notice: AppNotice) {
        let mainWindow = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        if notice.isProblem {
            env.navigator.show(notice)
            if let mainWindow {
                NSApp.activate(ignoringOtherApps: true)
                mainWindow.makeKeyAndOrderFront(nil)
            } else {
                // Reopening the running app makes SwiftUI bring its main window back.
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
            }
        } else if !NSApp.isActive || mainWindow?.isVisible != true {
            Toast.show(notice.message)
        }
    }
}

/// A short message near the top of the screen that needs no window of the app.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var dismissal: Task<Void, Never>?

    static func show(_ message: String) {
        dismissal?.cancel()
        panel?.close()

        let content = NSHostingView(rootView: ToastView(message: message))
        let size = content.fittingSize
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let panel = NSPanel(
            contentRect: NSRect(
                x: screen.midX - size.width / 2, y: screen.maxY - size.height - 12,
                width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel

        dismissal = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { panel.close() }
        }
    }
}

private struct ToastView: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.display").foregroundStyle(Color.accentColor)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(10)
    }
}
