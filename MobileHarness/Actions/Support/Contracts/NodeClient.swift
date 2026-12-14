import Foundation
import Synchronization

public protocol NodeNamespace: Sendable {
    static var path: String { get }
}

public struct NodeRequest<Owner: NodeNamespace, Output: Sendable>: Sendable {
    package let call: FunctionRequest
    package init(_ path: ActionIdentifier, _ values: [String: ActionArgumentValue?]) {
        call = FunctionRequest(actionPath: path, scalarArguments: values.compactMapValues { $0 })
    }
}

public struct StateKey<Owner: NodeNamespace, Value: Sendable>: Sendable {
    public let path: ActionIdentifier
    package init(_ path: ActionIdentifier) { self.path = path }
}

public enum NodeError: Error, Sendable {
    case missingValue, typeMismatch, unavailable, staleReference, invalidRound, capacity, unsupported
    case failed(ActionCompletion?, String?)
    case control(ActionControlReceipt)
}

/// Only native callers opt into preserving original values. The wire receipt remains unchanged.
package final class NodeOutput: FunctionReporting {
    let controlSequence = Mutex<UInt64>(0)
    private let reports = ActionReportStore()
    private typealias Receipt = Result<ActionCompletion, any Error>
    private struct Pending {
        var terminal: Receipt?
        var waiters: [UUID: CheckedContinuation<ActionCompletion, any Error>] = [:]
    }
    private let pending = Mutex(Pending())

    package func finish(status: ExecutionResult.Status, completion: ActionCompletion?, failure: String?) {
        let result: Receipt
        switch status {
        case .succeeded:
            if let completion { result = .success(completion) } else { result = .failure(NodeError.missingValue) }
        case .cancelled: result = .failure(CancellationError())
        case .partialFailure, .failed: result = .failure(NodeError.failed(completion, failure))
        }
        pending.withLock { state in
            guard state.terminal == nil else { return }
            state.terminal = result
            for waiter in state.waiters.values { waiter.resume(with: result) }
            state.waiters.removeAll()
        }
    }

    func wait() async throws -> ActionCompletion {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                pending.withLock { state in
                    if Task.isCancelled {
                        waiter.resume(throwing: CancellationError())
                    } else if let terminal = state.terminal {
                        waiter.resume(with: terminal)
                    } else if state.waiters.count >= FunctionContractLimits.executionWaiters {
                        waiter.resume(throwing: NodeError.capacity)
                    } else {
                        state.waiters[id] = waiter
                    }
                }
            }
        } onCancel: {
            self.pending.withLock { $0.waiters.removeValue(forKey: id) }?.resume(throwing: CancellationError())
        }
    }
    private let value = Mutex<(any Sendable)?>(nil)
    package init() {}
    package func record(_ report: ActionReport) async throws { try await reports.record(report) }
    package func snapshot() async -> ActionReport? { await reports.snapshot() }
    package static func capture<T: Sendable>(_ output: T, for input: any FunctionInput) throws {
        guard let slot = input.results as? NodeOutput else { return }
        try slot.value.withLock {
            guard $0 == nil else { throw ActionExecutionError.invalidCompletion }
            $0 = .some(output)
        }
    }

    package func decode<T: Sendable>(_ completion: ActionCompletion, as: T.Type) throws -> T {
        if case .report(let report) = completion, report.isCancellationOnly { throw CancellationError() }
        guard !completion.hasExecutionFailure else { throw NodeError.failed(completion, nil) }
        if T.self == ActionCompletion.self, let result = completion as? T { return result }
        if T.self == Void.self, let result = () as? T { return result }
        guard let original = value.withLock({ $0 }) else { throw NodeError.missingValue }
        guard let typed = original as? T else { throw NodeError.typeMismatch }
        return typed
    }
}

/// A trusted binding supplies execution and subscription lifetime. Keys confer no authority.
public struct NodeClient<Owner: Sendable>: Sendable {
    private let state: @Sendable (ActionIdentifier) throws -> BoundAppState
    private let events: @Sendable () throws -> ActionCapabilityNode
    private let invoke: @Sendable (FunctionRequest, NodeOutput) async throws -> ActionCompletion
    private let attach: @MainActor @Sendable (ActionIdentifier) throws -> ActionStateObservation
    private let validate: @Sendable () throws -> Void

    private let accepts: @Sendable (ActionIdentifier) -> Bool

    /// An authenticated dynamic binding authorizes one installed member and no reads or events.
    package init(
        member: ActionIdentifier,
        commands: @escaping @Sendable (FunctionRequest, NodeOutput) async throws -> ActionCompletion
    ) where Owner == ActionIdentifier {
        self.init(accepts: { $0 == member }, commands: commands)
    }

