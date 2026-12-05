import Compression
import CryptoKit
import Foundation
import ModelKit
import Synchronization

/// Two active packages, eight pending; explicit user retries. Complete snapshots preserve outcomes.
public actor ModelArtifactStore {
    private struct Transfer {
        let generation: String
        let source: ModelDownloadSource
        var task: Task<Void, Never>?
    }
    private let changes = ArtifactChanges()
    private let onFailure: @Sendable (String, any Error) -> Void
    public func observeChanges() throws -> ModelKit.StateSignalListener<UInt64> { try changes.observe() }
    private var fixtureDownload: (@Sendable (URL, URL, Int64) async throws -> URL)?
    private let downloader: (any ModelArtifactDownloader)?
    private final class ProgressMeter: Sendable { let value = Mutex<Double>(0) }
    private var hubProgress: [String: ProgressMeter] = [:]
    private let bundledIDs: Set<String>
    private var catalog: ModelArtifactCatalog
    private var catalogRestoration: Task<ModelArtifactCatalog, Error>?
    private let storage: any ModelArtifactStorage
    private var transfers: [String: Transfer] = [:]
    private var queue: [String] = []
    private var phases: [String: ModelArtifactPhase] = [:] { didSet { changes.changed() } }
    private var liveTransports: [String: ArtifactDownloadTransport] = [:]
    private var progress: [String: Int64] = [:] { didSet { changes.changed() } }
    private var failures: [String: String] = [:] { didSet { changes.changed() } }
    private var closing = false
    private var closeTask: Task<Void, any Error>?
    private var admitted = 0
    private var idle: CheckedContinuation<Void, Never>?
    private var restored = false
    private var restoring: Task<[ModelArtifactTransferRecord], Error>?
    private var mutation = false
    private var deleting: Set<String> = []
    public init(
        catalog: ModelArtifactCatalog, storage: any ModelArtifactStorage,
        downloader: (any ModelArtifactDownloader)? = nil,
        onFailure: @escaping @Sendable (String, any Error) -> Void = { _, _ in }
    ) {
        self.onFailure = onFailure
        self.downloader = downloader
        self.catalog = catalog
        self.bundledIDs = Set(catalog.packages.map(\.id))
        self.storage = storage
    }
    @_spi(ModelAssembly) public init(
        catalog: ModelArtifactCatalog, storage: any ModelArtifactStorage,
        download: @escaping @Sendable (URL, URL, Int64) async throws -> URL
    ) {
        self.catalog = catalog
        self.bundledIDs = Set(catalog.packages.map(\.id))
        self.storage = storage
        self.downloader = nil
        self.onFailure = { _, _ in }
        self.fixtureDownload = download
    }
    private func package(_ id: String) throws -> ModelArtifact {
        guard let value = catalog.packages.first(where: { $0.id == id }) else {
            throw ModelArtifactError.missingArtifact
        }
        return value
    }
    private func restore() async throws {
        guard !restored else { return }
        if catalogRestoration == nil {
            let defaults = catalog
            catalogRestoration = Task { try await storage.restoreCatalog(defaults: defaults) }
        }
        if let task = catalogRestoration {
            let value = try await task.value
            guard !restored else { return }
            catalog = value
        }
        if restoring == nil {
            restoring = Task {
                let records = try await storage.restoreTransfers()
                guard records.count <= 10 else { throw ModelArtifactError.storage }
                let ids = Set(catalog.packages.map(\.id))
                let retained = records.filter { ids.contains($0.id) }
                for record in records where !ids.contains(record.id) {
                    guard ModelArtifactCatalog.validComponent(record.id),
                        ModelArtifactCatalog.validComponent(record.generation)
                    else { throw ModelArtifactError.storage }
                    for identifier in [
                        "dev.mobileharness.artifacts." + record.id,
                        "dev.mobileharness.artifacts.hub." + record.generation,
                    ] {
                        let transport = ArtifactDownloadTransport(
                            identifier: identifier, allowsCellular: record.source.allowsCellular)
                        await transport.cancelAndJoin()
                    }
                    try await storage.discard(task: record.generation)
                    onFailure(record.id, ModelArtifactError.missingArtifact)
                }
                if retained.count != records.count { try await storage.saveTransfers(retained) }
                return retained
            }
        }
        guard let task = restoring else { throw ModelArtifactError.storage }
        let records = try await task.value
        guard !restored else { return }
        guard records.count <= 10, Set(records.map(\.id)).count == records.count else {
            throw ModelArtifactError.storage
        }
        for record in records {
            _ = try package(record.id)
            let source = try ModelDownloadSource(
                endpoint: record.source.endpoint, allowsCellular: record.source.allowsCellular)
            transfers[record.id] = Transfer(generation: record.generation, source: source)
            phases[record.id] = .queued
            queue.append(record.id)
        }
        restored = true
        restoring = nil
        startNext()
    }
    private func persist() async throws {
        let records = transfers.map {
            ModelArtifactTransferRecord(id: $0.key, generation: $0.value.generation, source: $0.value.source)
        }
        try await storage.saveTransfers(records)
    }
    public struct TransferStatistics: Sendable {
        public let restored: Bool
        public let queued: Int
        public let transfers: Int
        public let deleting: Int
        public let failures: Int
        public let closed: Bool
    }
    public func transferStatistics() -> TransferStatistics {
        TransferStatistics(
            restored: restored, queued: queue.count, transfers: transfers.count, deleting: deleting.count,
            failures: failures.count, closed: closing)
    }
    public func snapshots() async throws -> [ModelArtifactSnapshot] {
        try admit()
        defer { releaseAdmission() }
        try await restore()
        var result: [ModelArtifactSnapshot] = []
        for artifact in catalog.packages {
            do {
                let installed = try await storage.installed(artifact)
                let recorded = phases[artifact.id]
                let phase: ModelArtifactPhase =
                    installed && transfers[artifact.id] == nil && !deleting.contains(artifact.id)
                    ? .installed
                    : (recorded == .installed && !installed
                        ? .failed : (recorded ?? (installed ? .installed : .notInstalled)))
                result.append(
                    ModelArtifactSnapshot(
                        artifact: artifact,
                        phase: phase,
                        completedBytes: (hubProgress[artifact.id].map {
                            Int64($0.value.withLock { $0 } * Double(artifact.downloadBytes))
                        } ?? progress[artifact.id] ?? 0) + (liveTransports[artifact.id]?.receivedBytes ?? 0),
                        installedBytes: installed ? try await storage.installedBytes(artifact) : nil,
                        failure: phase == .installed
                            ? (["transferIndex", "removal"].contains(failures[artifact.id] ?? "")
                                ? failures[artifact.id] : nil)
                            : failures[artifact.id] ?? (recorded == .installed && !installed ? "integrity" : nil)))
            } catch {
                // A malformed/older installation receipt must leave explicit deletion available.
                result.append(
                    ModelArtifactSnapshot(
                        artifact: artifact, phase: .failed, completedBytes: 0, installedBytes: nil,
                        failure: error is ModelArtifactError ? String(describing: error) : "integrity"))
            }
        }
        return result
    }
    /// Adds or revises a declaration; existing installed/active packages must be removed first.
    public func upsert(_ artifact: ModelArtifact) async throws {
        try admit()
        defer { releaseAdmission() }
        try await restore()
        guard !bundledIDs.contains(artifact.id) else { throw ModelArtifactError.incompatible }
        guard !mutation, transfers[artifact.id] == nil, !deleting.contains(artifact.id) else {
            throw ModelArtifactError.busy
        }
        mutation = true
        defer { mutation = false }
        if let previous = catalog.packages.first(where: { $0.id == artifact.id }),
            try await storage.installed(previous)
        {
            throw ModelArtifactError.busy
        }
        var packages = catalog.packages.filter { $0.id != artifact.id }
        packages.append(artifact)
        let next = try ModelArtifactCatalog.decode(
            JSONEncoder().encode(
                ModelArtifactCatalog(schemaVersion: 2, packages: packages)))
        try await storage.saveCatalog(next)
        catalog = next
        phases[artifact.id] = .notInstalled
        failures[artifact.id] = nil
    }
    public func download(_ id: String, source: ModelDownloadSource) async throws {
        try admit()
        defer { releaseAdmission() }
        try await restore()
        guard !mutation else { throw ModelArtifactError.busy }
        mutation = true
        defer { mutation = false }
        let artifact = try package(id)
        guard !deleting.contains(id) else { throw ModelArtifactError.busy }
        if let existing = transfers[id], existing.task != nil || phases[id] == .queued { return }
        let operatingSystem = ProcessInfo.processInfo.operatingSystemVersion
        guard operatingSystem.majorVersion >= artifact.minimumOS else { throw ModelArtifactError.incompatible }
        #if targetEnvironment(simulator)
            guard !artifact.requiresPhysicalDevice else { throw ModelArtifactError.incompatible }
        #endif
        guard queue.count < 8 else { throw ModelArtifactError.busy }
        transfers[id] = Transfer(
            generation: transfers[id]?.generation ?? UUID().uuidString, source: source)
        phases[id] = .queued
        failures[id] = nil
        progress[id] = 0
        queue.append(id)
        do { try await persist() } catch {
            queue.removeAll { $0 == id }
            transfers[id] = nil
            phases[id] = .failed
            throw error
        }
        startNext()
    }
    private func startNext() {
        guard !closing else { return }
        while transfers.values.filter({ $0.task != nil }).count < 2, !queue.isEmpty {
            let id = queue.removeFirst()
            guard let transfer = transfers[id] else { continue }
            transfers[id]?.task = Task { await self.run(id, generation: transfer.generation, source: transfer.source) }
        }
    }
    private func run(_ id: String, generation: String, source: ModelDownloadSource) async {
        do {
            let artifact = try package(id)
            if try await storage.installed(artifact) {
                phases[id] = .installed
                failures[id] = nil
                transfers[id] = nil
                await persistCompletion(id)
                startNext()
                return
            }
            let stage = try await storage.stage(artifact, task: generation)
            phases[id] = .downloading
            if artifact.source.kind == .huggingface {
                guard let downloader else { throw ModelArtifactError.invalidCatalog }
                let meter = ProgressMeter()
                hubProgress[id] = meter
                defer { hubProgress[id] = nil }
                let changes = changes
                try await downloader.download(artifact, source: source, into: stage) { fraction in
                    meter.value.withLock { $0 = max(0, min(1, fraction)) }
                    changes.changed()
                }
                progress[id] = artifact.downloadBytes
            } else {
                guard let url = artifact.source.url else { throw ModelArtifactError.invalidCatalog }
                let transport = ArtifactDownloadTransport(
                    identifier: "dev.mobileharness.artifacts." + id, allowsCellular: source.allowsCellular,
                    onProgress: { [changes] in changes.changed() })
                liveTransports[id] = transport
                defer {
                    transport.finishTransfers()
                    liveTransports[id] = nil
                }
                let temporary = try await fetch(
                    url, bytes: artifact.source.kind == .urlFile ? artifact.estimatedBytes : 64 * 1024 * 1024,
                    hash: artifact.source.sha256,
                    transport: transport, stage: stage)
                phases[id] = .verifying
                if artifact.source.kind == .urlFile {
                    let target = stage.appendingPathComponent(artifact.requiredFiles[0])
                    try FileManager.default.createDirectory(
                        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if FileManager.default.fileExists(atPath: target.path) {
                        try FileManager.default.removeItem(at: target)
                    }
                    try FileManager.default.moveItem(at: temporary, to: target)
                } else {
                    try extractZIP(temporary, artifact: artifact, into: stage)
                    try FileManager.default.removeItem(at: temporary)
                }
                progress[id] = artifact.downloadBytes
            }
            try validateInstallation(artifact, at: stage)
            try Task.checkCancellation()
            guard transfers[id]?.generation == generation, !deleting.contains(id) else { throw CancellationError() }
            phases[id] = .verifying
            try await storage.publish(artifact, task: generation)
            phases[id] = .installed
            failures[id] = nil
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError
            phases[id] = cancelled ? .notInstalled : .failed
            let network = error as NSError
            failures[id] =
                cancelled
                ? nil : (network.domain == NSURLErrorDomain ? "network:\(network.code)" : String(describing: error))
            if cancelled {
                do { try await storage.discard(task: generation) } catch { failures[id] = "cleanup: \(error)" }
            }
        }
        if transfers[id]?.generation == generation {
            if phases[id] == .failed {
                transfers[id]?.task = nil
            } else {
                transfers[id] = nil
            }
        }
        await persistCompletion(id)
        startNext()
    }
    private func persistCompletion(_ id: String) async {
        do { try await persist() } catch {
            // Files have already committed. Bookkeeping failure must not undo installation state.
            if phases[id] == .installed {
                failures[id] = "transferIndex"
            } else if failures[id] == nil {
                failures[id] = "transferIndex"
            }
        }
    }
    private func fetch(_ url: URL, bytes: Int64, hash: String?, transport: ArtifactDownloadTransport, stage: URL)
        async throws -> URL
    {
        let incoming = stage.appendingPathComponent(
            ".incoming-"
                + (hash ?? SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined())
        )
        let file: URL
        if let fixtureDownload {
            file = try await fixtureDownload(url, incoming, bytes)
        } else {
            file = try await transport.download(url, to: incoming, maximumBytes: bytes)
        }
        do {
            try verify(file, maximumBytes: bytes, hash: hash)
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
    private func verify(_ url: URL, maximumBytes: Int64, hash: String?) throws {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        guard let size, size.int64Value <= maximumBytes else { throw ModelArtifactError.integrity }
        guard let hash else { return }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            digest.update(data: data)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == hash else {
            throw ModelArtifactError.integrity
        }
    }
    private func validateInstallation(_ artifact: ModelArtifact, at directory: URL) throws {
        let manager = FileManager.default
        guard
            let enumerator = manager.enumerator(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        else {
            throw ModelArtifactError.integrity
        }
        var count = 0
        var total: Int64 = 0
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            count += 1
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard count <= 16384, values.isSymbolicLink != true else { throw ModelArtifactError.integrity }
            if values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
            guard total <= 32 * 1024 * 1024 * 1024 else { throw ModelArtifactError.integrity }
        }
        for path in artifact.requiredFiles {
            let url = directory.appendingPathComponent(path)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ModelArtifactError.integrity
            }
        }
    }

    public func cancel(_ id: String) async throws {
        try admit()
        defer { releaseAdmission() }
        try await cancelOwned(id)
    }
    private func cancelOwned(_ id: String) async throws {
        try await restore()
        _ = try package(id)
        guard transfers[id] != nil else { return }
        queue.removeAll { $0 == id }
        let generation = transfers[id]?.generation
        if let task = transfers[id]?.task {
            task.cancel()
            await task.value
        }
        if let generation { try await storage.discard(task: generation) }
        transfers[id] = nil
        phases[id] = .notInstalled
        failures[id] = nil
        progress[id] = 0
        try await persist()
    }

    /// Joined teardown before releasing the artifact filesystem owner.
    public func close() async throws {
        if let closeTask { return try await closeTask.value }
        closing = true
        changes.finish()
        queue.removeAll()
        let task = Task { [self] in try await finishClose() }
        closeTask = task
        try await task.value
    }
    private func finishClose() async throws {
        if admitted > 0 { await withCheckedContinuation { idle = $0 } }
        var failures: [any Error] = []
        for id in Array(transfers.keys) {
            do { try await cancelOwned(id) } catch { failures.append(error) }
        }
        if let primary = failures.first {
            throw ModelFailure(
                component: "artifacts", operation: "close", underlying: primary,
                cleanupErrors: Array(failures.dropFirst()), code: .cleanupFailed)
        }
    }
    private func admit() throws {
        guard !closing, admitted < 64 else { throw ModelArtifactError.busy }
        admitted += 1
    }
    private func releaseAdmission() {
        admitted -= 1
        if admitted == 0 {
            let waiter = idle
            idle = nil
            waiter?.resume()
        }
    }
    public func cancelAll() async {
        queue.removeAll()
        let ids = Array(transfers.keys)
        for id in ids { try? await cancelOwned(id) }
    }
    public func remove(_ id: String) async throws {
        try admit()
        defer { releaseAdmission() }
        try await restore()
        let artifact = try package(id)
        guard !mutation else { throw ModelArtifactError.busy }
        guard deleting.insert(id).inserted else { throw ModelArtifactError.busy }
        defer { deleting.remove(id) }
        try await cancelOwned(id)
        phases[id] = .deleting
        do {
            try await storage.remove(artifact)
            if !bundledIDs.contains(id) {
                guard !mutation else { throw ModelArtifactError.busy }
                mutation = true
                defer { mutation = false }
                let next = ModelArtifactCatalog(schemaVersion: 2, packages: catalog.packages.filter { $0.id != id })
                try await storage.saveCatalog(next)
                catalog = next
            }
            phases[id] = .notInstalled
            failures[id] = nil
            progress[id] = 0
        } catch {
            phases[id] = .failed
            failures[id] = "removal"
            throw error
        }
    }

    /// Small declared archives only. Central directory member list is authoritative, not filenames from remote headers.
    private func extractZIP(_ url: URL, artifact: ModelArtifact, into directory: URL) throws {
        let data = try Data(contentsOf: url)
        func number(_ offset: Int, _ length: Int) throws -> Int {
            guard offset >= 0, offset + length <= data.count else { throw ModelArtifactError.integrity }
            return (0..<length).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * 8) }
        }
        guard data.count >= 22 else { throw ModelArtifactError.integrity }
        var end: Int?
        for offset in stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1) {
            if try number(offset, 4) == 0x0605_4b50 {
                end = offset
                break
            }
        }
        guard let end, try number(end + 4, 2) == 0, try number(end + 6, 2) == 0 else {
            throw ModelArtifactError.unsupportedArchive
        }
        let count = try number(end + 10, 2)
        guard count <= 4096 else { throw ModelArtifactError.integrity }
        var cursor = try number(end + 16, 4)
        var seen: Set<String> = []
        var totalExpanded = 0
        for _ in 0..<count {
            guard try number(cursor, 4) == 0x0201_4b50 else { throw ModelArtifactError.integrity }
            let flags = try number(cursor + 8, 2)
            let method = try number(cursor + 10, 2)
            let compressed = try number(cursor + 20, 4)
            let expanded = try number(cursor + 24, 4)
            let nameLength = try number(cursor + 28, 2)
            let extraLength = try number(cursor + 30, 2)
            let commentLength = try number(cursor + 32, 2)
            let mode = try number(cursor + 38, 4) >> 16
            let local = try number(cursor + 42, 4)
            guard cursor + 46 + nameLength <= data.count,
                let name = String(data: data.subdata(in: cursor + 46..<cursor + 46 + nameLength), encoding: .utf8),
                flags & 1 == 0, mode & 0xf000 != 0xa000
            else { throw ModelArtifactError.integrity }
            cursor += 46 + nameLength + extraLength + commentLength
            if name.hasSuffix("/") {
                guard ModelArtifactCatalog.validPath(String(name.dropLast())) else {
                    throw ModelArtifactError.integrity
                }
                continue
            }
            totalExpanded += expanded
            guard ModelArtifactCatalog.validPath(name), seen.insert(name).inserted,
                expanded <= 64 * 1024 * 1024, totalExpanded <= 256 * 1024 * 1024,
                try number(local, 4) == 0x0403_4b50
            else { throw ModelArtifactError.integrity }
            let start = try local + 30 + number(local + 26, 2) + number(local + 28, 2)
            guard start >= 0, compressed >= 0, start + compressed <= data.count else {
                throw ModelArtifactError.integrity
            }
            let payload = data.subdata(in: start..<start + compressed)
            var result: Data
            if method == 0 {
                result = payload
            } else if method == 8 {
                if expanded == 0 {
                    result = Data()
                } else {
                    result = Data(count: expanded)
                    let written = result.withUnsafeMutableBytes { output in
                        payload.withUnsafeBytes { input -> Int in
                            guard let out = output.bindMemory(to: UInt8.self).baseAddress,
                                let source = input.bindMemory(to: UInt8.self).baseAddress
                            else { return 0 }
                            return compression_decode_buffer(out, expanded, source, compressed, nil, COMPRESSION_ZLIB)
                        }
                    }
                    guard written == expanded else { throw ModelArtifactError.integrity }
                }
            } else {
                throw ModelArtifactError.unsupportedArchive
            }
            let destination = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try result.write(to: destination)
            guard result.count == expanded else { throw ModelArtifactError.integrity }
        }
        guard Set(artifact.requiredFiles).isSubset(of: seen) else { throw ModelArtifactError.integrity }
    }
}

