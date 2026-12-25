import AppKit
import Combine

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
            updatePendingChanges()
        }
    }
    @Published private(set) var isInstalled = false
    @Published private(set) var needsUpdate = false
    @Published private(set) var hasPendingChanges = false
    @Published private(set) var storeDirectory: URL?
    /// Whether LiveDesk is the saver chosen in System Settings; nil when that cannot be told.
    @Published private(set) var isSelectedInSystem: Bool?
    @Published var lastError: String?

    private let library: LibraryStore
    /// What the saver currently plays; nil when nothing is published.
    private var publishedConfig: SaverConfig?
    private var cancellables = Set<AnyCancellable>()

    init(library: LibraryStore) {
        self.library = library
        state = JSONFile.read(ScreenSaverState.self, from: AppPaths.screenSaverState) ?? ScreenSaverState()
        publishedConfig = SaverStore.load()?.config
        prune(keeping: Set(library.items.map(\.id)))
        updatePendingChanges()
        refreshStatus()

        library.$items
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] items in self?.prune(keeping: Set(items.map(\.id))) }
            .store(in: &cancellables)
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

    /// The config the saver would get if the current state were applied.
    private var desiredConfig: SaverConfig {
        var config = state.options
        config.videos = playlistItems.filter { $0.kind == .video }.map(\.fileName)
        return config
    }

    private func updatePendingChanges() {
        let desired = desiredConfig
        hasPendingChanges = publishedConfig.map { $0 != desired } ?? !desired.videos.isEmpty
    }

    /// Drops videos that left the library, so the playlist and its visible rows stay in step.
    private func prune(keeping ids: Set<UUID>) {
        let kept = state.playlist.filter { ids.contains($0) }
        if kept != state.playlist { state.playlist = kept }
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
        // Compare the binaries, not the version: a rebuilt saver keeps its version number.
        let bundled = Self.bundledURL.flatMap { Bundle(url: $0) }
        if let installedBinary = installed?.executableURL, let bundledBinary = bundled?.executableURL {
            needsUpdate = !FileManager.default.contentsEqual(
                atPath: installedBinary.path, andPath: bundledBinary.path)
        } else {
            needsUpdate = false
        }
        isSelectedInSystem = isInstalled ? Self.readSystemSelection() : nil
    }

    /// Installs the saver if needed and publishes the playlist to it.
    func apply() {
        do {
            if !isInstalled || needsUpdate { try install() }
            try publish()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        refreshStatus()
    }

    func uninstall() {
        try? FileManager.default.removeItem(at: Self.installedURL)
        for directory in SaverStore.candidates {
            try? FileManager.default.removeItem(at: directory)
        }
        storeDirectory = nil
        publishedConfig = nil
        updatePendingChanges()
        refreshStatus()
    }

    func startNow() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
    }

    /// macOS 26 moved the screen saver picker into the Wallpaper pane ("屏幕保护程序…" button);
    /// the old pane identifier only opens "通用" there.
    static var saverSettingsLiveInWallpaperPane: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    func openScreenSaverSettings() {
        open(Self.saverSettingsLiveInWallpaperPane
            ? "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"
            : "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension")
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    private func install() throws {
        guard let source = Self.bundledURL else {
            throw ShellError(message: "应用包内缺少屏保组件，请重新安装 LiveDesk")
        }
        try Self.installBundle(from: source, to: Self.installedURL)
    }

    static func installBundle(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".LiveDesk-\(UUID().uuidString).saver")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)
        if fm.fileExists(atPath: destination.path) {
            try fm.replaceItemAt(destination, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: destination)
        }
    }

    /// Writes the config and videos to the first store directory that accepts them.
    private func publish() throws {
        let config = desiredConfig
        let items = playlistItems.filter { $0.kind == .video }

        var failure: Error?
        for directory in SaverStore.candidates {
            do {
                try write(config, items: items, to: directory)
                storeDirectory = directory
                publishedConfig = config
                updatePendingChanges()
                // The saver uses the newest config it finds, so leave only one behind.
                for other in SaverStore.candidates where other != directory {
                    try? FileManager.default.removeItem(at: other)
                }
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

    /// The selected saver cannot be changed programmatically on macOS 14+: the
    /// `com.apple.screensaver` `moduleDict` default is ignored and the choice lives in the
    /// wallpaper agent's private store. That store is only read here, to tell the user whether
    /// the one-time selection in System Settings is still needed.
    private static func readSystemSelection() -> Bool? {
        let index = SaverStore.realHome.appendingPathComponent(
            "Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        guard let data = try? Data(contentsOf: index),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]
        else { return nil }

        var scopes: [[String: Any]] = []
        if let all = root["AllSpacesAndDisplays"] as? [String: Any] { scopes.append(all) }
        if let displays = root["Displays"] as? [String: Any] {
            scopes += displays.values.compactMap { $0 as? [String: Any] }
        }
        var sawChoice = false
        for scope in scopes {
            guard let idle = scope["Idle"] as? [String: Any],
                  let content = idle["Content"] as? [String: Any],
                  let choices = content["Choices"] as? [[String: Any]]
            else { continue }
            for choice in choices {
                sawChoice = true
                guard let raw = choice["Configuration"] as? Data,
                      let configuration = try? PropertyListSerialization.propertyList(
                        from: raw, format: nil) as? [String: Any],
                      let module = configuration["module"] as? [String: Any],
                      let relative = module["relative"] as? String,
                      let url = URL(string: relative)
                else { continue }
                if url.standardizedFileURL.path == installedURL.standardizedFileURL.path {
                    return true
                }
            }
        }
        return sawChoice ? false : nil
    }
}
