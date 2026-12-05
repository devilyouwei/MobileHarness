import AgentCore
import Foundation
import FunctionContracts
import OSLog
import UI

/// Consume an optional subscriber independently; failures are reported, never silently discarded.
public enum IndependentOutputWorkflow {
    /// Independent protocol consumers; only a round/input boundary joins both branches.
    public static func consumeGeneration(
        _ outputs: AsyncStream<OutputEnvelope>, publicationChannels: [String: String] = [:],
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void
    ) async throws {
        // Actions may emit communication after the model has already emitted roundFinished.
        // Keep that transport alive while the round consumer joins its scheduled work.
        let rounds = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(256))
        let communications = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(16))
        let channels = Array(publicationChannels.values)
        let outputDispatcher = AgentOutputDispatcher<OutputEnvelope>(channels: Set(channels))
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await consumeRounds(rounds.stream, dispatch: dispatch) }
            group.addTask { try await consumeIndependentOutputs(communications.stream, dispatch: dispatch) }
            group.addTask { try await outputDispatcher.dispatch(dispatch) }
            group.addTask {
                defer {
                    rounds.continuation.finish()
                    communications.continuation.finish()
                    outputDispatcher.finish()
                }
                for await envelope in outputs {
                    try Task.checkCancellation()
                    let destination: AsyncStream<OutputEnvelope>.Continuation
                    if case .communication(let action) = envelope.output {
                        if let channel = publicationChannels[action.message.contract] {
                            try outputDispatcher.enqueue(envelope, channel: channel)
                            continue
                        }
                        destination = communications.continuation
                    } else if case .actionControl = envelope.output {
                        destination = communications.continuation
                    } else {
                        destination = rounds.continuation
                    }
                    guard case .enqueued = destination.yield(envelope) else { throw HarnessError.queueFull }
                }
                try Task.checkCancellation()
            }
            defer {
                group.cancelAll()
                rounds.continuation.finish()
                communications.continuation.finish()
                outputDispatcher.finish()
            }
            while (try await group.next()) != nil {}
        }
    }

    private static func consumeRounds(
        _ outputs: AsyncStream<OutputEnvelope>,
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void
    ) async throws {
        let reader = OutputStreamReader(outputs)
        while true {
            let tools = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(128))
            let actions = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(256))
            let boundary = try await withThrowingTaskGroup(
                of: BranchCompletion.self, returning: OutputEnvelope?.self
            ) { group in
                group.addTask {
                    try await consumeIndependentOutputs(tools.stream, dispatch: dispatch)
                    return .drained
                }
                group.addTask {
                    for await envelope in actions.stream {
                        try Task.checkCancellation()
                        try await dispatch(envelope)
                    }
                    try Task.checkCancellation()
                    return .drained
                }
                group.addTask {
                    let boundary = try await reader.routeRound(
                        tools: tools.continuation, actions: actions.continuation, dispatch: dispatch)
                    return .boundary(boundary)
                }
                defer {
                    group.cancelAll()
                    tools.continuation.finish()
                    actions.continuation.finish()
                }
                var boundary: OutputEnvelope?
                var cancelling = false
                while !group.isEmpty {
                    do {
                        guard let completion = try await group.next() else { break }
                        if case .boundary(let envelope) = completion {
                            boundary = envelope
                            cancelling = envelope.map { isFailure($0.output) } ?? true
                            if cancelling { group.cancelAll() }
                            tools.continuation.finish()
                            actions.continuation.finish()
                        }
                    } catch is CancellationError {
                        if !cancelling { throw CancellationError() }
                    }
                }
                try Task.checkCancellation()
                return boundary
            }
            guard let boundary else { return }
            try await dispatch(boundary)
        }
    }

    private enum BranchCompletion: Sendable {
        case drained
        case boundary(OutputEnvelope?)
    }

    fileprivate static func isFailure(_ output: AgentOutput) -> Bool {
        guard case .control(let value) = output else { return false }
        return value == "agent.cancelled" || value.hasPrefix("assistant.error:") || value.hasPrefix("agent.error:")
    }

    private enum ToolCompletion: Sendable {
        case next(OutputEnvelope?)
        case executed
    }

    static func consumeIndependentOutputs(
        _ outputs: AsyncStream<OutputEnvelope>,
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void
    ) async throws {
        let reader = OutputStreamReader(outputs)
        let pool = AgentOutputWorkPool()
        try await withThrowingTaskGroup(of: ToolCompletion.self) { group in
            var active = 0
            var reading = true
            var closed = false
            group.addTask { .next(try await reader.next()) }
            defer { group.cancelAll() }
            while let completion = try await group.next() {
                switch completion {
                case .next(let envelope):
                    reading = false
                    if let envelope {
                        let delivery = try await pool.submit { try await dispatch(envelope) }
                        active += 1
                        group.addTask {
                            try await withTaskCancellationHandler {
                                try await delivery.value
                            } onCancel: {
                                delivery.cancel()
                            }
                            return .executed
                        }
                    } else {
                        closed = true
                    }
                case .executed:
                    active -= 1
                }
                if !closed, !reading, active < 128 {
                    reading = true
                    group.addTask { .next(try await reader.next()) }
                }
            }
            try Task.checkCancellation()
        }
    }

    public struct QueueFailure: Error, Sendable, CustomStringConvertible {
        public let queue: String
        public let capacity: Int
        public let source: String
        public let sessionID: String
        public let sequence: UInt64
        public let output: String
        public let reason: String
        init(queue: String, capacity: Int, envelope: OutputEnvelope, reason: String) {
            self.queue = queue
            self.capacity = capacity
            source = envelope.source.rawValue
            sessionID = envelope.sessionID
            sequence = envelope.sequence
            self.reason = reason
            switch envelope.output {
            case .toolCall(let call): output = call.toolPath
            case .communication(let action): output = action.message.contract
            case .actionCall(let action): output = action.actionPath.description
            default: output = "control"
            }
        }
        public var description: String {
            "queueFull(queue=\(queue), capacity=\(capacity), source=\(source), session=\(sessionID), sequence=\(sequence), output=\(output), reason=\(reason))"
        }
    }

    /// Latest-state policy comes from the producer; discrete commands retain FIFO admission.
    public static func consumeOutputs(
        _ outputs: AsyncStream<OutputEnvelope>,
        publicationChannels: [String: String] = [:],
        replacementKey: @escaping @Sendable (OutputEnvelope) -> String? = { _ in nil },
        onMediaExpired: @escaping @Sendable (OutputEnvelope) async -> Void = { _ in },
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void
    ) async throws {
        let media = AgentOutputMailbox(capacity: 1)
        let latestTools = AgentOutputMailbox(capacity: 16)
        let latestCommunications = AgentOutputMailbox(capacity: 16)
        let independentOutputs = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(16))
        let callChannel = ExecutionOutputLane.scheduled
        let channels = Array(publicationChannels.values) + [callChannel]
        let outputDispatcher = AgentOutputDispatcher<OutputEnvelope>(
            channels: Set(channels), capacities: [callChannel: 256])
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await consumeIndependentOutputs(independentOutputs.stream, dispatch: dispatch) }
            group.addTask { try await outputDispatcher.dispatch(dispatch) }
            group.addTask {
                for await envelope in latestCommunications.stream {
                    try Task.checkCancellation()
                    if envelope.inputMetadata.expired { continue }
                    try await dispatch(envelope)
                }
            }
            group.addTask {
                for await envelope in latestTools.stream {
                    try Task.checkCancellation()
                    if envelope.inputMetadata.expired { continue }
                    try await dispatch(envelope)
                }
            }
            group.addTask {
                for await envelope in media.stream {
                    try Task.checkCancellation()
                    if expiredMedia(envelope) {
                        recordExpiredMedia(envelope)
                        await onMediaExpired(envelope)
                        continue
                    }
                    do {
                        try await dispatch(envelope)
                    } catch CommunicationError.expired where expiredMedia(envelope) {
                        recordExpiredMedia(envelope)
                        await onMediaExpired(envelope)
                    }
                }
            }
            group.addTask {
                for await envelope in outputs {
                    try Task.checkCancellation()
                    let channel: String?
                    switch envelope.output {
                    case .communication(let action):
                        channel = publicationChannels[action.message.contract]
                    case .toolCall, .actionControl:
                        channel = nil
                    default:
                        channel = callChannel
                    }
                    let key = try scopedStateKey(replacementKey(envelope), envelope: envelope)
                    if envelope.media != nil {
                        try admitState(envelope, key: "media", mailbox: media, queue: "media", capacity: 1)
                    } else if let key {
                        if case .communication = envelope.output {
                            try admitState(
                                envelope, key: key, mailbox: latestCommunications,
                                queue: "latestCommunications", capacity: 16)
                        } else {
                            try admitState(envelope, key: key, mailbox: latestTools, queue: "latestTools", capacity: 16)
                        }
                    } else if let channel {
                        let queue = channel == callChannel ? "actions" : channel
                        let capacity = channel == callChannel ? 256 : 16
                        do {
                            try outputDispatcher.enqueue(envelope, channel: channel)
                        } catch CommunicationError.capacityExceeded {
                            throw QueueFailure(queue: queue, capacity: capacity, envelope: envelope, reason: "full")
                        } catch CommunicationError.scopeClosed {
                            try Task.checkCancellation()
                            throw QueueFailure(queue: queue, capacity: capacity, envelope: envelope, reason: "closed")
                        }
                    } else {
                        switch independentOutputs.continuation.yield(envelope) {
                        case .enqueued: break
                        case .dropped:
                            throw QueueFailure(
                                queue: "communications", capacity: 16, envelope: envelope, reason: "full")
                        case .terminated:
                            try Task.checkCancellation()
                            throw QueueFailure(
                                queue: "communications", capacity: 16, envelope: envelope, reason: "closed")
                        @unknown default: throw HarnessError.queueFull
                        }
                    }
                }
                media.close(discardingState: false)
                latestTools.close(discardingState: false)
                latestCommunications.close(discardingState: false)
                independentOutputs.continuation.finish()
                outputDispatcher.finish()
            }
            defer {
                group.cancelAll()
                media.close()
                latestTools.close()
                latestCommunications.close()
                independentOutputs.continuation.finish()
                outputDispatcher.finish()
            }
            // React to the first failing branch, then join cancellation in the scope cleanup.
            while (try await group.next()) != nil {}
            try Task.checkCancellation()
        }
    }

    private static func scopedStateKey(_ key: String?, envelope: OutputEnvelope) throws -> String? {
        guard let key else { return nil }
        guard !key.isEmpty, key.utf8.count <= 64, envelope.roundID == nil else {
            throw CommunicationError.invalidPayload
        }
        switch envelope.output {
        case .toolCall: break
        case .communication(let action) where action.target == nil: break
        default: throw CommunicationError.invalidPayload
        }
        return "\(envelope.source.rawValue)|\(envelope.sessionID)|\(envelope.taskScope?.id ?? "")|\(key)"
    }
    private static func admitState(
        _ envelope: OutputEnvelope, key: String, mailbox: AgentOutputMailbox,
        queue: String, capacity: Int
    ) throws {
        do { try mailbox.admit(envelope, replacing: key) } catch {
            try Task.checkCancellation()
            throw QueueFailure(
                queue: queue, capacity: capacity, envelope: envelope,
                reason: error as? CommunicationError == .capacityExceeded ? "full" : "closed")
        }
    }

    private static func expiredMedia(_ envelope: OutputEnvelope) -> Bool {
        guard let image = envelope.media else { return false }
        if envelope.inputMetadata.expired { return true }
        guard let capturedAt = image.capturedAt else { return false }
        return capturedAt.duration(to: .now) >= .milliseconds(750)
    }
    private static func recordExpiredMedia(_ envelope: OutputEnvelope) {
        Logger(subsystem: "dev.mobileharness", category: "AgentMediaOutput")
            .notice("Rejected expired media output; sequence=\(envelope.sequence, privacy: .public)")
    }

    public static func consume(
        _ outputs: AsyncStream<OutputEnvelope>,
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void,
        rejected: @escaping @Sendable (OutputEnvelope, any Error) async -> Void
    ) async throws {
        for await envelope in outputs {
            try Task.checkCancellation()
            do {
                try await dispatch(envelope)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                await rejected(envelope, error)
            }
        }
        try Task.checkCancellation()
    }
}

