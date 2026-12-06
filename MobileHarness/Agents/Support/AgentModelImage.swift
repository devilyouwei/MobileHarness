import Foundation
import ModelKit
import PlatformKit

/// The model attachment and its metadata describe the same encoded bytes.
struct AgentModelImage {
    let attachment: ChatImage
    let width: Int
    let height: Int

    static func prepare(id: String, data: Data) async throws -> Self {
        do {
            let jpeg = try await NativeImageCompression.jpeg(
                from: data,
                limits: .init(
                    maximumDimension: 1568, maximumPixels: 1_048_576, maximumBytes: 512 * 1024, quality: 0.82),
                inputLimits: .init(maximumBytes: 32 * 1024 * 1024))
            let info = try await NativeAlbumImage.inspect(jpeg)
            return try Self(
                attachment: ChatImage(id: id, mimeType: info.mime, data: jpeg), width: info.width, height: info.height)
        } catch {
            try Task.checkCancellation()
            throw CapabilityError.invalidRequest("Could not prepare model image \(id): \(error)")
        }
    }
}
