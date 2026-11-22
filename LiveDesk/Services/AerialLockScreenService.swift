import AVFoundation
import Foundation

struct AerialAsset: Identifiable, Hashable {
    let id: String
    let name: String
    let fileURL: URL
    var hasBackup: Bool
}

/// Experimental. macOS 14+ plays the "aerial" videos from this folder on the real lock screen,
/// so swapping one of those files makes the lock screen play the user's video. The folder is owned
/// by the system, hence the administrator prompt, and a system update can undo or break the swap.
@MainActor
final class AerialLockScreenService: ObservableObject {
    @Published private(set) var assets: [AerialAsset] = []
    @Published private(set) var isWorking = false
    @Published var lastError: String?

    private static let root = URL(
        fileURLWithPath: "/Library/Application Support/com.apple.idleassetsd/Customer", isDirectory: true)
    private static let videos = root.appendingPathComponent("4KSDR240FPS", isDirectory: true)

    func reload() {
        let names = Self.assetNames()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.videos, includingPropertiesForKeys: nil)) ?? []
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
        guard item.kind == .video else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let exported = try await Self.exportHEVC(item.fileURL)
            defer { try? FileManager.default.removeItem(at: exported) }
            let backup = Self.backupURL(for: asset.id)
            let script = [
                "[ -f \(Shell.quote(backup.path)) ] || /bin/cp \(Shell.quote(asset.fileURL.path)) \(Shell.quote(backup.path))",
                "/bin/cp -f \(Shell.quote(exported.path)) \(Shell.quote(asset.fileURL.path))",
                Self.reloadCommand,
            ].joined(separator: " && ")
            try Shell.runPrivileged(script)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        reload()
    }

    func restore(_ asset: AerialAsset) {
        let backup = Self.backupURL(for: asset.id)
        do {
            try Shell.runPrivileged([
                "/bin/cp -f \(Shell.quote(backup.path)) \(Shell.quote(asset.fileURL.path))",
                "/bin/rm -f \(Shell.quote(backup.path))",
                Self.reloadCommand,
            ].joined(separator: " && "))
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        reload()
    }

    private static let reloadCommand = "(/usr/bin/killall WallpaperAerialsExtension 2>/dev/null; true)"

    private static func backupURL(for id: String) -> URL {
        AppPaths.aerialBackups.appendingPathComponent("\(id).mov")
    }

    private static func assetNames() -> [String: String] {
        struct Entries: Decodable {
            struct Asset: Decodable {
                let id: String
                let accessibilityLabel: String?
            }
            let assets: [Asset]
        }
        guard let data = try? Data(contentsOf: root.appendingPathComponent("entries.json")),
              let entries = try? JSONDecoder().decode(Entries.self, from: data)
        else { return [:] }
        return Dictionary(
            entries.assets.compactMap { asset in asset.accessibilityLabel.map { (asset.id, $0) } },
            uniquingKeysWith: { first, _ in first })
    }

    private static func exportHEVC(_ source: URL) async throws -> URL {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("livedesk-\(UUID().uuidString).mov")
        guard let session = AVAssetExportSession(
            asset: AVURLAsset(url: source), presetName: AVAssetExportPresetHEVC3840x2160)
        else { throw ShellError(message: "无法转码该视频") }
        session.outputURL = output
        session.outputFileType = .mov
        await session.export()
        guard session.status == .completed else {
            throw ShellError(message: session.error?.localizedDescription ?? "视频转码失败")
        }
        return output
    }
}