/// One transport reader only demultiplexes; protocol consumers never wait on each other's slots.
private actor OutputStreamReader {
    private var iterator: AsyncStream<OutputEnvelope>.Iterator?
    private var inputID: String?

    init(_ outputs: AsyncStream<OutputEnvelope>) { iterator = outputs.makeAsyncIterator() }

    func next() async throws -> OutputEnvelope? {
        guard var iterator = self.iterator else { throw HarnessError.invalidTransition }
        self.iterator = nil
        defer { self.iterator = iterator }
        let envelope = await iterator.next(isolation: self)
        try Task.checkCancellation()
        return envelope
    }

    func routeRound(
        tools: AsyncStream<OutputEnvelope>.Continuation,
        actions: AsyncStream<OutputEnvelope>.Continuation,
        dispatch: @Sendable (OutputEnvelope) async throws -> Void
    ) async throws -> OutputEnvelope? {
        var began = false
        while let envelope = try await next() {
            try Task.checkCancellation()
            if envelope.roundID != nil {
                if let inputID {
                    guard inputID == envelope.inputID else { throw HarnessError.invalidTransition }
                } else {
                    inputID = envelope.inputID
                }
            }
            let terminal: Bool
            if case .control(let value) = envelope.output {
                terminal =
                    IndependentOutputWorkflow.isFailure(envelope.output)
                    || value == "assistant.finished" || value == "agent.finished"
            } else {
                terminal = false
            }
            if terminal, inputID == nil || inputID == envelope.inputID {
                inputID = nil
                return envelope
            }
            if case .roundStarted = envelope.output {
                try await dispatch(envelope)
                began = true
                continue
            }
            if case .roundFinished(let id) = envelope.output {
                if began, case .enqueued = actions.yield(envelope.replacingOutput(.roundBranchSealed(.action, id))) {
                    // Action seals after its preceding calls, independently of Tool completion.
                } else if began {
                    throw HarnessError.queueFull
                }
                inputID = nil
                return envelope
            }
            let native: Bool
            switch envelope.output {
            case .toolCall: native = envelope.roundID != nil
            case .rejectedCall(let rejection): native = rejection.kind == .tool && envelope.roundID != nil
            default: native = false
            }
            let destination = native ? tools : actions
            switch destination.yield(envelope) {
            case .enqueued: break
            case .dropped, .terminated: throw HarnessError.queueFull
            @unknown default: throw HarnessError.queueFull
            }
        }
        try Task.checkCancellation()
        return nil
    }
}

