import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct MediaMetadata {
    var width = 0
    var height = 0
    var duration: Double?
}

enum MediaProbe {
    static func kind(of url: URL) -> MediaItem.Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .image) { return .image }
        return nil
    }

    static func metadata(of url: URL, kind: MediaItem.Kind) async -> MediaMetadata? {
        switch kind {
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            return MediaMetadata(width: image.width, height: image.height)
        case .video:
            let asset = AVURLAsset(url: url)
            guard (try? await asset.load(.isPlayable)) == true,
                  let duration = try? await asset.load(.duration),
                  duration.seconds.isFinite, duration.seconds > 0,
                  let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
            else { return nil }
            let rect = CGRect(origin: .zero, size: size).applying(transform)
            guard rect.width.isFinite, rect.height.isFinite,
                  abs(rect.width) >= 1, abs(rect.height) >= 1 else { return nil }
            let generator = AVAssetImageGenerator(asset: asset)
            guard (try? await generator.image(at: .zero)) != nil else { return nil }
            return MediaMetadata(
                width: Int(abs(rect.width).rounded()),
                height: Int(abs(rect.height).rounded()),
                duration: duration.seconds)
        }
    }

    /// A still frame of the media, no larger than `maxPixel` on its longest side (0 = full size).
    static func frame(of item: MediaItem, maxPixel: Int) async -> CGImage? {
        let url = item.fileURL
        switch item.kind {
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            var options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            if maxPixel > 0 { options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            if maxPixel > 0 { generator.maximumSize = CGSize(width: maxPixel, height: maxPixel) }
            return try? await generator.image(at: .zero).image
        }
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.9) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        return CGImageDestinationFinalize(destination)
    }
}

@MainActor
final class Thumbnailer {
    static let shared = Thumbnailer()
    private let cache = NSCache<NSUUID, NSImage>()

    func thumbnail(for item: MediaItem) async -> NSImage? {
        if let cached = cache.object(forKey: item.id as NSUUID) { return cached }
        let url = AppPaths.thumbnails.appendingPathComponent("\(item.id.uuidString).jpg")
        if !FileManager.default.fileExists(atPath: url.path) {
            guard let frame = await MediaProbe.frame(of: item, maxPixel: 640),
                  MediaProbe.writeJPEG(frame, to: url, quality: 0.8)
            else { return nil }
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: item.id as NSUUID)
        return image
    }

    /// Full-size first frame of a video, used as the static system wallpaper behind it.
    func poster(for item: MediaItem) async -> URL? {
        let url = AppPaths.posters.appendingPathComponent("\(item.id.uuidString).jpg")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let frame = await MediaProbe.frame(of: item, maxPixel: 0),
              MediaProbe.writeJPEG(frame, to: url)
        else { return nil }
        return url
    }

    func forget(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
        for folder in [AppPaths.thumbnails, AppPaths.posters] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id.uuidString).jpg"))
        }
    }
}
