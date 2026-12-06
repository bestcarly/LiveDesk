import AVFoundation
import VideoToolbox

/// Re-encodes a video the way the system aerials are encoded: HEVC at 240 fps with temporal
/// sub-layers. The system's aerial player needs the temporal-layer information to slow the video
/// down when the screen is unlocked; without it (verified on macOS 26.6) the desktop turns blank
/// after unlocking.
enum AerialVideoEncoder {
    private static let frameRate: Int32 = 240
    private static let maxSize = CGSize(width: 3840, height: 2160)

    static func encode(_ source: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) { try await run(source) }.value
    }

    private static func run(_ source: URL) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ShellError(message: "无法转码该视频")
        }
        let duration = try await asset.load(.duration).seconds
        // The composition applies the track's rotation, so the frames come out upright.
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        let scale = min(1, maxSize.width / composition.renderSize.width, maxSize.height / composition.renderSize.height)
        let width = Int(composition.renderSize.width * scale) / 2 * 2
        let height = Int(composition.renderSize.height * scale) / 2 * 2
        guard width > 0, height > 0, duration > 0 else { throw ShellError(message: "无法转码该视频") }

        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        frames.videoComposition = composition
        reader.add(frames)
        guard reader.startReading() else { throw reader.error ?? ShellError(message: "无法读取该视频") }

        var created: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        guard let session = created else { throw ShellError(message: "无法创建 HEVC 编码器") }
        defer { VTCompressionSessionInvalidate(session) }
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_HEVC_Main_AutoLevel,
            // Temporal layers: frames above the base layer can be dropped without breaking decoding.
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: frameRate,
            kVTCompressionPropertyKey_BaseLayerFrameRate: 15,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: frameRate * 5,
            kVTCompressionPropertyKey_AverageBitRate: max(4_000_000, width * height * 3 / 2),
        ]
        VTSessionSetProperties(session, propertyDictionary: properties as CFDictionary)

        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("livedesk-\(UUID().uuidString).mov")
        let sink = Sink(writer: try AVAssetWriter(outputURL: output, fileType: .mov))
        let frameDuration = CMTime(value: 1, timescale: frameRate)
        var count: Int64 = 0

        // Each source frame is repeated until the next one is due, which brings the video to 240 fps.
        func encode(_ buffer: CVPixelBuffer, until time: Double) {
            while Double(count) / Double(frameRate) < time, sink.error == nil {
                let status = VTCompressionSessionEncodeFrame(
                    session, imageBuffer: buffer,
                    presentationTimeStamp: CMTime(value: count, timescale: frameRate),
                    duration: frameDuration, frameProperties: nil, infoFlagsOut: nil
                ) { status, _, sample in
                    sink.append(status: status, sample: sample)
                }
                if status != noErr { sink.fail(status) }
                count += 1
            }
        }
        var previous: CVPixelBuffer?
        while let sample = frames.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            if let previous { encode(previous, until: CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
            previous = buffer
        }
        if let previous { encode(previous, until: duration) }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)

        try await sink.finish()
        if reader.status == .failed, let error = reader.error { throw error }
        return output
    }

    /// Receives the encoded frames (on the encoder's queue) and writes them to the movie file.
    private final class Sink: @unchecked Sendable {
        private let writer: AVAssetWriter
        private var input: AVAssetWriterInput?
        private let lock = NSLock()
        private var failure: Error?

        init(writer: AVAssetWriter) { self.writer = writer }

        var error: Error? { lock.withLock { failure } }

        func fail(_ status: OSStatus) {
            lock.withLock {
                if failure == nil { failure = ShellError(message: "视频转码失败（\(status)）") }
            }
        }

        func append(status: OSStatus, sample: CMSampleBuffer?) {
            guard status == noErr, let sample else { return fail(status) }
            if input == nil {
                let created = AVAssetWriterInput(
                    mediaType: .video, outputSettings: nil,
                    sourceFormatHint: CMSampleBufferGetFormatDescription(sample))
                writer.add(created)
                guard writer.startWriting() else { return fail(-1) }
                writer.startSession(atSourceTime: .zero)
                input = created
            }
            guard let input, error == nil else { return }
            while !input.isReadyForMoreMediaData, writer.status == .writing { usleep(1000) }
            if !input.append(sample) { fail(-1) }
        }

        func finish() async throws {
            if let error {
                writer.cancelWriting()
                throw error
            }
            guard let input else { throw ShellError(message: "视频转码失败") }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else {
                throw writer.error ?? ShellError(message: "视频转码失败")
            }
        }
    }
}
