import Foundation
import ModelKit
import ModelKitCoreML

struct MediaPipePalm {
    // Corners, followed by wrist and six palm landmarks in detector coordinates.
    let values: [Float]
    let score: Float

    var bounds: ImageBounds {
        ImageBounds(minX: values[0], minY: values[1], maxX: values[2], maxY: values[3])
    }
}

enum MediaPipePalmDecoder {
    private static let anchors: [ImagePoint] = {
        var result: [ImagePoint] = []
        for (stride, repetitions) in [(8, 2), (16, 2), (32, 6)] {
            for y in 0..<(256 / stride) {
                for x in 0..<(256 / stride) {
                    let point = ImagePoint(x: (Float(x) + 0.5) * Float(stride), y: (Float(y) + 0.5) * Float(stride))
                    result.append(contentsOf: repeatElement(point, count: repetitions))
                }
            }
        }
        return result
    }()

    static func decode(_ outputs: [String: CoreMLTensor]) throws -> [MediaPipePalm] {
        guard let coords = outputs["box_coords"], coords.shape == [1, 2944, 18],
            let logits = outputs["box_scores"], logits.shape == [1, 2944, 1]
        else { throw CoreMLGraphError.invalidOutput("MediaPipe palm tensor shapes") }

        var candidates: [MediaPipePalm] = []
        for index in anchors.indices where logits.values[index] >= 0 {
            let anchor = anchors[index]
            let offset = index * 18
            let x = coords.values[offset] + anchor.x
            let y = coords.values[offset + 1] + anchor.y
            let w = coords.values[offset + 2] / 2
            let h = coords.values[offset + 3] / 2
            guard w > 0, h > 0 else { continue }
            var values = [x - w, y - h, x + w, y + h]
            for point in 2..<9 {
                values.append(coords.values[offset + point * 2] + anchor.x)
                values.append(coords.values[offset + point * 2 + 1] + anchor.y)
            }
            let score = 1 / (1 + exp(-logits.values[index]))
            candidates.append(MediaPipePalm(values: values, score: score))
        }
        candidates.sort { $0.score > $1.score }

        var merged: [MediaPipePalm] = []
        while let first = candidates.first, merged.count < 4 {
            try Task.checkCancellation()
            var weighted = first.values.map { $0 * first.score }
            var sum = first.score
            var count = 1
            var remaining: [MediaPipePalm] = []
            for candidate in candidates.dropFirst() {
                if first.bounds.intersectionOverUnion(with: candidate.bounds) > 0.3 {
                    for index in weighted.indices { weighted[index] += candidate.values[index] * candidate.score }
                    sum += candidate.score
                    count += 1
                } else {
                    remaining.append(candidate)
                }
            }
            merged.append(MediaPipePalm(values: weighted.map { $0 / sum }, score: sum / Float(count)))
            candidates = remaining
        }
        return merged
    }
}
