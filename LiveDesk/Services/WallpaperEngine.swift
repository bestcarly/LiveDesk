import AppKit
import Combine

@MainActor
final class WallpaperEngine: ObservableObject {
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var assignments: [String: WallpaperAssignment] = [:]
    @Published private(set) var autoPauseReason: String?
    @Published var userPaused = false { didSet { evaluatePlayback() } }

    private let library: LibraryStore
    private let settings: AppSettings
    private let aerial: AerialLockScreenService
    private var windows: [String: WallpaperWindow] = [:]
    private var appliedStills: [String: String] = [:]
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var cancellables = Set<AnyCancellable>()
    private var rotationTimer: Timer?
    private var powerTimer: Timer?
    private var screensAsleep = false
    private var sessionActive = true
    private var screenLocked = false

    init(library: LibraryStore, settings: AppSettings, aerial: AerialLockScreenService) {
        self.library = library
        self.settings = settings
        self.aerial = aerial
        assignments = JSONFile.read([String: WallpaperAssignment].self, from: AppPaths.assignments) ?? [:]
        observeSystem()
        reconcile()
        scheduleRotation()
    }

    var hasVideoWallpaper: Bool { !windows.isEmpty }

    /// The system wallpaper belongs to the lock screen video while one is set, so the desktop
    /// wallpaper is not copied onto it then.
    var syncsSystemWallpaper: Bool { settings.syncSystemWallpaper && !aerial.isActive }

    func item(on displayID: String) -> MediaItem? {
        library.item(assignments[displayID]?.itemID)
    }

    func isInUse(_ id: UUID) -> Bool {
        assignments.values.contains { $0.itemID == id }
    }

    /// `displayIDs == nil` applies to every connected display.
    func apply(_ item: MediaItem, to displayIDs: [String]? = nil, scaling: MediaScaling? = nil) {
        for id in displayIDs ?? displays.map(\.id) {
            assignments[id] = WallpaperAssignment(
                itemID: item.id, scaling: scaling ?? assignments[id]?.scaling ?? .fill)
            // The system wallpaper is per Space and the user can change it elsewhere, so an
            // explicit apply always sets it again.
            appliedStills[id] = nil
        }
        save()
        reconcile()
    }

    func setScaling(_ scaling: MediaScaling, on displayID: String) {
        guard assignments[displayID] != nil else { return }
        assignments[displayID]?.scaling = scaling
        save()
        reconcile()
    }

    /// Stops managing the display. The system wallpaper stays as it is.
    func clear(_ displayID: String) {
        assignments[displayID] = nil
        save()
        reconcile()
    }

    func rotate() {
        let pool = library.items.filter { item in
            switch settings.rotationSource {
            case .all: return true
            case .favorites: return item.isFavorite
            case .videos: return item.kind == .video
            case .images: return item.kind == .image
            }
        }
        guard !pool.isEmpty else { return }
        let current = displays.first.flatMap { assignments[$0.id]?.itemID }
        let index = pool.firstIndex { $0.id == current }.map { ($0 + 1) % pool.count } ?? 0
        apply(pool[index])
    }

    // MARK: - Reconciliation

    private func reconcile() {
        let screens = NSScreen.screens
        displays = screens.map(\.info)
        let connected = Set(displays.map(\.id))

        for (id, window) in windows where !connected.contains(id) {
            window.close()
            windows[id] = nil
        }

        for screen in screens {
            let id = screen.stableID
            guard let assignment = assignments[id], let item = library.item(assignment.itemID) else {
                windows.removeValue(forKey: id)?.close()
                appliedStills[id] = nil
                continue
            }
            let window = windows[id] ?? WallpaperWindow(screen: screen)
            windows[id] = window
            window.move(to: screen)
            window.show(
                item, scaling: assignment.scaling,
                muted: settings.wallpaperMuted, volume: settings.wallpaperVolume)
            guard syncsSystemWallpaper else {
                appliedStills[id] = nil
                continue
            }
            switch item.kind {
            case .image:
                setSystemWallpaper(item.fileURL, on: id, scaling: assignment.scaling)
            case .video:
                Task {
                    guard let poster = await Thumbnailer.shared.poster(for: item),
                          self.assignments[id]?.itemID == item.id, self.syncsSystemWallpaper else { return }
                    self.setSystemWallpaper(poster, on: id, scaling: assignment.scaling)
                }
            }
        }
        evaluatePlayback()
    }

