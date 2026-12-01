import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import ModelKit
import ModelKitDefaults
import ModelKitHub
import ModelKitRuntime
import Testing

@Test @MainActor func faceAndHandArtifactsAreOptionalForPose() async throws {
    let catalog = try ModelArtifactCatalog.bundled()
    let ids = Set(["retinaface", "mediapipe-hand"])
    let packages = catalog.packages.filter { ids.contains($0.id) }
    #expect(Set(packages.map(\.id)) == ids)
    #expect(packages.first { $0.id == "retinaface" }?.requiredFiles.count == 3)
    #expect(packages.first { $0.id == "mediapipe-hand" }?.requiredFiles.count == 6)

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let model = ModelContainer(resources: root)
    try await model.start()
    try await model.setForeground(true)
    let face = try #require(model.vision.face)
    let hand = try #require(model.vision.hand)
    let image = try ImageFrame(width: 1, height: 1, rgb: Data([0, 0, 0]))
    let request = VisionImageRequest(image: image)
    #expect(try await model.vision.status() == .registered)
    #expect(await face.availability == .unavailable(reason: "RetinaFace is not installed"))
    #expect(await hand.availability == .unavailable(reason: "MediaPipe Hand is not installed"))
    await #expect(throws: CapabilityError.self) { try await face.detectFaces(request) }
    await #expect(throws: CapabilityError.self) { try await hand.detectHands(request) }
    #expect(try await model.vision.status() == .registered)
    try await model.stop()
}

@Test func tensorSamplingRestoresClockwiseBGRAOrientation() throws {
    var pixels: CVPixelBuffer?
    let status = CVPixelBufferCreate(nil, 2, 1, kCVPixelFormatType_32BGRA, nil, &pixels)
    try #require(status == kCVReturnSuccess)
    let buffer = try #require(pixels)
    try #require(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
    do {
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        let bytes: [UInt8] = [0, 0, 255, 255, 255, 0, 0, 255]
        bytes.withUnsafeBytes { base.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
    }
    let frame = try ImageFrame(pixelBuffer: buffer, rotation: 1)
    let layout = VisionLetterbox(image: frame, size: 2, centeredRounding: .down)
    let tensor = try frame.planarRGB(size: 2, transform: layout.transform, scale: 1)
    #expect(tensor == [255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0])
}

@Test(
    .enabled(if: ProcessInfo.processInfo.environment["HARNESS_TEST_FACE_HAND_DOWNLOAD"] == "1"), .timeLimit(.minutes(5))
)
@MainActor func downloadedFaceAndHandModelsRunSingleImages() async throws {
    let env = ProcessInfo.processInfo.environment
    let facePath = try #require(env["HARNESS_TEST_FACE_IMAGE"])
    let handPath = try #require(env["HARNESS_TEST_HAND_IMAGE"])
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try ModelArtifactDiskStorage(root: root)
    let model = ModelContainer(
        resources: storage.installedRoot,
        prepareArtifacts: {
            ModelArtifactConfiguration(
                catalog: try .bundled(), storage: storage, downloader: HuggingFaceArtifactDownloader())
        }, preparesInstalledSpeechDetectors: false)
    try await model.start()
    try await model.setForeground(true)
    do {
        let ids = ["retinaface", "mediapipe-hand"]
        for id in ids {
            try await model.artifacts.downloadArtifact(id, source: ModelDownloadSource())
        }
        let deadline = ContinuousClock.now + .seconds(150)
        while true {
            let snapshots = try await model.artifacts.artifactSnapshots().filter { ids.contains($0.artifact.id) }
            for snapshot in snapshots {
                try #require(snapshot.phase != .failed, Comment(rawValue: snapshot.failure ?? snapshot.artifact.id))
            }
            if snapshots.count == ids.count, snapshots.allSatisfy({ $0.phase == .installed }) { break }
            try #require(ContinuousClock.now < deadline, "Timed out installing face and hand artifacts")
            try await Task.sleep(for: .seconds(1))
        }
        let face = try #require(model.vision.face)
        let hand = try #require(model.vision.hand)
        let faceImage = try fixture(facePath)
        let handImage = try fixture(handPath)
        let faceRequest = VisionImageRequest(image: faceImage)
        let handRequest = VisionImageRequest(image: handImage)
        let faces = try await face.detectFaces(faceRequest)
        let hands = try await hand.detectHands(handRequest)
        let person = try #require(faces.faces.first)
        let wristUp = try #require(hands.hands.min { $0.landmarks[0].point.y < $1.landmarks[0].point.y })
        let wristDown = try #require(hands.hands.max { $0.landmarks[0].point.y < $1.landmarks[0].point.y })
        #expect(faces.context == faceRequest.context)
        #expect(hands.context == handRequest.context)
        #expect(person.landmarks.leftEye.x < person.landmarks.rightEye.x)
        #expect(person.bounds.minX >= 0 && person.bounds.maxX <= Float(faceImage.width))
        #expect(hands.hands.count == 2)
        for detectedHand in hands.hands {
            #expect(detectedHand.landmarks.count == 21)
            #expect(detectedHand.bounds.minY >= 0 && detectedHand.bounds.maxY <= Float(handImage.height))
            #expect(detectedHand.side == .right)
        }
        #expect(wristUp.landmarks[0].point.y < wristUp.landmarks[12].point.y)
        #expect(wristDown.landmarks[0].point.y > wristDown.landmarks[12].point.y)
        let empty = VisionImageRequest(image: try ImageFrame(width: 320, height: 240, rgb: Data(count: 320 * 240 * 3)))
        #expect(try await face.detectFaces(empty).faces.isEmpty)
        #expect(try await hand.detectHands(empty).hands.isEmpty)
        try await model.artifacts.removeArtifact("retinaface", quiesce: {})
        #expect(await face.availability == .unavailable(reason: "RetinaFace is not installed"))
        #expect(await hand.availability == .available)
    } catch {
        try? await model.stop()
        throw error
    }
    try await model.stop()
}

private func fixture(_ path: String) throws -> ImageFrame {
    let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let width = image.width
    let height = image.height
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let rgba = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    var bytes = Data()
    bytes.reserveCapacity(width * height * 3)
    for index in 0..<(width * height) { bytes.append(rgba + index * 4, count: 3) }
    return try ImageFrame(width: width, height: height, rgb: bytes)
}
