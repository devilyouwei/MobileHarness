import Foundation
import Synchronization

public enum ActionStateObservationError: Error, Equatable, Sendable {
    case emptyPaths
    case unknownState(ActionIdentifier)
    case stateNotObservable(ActionIdentifier)
    case capacityExceeded
}

/// The State owner signals after committing a change to its reader's data.
@MainActor public final class ActionStateChanges {
    private var observers: [UUID: @MainActor () -> Void] = [:]

    public nonisolated init() {}

    public func publish() {
        for observer in observers.values { observer() }
    }

    fileprivate var canAttach: Bool { observers.count < 64 }
    fileprivate func attach(_ id: UUID, _ observer: @escaping @MainActor () -> Void) { observers[id] = observer }
    fileprivate func detach(_ id: UUID) { observers[id] = nil }
}

/// A wake signal for rereading the observed paths. The stream retains only its latest pending signal.
@MainActor public final class ActionStateObservation {
    public let changes: AsyncStream<UInt64>
    private nonisolated let status = Mutex((revision: UInt64(0), cancelled: false))
    public nonisolated var revision: UInt64 { status.withLock { $0.revision } }
    public nonisolated var isCancelled: Bool { status.withLock { $0.cancelled } }
    private let continuation: AsyncStream<UInt64>.Continuation
    private var detach: (@MainActor () -> Void)?

    fileprivate init(detach: @escaping @MainActor () -> Void) {
        let pair = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
        changes = pair.stream
        continuation = pair.continuation
        self.detach = detach
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }
    }

    public func cancel() {
        guard let detach else { return }
        self.detach = nil
        status.withLock { $0.cancelled = true }
        detach()
        continuation.finish()
    }

    fileprivate func invalidate() {
        guard !isCancelled else { return }
        let revision = status.withLock { value in
            value.revision &+= 1
            return value.revision
        }
        continuation.yield(revision)
    }
}

@MainActor package final class ActionStateObservationRegistry {
    private var observations: [UUID: ActionStateObservation] = [:]

    nonisolated package init() {}

    package func observe(
        _ paths: Set<ActionIdentifier>, in directory: ActionCapabilityDirectory
    ) throws -> ActionStateObservation {
        guard !paths.isEmpty else { throw ActionStateObservationError.emptyPaths }
        guard paths.count <= 64, observations.count < 64 else { throw ActionStateObservationError.capacityExceeded }
        var sources: [ObjectIdentifier: ActionStateChanges] = [:]
        for path in paths.sorted(by: { $0.description < $1.description }) {
            let state = try directory.state(path)
            guard let source = state.changeSource else { throw ActionStateObservationError.stateNotObservable(path) }
            sources[ObjectIdentifier(source)] = source
        }
        return try observe(sources: sources)
    }

    package func observe(sources: [ObjectIdentifier: ActionStateChanges], credential: OwnerCredential? = nil) throws
        -> ActionStateObservation
    {
        guard !sources.isEmpty else { throw ActionStateObservationError.emptyPaths }
        guard observations.count < 64 else { throw ActionStateObservationError.capacityExceeded }
        guard sources.values.allSatisfy(\.canAttach) else { throw ActionStateObservationError.capacityExceeded }
        let id = UUID()
        let observation = ActionStateObservation { [weak self, sources] in
            for source in sources.values { source.detach(id) }
            self?.observations[id] = nil
        }
        observations[id] = observation
        for source in sources.values {
            source.attach(id) { [weak observation] in
                if credential?.isLive == false { observation?.cancel() } else { observation?.invalidate() }
            }
        }
        return observation
    }

    package func cancelAll() {
        for observation in Array(observations.values) { observation.cancel() }
    }
}
