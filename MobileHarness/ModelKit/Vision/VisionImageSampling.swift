import CoreVideo
import Foundation

public struct VisionImageRequest: Sendable {
    public let image: ImageFrame
    public let context: InferenceContext

    public init(image: ImageFrame, context: InferenceContext = InferenceContext()) {
        self.image = image
        self.context = context
    }
}

public struct ImagePoint: Sendable {
    public let x: Float
    public let y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

public struct ImageBounds: Sendable {
    public let minX: Float
    public let minY: Float
    public let maxX: Float
    public let maxY: Float

    public init(minX: Float, minY: Float, maxX: Float, maxY: Float) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    package var isValid: Bool {
        minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite && maxX > minX && maxY > minY
    }

    package func intersectionOverUnion(with other: Self) -> Float {
        let width = max(0, min(maxX, other.maxX) - max(minX, other.minX))
        let height = max(0, min(maxY, other.maxY) - max(minY, other.minY))
        let overlap = width * height
        let union =
            (maxX - minX) * (maxY - minY)
            + (other.maxX - other.minX) * (other.maxY - other.minY) - overlap
        return union > 0 ? overlap / union : 0
    }
}

/// Pixel-center transform from tensor coordinates to upright source coordinates.
package struct VisionImageTransform: Sendable {
    package let origin: ImagePoint
    package let xx: Float
    package let xy: Float
    package let yx: Float
    package let yy: Float

    package init(origin: ImagePoint, xx: Float, xy: Float, yx: Float, yy: Float) {
        self.origin = origin
        self.xx = xx
        self.xy = xy
        self.yx = yx
        self.yy = yy
    }

    package func source(x: Float, y: Float) -> ImagePoint {
        ImagePoint(x: origin.x + xx * x + xy * y, y: origin.y + yx * x + yy * y)
    }
}

package struct VisionLetterbox {
    package let transform: VisionImageTransform
    private let width: Int
    private let height: Int

    package init(image: ImageFrame, size: Int, centeredRounding: FloatingPointRoundingRule) {
        width = image.width
        height = image.height
        let scale = min(Float(size) / Float(width), Float(size) / Float(height))
        let resizedWidth = max(1, Int((Float(width) * scale).rounded(.toNearestOrEven)))
        let resizedHeight = max(1, Int((Float(height) * scale).rounded(.toNearestOrEven)))
        let padX = (Float(size - resizedWidth) / 2).rounded(centeredRounding)
        let padY = (Float(size - resizedHeight) / 2).rounded(centeredRounding)
        let stepX = Float(width) / Float(resizedWidth)
        let stepY = Float(height) / Float(resizedHeight)
        transform = VisionImageTransform(
            origin: ImagePoint(x: -padX * stepX, y: -padY * stepY), xx: stepX, xy: 0, yx: 0, yy: stepY)
    }

    package func source(x: Float, y: Float) -> ImagePoint {
        let point = transform.source(x: x, y: y)
        return ImagePoint(x: min(max(point.x, 0), Float(width)), y: min(max(point.y, 0), Float(height)))
    }
}

extension ImageFrame {
    /// Bilinear RGB sampling with black padding, written into contiguous CHW planes.
    package func planarRGB(
        size: Int, transform: VisionImageTransform, scale: Float, bias: SIMD3<Float> = .zero
    ) throws -> [Float] {
        if let rgb {
            return try rgb.withUnsafeBytes {
                try sample(
                    $0.bindMemory(to: UInt8.self), stride: width * 3, rotation: 0, bgra: false,
                    size: size, transform: transform, scale: scale, bias: bias)
            }
        }
        guard let native else { throw CapabilityError.invalidRequest("Missing image storage") }
        return try native.withPixelBuffer { pixels in
            guard CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else {
                throw CapabilityError.invalidRequest("Cannot lock image pixels")
            }
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            let rawHeight = CVPixelBufferGetHeight(pixels)
            guard let bytes = CVPixelBufferGetBaseAddress(pixels) else {
                throw CapabilityError.invalidRequest("Missing image pixels")
            }
            let buffer = UnsafeBufferPointer(
                start: bytes.assumingMemoryBound(to: UInt8.self), count: stride * rawHeight)
            return try sample(
                buffer, stride: stride, rotation: native.rotation, bgra: true,
                size: size, transform: transform, scale: scale, bias: bias)
        }
    }

    private func sample(
        _ bytes: UnsafeBufferPointer<UInt8>, stride: Int, rotation: Int, bgra: Bool,
        size: Int, transform: VisionImageTransform, scale: Float, bias: SIMD3<Float>
    ) throws -> [Float] {
        func rgb(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let offset: Int
            switch rotation {
            case 1: offset = (width - 1 - x) * stride + y * 4
            case 2: offset = (height - 1 - y) * stride + (width - 1 - x) * 4
            case 3: offset = x * stride + (height - 1 - y) * 4
            default: offset = y * stride + x * (bgra ? 4 : 3)
            }
            return SIMD3(
                Float(bytes[offset + (bgra ? 2 : 0)]), Float(bytes[offset + 1]),
                Float(bytes[offset + (bgra ? 0 : 2)]))
        }
        let plane = size * size
        var values = [Float](repeating: 0, count: plane * 3)
        for y in 0..<size {
            try Task.checkCancellation()
            for x in 0..<size {
                let point = transform.source(x: Float(x) + 0.5, y: Float(y) + 0.5)
                var color = SIMD3<Float>.zero
                if point.x >= 0, point.x < Float(width), point.y >= 0, point.y < Float(height) {
                    let sx = max(0, point.x - 0.5)
                    let sy = max(0, point.y - 0.5)
                    let x0 = Int(sx)
                    let y0 = Int(sy)
                    let x1 = min(width - 1, x0 + 1)
                    let y1 = min(height - 1, y0 + 1)
                    let wx = sx - Float(x0)
                    let wy = sy - Float(y0)
                    let top = rgb(x0, y0) * (1 - wx) + rgb(x1, y0) * wx
                    let bottom = rgb(x0, y1) * (1 - wx) + rgb(x1, y1) * wx
                    color = top * (1 - wy) + bottom * wy
                }
                color = color * scale + bias
                let index = y * size + x
                values[index] = color.x
                values[plane + index] = color.y
                values[2 * plane + index] = color.z
            }
        }
        return values
    }
}
