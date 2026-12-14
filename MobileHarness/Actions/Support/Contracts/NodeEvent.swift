import Foundation
import Synchronization

public enum EventDelivery: Sendable, Equatable {
    case latest
    case ordered(capacity: Int)
}

public enum NodeEventError: Error, Equatable {
    case unknown(String)
    case typeMismatch(String)
    case invalidCapacity
    case subscriberLimit
    case overflow(String)
    case closed
}

/// A key carries no authority to publish on the installed instance.
public struct NodeEventKey<Owner: NodeNamespace, Value: Sendable>: Sendable {
    public let path: ActionIdentifier
    public let delivery: EventDelivery
    package init(_ path: ActionIdentifier, delivery: EventDelivery = .ordered(capacity: 32)) {
        self.path = path
        self.delivery = delivery
    }
}

public struct EventStream<Value: Sendable>: AsyncSequence, Sendable {
    public typealias Element = Value
    // User-supplied selection mappers run on the reader, outside every producer lock.
    fileprivate typealias Queue = AsyncThrowingStream<@Sendable () -> Value, any Error>
    public struct AsyncIterator: AsyncIteratorProtocol {
        fileprivate var base: Queue.Iterator
        fileprivate var validate: (@Sendable () throws -> Void)?
        public mutating func next() async throws -> Value? {
            guard let makeValue = try await base.next() else { return nil }
            try validate?()
            return makeValue()
        }
    }
    fileprivate let stream: Queue
    fileprivate let finish: @Sendable () -> Void
    package var validate: (@Sendable () throws -> Void)?
    public func makeAsyncIterator() -> AsyncIterator { .init(base: stream.makeAsyncIterator(), validate: validate) }
    public func cancel() { finish() }
}

/// The generated private property owns this source. Each subscriber gets its own bounded queue.
public final class Event<Value: Sendable>: Sendable {
    private struct Sink: Sendable {
        let yield: @Sendable (Value) -> Void
        let finish: @Sendable () -> Void
    }
    private let key: (path: ActionIdentifier, delivery: EventDelivery)
    private let sinks = Mutex<[UUID: Sink]?>([:])
    // Serialize producers separately so synchronous onTermination can safely detach a sink.
    private let sending = Mutex<Void>(())

    public init<N>(_ key: NodeEventKey<N, Value>) { self.key = (key.path, key.delivery) }

    public func emit(_ value: Value) {
        sending.withLock { _ in
            let snapshot = sinks.withLock { $0 ?? [:] }
            for sink in snapshot.values { sink.yield(value) }
        }
    }

    public func emit() where Value == Void { emit(()) }

    fileprivate func attach(
        _ yield: @escaping @Sendable (Value) -> Void, finish: @escaping @Sendable () -> Void
    ) throws -> @Sendable () -> Void {
        let id = UUID()
        try sinks.withLock {
            guard let count = $0?.count else { throw NodeEventError.closed }
            guard count < 64 else { throw NodeEventError.subscriberLimit }
            $0?[id] = Sink(yield: yield, finish: finish)
        }
        return { [weak self] in self?.sinks.withLock { $0?[id] = nil } }
    }

    package func subscribe<T: Sendable>(_ transform: @escaping @Sendable (Value) -> T) throws -> EventStream<T> {
        let policy: EventStream<T>.Queue.Continuation.BufferingPolicy
        switch key.delivery {
        case .latest: policy = .bufferingNewest(1)
        case .ordered(let capacity):
            guard (1...1024).contains(capacity) else { throw NodeEventError.invalidCapacity }
            policy = .bufferingOldest(capacity)
        }
        let (stream, continuation) = EventStream<T>.Queue.makeStream(bufferingPolicy: policy)
        let detach = try attach(
            { [key] value in
                if case .dropped = continuation.yield({ transform(value) }), key.delivery != .latest {
                    continuation.finish(throwing: NodeEventError.overflow(key.path.description))
                }
            }, finish: { continuation.finish() })
        continuation.onTermination = { _ in detach() }
        return EventStream(stream: stream, finish: { continuation.finish() })
    }

    fileprivate func close() { finishSubscribers(permanently: true) }

    func finishSubscribers(permanently: Bool = false) {
        let pending = sinks.withLock { state in
            guard let current = state else { return [UUID: Sink]() }
            state = permanently ? nil : [:]
            return current
        }
        for sink in pending.values { sink.finish() }
    }

    deinit { close() }

    public var binding: BoundNodeEvent {
        BoundNodeEvent(
            path: key.path, delivery: key.delivery, payloadType: Value.self,
            source: self, erased: { try self.subscribe { $0 as any Sendable } },
            close: { self.close() })
    }
}

