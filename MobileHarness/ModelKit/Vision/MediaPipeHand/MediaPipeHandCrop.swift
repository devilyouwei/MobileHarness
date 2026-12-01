import Foundation
import ModelKit
import ModelKitCoreML

struct MediaPipeHandCrop {
    let transform: VisionImageTransform

    init(palm: MediaPipePalm, letterbox: VisionImageTransform) {
        let bounds = palm.bounds
        let a = letterbox.source(x: bounds.minX, y: bounds.minY)
        let b = letterbox.source(x: bounds.maxX, y: bounds.maxY)
        let wrist = letterbox.source(x: palm.values[4], y: palm.values[5])
        let knuckle = letterbox.source(x: palm.values[8], y: palm.values[9])
        let angle = atan2(wrist.y - knuckle.y, wrist.x - knuckle.x) - .pi / 2
        let cosine = cos(angle)
        let sine = sin(angle)
        let width = max(b.x - a.x, 1)
        // Shift toward the fingers in the palm's rotated coordinate system.
        let centerX = (a.x + b.x + sine * width) / 2
        let centerY = (a.y + b.y - cosine * width) / 2
        let size = 2.6 * width
        let step = size / 256
        transform = VisionImageTransform(
            origin: ImagePoint(x: centerX + size * (sine - cosine) / 2, y: centerY - size * (sine + cosine) / 2),
            xx: cosine * step, xy: -sine * step, yx: sine * step, yy: cosine * step)
    }

    func decode(_ output: [String: CoreMLTensor], image: ImageFrame) throws -> DetectedHand? {
        guard let presence = output["scores"], presence.values.count == 1,
            let side = output["lr"], side.values.count == 1,
            let points = output["landmarks"], points.shape == [1, 21, 3],
            (0...1).contains(presence.values[0]), (0...1).contains(side.values[0])
        else { throw CoreMLGraphError.invalidOutput("MediaPipe landmark tensor contract") }
        guard presence.values[0] >= 0.5 else { return nil }

        var landmarks: [HandLandmark] = []
        var minX = Float(image.width)
        var maxX: Float = 0
        var minY = Float(image.height)
        var maxY: Float = 0
        for index in stride(from: 0, to: 63, by: 3) {
            let projected = transform.source(x: points.values[index] * 256, y: points.values[index + 1] * 256)
            let x = min(max(projected.x, 0), Float(image.width))
            let y = min(max(projected.y, 0), Float(image.height))
            minX = min(minX, x)
            minY = min(minY, y)
            maxX = max(maxX, x)
            maxY = max(maxY, y)
            landmarks.append(HandLandmark(point: ImagePoint(x: x, y: y), relativeDepth: points.values[index + 2]))
        }
        let bounds = ImageBounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
        guard bounds.isValid else { return nil }
        // The pinned graph's handedness score follows the mirrored-input convention.
        let leftScore = side.values[0]
        return DetectedHand(
            bounds: bounds, presence: presence.values[0], side: leftScore >= 0.5 ? .left : .right,
            sideConfidence: max(leftScore, 1 - leftScore), landmarks: landmarks)
    }
}
