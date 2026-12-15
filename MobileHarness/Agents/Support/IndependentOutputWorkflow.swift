import AgentCore
import Foundation
import FunctionContracts
import OSLog

/// Bound independent deliveries and keep ordered publications isolated from slow consumers.
public enum IndependentOutputWorkflow {
    private enum ToolCompletion: Sendable {
        case next(OutputEnvelope?)
        case executed
    }

    static func consumeIndependentOutputs(
        _ outputs: AsyncStream<OutputEnvelope>,
        dispatch: @escaping @Sendable (OutputEnvelope) async throws -> Void
    ) async throws {
        let reader = OutputStreamReader(outputs)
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
                        active += 1
                        group.addTask {
                            try Task.checkCancellation()
                            try await dispatch(envelope)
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
            case .nodeRequest(let call): output = call.path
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
                    case .nodeRequest, .actionControl:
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
        case .nodeRequest: break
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
}

/// Own the non-Sendable iterator. Only one read can be outstanding.
private actor OutputStreamReader {
    private var iterator: AsyncStream<OutputEnvelope>.Iterator?

    init(_ outputs: AsyncStream<OutputEnvelope>) { iterator = outputs.makeAsyncIterator() }

    func next() async throws -> OutputEnvelope? {
        guard var iterator = self.iterator else { throw HarnessError.invalidTransition }
        self.iterator = nil
        defer { self.iterator = iterator }
        let envelope = await iterator.next(isolation: self)
        try Task.checkCancellation()
        return envelope
    }
}

/// Local FIFO name for scheduled execution output and its batch boundaries.
@usableFromInline
enum ExecutionOutputLane {
    @usableFromInline static let maximumCapacity = 512
    static let scheduled = "scheduledActions"
}

/// Bounded producer admission before asynchronous authorization and publication.
/// Each selected channel has one worker. The producer supplies its business channel and admission order.
struct AgentOutputDispatcher<Value: Sendable>: Sendable {
    private let queues: [String: AsyncStream<Value>.Continuation]
    private let streams: [AsyncStream<Value>]

    init(channels: Set<String>, capacities: [String: Int] = [:]) {
        let entries = channels.sorted().map { channel in
            let range = 1...ExecutionOutputLane.maximumCapacity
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