/// Only subscription and metadata cross the Node boundary.
public struct BoundNodeEvent: Sendable {
    public let path: ActionIdentifier
    public let delivery: EventDelivery
    public let payloadType: any Sendable.Type
    fileprivate let source: any Sendable
    fileprivate let erased: @Sendable () throws -> EventStream<any Sendable>
    package let close: @Sendable () -> Void

    func validate() throws {
        guard path.isValid else { throw ActionExecutionError.invalidDefinition(path) }
        if case .ordered(let capacity) = delivery, !(1...1024).contains(capacity) {
            throw NodeEventError.invalidCapacity
        }
    }
}

extension ActionCapabilityNode {
    fileprivate func event(at id: ActionIdentifier) throws -> BoundNodeEvent {
        var owner = self
        while owner.path != id.nodePath {
            guard
                let child = owner.children.first(where: {
                    id.nodePath == $0.path || id.nodePath.hasPrefix($0.path + ".")
                })
            else { throw NodeEventError.unknown(id.description) }
            owner = child
        }
        guard let event = owner.events.first(where: { $0.path == id }) else {
            throw NodeEventError.unknown(id.description)
        }
        return event
    }

    public func listen<N, T>(_ key: NodeEventKey<N, T>) throws -> EventStream<T> {
        let address = key.path.description
        let binding = try event(at: key.path)
        guard let source = binding.source as? Event<T> else {
            throw NodeEventError.typeMismatch(address)
        }
        return try source.subscribe { $0 }
    }

    package func listen(_ address: String) throws -> EventStream<any Sendable> {
        guard let id = ActionIdentifier(path: address) else { throw NodeEventError.unknown(address) }
        return try event(at: id).erased()
    }
}

/// A heterogeneous selection maps each source to a case of one caller-owned enum.
public struct EventSelection<Output: Sendable>: Sendable {
    fileprivate let path: String
    fileprivate let connect:
        @Sendable (
            ActionCapabilityNode, EventStream<Output>.Queue.Continuation
        ) throws -> @Sendable () -> Void

    public init<N, T>(_ key: NodeEventKey<N, T>, _ wrap: @escaping @Sendable (T) -> Output) {
        let address = key.path.description
        path = address
        connect = { node, continuation in
            guard let source = try node.event(at: key.path).source as? Event<T> else {
                throw NodeEventError.typeMismatch(address)
            }
            return try source.attach(
                { value in
                    if case .dropped = continuation.yield({ wrap(value) }) {
                        continuation.finish(throwing: NodeEventError.overflow(address))
                    }
                }, finish: { continuation.finish() })
        }
    }
}

extension ActionCapabilityNode {
    /// All sources write directly into one FIFO, without independent forwarding tasks.
    public func listen<T>(_ selections: [EventSelection<T>], capacity: Int = 64) throws -> EventStream<T> {
        guard (1...64).contains(selections.count), (1...1024).contains(capacity),
            Set(selections.map(\.path)).count == selections.count
        else { throw NodeEventError.invalidCapacity }
        let (stream, continuation) = EventStream<T>.Queue.makeStream(
            bufferingPolicy: .bufferingOldest(capacity))
        var installed: [@Sendable () -> Void] = []
        do {
            for selection in selections { installed.append(try selection.connect(self, continuation)) }
        } catch {
            for detach in installed { detach() }
            continuation.finish()
            throw error
        }
        continuation.onTermination = { [installed] _ in for detach in installed { detach() } }
        return EventStream(stream: stream, finish: { continuation.finish() })
    }
}

/// A privileged workflow may need an acknowledgement before capture can be retired.
/// One serial consumer, bounded pending submissions, no background forwarding task.
package actor OrderedEventInput<Value: Sendable> {
    private typealias Handler = @Sendable (Value) async throws -> Void
    private var handler: Handler?
    private var pending: [(Value, CheckedContinuation<Void, any Error>)] = []
    private var delivering = false

    package init() {}

    package func listen(_ receive: @escaping @Sendable (Value) async throws -> Void) throws {
        guard handler == nil, !delivering else { throw NodeEventError.subscriberLimit }
        handler = receive
    }

    package func close() {
        handler = nil
        let abandoned = pending
        pending.removeAll()
        for item in abandoned { item.1.resume(throwing: NodeEventError.closed) }
    }

    package func emit(_ value: Value) async throws {
        guard let handler else { throw NodeEventError.closed }
        if delivering {
            guard pending.count < 64 else { throw NodeEventError.overflow("workflow") }
            return try await withCheckedThrowingContinuation { pending.append((value, $0)) }
        }
        delivering = true
        defer { delivering = false }
        let first: Result<Void, any Error>
        do {
            try await handler(value)
            first = .success(())
        } catch { first = .failure(error) }
        while !pending.isEmpty {
            let (next, waiter) = pending.removeFirst()
            do {
                try await handler(next)
                waiter.resume()
            } catch { waiter.resume(throwing: error) }
        }
        try first.get()
    }
}
