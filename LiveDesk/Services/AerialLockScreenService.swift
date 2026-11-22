import Foundation

struct AerialAsset: Identifiable, Hashable {
    let id: String
    let name: String
    let fileURL: URL
    var hasBackup: Bool
}

/// Experimental. macOS plays the "aerial" videos from a known folder on the real lock screen, so
/// swapping one of those files makes the lock screen play the user's video. A system update or a
/// re-download of the aerial can undo the swap.
@MainActor
final class AerialLockScreenService: ObservableObject {
    @Published private(set) var assets: [AerialAsset] = []
    @Published private(set) var isWorking = false
    @Published var lastError: String?

    /// Where this macOS version keeps the downloaded aerials.
    private struct Layout {
        let videos: URL
        let entries: URL
        /// The system-wide folder is root-owned; the per-user one is not.
        let needsAdministrator: Bool
    }

    private static var layout: Layout? {
        let fm = FileManager.default
        // macOS 26 (verified on 26.6): per user, managed by the wallpaper agent.
        let user = SaverStore.realHome.appendingPathComponent(
            "Library/Application Support/com.apple.wallpaper/aerials", isDirectory: true)
        let userVideos = user.appendingPathComponent("videos", isDirectory: true)
        if fm.fileExists(atPath: userVideos.path) {
            return Layout(
                videos: userVideos, entries: user.appendingPathComponent("manifest/entries.json"),
                needsAdministrator: false)
        }
        // macOS 14 and 15: system-wide, managed by idleassetsd.
        let system = URL(
            fileURLWithPath: "/Library/Application Support/com.apple.idleassetsd/Customer", isDirectory: true)
        let systemVideos = system.appendingPathComponent("4KSDR240FPS", isDirectory: true)
        if fm.fileExists(atPath: systemVideos.path) {
            return Layout(
                videos: systemVideos, entries: system.appendingPathComponent("entries.json"),
                needsAdministrator: true)
        }
        return nil
    }

    /// Whether replacing an aerial asks for an administrator password on this system.
    var needsAdministrator: Bool { Self.layout?.needsAdministrator ?? false }

    func reload() {
        guard let layout = Self.layout else {
            assets = []
            return
        }
        let names = Self.assetNames(at: layout.entries)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: layout.videos, includingPropertiesForKeys: nil)) ?? []
        assets = files
            .filter { $0.pathExtension.lowercased() == "mov" }
            .map { url in
                let id = url.deletingPathExtension().lastPathComponent
                return AerialAsset(
                    id: id, name: names[id] ?? id, fileURL: url,
                    hasBackup: FileManager.default.fileExists(atPath: Self.backupURL(for: id).path))
            }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func replace(_ asset: AerialAsset, with item: MediaItem) async {
        guard item.kind == .video, let layout = Self.layout else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let exported = try await AerialVideoEncoder.encode(item.fileURL)
            defer { try? FileManager.default.removeItem(at: exported) }
            let backup = Self.backupURL(for: asset.id)
            try Self.run([
                "[ -f \(Shell.quote(backup.path)) ] || /bin/cp -p \(Shell.quote(asset.fileURL.path)) \(Shell.quote(backup.path))",
                "/bin/cat \(Shell.quote(exported.path)) > \(Shell.quote(asset.fileURL.path))",
                Self.reloadCommand,
            ], privileged: layout.needsAdministrator)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        reload()
    }

    func restore(_ asset: AerialAsset) {
        guard let layout = Self.layout else { return }
        let backup = Self.backupURL(for: asset.id)
        do {
            try Self.run([
                "/bin/cp -pf \(Shell.quote(backup.path)) \(Shell.quote(asset.fileURL.path))",
                "/bin/rm -f \(Shell.quote(backup.path))",
                Self.reloadCommand,
            ], privileged: layout.needsAdministrator)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        reload()
    }

    /// Replacing writes into the existing file (`cat >`), so it keeps its owner, mode and the extended
    /// attributes the system uses to recognise the download; `cp` would replace those attributes.
    private static func run(_ commands: [String], privileged: Bool) throws {
        let script = commands.joined(separator: " && ")
        if privileged {
            try Shell.runPrivileged(script)
        } else {
            _ = try Shell.run("/bin/sh", ["-c", script])
        }
    }

    private static let reloadCommand = "(/usr/bin/killall WallpaperAerialsExtension 2>/dev/null; true)"

    private static func backupURL(for id: String) -> URL {
        AppPaths.aerialBackups.appendingPathComponent("\(id).mov")
    }

    private static func assetNames(at entriesURL: URL) -> [String: String] {
        struct Entries: Decodable {
            struct Asset: Decodable {
                let id: String
                let accessibilityLabel: String?
            }
            let assets: [Asset]
        }
        guard let data = try? Data(contentsOf: entriesURL),
              let entries = try? JSONDecoder().decode(Entries.self, from: data)
        else { return [:] }
        return Dictionary(
            entries.assets.compactMap { asset in asset.accessibilityLabel.map { (asset.id, $0) } },
            uniquingKeysWith: { first, _ in first })
    }
}
