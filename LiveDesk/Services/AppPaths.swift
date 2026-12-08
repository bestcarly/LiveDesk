import Foundation

enum AppPaths {
    /// Under XCTest the app is the test host, so it must not touch the user's real library.
    static var root: URL = {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("LiveDesk-\(UUID().uuidString)", isDirectory: true)
        }
        return FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiveDesk", isDirectory: true)
    }()

    static var library: URL { ensure(root.appendingPathComponent("Library", isDirectory: true)) }
    static var posters: URL { ensure(root.appendingPathComponent("Posters", isDirectory: true)) }
    static var thumbnails: URL { ensure(root.appendingPathComponent("Thumbnails", isDirectory: true)) }
    static var aerialBackups: URL { ensure(root.appendingPathComponent("AerialBackups", isDirectory: true)) }
    static var libraryIndex: URL { ensure(root).appendingPathComponent("library.json") }
    static var assignments: URL { ensure(root).appendingPathComponent("wallpapers.json") }
    static var screenSaverState: URL { ensure(root).appendingPathComponent("screensaver.json") }
    static var lockScreenState: URL { ensure(root).appendingPathComponent("lockscreen.json") }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum JSONFile {
    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
