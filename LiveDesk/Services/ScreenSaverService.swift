import AppKit

struct ScreenSaverState: Codable, Equatable {
    var playlist: [UUID] = []
    var options = SaverConfig()
}

@MainActor
final class ScreenSaverService: ObservableObject {
    static let moduleName = "LiveDesk"

    @Published var state: ScreenSaverState {
        didSet {
            guard state != oldValue else { return }
            try? JSONFile.write(state, to: AppPaths.screenSaverState)
            hasPendingChanges = true
        }
    }
    @Published private(set) var isInstalled = false
    @Published private(set) var needsUpdate = false
    @Published private(set) var hasPendingChanges = false
    @Published private(set) var storeDirectory: URL?
    @Published var lastError: String?

    private let library: LibraryStore

    init(library: LibraryStore) {
        self.library = library
        state = JSONFile.read(ScreenSaverState.self, from: AppPaths.screenSaverState) ?? ScreenSaverState()
        refreshStatus()
    }

    static var installedURL: URL {
        SaverStore.realHome
            .appendingPathComponent("Library/Screen Savers", isDirectory: true)
            .appendingPathComponent("\(moduleName).saver", isDirectory: true)
    }

    private static var bundledURL: URL? {
        Bundle.main.url(forResource: "LiveDeskSaver", withExtension: "saver")
    }

    var playlistItems: [MediaItem] {
        state.playlist.compactMap { library.item($0) }
    }

    func contains(_ id: UUID) -> Bool { state.playlist.contains(id) }

    func toggle(_ item: MediaItem) {
        guard item.kind == .video else { return }
        if let index = state.playlist.firstIndex(of: item.id) {
            state.playlist.remove(at: index)
        } else {
            state.playlist.append(item.id)
        }
    }

    func refreshStatus() {
        let installed = Bundle(url: Self.installedURL)
        isInstalled = installed != nil
        let installedBuild = installed?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let bundledBuild = Self.bundledURL.flatMap { Bundle(url: $0) }?
            .object(forInfoDictionaryKey: "CFBundleVersion") as? String
        needsUpdate = isInstalled && bundledBuild != nil && installedBuild != bundledBuild
    }

    /// Installs the saver if needed and publishes the playlist to it.
    func apply() {
        do {
            if !isInstalled || needsUpdate { try install() }
            try publish()
            selectAsCurrentSaver()
            hasPendingChanges = false
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        refreshStatus()
    }

    func uninstall() {
        try? FileManager.default.removeItem(at: Self.installedURL)
        for directory in [SaverStore.containerDirectory, SaverStore.sharedDirectory] {
            try? FileManager.default.removeItem(at: directory)
        }
        storeDirectory = nil
        refreshStatus()
    }

    func startNow() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
    }

    func openScreenSaverSettings() {
        open("x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension")
    }

    func openLockScreenSettings() {
        open("x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    private func install() throws {
        guard let source = Self.bundledURL else {
            throw ShellError(message: "应用包内缺少屏保组件，请重新安装 LiveDesk")
        }
        let fm = FileManager.default
        let destination = Self.installedURL
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }

    /// Writes the config and videos to the first store directory that accepts them.
    private func publish() throws {
        var config = state.options
        let items = playlistItems.filter { $0.kind == .video }
        config.videos = items.map(\.fileName)

        var failure: Error?
        for directory in [SaverStore.containerDirectory, SaverStore.sharedDirectory] {
            do {
                try write(config, items: items, to: directory)
                storeDirectory = directory
                return
            } catch {
                failure = error
            }
        }
        throw failure ?? ShellError(message: "无法写入屏保数据")
    }

    private func write(_ config: SaverConfig, items: [MediaItem], to directory: URL) throws {
        let fm = FileManager.default
        let media = directory.appendingPathComponent(SaverStore.mediaFolder, isDirectory: true)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)

        let wanted = Set(config.videos)
        for name in (try? fm.contentsOfDirectory(atPath: media.path)) ?? [] where !wanted.contains(name) {
            try? fm.removeItem(at: media.appendingPathComponent(name))
        }
        for item in items {
            let target = media.appendingPathComponent(item.fileName)
            guard !fm.fileExists(atPath: target.path) else { continue }
            do {
                try fm.linkItem(at: item.fileURL, to: target)
            } catch {
                try fm.copyItem(at: item.fileURL, to: target)
            }
        }
        let data = try JSONEncoder().encode(config)
        try data.write(to: directory.appendingPathComponent(SaverConfig.fileName), options: .atomic)
    }

    /// Best effort: newer macOS versions may ignore this key, in which case the user picks
    /// "LiveDesk" once in System Settings.
    private func selectAsCurrentSaver() {
        _ = try? Shell.run("/usr/bin/defaults", [
            "-currentHost", "write", "com.apple.screensaver", "moduleDict", "-dict",
            "moduleName", "-string", Self.moduleName,
            "path", "-string", Self.installedURL.path,
            "type", "-int", "0",
        ])
    }
}