/// Agent-owned display transport. Business content stays with the role, arbitration stays in UI.
/// One in-flight command and one replaceable latest command; end participates in the same revision fence.
actor AgentIslandPublication {
    nonisolated static let permissions: [InternalTool] = [
        .init(path: "UI.presentActivity", required: ["activityID", "revision", "content"]),
        .init(path: "UI.endActivity", required: ["activityID", "revision"]),
    ]
    func bind(consumer: AgentExecutionPort, source: AgentID) {
        bind { operation, parameters, session in
            let result = try await consumer.callInternalTool(
                OutputEnvelope(
                    source: source, context: .init(sessionID: session, source: source.rawValue),
                    output: .toolCall(
                        .init(id: UUID().uuidString, toolPath: operation, arguments: parameters)),
                    sequence: UInt64(parameters["revision"] ?? "") ?? 0))
            if result.isCancellationOnly { throw CancellationError() }
            guard !result.isError, result.tool != nil else {
                throw AgentFailure(
                    component: source.rawValue, operation: "island." + operation,
                    underlying: NSError(
                        domain: "Island", code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey: result.failure ?? result.tool?.value ?? "Island execution failed"
                        ]))
            }
        }
    }
    typealias Sender = @Sendable (String, [String: String], String) async throws -> Void
    private let activityID = UUID().uuidString
    private let sessionID = UUID().uuidString
    private var revision: UInt64 = 0
    private var content: IslandContent?
    private var touched = false
    private var pending: (revision: UInt64, operation: String, parameters: [String: String])?
    private var sender: Sender?
    private var worker: Task<Void, Never>?
    private var running = false
    private var closed = false
    private(set) var lastFailure: String?

    func bind(_ sender: @escaping Sender) { self.sender = sender }
    func start() {
        guard !closed else { return }
        running = true
        drain()
    }
    func submit(_ content: IslandContent?) {
        guard !closed, content != self.content else { return }
        do {
            var parameters: [String: String] = ["activityID": activityID]
            if let content {
                try content.validate()
                parameters["content"] = String(decoding: try JSONEncoder().encode(content), as: UTF8.self)
            }
            revision += 1
            parameters["revision"] = String(revision)
            self.content = content
            touched = true
            pending = (revision, content == nil ? "UI.endActivity" : "UI.presentActivity", parameters)
            drain()
        } catch { lastFailure = String(String(describing: error).prefix(512)) }
    }
    private func drain() {
        guard running, sender != nil, pending != nil, worker == nil else { return }
        // An update may be submitted by a request handler. Publication starts its own request chain.
        worker = Task.detached(priority: Task.currentPriority) { await self.publish() }
    }
    private func publish() async {
        defer {
            worker = nil
            if running { drain() }
        }
        while running, !Task.isCancelled, let item = pending, let sender {
            do {
                try await sender(item.operation, item.parameters, sessionID)
                if pending?.revision == item.revision { pending = nil }
                lastFailure = nil
            } catch {
                if Task.isCancelled { return }
                lastFailure = String(String(describing: error).prefix(512))
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }
    func stop() async {
        guard !closed else { return }
        closed = true
        running = false
        worker?.cancel()
        await worker?.value
        pending = nil
        // Join one final registered end call before producer permissions are retired.
        // The Actions engine owns its bounded call deadline; shutdown never starts another retry worker.
        if touched, let sender {
            revision += 1
            do {
                try await sender("UI.endActivity", ["activityID": activityID, "revision": String(revision)], sessionID)
                lastFailure = nil
            } catch { lastFailure = String(String(describing: error).prefix(512)) }
        }
        self.sender = nil
    }
}

/// Local FIFO name for scheduled execution output and its batch boundaries.
enum ExecutionOutputLane {
    static let scheduled = "scheduledActions"
}

/// Bounded producer admission before asynchronous authorization and publication.
/// Each selected channel has one worker. The producer supplies its business channel and admission order.
struct AgentOutputDispatcher<Value: Sendable>: Sendable {
    private let queues: [String: AsyncStream<Value>.Continuation]
    private let streams: [AsyncStream<Value>]

    init(channels: Set<String>, capacities: [String: Int] = [:]) {
        let entries = channels.sorted().map { channel in
            let range = 1...256
            let capacity = min(
                max(capacities[channel] ?? 16, range.lowerBound),
                range.upperBound)
            return (channel, AsyncStream<Value>.makeStream(bufferingPolicy: .bufferingOldest(capacity)))
        }
        queues = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.continuation) })
        streams = entries.map { $0.1.stream }
    }

    func enqueue(_ value: Value, channel: String) throws {
        guard let queue = queues[channel] else { throw CommunicationError.unsupportedContract }
        switch queue.yield(value) {
        case .enqueued: return
        case .dropped: throw CommunicationError.capacityExceeded
        case .terminated: throw CommunicationError.scopeClosed
        @unknown default: throw CommunicationError.scopeClosed
        }
    }

    func dispatch(_ delivery: @escaping @Sendable (Value) async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for stream in streams {
                group.addTask {
                    for await value in stream {
                        try Task.checkCancellation()
                        try await delivery(value)
                    }
                }
            }
            while try await group.next() != nil {}
        }
    }

    func finish() {
        for queue in queues.values { queue.finish() }
    }
}

/// Bounded producer-side execution for independent outputs.
actor AgentOutputWorkPool {
    private var inFlight = 0

    init() {}

    func submit(
        _ operation: @escaping @Sendable () async throws -> Void
    ) throws -> Task<Void, any Error> {
        try Task.checkCancellation()
        guard inFlight < 128 else { throw CommunicationError.capacityExceeded }
        inFlight += 1
        return Task {
            defer { inFlight -= 1 }
            try Task.checkCancellation()
            try await operation()
        }
    }
}
