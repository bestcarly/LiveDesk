import Foundation

struct MediaItem: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case image, video
    }

    let id: UUID
    var title: String
    var kind: Kind
    var fileName: String
    var addedAt: Date
    var isFavorite = false
    var pixelWidth = 0
    var pixelHeight = 0
    var duration: Double?
    var fileSize: Int64 = 0

    var fileURL: URL { AppPaths.library.appendingPathComponent(fileName) }

    var resolutionText: String {
        pixelWidth > 0 ? "\(pixelWidth) × \(pixelHeight)" : "—"
    }

    var durationText: String? {
        guard let duration, duration.isFinite else { return nil }
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

struct WallpaperAssignment: Codable, Equatable {
    var itemID: UUID
    var scaling: MediaScaling
}
