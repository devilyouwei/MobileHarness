import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import PlatformKit
import StorageCache
import StorageCore
import Testing

@testable import Agents

@Test func photoFeedbackReceiptsDecodePreviewMappingAndKeepActualSaveSeparateFromIssues() throws {
    let id = UUID().uuidString
    let old = Data("{\"previewID\":\"\(id)\",\"state\":\"saved\",\"alreadySaved\":true}".utf8)
    let receipt = try JSONDecoder().decode(CameraPhotoCommandReceipt.self, from: old)
    #expect(receipt.previewID == id && receipt.alreadySaved && receipt.feedbackIssues == nil)
    let committed = CameraPhotoCommandReceipt(previewID: id, state: .saved, feedbackIssues: ["sound: failed"])
    #expect(
        try JSONDecoder().decode(CameraPhotoCommandReceipt.self, from: JSONEncoder().encode(committed)) == committed)
    #expect(committed.state == .saved)
}

@Test func shortCueWAVRetainsHeaderRateAndActualSignedSamples() throws {
    let data = try PCMClipEncoding.wav16(samples: [-1, 0, 1], sampleRate: 48000)
    #expect(data.count == 50)
    #expect(String(decoding: data[0..<4], as: UTF8.self) == "RIFF")
    #expect(String(decoding: data[8..<16], as: UTF8.self) == "WAVEfmt ")
    #expect(Array(data[24..<28]) == [0x80, 0xbb, 0, 0])
    #expect(Array(data[44..<50]) == [1, 0x80, 0, 0, 0xff, 0x7f])
}

@Test(arguments: [[Float](), [Float.nan], [Float.infinity], [1.01], Array(repeating: Float(0), count: 48001)])
func invalidShortCuePCMNeverProducesPlayableBytes(_ samples: [Float]) async {
    #expect(throws: PCMClipEncoding.Failure.self) { try PCMClipEncoding.wav16(samples: samples, sampleRate: 48000) }
}

@Test(arguments: [0, 7999, 192001, Int.max]) func invalidShortCueRateRejectsBeforeHeaderArithmetic(_ rate: Int) {
    #expect(throws: PCMClipEncoding.Failure.self) { try PCMClipEncoding.wav16(samples: [0], sampleRate: rate) }
}

private actor PreviewPersistenceProbe {
    var values: [Data] = []
    var fails = false
    func fail(_ value: Bool) { fails = value }
    func save(_ data: Data) throws -> String {
        if fails { throw CameraControlError.unavailable }
        values.append(data)
        return "media_\(values.count)"
    }
    var count: Int { values.count }
}

@Test @MainActor func reshootKeepsEarlierPhotoReadableUntilCameraSessionCloses() async throws {
    let store = CameraPreviewStore(persist: { _ in throw CameraControlError.unavailable })
    try store.open()
    let first = try await store.reserve()
    try await store.publish(Data([1]), id: first, width: 1, height: 1)
    let replacement = try await store.reserve()
    try await store.publish(Data([2]), id: replacement, width: 1, height: 1)
    #expect(store.catalog.map(\.previewID) == [first, replacement])
    #expect(store.catalog.allSatisfy { $0.status == "pending" })
    #expect(try store.snapshot().images.map(\.id) == [first, replacement])
    try await store.load(first)
    #expect(try store.snapshot().images.map(\.id) == [first, replacement])
    #expect(try store.original(first) == Data([1]))
    await store.clear()
    #expect(store.catalog.isEmpty)
    #expect(try store.snapshot().images.isEmpty)
    await #expect(throws: (any Error).self) { try await store.load(first) }
    try await store.close()
}

@Test @MainActor func previewStateSurvivesTurnsAndSelectsOldImagesWithoutPersisting() async throws {
    let persistence = PreviewPersistenceProbe()
    let store = CameraPreviewStore(persist: { data in try await persistence.save(data) })
    try store.open()
    let context = try cameraPreviewContext(store)
    let a = try await store.reserve()
    try await store.publish(Data([1, 2]), id: a, width: 10, height: 20)
    let b = try await store.reserve()
    try await store.publish(Data([3, 4]), id: b, width: 20, height: 10)
    #expect(await persistence.count == 0)
    #expect(try store.snapshot().images.map(\.id) == [a, b])
    let beforeHistoryRead = try store.snapshot()
    #expect(try store.original(a) == Data([1, 2]))
    #expect(try store.snapshot().revision == beforeHistoryRead.revision)
    try store.unload(a)
    let secondAgent = try cameraPreviewContext(store)
    #expect(try await secondAgent.readState(path: "Camera.preview").images.map(\.id) == [b])
    try await store.load(a)
    for consumer in [context, secondAgent] {
        let snapshot = try await consumer.readState(path: "Camera.preview")
        #expect(snapshot.images.map(\.id) == [a, b])
        #expect(snapshot.images.map(\.data) == [Data([1, 2]), Data([3, 4])])
    }
    await persistence.fail(true)
    await #expect(throws: CameraControlError.self) { try await store.save(a) }
    #expect(try store.snapshot().images.count == 2)
    await persistence.fail(false)
    let saved = try await store.save(a)
    #expect(saved.previewID == a && saved.mediaID == "media_1")
    #expect(try await store.save(a).alreadySaved)
    #expect(await persistence.count == 1)
    try await store.load(a)
    #expect(try store.snapshot().images.map(\.id) == [a, b])
    try store.unload(a)
    #expect(try store.snapshot().images.map(\.id) == [b])
    #expect(try store.original(b) == Data([3, 4]))
    #expect(try store.snapshot().images.map(\.id) == [b])
    #expect(store.catalog.count == 2)
    try await store.load(b)
    #expect(try store.snapshot().images.map(\.id) == [b])
    _ = try await store.save(b)
    #expect(store.catalog.allSatisfy { $0.status == "saved" })
    try await store.close()
}

