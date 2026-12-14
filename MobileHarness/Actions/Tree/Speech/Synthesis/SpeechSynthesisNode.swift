import Foundation
import FunctionContracts

public struct SynthesisIdentity: Sendable, Equatable {
    public let audioID: String
    public let sessionID: String
    public let inputID: String
}

public struct SynthesisProgress: Sendable {
    public let identity: SynthesisIdentity
    public let frameSequence: UInt64
}

public struct SynthesisFailure: Sendable {
    public let identity: SynthesisIdentity
    public let message: String
}

@State(fields: .reflected)
public struct SynthesisStatus: ActionStateReflecting {
    public internal(set) var installed: Bool = false
    public internal(set) var active: Bool = false
    public internal(set) var queuedCount: Int = 0
    public internal(set) var bufferedBytes: Int = 0
}

@Node(path: "Speech.Synthesis", doc: "Speech.Synthesis")
public final class SpeechSynthesisNode: Sendable {
    private let runtime: SpeechRuntime
    init(runtime: SpeechRuntime = .init()) { self.runtime = runtime }
    @Event("queued") private var queued: Event<SynthesisIdentity>
    @Event("audioReady") private var audioReady: Event<SynthesisIdentity>
    @Event("started") private var started: Event<SynthesisIdentity>
    @Event("progress", delivery: .latest) private var progress: Event<SynthesisProgress>
    @Event("completed") private var completed: Event<SynthesisIdentity>
    @Event("failed") private var failed: Event<SynthesisFailure>
    @Event("cancelled") private var cancelled: Event<SynthesisIdentity>

    @State(name: "status", type: SynthesisStatus.stateSchema)
    public func status() async throws -> SynthesisStatus {
        let queue = runtime.bindings.withLock { $0.output }
        return await queue?.status() ?? .init()
    }

    private func authorized(_ input: any FunctionInput) throws -> (
        SpeechSynthesisQueue, SpeechSynthesisQueue.InputScope
    ) {
        try runtime.bindings.withLock {
            guard let output = $0.output, input.context.source == output.source,
                (input.attachment as? SpeechSynthesisQueue.Grant).map({ $0.queue === output })
                    ?? (input.context.sessionID == $0.session)
            else { throw ActionHostError.unauthorized }
            return (output, .init(session: input.context.sessionID, input: input.context.inputID))
        }
    }

    @Action(name: "synthesize", native: true, timeout: .seconds(10))
    func synthesize(_ input: any FunctionInput, text: String, locale: String?, voice: String?, rate: Double?)
        async throws -> String
    {
        let (queue, scope) = try authorized(input)
        guard voice == nil, rate == nil else { throw SpeechValidationError.unsupportedOptions }
        return try await queue.prepare(
            text: text, input: scope, locale: locale ?? "auto",
            generation: (input.attachment as? SpeechSynthesisQueue.Grant)?.generation)
    }
    @Action(name: "cancel", native: true, timeout: .seconds(30))
    func cancelJob(_ input: any FunctionInput, audioID: String) async throws {
        let (queue, scope) = try authorized(input)
        try await queue.cancel(
            audioID: audioID, input: scope, generation: (input.attachment as? SpeechSynthesisQueue.Grant)?.generation)
    }
    @Action(name: "cancelAll", native: true, timeout: .seconds(30))
    func cancelAll(_ input: any FunctionInput) async throws {
        let (queue, scope) = try authorized(input)
        try await queue.cancel(input: scope, generation: (input.attachment as? SpeechSynthesisQueue.Grant)?.generation)
    }
    @Action(name: "getJob", native: true, timeout: .seconds(3))
    func getJob(_ input: any FunctionInput, audioID: String) async throws -> String {
        let (queue, scope) = try authorized(input)
        return try await queue.jobState(
            audioID, input: scope, generation: (input.attachment as? SpeechSynthesisQueue.Grant)?.generation)
    }
    func admit(_ identity: SynthesisIdentity) { queued.emit(identity) }
    func firstFrame(_ identity: SynthesisIdentity) { audioReady.emit(identity) }
    func start(_ identity: SynthesisIdentity) {
        runtime.update { $0.synthesizing = true }
        started.emit(identity)
    }
    func idle() { runtime.update { $0.synthesizing = false } }
    func append(_ identity: SynthesisIdentity, sequence: UInt64) {
        progress.emit(.init(identity: identity, frameSequence: sequence))
    }
    func complete(_ identity: SynthesisIdentity) { completed.emit(identity) }
    func cancel(_ identity: SynthesisIdentity) { cancelled.emit(identity) }
    func fail(_ identity: SynthesisIdentity, error: any Error) {
        failed.emit(.init(identity: identity, message: String(String(describing: error).prefix(512))))
    }
}

/// A role may schedule scoped speech without owning the FIFO, model or PCM store.
package struct SpeechOutputActions: Sendable {
    package typealias Scope = SpeechSynthesisQueue.InputScope
    let queue: SpeechSynthesisQueue
    package init(source: String, present: @escaping @Sendable (SpeechSynthesisQueue.Phase) async -> Void) {
        queue = SpeechSynthesisQueue(source: source, present: present)
    }
    package func bind(_ session: SpeechReplySession) async throws { try await queue.configure(session) }
    package func snapshot() async -> SpeechSynthesisQueue.Snapshot { await queue.snapshot() }
    package func isPlaying(sessionID: String) async -> Bool? { await queue.isPlaying(sessionID: sessionID) }
    package func synthesis(for input: Scope) async throws -> NodeClient<Speech.Synthesis> {
        try await queue.client(input)
    }
    package func cancelAll(input: Scope) async { await queue.cancel(input: input) }
    package func endSession() async { await queue.endSession() }
    package func stop() async { await queue.stop() }
}