    private init(
        accepts: @escaping @Sendable (ActionIdentifier) -> Bool,
        commands: @escaping @Sendable (FunctionRequest, NodeOutput) async throws -> ActionCompletion
    ) {
        self.accepts = accepts
        validate = {}
        state = { _ in throw NodeError.unsupported }
        events = { throw NodeError.unsupported }
        attach = { _ in throw NodeError.unsupported }
        invoke = commands
    }

    private func perform(_ request: FunctionRequest, output: NodeOutput) async throws -> ActionCompletion {
        try validate()
        guard request.actionPath.isValid, accepts(request.actionPath) else { throw NodeError.unavailable }
        return try await invoke(request, output)
    }

    /// Keep the full completion, including partial failures, for the caller's receipt policy.
    package func call(_ request: FunctionRequest) async throws -> ActionCompletion {
        try Task.checkCancellation()
        return try await perform(request, output: NodeOutput())
    }
}

extension NodeClient where Owner: NodeNamespace {
    package init(
        directory: ActionCapabilityDirectory,
        validate: @escaping @Sendable () throws -> Void,
        attach: @escaping @MainActor @Sendable (ActionIdentifier) throws -> ActionStateObservation,
        invoke: @escaping @Sendable (FunctionRequest, NodeOutput) async throws -> ActionCompletion
    ) throws {
        accepts = { $0.nodePath == Owner.path }
        let ref = try directory.reference(at: Owner.path)
        state = { path in
            if directory.root.globalStateProjection?.declaration.path == path { throw NodeError.unsupported }
            return try directory.state(path)
        }
        events = { try directory.node(ref) }
        self.validate = validate
        self.attach = attach
        self.invoke = invoke
    }

    /// A session can delegate only the command surface, without granting any private read or subscription.
    package init(commands: @escaping @Sendable (FunctionRequest, NodeOutput) async throws -> ActionCompletion) {
        self.init(accepts: { $0.nodePath == Owner.path }, commands: commands)
    }

    public func call<T>(_ request: NodeRequest<Owner, T>) async throws -> T {
        let output = NodeOutput()
        let completion = try await perform(request.call, output: output)
        return try output.decode(completion, as: T.self)
    }

    @MainActor public func read<T>(_ key: StateKey<Owner, T>) async throws -> T {
        try validate()
        guard key.path.nodePath == Owner.path else { throw NodeError.unavailable }
        let value = try await state(key.path).value(for: key)
        try validate()
        return value
    }

    @MainActor public func observe<T>(_ key: StateKey<Owner, T>) async throws -> StateStream<T> {
        try validate()
        guard key.path.nodePath == Owner.path else { throw NodeError.unavailable }
        let observation = try attach(key.path)
        do {
            let initial = try await read(key)
            try Task.checkCancellation()
            guard !observation.isCancelled else { throw CancellationError() }
            return StateStream(initial: initial, observation: observation, validate: validate) { try await read(key) }
        } catch {
            observation.cancel()
            throw error
        }
    }

    public func listen<T>(_ key: NodeEventKey<Owner, T>) throws -> EventStream<T> {
        try validate()
        guard key.path.nodePath == Owner.path else { throw NodeError.unavailable }
        var stream = try events().listen(key)
        stream.validate = validate
        return stream
    }
}

/// Capture the first value after attaching. Later revisions coalesce while the consumer is busy.
public final class StateStream<Value: Sendable>: AsyncSequence, Sendable {
    public typealias Element = Value
    private let observation: ActionStateObservation
    private let validate: @Sendable () throws -> Void
    private let initial: Value
    private let read: @Sendable () async throws -> Value
    fileprivate init(
        initial: Value, observation: ActionStateObservation, validate: @escaping @Sendable () throws -> Void,
        read: @escaping @Sendable () async throws -> Value
    ) {
        self.validate = validate
        self.initial = initial
        self.observation = observation
        self.read = read
    }
    public struct AsyncIterator: AsyncIteratorProtocol {
        fileprivate let stream: StateStream
        fileprivate var changes: AsyncStream<UInt64>.Iterator
        fileprivate var first = true
        public mutating func next() async throws -> Value? {
            guard !stream.observation.isCancelled else { return nil }
            do {
                try Task.checkCancellation()
                if first {
                    try stream.validate()
                    first = false
                    return .some(stream.initial)
                }
                guard await changes.next() != nil, !stream.observation.isCancelled else { return nil }
                let value = try await stream.read()
                return stream.observation.isCancelled ? nil : .some(value)
            } catch {
                await stream.cancel()
                throw error
            }
        }
    }
    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(stream: self, changes: observation.changes.makeAsyncIterator())
    }
    @MainActor public func cancel() { observation.cancel() }
    deinit { Task { @MainActor [observation] in observation.cancel() } }
}