@Test func previewCacheCommitsFIFOOnlyAfterSuccessfulCapture() throws {
    let cache = PreviewImageCache(maximumCount: 2, maximumBytes: 16, maximumImageBytes: 4)
    try cache.open("session")
    for n in 1...2 {
        let id = try cache.reserve(id: "preview_\(n)")
        try cache.publish(Data(repeating: UInt8(n), count: 4), reservation: id)
    }
    #expect(throws: StorageError.duplicate) { try cache.reserve(id: "preview_1") }
    let failed = try cache.reserve(id: "preview_3")
    #expect(throws: StorageError.self) { try cache.publish(Data(repeating: 0, count: 5), reservation: failed) }
    cache.cancel(failed)
    #expect(cache.entries.map(\.id) == ["preview_1", "preview_2"])
    let next = try cache.reserve(id: "preview_4")
    #expect(try cache.publish(Data([4]), reservation: next) == "preview_1")
    #expect(cache.entries.map(\.id) == ["preview_2", "preview_4"])
    cache.endSession()
    #expect(cache.retainedBytes == 0)
    try cache.open("new-session")
    #expect(try cache.reserve(id: "preview_1") == "preview_1")
    cache.close()
    #expect(throws: StorageError.closed) { try cache.open("again") }
}

@Test @MainActor func previewSelectionBoundAndLatestReplacementAreExplicit() async throws {
    let store = CameraPreviewStore(persist: { _ in "media_1" })
    try store.open()
    var ids: [String] = []
    for value in 1...6 {
        let id = try await store.reserve()
        try await store.publish(Data([UInt8(value)]), id: id, width: 1, height: 1)
        ids.append(id)
    }
    #expect(try store.snapshot().images.map(\.id) == ids)
    let selected = Array(ids.prefix(5))
    try await store.load(selected)
    let state = try cameraPreviewContext(store)
    #expect(try await state.readState(path: "Camera.preview").images.map(\.id) == selected)
    await #expect(throws: CameraControlError.self) {
        try await store.load([ids[5], "preview_99"])
    }
    #expect(try store.snapshot().images.map(\.id) == selected)
    try store.unload(ids[0])
    #expect(try store.snapshot().images.map(\.id) == Array(selected.dropFirst()))
    try await store.load(ids[0])
    let new = try await store.reserve()
    try await store.publish(Data([7]), id: new, width: 1, height: 1)
    #expect(try store.snapshot().images.map(\.id) == selected + [new])
    try await store.close()
}

@Test func stateImageAuditPersistsActualSubmittedBytes() throws {
    let bytes = Data("actual-submitted-image-bytes".utf8)
    let image = try ChatImage(id: "temporary", data: bytes)
    let request = try ChatRequest(messages: [.init(role: .user, content: "current state", images: [image])])
    let audit = try AgentModelRequestRecording(request).snapshot().requestJSON
    #expect(audit.contains(bytes.base64EncodedString()))
    #expect(audit.contains("temporary") && audit.contains("data"))
    let retained = try AgentModelRequestRecording(request).snapshot().requestJSON
    #expect(retained.contains(bytes.base64EncodedString()))
}

@MainActor private func cameraPreviewContext(_ store: CameraPreviewStore) throws -> AgentActionSessions {
    let preview = ReadOnlyAppState<CameraPreviewStore>(
        path: ActionIdentifier(path: "Camera.preview")!, doc: "Shared camera preview images.", schema: .array(.image)
    ) { store in
        try await store.snapshot()
    }.bound(to: store)
    return try fixtureActionSessions(states: [preview])
}

