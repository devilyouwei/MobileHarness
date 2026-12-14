import AgentCore
import Foundation
import FunctionContracts

/// One output reader admits calls; a round joins only its own tools and effects.
actor AssistantGenerationTransport {
    private let outputDispatcher: AgentOutputDispatcher<OutputEnvelope>
    private let publicationChannels: [String: String]
    private let dispatch: @Sendable (OutputEnvelope) async throws -> Void
    private nonisolated let failures: AsyncStream<any Error>
    private let failureContinuation: AsyncStream<any Error>.Continuation
    private var tools: [String: [String: Task<Void, Error>]] = [:]
    private var independentTools: [String: Task<Void, Error>] = [:]
    private var closing: Set<String> = []
    private var seals: [String: Task<Void, Error>] = [:]
    private struct Input: Equatable {
        let session: String
        let id: String
        init(_ envelope: OutputEnvelope) {
            session = envelope.sessionID
            id = envelope.inputID
        }
    }
    private var unsealed: [String: Input] = [:]
    // Only queued entries retain a fence. The scheduled lane bounds their total count.
    private struct Admissions {
        let input: Input
        var count = 0
        var aborted = false
    }
    private var queued: [String: Admissions] = [:]
    private var admission: (input: Input, round: String?, task: Task<Void, Error>)?
    private var volumeTail: (id: String, task: Task<Void, Error>)?
    private var activeToolCount = 0
    private nonisolated let independentOutputs = AsyncStream<OutputEnvelope>.makeStream(
        bufferingPolicy: .bufferingOldest(128))
    private var closed = false
    private var failure: (any Error)?
    init(publicationChannels: [String: String], dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void) {
        self.publicationChannels = publicationChannels
        let channels = Array(publicationChannels.values) + [ExecutionOutputLane.scheduled]
        outputDispatcher = AgentOutputDispatcher(
            channels: Set(channels), capacities: [ExecutionOutputLane.scheduled: 256])
        self.dispatch = dispatch
        (failures, failureContinuation) = AsyncStream<any Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
    }
    static func consume(
        _ outputs: AsyncStream<OutputEnvelope>, publicationChannels: [String: String] = [:],
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void
    ) async throws {
        let transport = AssistantGenerationTransport(publicationChannels: publicationChannels, dispatch: dispatch)
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await withThrowingTaskGroup(of: Void.self) { work in
                        let outputDispatcher = transport.outputDispatcher
                        work.addTask {
                            try await outputDispatcher.dispatch { envelope in
                                if case .roundFinished(let round) = envelope.output {
                                    try await dispatch(envelope.replacingOutput(.actionsSubmitted(round)))
                                    try await transport.seal(round, envelope: envelope)
                                } else if case .actionCall = envelope.output {
                                    try await transport.admit(envelope)
                                } else {
                                    try await dispatch(envelope)
                                }
                            }
                        }
                        work.addTask {
                            try await IndependentOutputWorkflow.consumeIndependentOutputs(
                                transport.independentOutputs.stream, dispatch: dispatch)
                        }
                        work.addTask {
                            defer {
                                transport.outputDispatcher.finish()
                                transport.independentOutputs.continuation.finish()
                            }
                            for await output in outputs {
                                try Task.checkCancellation()
                                try await transport.submit(output)
                            }
                            try Task.checkCancellation()
                        }
                        while try await work.next() != nil {}
                    }
                    try await transport.finish()
                }
                group.addTask {
                    for await failure in transport.failures { throw failure }
                }
                do {
                    _ = try await group.next()
                    try Task.checkCancellation()
                    group.cancelAll()
                } catch {
                    group.cancelAll()
                    await transport.cancel()
                    throw error
                }
            }
        } onCancel: {
            Task { await transport.cancel() }
        }
    }
    private func submit(_ envelope: OutputEnvelope) async throws {
        guard !closed else { throw CancellationError() }
        if let failure { throw failure }
        if case .control(let value) = envelope.output,
            value == "agent.cancelled" || value.hasPrefix("agent.error:") || value.hasPrefix("assistant.error:")
        {
            await cancelUnsealed(Input(envelope))
        }
        if case .roundAborted(let round, _) = envelope.output {
            guard envelope.roundID == round else { throw HarnessError.invalidTransition }
            if let entry = queued[round] {
                guard entry.input == Input(envelope) else { throw HarnessError.invalidTransition }
                queued[round]?.aborted = true
            }
            await cancelUnsealed(Input(envelope), round: round)
            try await dispatch(envelope)
            return
        }
        let channel: String?
        switch envelope.output {
        case .communication(let action):
            channel = publicationChannels[action.message.contract]
            if channel == nil {
                try submitDirect(envelope)
                return
            }
        case .actionControl:
            try submitDirect(envelope)
            return
        case .nodeRequest(let call)
        where envelope.roundID == nil
            && (call.path == AssistantAgent.beginReply.path.description
                || call.path == AssistantAgent.caption.path.description
                || (call.path == AssistantAgent.playback.path.description && call.arguments["audioID"] != nil)):
            // Peer notices use direct Tools. Join them in presentation order before agent.finished retires audio.
            channel = ExecutionOutputLane.scheduled
        case .actionCall, .roundFinished, .control("assistant.finished"), .control("agent.finished"):
            channel = ExecutionOutputLane.scheduled
        case .rejectedCall(let rejection) where rejection.kind == .action:
            channel = ExecutionOutputLane.scheduled
        default:
            channel = nil
        }
        if let channel {
            if case .roundFinished(let round) = envelope.output {
                guard closing.count < 32 else { throw HarnessError.queueFull }
                guard closing.insert(round).inserted else { throw HarnessError.invalidTransition }
                unsealed[round] = nil
            }
            if case .actionCall = envelope.output, let round = envelope.roundID {
                let input = Input(envelope)
                if closing.contains(round) { throw HarnessError.invalidTransition }
                if let entry = queued[round], entry.input != input || entry.aborted {
                    throw HarnessError.invalidTransition
                }
                queued[round, default: Admissions(input: input)].count += 1
            }
            try outputDispatcher.enqueue(envelope, channel: channel)
            return
        }
        let isTool: Bool
        switch envelope.output {
        case .nodeRequest: isTool = true
        case .rejectedCall(let rejection): isTool = rejection.kind == .tool
        default: isTool = false
        }
        let dispatch = dispatch
        if isTool {
            let id = UUID().uuidString
            let round = envelope.roundID
            guard activeToolCount < 128 else { throw HarnessError.queueFull }
            if round != nil, tools.values.reduce(0, { $0 + $1.count }) >= 128 {
                throw HarnessError.queueFull
            }
            if let round {
                let input = Input(envelope)
                guard !closing.contains(round), unsealed[round] == nil || unsealed[round] == input else {
                    throw HarnessError.invalidTransition
                }
                unsealed[round] = input
            }
            let setsVolume: Bool
            if case .nodeRequest(let call) = envelope.output {
                setsVolume = call.path == AssistantAgent.playbackVolume.path
            } else {
                setsVolume = false
            }
            let precedingVolume = setsVolume ? volumeTail?.task : nil
            activeToolCount += 1
            let task = Task {
                defer {
                    if volumeTail?.id == id { volumeTail = nil }
                    activeToolCount -= 1
                    if round == nil { independentTools[id] = nil }
                }
                do {
                    if let precedingVolume { _ = await precedingVolume.result }
                    try Task.checkCancellation()
                    try await dispatch(envelope)
                } catch {
                    if !(error is CancellationError) {
                        failure = error
                        failureContinuation.yield(error)
                    }
                    throw error
                }
            }
            if setsVolume { volumeTail = (id, task) }
            if let round {
                tools[round, default: [:]][id] = task
            } else {
                independentTools[id] = task
            }

        } else {
            try await dispatch(envelope)
        }
    }

    // The ordered worker has at most one in-flight Action admission.
    private func admit(_ envelope: OutputEnvelope) async throws {
        try Task.checkCancellation()
        if let id = envelope.roundID, let entry = queued[id] {
            if entry.count == 1 { queued[id] = nil } else { queued[id]?.count -= 1 }
            if entry.aborted { return }
        }
        let task = Task { [dispatch] in
            try Task.checkCancellation()
            try await dispatch(envelope)
        }
        admission = (Input(envelope), envelope.roundID, task)
        defer { admission = nil }
        try await withTaskCancellationHandler {
            do { try await task.value } catch is CancellationError where task.isCancelled {
                try Task.checkCancellation()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func cancelUnsealed(_ input: Input, round selected: String? = nil) async {
        var pending: [Task<Void, Error>] = []
        if let admission, admission.input == input, selected == nil || admission.round == selected {
            pending.append(admission.task)
        }
        for (round, owner) in unsealed where input == owner && (selected == nil || selected == round) {
            unsealed[round] = nil
            if let tasks = tools.removeValue(forKey: round) { pending.append(contentsOf: tasks.values) }
        }
        for task in pending { task.cancel() }
        for task in pending { _ = await task.result }
    }

    private func submitDirect(_ envelope: OutputEnvelope) throws {
        guard case .enqueued = independentOutputs.continuation.yield(envelope) else { throw HarnessError.queueFull }
    }

    private func seal(_ round: String, envelope: OutputEnvelope) throws {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        guard seals[round] == nil, seals.count < 32 else { throw HarnessError.queueFull }
        guard closing.contains(round) else { throw HarnessError.invalidTransition }
        let pending = Array(tools[round, default: [:]].values)
        seals[round] = Task {
            do {
                // A failed or cancelled Tool cannot release the generation's other tasks.
                var firstError: (any Error)?
                for task in pending {
                    if case .failure(let error) = await task.result, firstError == nil { firstError = error }
                }
                if let firstError { throw firstError }
                try Task.checkCancellation()
                try await dispatch(envelope)
            } catch is CancellationError {
                // The host joins cancelled work and closes the generation.
            } catch {
                self.failure = error
                self.failureContinuation.yield(error)
            }
            self.closing.remove(round)
            self.tools[round] = nil
            self.seals[round] = nil
        }
    }
    private func finish() async throws {
        closed = true
        for task in Array(seals.values) { try await task.value }
        for task in tools.values.flatMap({ $0.values }) { try await task.value }
        for task in Array(independentTools.values) { try await task.value }
        if let failure { throw failure }
    }
    private func cancel() async {
        closed = true
        let pending =
            Array(seals.values) + tools.values.flatMap { Array($0.values) }
            + Array(independentTools.values)
        for task in pending { task.cancel() }
        for task in pending { _ = await task.result }
        closing.removeAll()
        seals.removeAll()
        unsealed.removeAll()
        tools.removeAll()
        independentTools.removeAll()
        failureContinuation.finish()
    }
}
