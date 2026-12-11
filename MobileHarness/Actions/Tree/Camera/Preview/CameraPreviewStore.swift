import Foundation
import FunctionContracts

/// App-owned in-memory preview State. Saving is the only operation that writes to persistent storage.
@MainActor public final class CameraPreviewStore {
    public struct Metadata: Codable, Sendable {
        public let previewID: String
        public let capturedAt: Date
        public let width: Int
        public let height: Int
        public let byteCount: Int
        public let mimeType: String
        public var status: String
        public var mediaID: String?
    }
    public enum Failure: Error { case capacityExceeded, invalidImage }
    private struct Entry {
        var metadata: Metadata
        let original: Data
    }
    private struct Facts: Encodable {
        let revision: UInt64
        let active: Bool
        let latestPreviewID: String?
        let loadedPreviewIDs: [String]
        let previews: [Metadata]
    }
    public nonisolated static let maximumImages = 20
    public var onChange: (@MainActor () -> Void)?
    public var catalog: [Metadata] { entries.map(\.metadata) }
    /// Native gallery generation only; this is not caller identity or read authorization.
    public var generationID: String? { isOpen ? String(generation) : nil }
    private let persist: @Sendable (Data) async throws -> String
    private var entries: [Entry] = []
    private var reservations: Set<String> = []
    private var images: [String: ContextImage] = [:]
    private var latest: String?
    private var nextNumber: Int64 = 1
    private var revision: UInt64 = 0
    private var generation: UInt64 = 0
    private var isOpen = false
    private var closed = false
    private var busy = false
    private var clearing: Task<Void, Never>?
    private var idle: CheckedContinuation<Void, Never>?

    public init(persist: @escaping @Sendable (Data) async throws -> String) {
        self.persist = persist
    }
    public func open() throws {
        guard !closed, clearing == nil else { throw CameraControlError.unavailable }
        guard !isOpen else { return }
        isOpen = true
        generation += 1
        changed()
    }
    public func validateOpen() throws {
        guard isOpen, !closed, clearing == nil else { throw CameraControlError.photoUnavailable }
    }
    private func changed() {
        revision += 1
        onChange?()
    }
    private func finishBusy() {
        busy = false
        idle?.resume()
        idle = nil
    }
    public func clear() async {
        if let clearing {
            await clearing.value
            return
        }
        generation += 1
        let task = Task { @MainActor in
            if busy { await withCheckedContinuation { idle = $0 } }
            entries.removeAll()
            reservations.removeAll()
            images.removeAll()
            latest = nil
            isOpen = false
            changed()
        }
        clearing = task
        await task.value
        clearing = nil
    }
    public func close() async throws {
        closed = true
        await clear()
    }
    public func reserve() async throws -> String {
        try Task.checkCancellation()
        try validateOpen()
        guard !busy else { throw CameraControlError.busy }
        guard nextNumber < Int64.max, reservations.count < Self.maximumImages else { throw Failure.capacityExceeded }
        let id = "preview_\(nextNumber)"
        nextNumber += 1
        reservations.insert(id)
        return id
    }
    public func cancelReservation(_ id: String) { reservations.remove(id) }
    public func publish(_ data: Data, id: String, width: Int, height: Int, mimeType: String = "image/jpeg") async throws
    {
        try validateOpen()
        guard !busy else { throw CameraControlError.busy }
        guard reservations.contains(id), !data.isEmpty, width > 0, height > 0, mimeType.hasPrefix("image/") else {
            throw Failure.invalidImage
        }
        while entries.count >= Self.maximumImages {
            let removed = entries.removeFirst().metadata.previewID
            images[removed] = nil
        }
        reservations.remove(id)
        entries.append(
            .init(
                metadata: .init(
                    previewID: id, capturedAt: .now, width: width, height: height,
                    byteCount: data.count, mimeType: mimeType, status: "pending", mediaID: nil), original: data))
        latest = id
        images[id] = .init(id: id, mimeType: mimeType, width: width, height: height, data: data)
        changed()
    }
    public func original(_ id: String) throws -> Data {
        guard let entry = entries.first(where: { $0.metadata.previewID == id }) else {
            throw CameraControlError.photoUnavailable
        }
        return entry.original
    }
    public func load(_ id: String) async throws { try loadImages([id], replacing: false) }
    public func load(_ ids: [String]) async throws { try loadImages(ids, replacing: true) }
    private func loadImages(_ ids: [String], replacing: Bool) throws {
        try Task.checkCancellation()
        try validateOpen()
        guard !ids.isEmpty, Set(ids).count == ids.count else {
            throw ActionArguments.ValidationError.invalidValue("previewIDs")
        }
        guard ids.allSatisfy({ id in entries.contains { $0.metadata.previewID == id } }) else {
            throw CameraControlError.photoUnavailable
        }
        guard !busy else { throw CameraControlError.busy }
        var loaded = replacing ? [:] : images
        for id in ids {
            guard let entry = entries.first(where: { $0.metadata.previewID == id }) else {
                throw CameraControlError.photoUnavailable
            }
            loaded[id] = .init(
                id: id, mimeType: entry.metadata.mimeType, width: entry.metadata.width, height: entry.metadata.height,
                data: entry.original)
        }
        images = loaded
        changed()
    }
    public func unload(_ id: String) throws {
        try validateOpen()
        guard entries.contains(where: { $0.metadata.previewID == id }) else {
            throw CameraControlError.photoUnavailable
        }
        generation += 1
        images[id] = nil
        changed()
    }
    public func snapshot() throws -> MultimodalContextSnapshot {
        let active = isOpen && !closed && clearing == nil
        let visible = active ? entries.compactMap { images[$0.metadata.previewID] } : []
        let facts = Facts(
            revision: revision, active: active, latestPreviewID: active ? latest : nil,
            loadedPreviewIDs: visible.map(\.id), previews: active ? catalog : [])
        return .init(facts: try JSONEncoder().encode(facts), revision: revision, images: visible)
    }
    public func save(_ id: String) async throws -> CameraPhotoCommandReceipt {
        try validateOpen()
        guard !busy else { throw CameraControlError.busy }
        busy = true
        defer { finishBusy() }
        return try await saveEntry(id)
    }
    public func saveAll() async throws -> CameraPhotoBatchReceipt {
        try validateOpen()
        guard !busy else { throw CameraControlError.busy }
        busy = true
        defer { finishBusy() }
        let ids = entries.filter { $0.metadata.status == "pending" }.map { $0.metadata.previewID }
        var saved: [CameraPhotoCommandReceipt] = []
        var failures: [CameraPhotoBatchReceipt.Failure] = []
        for id in ids {
            try Task.checkCancellation()
            try validateOpen()
            do { saved.append(try await saveEntry(id)) } catch is CancellationError { throw CancellationError() } catch
            { failures.append(.init(previewID: id, reason: String(error.localizedDescription.prefix(256)))) }
        }
        return .init(saved: saved, failures: failures)
    }
    private func saveEntry(_ id: String) async throws -> CameraPhotoCommandReceipt {
        guard let index = entries.firstIndex(where: { $0.metadata.previewID == id }) else {
            throw CameraControlError.photoUnavailable
        }
        try Task.checkCancellation()
        let existing = entries[index].metadata.mediaID
        let mediaID: String
        if let existing { mediaID = existing } else { mediaID = try await persist(entries[index].original) }
        entries[index].metadata.mediaID = mediaID
        entries[index].metadata.status = "saved"
        generation += 1
        if latest == id { latest = nil }
        images[id] = nil
        changed()
        return .init(previewID: id, mediaID: mediaID, state: .saved, alreadySaved: existing != nil)
    }
}
