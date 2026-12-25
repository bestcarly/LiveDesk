import AppKit

struct AerialAsset: Identifiable, Hashable {
    let id: String
    let name: String
    let fileURL: URL
    var hasBackup: Bool
    var hasAppliedVideo: Bool
}

/// Experimental. macOS plays the "aerial" videos from a known folder on the real lock screen, so
/// swapping one of those files makes the lock screen play the user's video. A system update or a
/// re-download of the aerial can undo the swap.
@MainActor
final class AerialLockScreenService: ObservableObject {
    @Published private(set) var assets: [AerialAsset] = []
    @Published private(set) var isWorking = false
    /// Whether the replaced aerial is the wallpaper chosen in System Settings, which is what
    /// makes the lock screen play it; nil when that cannot be told.
    @Published private(set) var isSelectedAsWallpaper: Bool?
    @Published var lastError: String?
    /// Which library video each replaced aerial currently holds, keyed by aerial id.
    private var videoIDs: [String: UUID]

    init() {
        videoIDs = JSONFile.read([String: UUID].self, from: AppPaths.lockScreenState) ?? [:]
        reload()
    }

    /// The aerial that carries the lock screen video.
    var replaced: AerialAsset? {
        assets.first(where: \.hasAppliedVideo) ?? assets.first(where: \.hasBackup)
    }
    var isActive: Bool { replaced?.hasAppliedVideo == true }

    func videoID(in asset: AerialAsset) -> UUID? { videoIDs[asset.id] }

