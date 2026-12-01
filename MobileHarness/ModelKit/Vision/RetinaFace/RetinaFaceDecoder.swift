import Foundation
import ModelKit
import ModelKitCoreML

enum RetinaFaceDecoder {
    private struct Prior {
        let x: Float
        let y: Float
        let size: Float
    }

    private static let priors: [Prior] = {
        var result: [Prior] = []
        for (step, sizes) in [(8, [16, 32]), (16, [64, 128]), (32, [256, 512])] {
            for y in 0..<(640 / step) {
                for x in 0..<(640 / step) {
                    for size in sizes {
                        result.append(
                            Prior(
                                x: (Float(x) + 0.5) * Float(step), y: (Float(y) + 0.5) * Float(step), size: Float(size))
                        )
                    }
                }
            }
        }
        return result
    }()

    static func decode(_ outputs: [String: CoreMLTensor], letterbox: VisionLetterbox) throws -> [DetectedFace] {
        guard let locations = outputs["locations"], locations.shape == [1, 16800, 4],
            let scores = outputs["scores"], scores.shape == [1, 16800, 2],
            let landmarks = outputs["landmarks"], landmarks.shape == [1, 16800, 10]
        else { throw CoreMLGraphError.invalidOutput("RetinaFace tensor shapes") }

        let candidates = priors.indices.filter { scores.values[$0 * 2 + 1] >= 0.5 }
            .sorted { scores.values[$0 * 2 + 1] > scores.values[$1 * 2 + 1] }
        var modelBounds: [ImageBounds] = []
        var faces: [DetectedFace] = []
        for index in candidates {
            try Task.checkCancellation()
            let prior = priors[index]
            let box = index * 4
            let x = prior.x + locations.values[box] * 0.1 * prior.size
            let y = prior.y + locations.values[box + 1] * 0.1 * prior.size
            let halfWidth = prior.size * exp(locations.values[box + 2] * 0.2) / 2
            let halfHeight = prior.size * exp(locations.values[box + 3] * 0.2) / 2
            let raw = ImageBounds(minX: x - halfWidth, minY: y - halfHeight, maxX: x + halfWidth, maxY: y + halfHeight)
            guard raw.isValid, modelBounds.allSatisfy({ raw.intersectionOverUnion(with: $0) <= 0.4 }) else { continue }
            let a = letterbox.source(x: raw.minX, y: raw.minY)
            let b = letterbox.source(x: raw.maxX, y: raw.maxY)
            let bounds = ImageBounds(minX: a.x, minY: a.y, maxX: b.x, maxY: b.y)
            guard bounds.isValid else { continue }

            let points = (0..<5).map { landmark in
                let position = index * 10 + landmark * 2
                return letterbox.source(
                    x: prior.x + landmarks.values[position] * 0.1 * prior.size,
                    y: prior.y + landmarks.values[position + 1] * 0.1 * prior.size)
            }
            modelBounds.append(raw)
            faces.append(
                DetectedFace(
                    bounds: bounds, confidence: scores.values[index * 2 + 1],
                    landmarks: FaceLandmarks(
                        leftEye: points[0], rightEye: points[1], nose: points[2], leftMouth: points[3],
                        rightMouth: points[4])))
            if faces.count == 16 { break }
        }
        return faces
    }
}
