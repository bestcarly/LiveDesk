import AVFoundation
import Foundation

enum MediaScaling: String, Codable, CaseIterable, Identifiable {
    case fill, fit, stretch, center

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fill: return "填充"
        case .fit: return "适应"
        case .stretch: return "拉伸"
        case .center: return "居中"
        }
    }

    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit, .center: return .resizeAspect
        case .stretch: return .resize
        }
    }
}

/// What the app hands to the screen saver bundle. Video names are relative to `SaverStore.mediaFolder`.
struct SaverConfig: Codable, Equatable {
    static let fileName = "config.json"

    var version = 1
    var videos: [String] = []
    var shuffle = false
    var muted = true
    var volume: Double = 0.5
    var scaling: MediaScaling = .fill
    var showClock = false
}

/// The screen saver runs inside Apple's sandboxed `legacyScreenSaver` host, so it cannot read the
/// app's own files. Both sides agree on a short list of directories instead.
enum SaverStore {
    static let mediaFolder = "Media"
    private static let relativePath = "Library/Application Support/LiveDesk/ScreenSaver"
    private static let hostContainer =
        "Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data"

    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    static var containerDirectory: URL {
        realHome.appendingPathComponent(hostContainer).appendingPathComponent(relativePath)
    }

    static var sharedDirectory: URL {
        URL(fileURLWithPath: "/Users/Shared/LiveDesk/ScreenSaver", isDirectory: true)
    }

    static var candidates: [URL] {
        let all = [
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(relativePath),
            containerDirectory,
            sharedDirectory,
            realHome.appendingPathComponent(relativePath),
        ]
        var seen = Set<String>()
        return all.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// Newest readable config among the candidates, with the directory it was found in.
    static func load() -> (config: SaverConfig, directory: URL)? {
        var best: (config: SaverConfig, directory: URL, date: Date)?
        for directory in candidates {
            let url = directory.appendingPathComponent(SaverConfig.fileName)
            guard let data = try? Data(contentsOf: url),
                  let config = try? JSONDecoder().decode(SaverConfig.self, from: data)
            else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if best == nil || date > best!.date {
                best = (config, directory, date)
            }
        }
        return best.map { ($0.config, $0.directory) }
    }

    static func mediaURLs(for config: SaverConfig, in directory: URL) -> [URL] {
        let media = directory.appendingPathComponent(mediaFolder, isDirectory: true)
        return config.videos
            .map { media.appendingPathComponent($0) }
            .filter { FileManager.default.isReadableFile(atPath: $0.path) }
    }
}
