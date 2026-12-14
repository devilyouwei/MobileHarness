import Foundation
import Synchronization

/// A joined round. Individual failures are facts. Failed delivery or cleanup throws instead.
public struct RoundResult: Sendable {
    public enum Status: Sendable { case succeeded, partialFailure, failed, cancelled }
    public let round: Round
    public let status: Status
    public let executions: [ExecutionResult]
    public let cleanupConfirmed: Bool
}

public enum RoundEvent: Sendable {
    case started(ExecutionStart)
    case finished(ExecutionResult)
    case settled(RoundResult)
}

/// One slot per logical call. The scheduler publishes at source, before any feedback retry.
package final class RoundResults: Sendable {
    typealias Stream = AsyncThrowingStream<RoundEvent, any Error>
    private struct State {
        var order: [String] = []
        var calls: Set<String> = []
        var started: Set<String> = []
        var terminals: [String: ExecutionResult] = [:]
        var ordered: [ExecutionResult] = []
        var events: [RoundEvent] = []
        var observers: [UUID: Stream.Continuation] = [:]
        // Never retain a Round here. It owns this storage.
        var outcome: Result<RoundResult.Status, any Error>?

        mutating func emit(_ event: RoundEvent) {
            events.append(event)
            for observer in observers.values { observer.yield(event) }
        }

        func result(_ round: Round) throws -> RoundResult {
            guard let outcome else { throw NodeError.invalidRound }
            let status = try outcome.get()
            return RoundResult(round: round, status: status, executions: ordered, cleanupConfirmed: true)
        }
    }
    private let state = Mutex(State())

    func reserve(_ request: ScheduledAction) throws {
        try state.withLock { state in
            guard state.order.count < ActionCallLimits.callsPerScope else { throw NodeError.capacity }
            guard state.outcome == nil, !state.order.contains(request.executionID) else { throw NodeError.invalidRound }
            if let id = request.envelope.callID, !state.calls.insert(id).inserted { throw NodeError.invalidRound }
            state.order.append(request.executionID)
        }
    }

    func rollback(_ request: ScheduledAction) {
        state.withLock { state in
            guard state.order.last == request.executionID, state.terminals[request.executionID] == nil else { return }
            state.order.removeLast()
            if let id = request.envelope.callID { state.calls.remove(id) }
        }
    }

    package func started(_ start: ExecutionStart) {
        state.withLock { state in
            guard state.outcome == nil, state.terminals[start.executionID] == nil,
                state.started.insert(start.executionID).inserted
            else { return }
            state.emit(.started(start))
        }
    }

    package func finished(_ value: ExecutionResult) {
        state.withLock { state in
            guard state.outcome == nil, state.terminals[value.executionID] == nil else { return }
            state.terminals[value.executionID] = value
            state.emit(.finished(value))
        }
    }

    var completed: [ExecutionResult] {
        state.withLock { $0.ordered }
    }

    func result(_ round: Round) throws -> RoundResult {
        try state.withLock { try $0.result(round) }
    }

    func settle(_ round: Round, cancelled: Bool = false, error: (any Error)? = nil) {
        state.withLock { state in
            guard state.outcome == nil else { return }
            let values = state.order.compactMap { state.terminals[$0] }
            state.ordered = values
            state.terminals.removeAll()
            state.started.removeAll()
            state.calls.removeAll()
            if let error {
                state.outcome = .failure(error)
            } else if values.count != state.order.count {
                state.outcome = .failure(NodeError.missingValue)
            } else if values.contains(where: { $0.status == .partialFailure || $0.status == .failed }) {
                state.outcome = .success(
                    values.contains { $0.status == .succeeded || $0.status == .partialFailure }
                        ? .partialFailure : .failed)
            } else if cancelled || values.contains(where: { $0.status == .cancelled }) {
                state.outcome = .success(.cancelled)
            } else {
                state.outcome = .success(.succeeded)
            }
            for observer in state.observers.values { Self.finish(observer, state: state, round: round) }
            state.observers.removeAll()
        }
    }

    private static func finish(_ observer: Stream.Continuation, state: State, round: Round) {
        do {
            observer.yield(.settled(try state.result(round)))
            observer.finish()
        } catch { observer.finish(throwing: error) }
    }

    func events(_ round: Round) -> Stream {
        let id = UUID()
        let (stream, observer) = Stream.makeStream(
            bufferingPolicy: .bufferingOldest(2 * ActionCallLimits.callsPerScope + 1))
        observer.onTermination = { [weak self] _ in
            Task { self?.state.withLock { _ = $0.observers.removeValue(forKey: id) } }
        }
        state.withLock { state in
            guard state.observers.count < 8 else {
                observer.finish(throwing: NodeError.capacity)
                return
            }
            for event in state.events { observer.yield(event) }
            if state.outcome != nil {
                Self.finish(observer, state: state, round: round)
            } else {
                state.observers[id] = observer
            }
        }
        return stream
    }

    deinit { state.withLock { for observer in $0.observers.values { observer.finish(throwing: CancellationError()) } } }
}
