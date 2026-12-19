import Foundation
import FunctionContracts
import ModelKit

/// One voice run shares its bounded PCM handles with the native playback consumer.
public struct SpeechReplySession: Sendable {
    fileprivate let id = UUID()
    fileprivate let synthesis: any SpeechSynthesisCapability
    let store: AudioCache
    let events: SpeechEventNodes
    package var eventNodes: SpeechEventNodes { events }

    init(
        synthesis: any SpeechSynthesisCapability, report: @escaping @Sendable (String, String, any Error) -> Void,
        events: SpeechEventNodes = .init()
    ) {
        self.init(synthesis: synthesis, store: AudioCache(report: report), events: events)
    }

    init(synthesis: any SpeechSynthesisCapability, store: AudioCache, events: SpeechEventNodes = .init()) {
        self.events = events
        self.synthesis = synthesis
        self.store = store
    }
}

package enum SpeechQueueError: Error, Equatable { case notRunning, invalidTransition, queueFull }

/// Synthesis can advance while the previous handle occupies the playback channel.
package actor SpeechSynthesisQueue {
    package enum Phase: Sendable { case idle, producing, playing }
    nonisolated let source: String
    private let present: @Sendable (Phase) async -> Void

    package init(source: String, present: @escaping @Sendable (Phase) async -> Void) {
        self.source = source
        self.present = present
    }

    package func configure(_ session: SpeechReplySession) throws {
        guard !closed else { throw SpeechQueueError.notRunning }
        guard binding == nil, ending == nil else { throw SpeechQueueError.invalidTransition }
        binding = session
        session.events.runtime.bindings.withLock { $0.output = self }
    }

    struct Grant: Sendable {
        let queue: SpeechSynthesisQueue
        let generation: UUID
        let scope: InputScope
    }

    func client(_ scope: InputScope) throws -> NodeClient<Speech.Synthesis> {
        guard !closed, let binding else { throw SpeechQueueError.notRunning }
        return binding.events.client(
            Speech.Synthesis.self,
            context: .init(source: source, inputID: scope.input),
            grant: Grant(queue: self, generation: binding.id, scope: scope))
    }

    package struct Snapshot: Sendable {
        package let installed: Bool
        package let queued: Int
        package let processed: Int
    }
    private struct Job: Sendable {
        let id: String
        let text: String
        let locale: String
        let input: InputScope
        let binding: SpeechReplySession
        var identity: SynthesisIdentity { .init(audioID: id, inputID: input.input) }
        var events: SpeechSynthesisNode { binding.events.synthesis }
    }
    /// Held by admissions, jobs and native playback. Equal caller input IDs need not share a grant.
    package final class InputScope: Hashable, Sendable {
        let input: String
        package init(input: String) { self.input = input }
        package static func == (lhs: InputScope, rhs: InputScope) -> Bool { lhs === rhs }
        package func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    }
    private var binding: SpeechReplySession?
    private var closed = false
    private var ending: Task<Void, Never>?
    private var admissions: [String: (scope: InputScope, task: Task<String, Error>)] = [:]
    private var cancellingInputs: [InputScope: Int] = [:]
    private var handles: [String: Job] = [:]
    private var queue: [Job] = []
    private var produced = Set<String>()
    private var demanded = Set<String>()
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
    package func preparePlayback(execution: String, cachedID: String?, input: String) throws {
        guard !closed, let binding, nativePlayback[execution] == nil else { throw CancellationError() }
        let scope: InputScope
        if let cachedID {
            guard let job = handles[cachedID], job.binding.id == binding.id, job.input.input == input,
                cancellingInputs[job.input] == nil
            else { throw CancellationError() }
            scope = job.input
        } else {
            scope = InputScope(input: input)
        }
        guard nativePlayback.count < SpeechBufferLimits.streams else { throw SpeechQueueError.queueFull }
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
    package func playback() -> (installed: Bool, scope: InputScope?) {
        (!closed && binding != nil, playing.flatMap { nativePlayback[$0] })
    }
    private func refreshIsland() async {
        await present(closed || binding == nil ? .idle : playing != nil ? .playing : active != nil ? .producing : .idle)
    }
    func status() async -> SynthesisStatus {
        let bytes = await binding?.store.bufferedBytes() ?? 0
        return .init(installed: binding != nil, active: active != nil, queuedCount: queue.count, bufferedBytes: bytes)
    }

    func jobState(_ id: String, input: InputScope, generation: UUID? = nil) throws -> String {
        if let generation, generation != binding?.id { throw ActionHostError.scopeClosed }
        guard let job = handles[id], job.input == input, binding?.id == job.binding.id else {
            throw AudioCacheError.forbidden
        }
        if active == id { return "synthesizing" }
        return queue.contains(where: { $0.id == id }) ? "queued" : "completed"
    }

    package func prepare(text: String, input: InputScope, locale: String = "auto", generation: UUID? = nil) async throws
        -> String
    {
        if let generation, generation != binding?.id { throw ActionHostError.scopeClosed }
        try Task.checkCancellation()
        try Self.validate(text: text)
        guard !locale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, locale.utf8.count <= 64 else {
            throw SpeechValidationError.invalidRequest
        }
        guard !closed, let binding else { throw SpeechQueueError.notRunning }
        guard cancellingInputs[input] == nil else { throw CancellationError() }
        guard handles.count + admissions.keys.filter({ handles[$0] == nil }).count < SpeechBufferLimits.jobs else {
            throw SpeechQueueError.queueFull
        }
        let job = Job(id: UUID().uuidString, text: text, locale: locale, input: input, binding: binding)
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
        .init(source: source, input: input.input)
    }
    private func admit(_ job: Job) async throws -> String {
        try Task.checkCancellation()
        let id = job.id
        try await job.binding.store.register(
            id, owner: owner(job.input),
            demand: { [weak self] in await self?.requestPlayback(id) },
            cancel: { [weak self] in await self?.cancelJob(id) })
        handles[job.id] = job
        do {
            try await job.binding.store.validate(job.id, owner: owner(job.input))
            try Task.checkCancellation()
            guard binding?.id == job.binding.id, !closed, cancellingInputs[job.input] == nil else {
                throw CancellationError()
            }
            queue.append(job)
            job.events.admit(job.identity)
            drain()
            return job.id
        } catch {
            handles[job.id] = nil
            await job.binding.store.fail(job.id, error: error)
            throw error
        }
    }
    package func cancel(audioID: String, input: InputScope, generation: UUID? = nil) async throws {
        if let generation, generation != binding?.id { throw ActionHostError.scopeClosed }
        guard let binding else { throw SpeechQueueError.notRunning }
        if let job = handles[audioID], job.input !== input { throw AudioCacheError.forbidden }
        try await binding.store.cancel(audioID, owner: owner(input))
    }
    func cancel(input: InputScope, generation: UUID?) async throws {
        if let generation, generation != binding?.id { throw ActionHostError.scopeClosed }
        await cancel(input: input)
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
    private func requestPlayback(_ id: String) {
        guard handles[id] != nil, !produced.contains(id) else { return }
        demanded.insert(id)
        drain()
    }

    private func cancelJob(_ id: String) async {
        handles[id] = nil
        produced.remove(id)
        demanded.remove(id)
        defer { drain() }
        if let index = queue.firstIndex(where: { $0.id == id }) {
            let pending = queue.remove(at: index)
            pending.events.cancel(pending.identity)
        }
        if active == id {
            let pending = worker
            pending?.cancel()
            if SpeechFailureContext.audioID != id { await pending?.value }
        }
    }
    private func drain() {
        guard !closed, binding != nil, worker == nil, !queue.isEmpty else { return }
        // A checked-out handle may be behind unused handles belonging to another input.
        let index: Int
        if produced.count < SpeechBufferLimits.lookahead {
            index = 0
        } else {
            guard let requested = queue.firstIndex(where: { demanded.contains($0.id) }) else { return }
            index = requested
        }
        guard cancellingInputs[queue[index].input] == nil else { return }
        let job = queue.remove(at: index)
        demanded.remove(job.id)
        produced.insert(job.id)
        active = job.id
        activeScope = job.input
        worker = Task { await produce(job) }
    }
    private func produce(_ job: Job) async {
        job.events.start(job.identity)
        await refreshIsland()
        do {
            try Task.checkCancellation()
            let audio = try await job.binding.store.begin(job.id)
            let request = try SpeechSynthesisRequest(
                text: job.text, locale: job.locale,
                context: .init(requestID: job.id, scopeID: job.binding.id.uuidString))
            try await SpeechFrameProducer.synthesize(request, using: job.binding.synthesis) { frame in
                let first = try await audio.append(
                    .init(
                        data: frame.data,
                        format: .init(sampleRate: frame.format.sampleRate, channels: 1, encoding: .float32),
                        sequence: frame.sequence, timestamp: frame.timestamp))
                if first { job.events.firstFrame(job.identity) }
                job.events.append(job.identity, sequence: frame.sequence)
            }
            try Task.checkCancellation()
            await job.binding.store.complete(job.id)
            job.events.complete(job.identity)
        } catch {
            if error is CancellationError || Task.isCancelled {
                job.events.cancel(job.identity)
            } else {
                job.events.fail(job.identity, error: error)
            }
            await SpeechFailureContext.$audioID.withValue(job.id) {
                await job.binding.store.fail(job.id, error: error)
            }
        }
        job.events.idle()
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
        previous?.events.runtime.bindings.withLock { if $0.output === self { $0.output = nil } }
        binding = nil
        nativePlayback.removeAll()
        let pending = admissions.values.map(\.task)
        for task in pending { task.cancel() }
        for job in queue { job.events.cancel(job.identity) }
        queue.removeAll()
        let producer = worker
        producer?.cancel()
        let task = Task {
            for task in pending { _ = await task.result }
            admissions.removeAll()
            await previous?.store.shutdown()
            await producer?.value
            handles.removeAll()
            demanded.removeAll()
            produced.removeAll()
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

public enum SpeechValidationError: Error, Equatable, Sendable { case invalidRequest, unsupportedOptions }
public enum SpeechSynthesisError: Error, Equatable, Sendable { case invalidOutput }
private enum SpeechFailureContext { @TaskLocal static var audioID: String? }
