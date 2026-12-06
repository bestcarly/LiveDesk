import Foundation

enum RotationSource: String, CaseIterable, Identifiable {
    case all, favorites, videos, images

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部素材"
        case .favorites: return "收藏"
        case .videos: return "仅视频"
        case .images: return "仅图片"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published var pauseOnBattery: Bool { didSet { defaults.set(pauseOnBattery, forKey: "pauseOnBattery") } }
    @Published var pauseInLowPowerMode: Bool { didSet { defaults.set(pauseInLowPowerMode, forKey: "pauseInLowPowerMode") } }
    @Published var pauseWhenCovered: Bool { didSet { defaults.set(pauseWhenCovered, forKey: "pauseWhenCovered") } }
    @Published var wallpaperMuted: Bool { didSet { defaults.set(wallpaperMuted, forKey: "wallpaperMuted") } }
    @Published var wallpaperVolume: Double { didSet { defaults.set(wallpaperVolume, forKey: "wallpaperVolume") } }
    @Published var syncSystemWallpaper: Bool { didSet { defaults.set(syncSystemWallpaper, forKey: "syncSystemWallpaper") } }
    @Published var rotationMinutes: Int { didSet { defaults.set(rotationMinutes, forKey: "rotationMinutes") } }
    @Published var rotationSource: RotationSource { didSet { defaults.set(rotationSource.rawValue, forKey: "rotationSource") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "pauseOnBattery": false,
            "pauseInLowPowerMode": true,
            "pauseWhenCovered": true,
            "wallpaperMuted": true,
            "wallpaperVolume": 0.5,
            "syncSystemWallpaper": true,
            "rotationMinutes": 0,
        ])
        pauseOnBattery = defaults.bool(forKey: "pauseOnBattery")
        pauseInLowPowerMode = defaults.bool(forKey: "pauseInLowPowerMode")
        pauseWhenCovered = defaults.bool(forKey: "pauseWhenCovered")
        wallpaperMuted = defaults.bool(forKey: "wallpaperMuted")
        wallpaperVolume = defaults.double(forKey: "wallpaperVolume")
        syncSystemWallpaper = defaults.bool(forKey: "syncSystemWallpaper")
        rotationMinutes = defaults.integer(forKey: "rotationMinutes")
        rotationSource = RotationSource(rawValue: defaults.string(forKey: "rotationSource") ?? "") ?? .all
    }
}
