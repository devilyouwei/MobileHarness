import Foundation

public struct NativePhotoInfo: Sendable {
    public let mime: String
    public let width: Int
    public let height: Int
    public let capturedAt: Date?
}
public enum NativePhotoFailure: Error, Sendable { case invalidImage }

#if canImport(ImageIO)
    import ImageIO
    import UniformTypeIdentifiers

    public enum NativeAlbumImage {
        public static func inspect(_ data: Data) async throws -> NativePhotoInfo {
            let task = Task.detached {
                try Task.checkCancellation()
                guard !data.isEmpty, data.count <= 32 * 1024 * 1024,
                    let source = CGImageSourceCreateWithData(
                        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                    CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
                    let type = CGImageSourceGetType(source) as String?,
                    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                    let width = properties[kCGImagePropertyPixelWidth] as? Int,
                    let height = properties[kCGImagePropertyPixelHeight] as? Int,
                    width > 0, height > 0, width <= 100_000, height <= 100_000,
                    Int64(width) * Int64(height) <= 100_000_000
                else { throw NativePhotoFailure.invalidImage }
                let mime: String
                switch type {
                case UTType.jpeg.identifier: mime = "image/jpeg"
                case UTType.png.identifier: mime = "image/png"
                case UTType.heic.identifier: mime = "image/heic"
                default: throw NativePhotoFailure.invalidImage
                }
                let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
                var date: Date?
                if let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String,
                    let offset = exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String
                {
                    let format = DateFormatter()
                    format.locale = Locale(identifier: "en_US_POSIX")
                    format.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
                    date = format.date(from: text + offset)
                }
                try Task.checkCancellation()
                return NativePhotoInfo(mime: mime, width: width, height: height, capturedAt: date)
            }
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        }
        public static func thumbnail(_ data: Data, maximumDimension: Int = 360) async throws -> Data {
            let task = Task.detached {
                try Task.checkCancellation()
                guard (1...2048).contains(maximumDimension), data.count <= 32 * 1024 * 1024,
                    let source = CGImageSourceCreateWithData(
                        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                    let image = CGImageSourceCreateThumbnailAtIndex(
                        source, 0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
                            kCGImageSourceShouldCacheImmediately: true,
                        ] as CFDictionary)
                else { throw NativePhotoFailure.invalidImage }
                let output = NSMutableData()
                guard
                    let destination = CGImageDestinationCreateWithData(
                        output, UTType.jpeg.identifier as CFString, 1, nil)
                else { throw NativePhotoFailure.invalidImage }
                CGImageDestinationAddImage(
                    destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
                guard CGImageDestinationFinalize(destination), output.length <= 4 * 1024 * 1024 else {
                    throw NativePhotoFailure.invalidImage
                }
                try Task.checkCancellation()
                return output as Data
            }
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        }
    }
#endif

#if canImport(AVFoundation) && canImport(ImageIO)
    import AVFoundation
    public struct NativeMovieInfo: Sendable {
        public let width: Int
        public let height: Int
        public let duration: Double
        public let frameRate: Double?
        public let hasAudio: Bool
        public init(width: Int, height: Int, duration: Double, frameRate: Double? = nil, hasAudio: Bool = false) {
            self.frameRate = frameRate
            self.hasAudio = hasAudio
            self.width = width
            self.height = height
            self.duration = duration
        }
    }
    public enum NativeAlbumMovie {
        public static func inspect(_ file: URL) async throws -> NativeMovieInfo {
            try Task.checkCancellation()
            guard file.isFileURL, let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                bytes > 0, bytes <= 512 * 1024 * 1024
            else { throw CameraError.unavailable }
            let asset = AVURLAsset(url: file)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, duration <= 605,
                let track = try await asset.loadTracks(withMediaType: .video).first
            else { throw CameraError.unavailable }
            let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
            let oriented = CGRect(origin: .zero, size: size).applying(transform)
            let width = Int(abs(oriented.width).rounded())
            let height = Int(abs(oriented.height).rounded())
            guard width > 0, height > 0, width <= 4096, height <= 4096 else { throw CameraError.unavailable }
            try Task.checkCancellation()
            let rate = try await track.load(.nominalFrameRate)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            return NativeMovieInfo(
                width: width, height: height, duration: duration,
                frameRate: rate.isFinite && rate > 0 ? Double(rate) : nil, hasAudio: !audio.isEmpty)
        }
        public static func thumbnail(_ file: URL) async throws -> Data {
            _ = try await inspect(file)
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 320)
            let image = try await generator.image(at: .zero).image
            try Task.checkCancellation()
            return try jpeg(image)
        }

        public struct Frame: Sendable {
            public let seconds: Double
            public let width: Int
            public let height: Int
            public let jpeg: Data
            public let colors: [UInt8]
        }

        /// Decode one oriented still at a time. Equal presentation times identify the same source frame.
        public static func frames(_ file: URL, times: [Double]) async throws -> [Frame] {
            guard file.isFileURL, (1...24).contains(times.count),
                times.allSatisfy({ $0.isFinite && (0...605).contains($0) })
            else { throw CameraError.unavailable }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 512, height: 512)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            var results: [Frame] = []
            for time in times.sorted() {
                try Task.checkCancellation()
                let result: (image: CGImage, actualTime: CMTime)
                do {
                    result = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
                } catch {
                    try Task.checkCancellation()
                    if times.count == 1 { throw error }
                    continue
                }
                try Task.checkCancellation()
                let seconds = result.actualTime.seconds
                guard seconds.isFinite, seconds >= 0, seconds > (results.last?.seconds ?? -1) else { continue }
                let image = result.image
                guard
                    let context = CGContext(
                        data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 48,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw CameraError.unavailable }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: 12, height: 12))
                guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
                    throw CameraError.unavailable
                }
                let colors = withExtendedLifetime(context) {
                    (0..<432).map { pixels[$0 + $0 / 3] }
                }
                results.append(
                    Frame(
                        seconds: seconds, width: image.width, height: image.height,
                        jpeg: try jpeg(image), colors: colors))
            }
            guard !results.isEmpty else { throw CameraError.unavailable }
            return results
        }

        private static func jpeg(_ image: CGImage) throws -> Data {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw CameraError.unavailable }
            CGImageDestinationAddImage(
                destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
            guard CGImageDestinationFinalize(destination), data.length <= 1024 * 1024 else {
                throw CameraError.unavailable
            }
            return data as Data
        }
    }
#endif
