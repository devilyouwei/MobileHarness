import Foundation
import ModelKit

/// One voice run shares its bounded PCM handles with the native playback consumer.
public struct SpeechReplySession: Sendable {
    fileprivate let id = UUID()
    fileprivate let synthesis: any SpeechSynthesisCapability
    let store: AudioCache

    init(
        synthesis: any SpeechSynthesisCapability, report: @escaping @Sendable (String, String, any Error) -> Void
    ) {
        self.init(synthesis: synthesis, store: AudioCache(report: report))
    }

    init(synthesis: any SpeechSynthesisCapability, store: AudioCache) {
        self.synthesis = synthesis
        self.store = store
    }
}

package enum SpeechQueueError: Error, Equatable { case notRunning, invalidTransition, queueFull }

/// Synthesis can advance while the previous handle occupies the playback channel.
package actor SpeechSynthesisQueue {
    package enum Phase: Sendable { case idle, producing, playing }
    private let source: String
    private let present: @Sendable (Phase) async -> Void

    package init(source: String, present: @escaping @Sendable (Phase) async -> Void) {
        self.source = source
        self.present = present
    }

    package func configure(_ session: SpeechReplySession) throws {
        guard !closed else { throw SpeechQueueError.notRunning }
        guard binding == nil, ending == nil else { throw SpeechQueueError.invalidTransition }
        binding = session
    }

    package struct Snapshot: Sendable {
        package let installed: Bool
        package let queued: Int
        package let processed: Int
    }
    private struct Job: Sendable {
        let id: String
        let text: String
        let input: InputScope
        let binding: SpeechReplySession
    }
    package struct InputScope: Hashable, Sendable {
        let session: String
        let input: String
        package init(session: String, input: String) {
            self.session = session
            self.input = input
        }
    }
    private var binding: SpeechReplySession?
    private var closed = false
    private var ending: Task<Void, Never>?
    private var admissions: [String: (scope: InputScope, task: Task<String, Error>)] = [:]
    private var cancellingInputs: [InputScope: Int] = [:]
    private var handles: [String: Job] = [:]
    private var queue: [Job] = []
    private var worker: Task<Void, Never>?
    private var active: String?
    private var activeScope: InputScope?
    private var processed = 0
    private var playing: String?
    private var nativePlayback: [String: InputScope] = [:]
    package func snapshot() async -> Snapshot {
        var pending = Set(queue.map(\.id)).union(admissions.keys)
        if let active { pending.remove(active) }
        return Snapshot(
            installed: binding != nil, queued: pending.count,
            processed: processed)
    }
    package func preparePlayback(execution: String, cachedID: String?, session: String, input: String) throws {
        let scope = InputScope(session: session, input: input)
        guard !closed, binding != nil, cancellingInputs[scope] == nil, nativePlayback[execution] == nil else {
            throw CancellationError()
        }
        if let cachedID {
            guard let job = handles[cachedID], job.binding.id == binding?.id, job.input == scope else {
                throw CancellationError()
            }
        }
        guard nativePlayback.count < 32 else { throw SpeechQueueError.queueFull }
        nativePlayback[execution] = scope
    }
    package func playbackChanged(audioID: String, active: Bool) async {
        guard !closed, binding != nil, nativePlayback[audioID] != nil else { return }
        if active {
            playing = audioID
        } else {
            if playing == audioID { playing = nil }
            nativePlayback[audioID] = nil
        }
        await refreshIsland()
    }
    package func isPlaying(sessionID: String) async -> Bool? {
        guard !closed, binding != nil else { return nil }
        guard let playing else { return false }
        return nativePlayback[playing]?.session == sessionID
    }
    private func refreshIsland() async {
        await present(closed || binding == nil ? .idle : playing != nil ? .playing : active != nil ? .producing : .idle)
    }
    package func prepare(text: String, input: InputScope) async throws -> String {
        try Task.checkCancellation()
        try Self.validate(text: text)
        guard !closed, let binding else { throw SpeechQueueError.notRunning }
        guard cancellingInputs[input] == nil else { throw CancellationError() }
        guard handles.count + admissions.keys.filter({ handles[$0] == nil }).count < 32 else {
            throw SpeechQueueError.queueFull
        }
        let job = Job(id: UUID().uuidString, text: text, input: input, binding: binding)
        let task = Task { try await admit(job) }
        admissions[job.id] = (input, task)
        defer { admissions[job.id] = nil }
        return try await withTaskCancellationHandler {
            let id = try await task.value
            do { try Task.checkCancellation() } catch {
                await job.binding.store.fail(id, error: error)
                throw error
            }
            return id
        } onCancel: {
            task.cancel()
        }
    }
    private static func validate(text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 2000 else {
            throw SpeechValidationError.invalidRequest
        }
    }
    private func owner(_ input: InputScope) -> AudioCache.Owner {
        .init(source: source, session: input.session, input: input.input)
    }
    private func admit(_ job: Job) async throws -> String {
        try Task.checkCancellation()
        try await job.binding.store.register(job.id, owner: owner(job.input)) { [weak self] in
            await self?.cancelJob(job.id)
        }
        handles[job.id] = job
        do {
            try await job.binding.store.validate(job.id, owner: owner(job.input))
            try Task.checkCancellation()
            guard binding?.id == job.binding.id, !closed, cancellingInputs[job.input] == nil else {
                throw CancellationError()
            }
            queue.append(job)
            drain()
            return job.id
        } catch {
            handles[job.id] = nil
            await job.binding.store.fail(job.id, error: error)
            throw error
        }
    }
    package func cancel(audioID: String, input: InputScope) async throws {
        guard let binding else { throw SpeechQueueError.notRunning }
        try await binding.store.cancel(audioID, owner: owner(input))
    }
    package func cancel(input: InputScope) async {
        let scope = input
        let pending = admissions.values.filter { $0.scope == scope }.map(\.task)
        guard
            !pending.isEmpty || activeScope == scope
                || handles.values.contains(where: { $0.input == scope })
        else {
            return
        }
        cancellingInputs[scope, default: 0] += 1
        let producer = activeScope == scope ? worker : nil
        producer?.cancel()
        for task in pending { task.cancel() }
        for task in pending { _ = await task.result }
        let owned = handles.values.filter { $0.input == scope }
        for job in owned { await job.binding.store.fail(job.id, error: CancellationError()) }
        await producer?.value
        if let count = cancellingInputs[scope], count > 1 {
            cancellingInputs[scope] = count - 1
        } else {
            cancellingInputs[scope] = nil
        }
        drain()
    }
    private func cancelJob(_ id: String) async {
        handles[id] = nil
        queue.removeAll { $0.id == id }
        if active == id {
            let pending = worker
            pending?.cancel()
            if SpeechFailureContext.audioID != id { await pending?.value }
        }
    }
    private func drain() {
        guard !closed, binding != nil, worker == nil, !queue.isEmpty else { return }
        guard cancellingInputs[queue[0].input] == nil else { return }
        let job = queue.removeFirst()
        active = job.id
        activeScope = job.input
        worker = Task { await produce(job) }
    }
    private func produce(_ job: Job) async {
        await refreshIsland()
        do {
            try Task.checkCancellation()
            let audio = try await job.binding.store.begin(job.id)
            let request = try SpeechSynthesisRequest(
                text: job.text, locale: "auto", context: .init(requestID: job.id, scopeID: job.input.session))
            try await SpeechFrameProducer.synthesize(request, using: job.binding.synthesis) { frame in
                try await audio.append(
                    .init(
                        data: frame.data,
                        format: .init(sampleRate: frame.format.sampleRate, channels: 1, encoding: .float32),
                        sequence: frame.sequence, timestamp: frame.timestamp))
            }
            try Task.checkCancellation()
            await job.binding.store.complete(job.id)
        } catch {
            await SpeechFailureContext.$audioID.withValue(job.id) {
                await job.binding.store.fail(job.id, error: error)
            }
        }
        active = nil
        activeScope = nil
        await refreshIsland()
        worker = nil
        processed += 1
        drain()
    }
    package func endSession() async {
        if let ending { return await ending.value }
        let previous = binding
        binding = nil
        nativePlayback.removeAll()
        let pending = admissions.values.map(\.task)
        for task in pending { task.cancel() }
        queue.removeAll()
        let producer = worker
        producer?.cancel()
        let task = Task {
            for task in pending { _ = await task.result }
            admissions.removeAll()
            await previous?.store.shutdown()
            await producer?.value
            handles.removeAll()
            playing = nil
            await refreshIsland()
        }
        ending = task
        await task.value
        ending = nil
    }
    package func stop() async {
        closed = true
        await endSession()
    }
}

public enum SpeechValidationError: Error, Equatable, Sendable { case invalidRequest }
public enum SpeechSynthesisError: Error, Equatable, Sendable { case invalidOutput }
private enum SpeechFailureContext { @TaskLocal static var audioID: String? }