/// Native progress callbacks coalesce without creating a Task per packet.
private final class ArtifactChanges: Sendable {
    private struct State {
        var revision: UInt64 = 0
        var closed = false
        var observers: [UUID: AsyncStream<UInt64>.Continuation] = [:]
    }
    private let state = Mutex(State())
    func observe() throws -> ModelKit.StateSignalListener<UInt64> {
        let id = UUID()
        let pair = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.observers[id] = nil } }
        let initial = try state.withLock { value in
            guard !value.closed else { throw ModelArtifactError.storage }
            guard value.observers.count < 16 else { throw ModelArtifactError.busy }
            value.observers[id] = pair.continuation
            return value.revision
        }
        pair.continuation.yield(initial)
        return ModelKit.StateSignalListener(
            producer: "model.artifacts.revision", generation: id, stream: pair.stream,
            detach: { [weak self] in
                self?.state.withLock { $0.observers[id] = nil }
                pair.continuation.finish()
            })
    }
    func changed() {
        let next = state.withLock { value -> (UInt64, [AsyncStream<UInt64>.Continuation]) in
            guard !value.closed else { return (value.revision, []) }
            value.revision &+= 1
            return (value.revision, Array(value.observers.values))
        }
        for observer in next.1 { observer.yield(next.0) }
    }
    func finish() {
        let observers = state.withLock { value in
            value.closed = true
            let result = Array(value.observers.values)
            value.observers.removeAll()
            return result
        }
        for observer in observers { observer.finish() }
    }
    deinit { finish() }
}