@Test @MainActor func invalidCaptureKeepsPreviousSharedPreviewsIntact() async throws {
    let store = CameraPreviewStore { _ in "media_1" }
    try store.open()
    let previous = try await store.reserve()
    try await store.publish(Data([1]), id: previous, width: 1, height: 1)
    let invalid = try await store.reserve()
    await #expect(throws: CameraPreviewStore.Failure.invalidImage) {
        try await store.publish(Data(), id: invalid, width: 1, height: 1)
    }
    store.cancelReservation(invalid)
    #expect(try store.snapshot().images.map(\.id) == [previous])
    #expect(throws: CameraControlError.photoUnavailable) { try store.original(invalid) }
    try await store.close()
}

@Test(arguments: ["preview_1", "preview_2", "preview_9223372036854775807"])
func livePreviewIDsUseCanonicalNumbers(_ value: String) {
    #expect(PreviewImageID(rawValue: value)?.rawValue == value)
}
@Test(arguments: [
    "preview_0", "preview_-1", "preview_01", "preview_+1", "preview_1 ", "preview_9223372036854775808",
    "preview_11111111-1111-4111-8111-111111111111",
])
func invalidAndLegacyPreviewIDsCannotBecomeLiveActions(_ value: String) {
    #expect(PreviewImageID(rawValue: value) == nil)
}
@Test(.timeLimit(.minutes(1))) @MainActor func previewSessionClosureJoinsInFlightSaveAndClearsSharedState() async throws
{
    let gate = PreviewSaveGate()
    let store = CameraPreviewStore { bytes in await gate.save(bytes) }
    try store.open()
    let first = try await store.reserve()
    try await store.publish(Data([1]), id: first, width: 1, height: 1)
    let saving = Task { try await store.save(first) }
    var starts = await gate.started.stream.makeAsyncIterator()
    _ = await starts.next()
    let closing = Task { await store.clear() }
    while (try store.snapshot().images).isEmpty == false { await Task.yield() }
    await gate.release()
    #expect(try await saving.value.mediaID == "media_1")
    await closing.value
    #expect(store.catalog.isEmpty)
    try store.open()
    let next = try await store.reserve()
    #expect(next != first)
    #expect(throws: CameraControlError.photoUnavailable) { try store.original(first) }
    try await store.close()
}

private actor PreviewSaveGate {
    private var waiter: CheckedContinuation<Void, Never>?
    let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    func save(_ bytes: Data) async -> String {
        await withCheckedContinuation {
            waiter = $0
            started.continuation.yield(())
        }
        return "media_\(bytes.first ?? 0)"
    }
    func release() {
        waiter?.resume()
        waiter = nil
    }
}

@Test @MainActor func previewTwentyImageFIFOAndVisibilityPreserveDisposition() async throws {
    let store = CameraPreviewStore(persist: { _ in "media_1" })
    try store.open()
    for n in 1...21 {
        let id = try await store.reserve()
        try await store.publish(Data([UInt8(n)]), id: id, width: 1, height: 1)
    }
    #expect(store.catalog.count == 20)
    #expect(store.catalog.first?.previewID == "preview_2" && store.catalog.last?.previewID == "preview_21")
    #expect(store.catalog.first?.status == "pending")
    #expect(try store.snapshot().images.map(\.id) == store.catalog.map(\.previewID))
    #expect(throws: CameraControlError.photoUnavailable) { try store.original("preview_1") }
    try await store.load(["preview_21", "preview_2"])
    #expect(try store.snapshot().images.map(\.id) == ["preview_2", "preview_21"])
    await store.clear()
    #expect(store.catalog.isEmpty)
    #expect(try store.snapshot().images.isEmpty)
    try store.open()
    #expect(try await store.reserve() == "preview_22")
    try await store.close()
}

private actor BatchPhotoAlbum {
    private var rejected = true
    private(set) var writes: [UInt8] = []

    func save(_ data: Data) throws -> String {
        let value = try #require(data.first)
        if value == 2, rejected { throw CameraControlError.unavailable }
        writes.append(value)
        return "media_\(value)"
    }

    func allowRemainingPhoto() { rejected = false }
}

@Test @MainActor func saveAllPhotosPreservesPartialSuccessAndOnlyRetriesPendingPhotos() async throws {
    let album = BatchPhotoAlbum()
    let store = CameraPreviewStore(persist: { try await album.save($0) })
    try store.open()
    for n in 1...3 {
        let id = try await store.reserve()
        try await store.publish(Data([UInt8(n)]), id: id, width: 1, height: 1)
    }
    let first = try await store.saveAll()
    #expect(first.saved.map(\.mediaID) == ["media_1", "media_3"])
    #expect(first.failures.map(\.previewID) == ["preview_2"])
    #expect(store.catalog.map(\.status) == ["saved", "pending", "saved"])
    await album.allowRemainingPhoto()
    let second = try await store.saveAll()
    #expect(second.saved.map(\.previewID) == ["preview_2"] && second.failures.isEmpty)
    #expect(try await store.saveAll().saved.isEmpty)
    #expect(await album.writes == [1, 3, 2])
    await store.clear()
    #expect(store.catalog.isEmpty)
    #expect(await album.writes == [1, 3, 2])
    try await store.close()
}
