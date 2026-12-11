import Foundation
import FunctionContracts
import StorageCache
import StorageCore
import StorageFiles
import Synchronization

/// Session-owned playback of an already decoded handle, including checkout, drain and cleanup.
public protocol SpeechPlaybackCapability: Sendable {
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws
    func setVolume(_ volume: Double) async
}

/// Typed audio checkout, playback and cleanup only. Synthesis belongs to Assistant.
public actor SpeechPlayback {
    private let store: AudioCache
    public init(store: AudioCache) { self.store = store }
    public func play(
        fileID: UUID, files: any FileStore, invocation: any FunctionInput,
        using play: @escaping @Sendable (AudioStream, any FunctionInput) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let file = try await PersistentAudioFile.read(fileID, from: files)
        let stream = AudioStream(id: invocation.executionID, maximumBytes: file.samples.count)
        let format = try StorageCache.AudioFormat(
            sampleRate: file.sampleRate, channels: 1, encoding: .float32)
        for offset in stride(from: 0, to: file.samples.count, by: 65536) {
            try Task.checkCancellation()
            let bytes = file.samples.subdata(in: offset..<min(offset + 65536, file.samples.count))
            try await stream.append(
                .init(
                    data: bytes, format: format, sequence: UInt64(offset / 65536),
                    timestamp: Double(offset / 4) / Double(file.sampleRate)))
        }
        await stream.finish()
        try await play(stream, invocation)
        try Task.checkCancellation()
    }
    public func play(
        audioID id: String, invocation: any FunctionInput,
        using playback: @escaping @Sendable (AudioStream, any FunctionInput) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let owner = AudioCache.Owner(
            source: invocation.context.source, session: invocation.context.sessionID,
            input: invocation.context.inputID)
        let audio = try await store.checkout(id, owner: owner)
        let cancellation = Mutex<Task<Void, Never>?>(nil)
        do {
            try await withTaskCancellationHandler {
                try await playback(audio, invocation)
                try Task.checkCancellation()
            } onCancel: {
                cancellation.withLock { task in
                    task = Task {
                        do { try await self.store.cancel(id, owner: owner) } catch {
                            await self.store.fail(id, error: error)
                        }
                    }
                }
            }
            try await store.release(id, owner: owner)
        } catch {
            let cleanup = cancellation.withLock { $0 }
            await cleanup?.value
            await store.fail(id, error: error)
            throw error
        }
    }
}