    private func setSystemWallpaper(_ url: URL, on displayID: String, scaling: MediaScaling) {
        let key = "\(url.path)|\(scaling.rawValue)"
        guard appliedStills[displayID] != key, let screen = NSScreen.withStableID(displayID) else { return }
        var options: [NSWorkspace.DesktopImageOptionKey: Any] = [.fillColor: NSColor.black]
        switch scaling {
        case .fill:
            options[.imageScaling] = NSImageScaling.scaleProportionallyUpOrDown.rawValue
            options[.allowClipping] = true
        case .fit:
            options[.imageScaling] = NSImageScaling.scaleProportionallyUpOrDown.rawValue
            options[.allowClipping] = false
        case .stretch:
            options[.imageScaling] = NSImageScaling.scaleAxesIndependently.rawValue
        case .center:
            options[.imageScaling] = NSImageScaling.scaleNone.rawValue
        }
        do {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            appliedStills[displayID] = key
        } catch {
            NSLog("LiveDesk: setDesktopImageURL failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Playback policy

    private func evaluatePlayback() {
        let reason: String?
        if userPaused {
            reason = "已手动暂停"
        } else if screensAsleep || screenLocked || !sessionActive {
            reason = "屏幕已休眠或锁定"
        } else if settings.pauseOnBattery && PowerState.isOnBattery {
            reason = "正在使用电池"
        } else if settings.pauseInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled {
            reason = "低电量模式"
        } else {
            reason = nil
        }
        let shown = userPaused ? nil : reason
        if autoPauseReason != shown { autoPauseReason = shown }
        for window in windows.values {
            let covered = settings.pauseWhenCovered && !window.isVisibleOnScreen
            window.setPlaying(reason == nil && !covered)
        }
    }

    private func observeSystem() {
        let app = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        observe(app, NSApplication.didChangeScreenParametersNotification) { $0.reconcile() }
        observe(app, NSWindow.didChangeOcclusionStateNotification) { $0.evaluatePlayback() }
        observe(app, .NSProcessInfoPowerStateDidChange) { $0.evaluatePlayback() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.evaluatePlayback() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true; $0.evaluatePlayback() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false; $0.evaluatePlayback() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionActive = false; $0.evaluatePlayback() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionActive = true; $0.evaluatePlayback() }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true; $0.evaluatePlayback() }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false; $0.evaluatePlayback() }

        powerTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluatePlayback() }
        }

        // Published values change after objectWillChange fires, hence the hop to the next runloop turn.
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reconcile()
                self?.scheduleRotation()
            }
            .store(in: &cancellables)

        library.$items
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] items in self?.prune(keeping: Set(items.map(\.id))) }
            .store(in: &cancellables)

        aerial.$assets
            .map { $0.contains(where: \.hasAppliedVideo) }
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &cancellables)
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ handler: @escaping @MainActor (WallpaperEngine) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { handler(self) }
            }
        }
        observers.append((center, token))
    }

    private func prune(keeping ids: Set<UUID>) {
        let stale = assignments.filter { !ids.contains($0.value.itemID) }
        guard !stale.isEmpty else { return }
        stale.keys.forEach { assignments[$0] = nil }
        save()
        reconcile()
    }

    private func scheduleRotation() {
        let interval = TimeInterval(settings.rotationMinutes * 60)
        if let timer = rotationTimer, timer.isValid, timer.timeInterval == interval { return }
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard interval > 0 else { return }
        rotationTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.rotate() }
        }
    }

    private func save() {
        try? JSONFile.write(assignments, to: AppPaths.assignments)
    }
}