    func openWallpaperSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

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
        defer { isSelectedAsWallpaper = isActive ? replaced.flatMap { Self.readSelection(of: $0.id) } : nil }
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
                    hasBackup: FileManager.default.fileExists(atPath: Self.backupURL(for: id).path),
                    hasAppliedVideo: videoIDs[id] != nil)
            }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func replace(_ asset: AerialAsset, with item: MediaItem) async {
        guard item.kind == .video, let layout = Self.layout else { return }
        isWorking = true
        defer { isWorking = false }
        var startedWriting = false
        do {
            let exported = try await AerialVideoEncoder.encode(item.fileURL)
            defer { try? FileManager.default.removeItem(at: exported) }
            try Self.backUp(asset)
            startedWriting = true
            if layout.needsAdministrator {
                try Shell.runPrivileged(
                    Self.guardedCopyCommand(from: exported, over: asset.fileURL) + " && " + Self.reloadCommand)
            } else {
                // Writing into the existing file (`cat >`) keeps its owner, mode and the extended
                // attributes the system uses to recognise the download.
                try Self.run([
                    "/bin/cat \(Shell.quote(exported.path)) > \(Shell.quote(asset.fileURL.path))",
                    Self.reloadCommand,
                ])
            }
            setVideoID(item.id, for: asset.id)
            lastError = nil
        } catch {
            // A failed in-place write may have left a partial video. Keep the backup
            // available for recovery, but do not report the replacement as active.
            if startedWriting { setVideoID(nil, for: asset.id) }
            lastError = error.localizedDescription
        }
        reload()
    }

    func restore(_ asset: AerialAsset) {
        guard let layout = Self.layout else { return }
        let backup = Self.backupURL(for: asset.id)
        do {
            if layout.needsAdministrator {
                try Shell.runPrivileged(
                    Self.guardedCopyCommand(from: backup, over: asset.fileURL) + " && " + Self.reloadCommand)
                try FileManager.default.removeItem(at: backup)
            } else {
                try Self.run([
                    "/bin/cp -pf \(Shell.quote(backup.path)) \(Shell.quote(asset.fileURL.path))",
                    "/bin/rm -f \(Shell.quote(backup.path))",
                    Self.reloadCommand,
                ])
            }
            setVideoID(nil, for: asset.id)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        reload()
    }

    private func setVideoID(_ id: UUID?, for assetID: String) {
        videoIDs[assetID] = id
        try? JSONFile.write(videoIDs, to: AppPaths.lockScreenState)
    }

    private static func readSelection(of assetID: String) -> Bool? {
        let index = SaverStore.realHome.appendingPathComponent(
            "Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        guard let data = try? Data(contentsOf: index),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
        else { return nil }
        return isSelected(assetID, inWallpaperIndex: root)
    }

    /// Looks through the wallpaper agent's private store for a desktop choice that refers to the
    /// aerial. The layout of a choice's configuration is not documented, so the aerial id is
    /// searched in its raw bytes. Returns nil when the store has no desktop choices at all.
    static func isSelected(_ assetID: String, inWallpaperIndex root: Any) -> Bool? {
        let needle = Data(assetID.utf8)
        var sawChoice = false
        func search(_ node: Any, inDesktop: Bool) -> Bool {
            if let dictionary = node as? [String: Any] {
                if inDesktop, let configuration = dictionary["Configuration"] as? Data {
                    sawChoice = true
                    if configuration.range(of: needle) != nil { return true }
                }
                return dictionary.contains { search($0.value, inDesktop: inDesktop || $0.key == "Desktop") }
            }
            if let array = node as? [Any] {
                return array.contains { search($0, inDesktop: inDesktop) }
            }
            return false
        }
        if search(root, inDesktop: false) { return true }
        return sawChoice ? false : nil
    }

    /// Keeps the original aerial, once. Always runs as the user, because the backup folder is
    /// user-writable. The copy only takes the backup's name when it is complete, so an interrupted
    /// copy is never mistaken for the original.
    private static func backUp(_ asset: AerialAsset) throws {
        let backup = backupURL(for: asset.id)
        let partial = backup.appendingPathExtension("partial")
        try run([
            "[ -f \(Shell.quote(backup.path)) ] || { /bin/cp -pf \(Shell.quote(asset.fileURL.path)) \(Shell.quote(partial.path))",
            "/bin/mv -f \(Shell.quote(partial.path)) \(Shell.quote(backup.path)); }",
        ])
    }

    private static func run(_ commands: [String]) throws {
        try Shell.run("/bin/sh", ["-c", commands.joined(separator: " && ")])
    }

    /// The command root runs to copy a file from a folder the user can write to over an aerial.
    /// Root must not trust such a path: a link planted there would make it copy a file the user
    /// cannot read into the world-readable aerial. So the source is opened without following
    /// symlinks and copied only if it is a regular file owned by the user. The existing aerial is
    /// written in place, which keeps its owner, mode and extended attributes.
    static func guardedCopyCommand(from source: URL, over destination: URL, owner: uid_t = getuid()) -> String {
        let program = [
            "use Fcntl",
            "sysopen(my $in, $ARGV[0], O_RDONLY | O_NOFOLLOW) or die qq{cannot open the source: $!}",
            "my @st = stat($in)",
            "die q{the source is not a regular file owned by the user} unless @st && -f _ && $st[4] == $ARGV[2]",
            "sysopen(my $out, $ARGV[1], O_WRONLY | O_TRUNC) or die qq{cannot open the destination: $!}",
            "while (1) { my $n = sysread($in, my $buf, 1 << 20); die qq{read failed: $!} unless defined $n; last unless $n;"
                + " my $off = 0; while ($off < $n) { my $w = syswrite($out, $buf, $n - $off, $off);"
                + " die qq{write failed: $!} unless defined $w; $off += $w } }",
            "close($out) or die qq{write failed: $!}",
        ].joined(separator: "; ")
        return "/usr/bin/perl -e \(Shell.quote(program)) \(Shell.quote(source.path)) \(Shell.quote(destination.path)) \(owner)"
    }

    /// Makes the system pick up the new file. The agent has to go as well: it does not reconnect
    /// to an extension that was killed while its aerial is the current wallpaper, and shows a
    /// black screen instead. launchd restarts the agent, which starts the extension again.
    private static let reloadCommand = "(/usr/bin/killall WallpaperAerialsExtension WallpaperAgent 2>/dev/null; true)"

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
