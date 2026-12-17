import Synchronization

public enum StateScope: Sendable { case shared, owner }

/// An immutable declaration. Only a live invocation can obtain a writer.
public struct StateField<Value: Encodable & Sendable & Equatable>: Sendable {
    let make: @Sendable () -> Value
    public init(_ make: @escaping @Sendable () -> Value) { self.make = make }

    public func initialSnapshot(scope: StateScope) throws -> MultimodalContextSnapshot {
        guard scope == .shared else { throw NodeError.unavailable }
        return try ActionStateProjection.snapshot(make())
    }

    public func bound<Node>(to definition: ReadOnlyAppState<Node>, scope: StateScope) -> BoundAppState {
        let path = definition.declaration.path
        let field = ManagedField(scope: scope) { domain, credential in
            let cell = try domain.cell(path, make: make)
            let read: @MainActor @Sendable () async throws -> Value = { [weak cell] in
                guard let cell else { throw NodeError.staleReference }
                if let credential, let reader = try credential.persistence().readers[path] {
                    guard let value = try await reader(credential.owner) as? Value else { throw NodeError.typeMismatch }
                    try credential.check()
                    return value
                }
                return cell.value
            }
            return BoundAppState(
                translations: definition.translations, declaration: definition.declaration,
                read: { try ActionStateProjection.snapshot(await read()) }, changeSource: cell.changes
            ).reading(read)
        }
        return BoundAppState(
            translations: definition.translations, declaration: definition.declaration,
            read: {
                guard scope == .shared else { throw NodeError.unavailable }
                return try ActionStateProjection.snapshot(make())
            }
        ).storing(field)
    }
}

struct ManagedField: Sendable {
    let scope: StateScope
    let bind: @Sendable (StateDomain, OwnerCredential?) throws -> BoundAppState
}

@MainActor final class StateCell<Value: Sendable> {
    nonisolated let changes = ActionStateChanges()
    var value: Value
    var runtime: (any Sendable)?
    var committing = false
    nonisolated init(_ initial: Value) { value = initial }
}

/// A domain is bounded by the installed field inventory. Revocation drops all cells at once.
final class StateDomain: Sendable {
    private let cells = Mutex<[ActionIdentifier: any Sendable]?>([:])
    func cell<T: Sendable>(_ path: ActionIdentifier, make: () throws -> T) throws -> StateCell<T> {
        try cells.withLock { cells in
            guard cells != nil else { throw NodeError.staleReference }
            if let existing = cells?[path] {
                guard let cell = existing as? StateCell<T> else { throw NodeError.typeMismatch }
                return cell
            }
            let cell = try StateCell(make())
            cells?[path] = cell
            return cell
        }
    }
    @MainActor func invalidate<N, T>(_ key: StateKey<N, T>) {
        let existing = cells.withLock { $0?[key.path] as? StateCell<T> }
        if let existing, !existing.committing { existing.changes.publish() }
    }
    func discard() { cells.withLock { $0 = nil } }
}

/// Only the trusted host connects durable records and device effects. No provider enters the wire schema.
package struct OwnerPersistence: Sendable {
    fileprivate var readers: [ActionIdentifier: @Sendable (ExecutionOwner) async throws -> any Sendable] = [:]
    package var changeTask: (@Sendable (TaskMutation, any FunctionInput) async throws -> Void)?
    var projection: ActionCapabilityDirectory.InstallationIdentity?
    package init(projection: ActionCapabilityDirectory? = nil) { self.projection = projection?.identity }
    package mutating func persistTasks<N>(
        _ key: StateKey<N, [ActiveAgentTask]>,
        read: @escaping @Sendable (String) async throws -> [ActiveAgentTask]
    ) {
        readers[key.path] = { owner in
            try await read(owner.sessionID).filter { $0.agent == owner.endpoint }
        }
    }
    package func isPersistent<N, T>(_ key: StateKey<N, T>) -> Bool { readers[key.path] != nil }

}

/// The macro supplies this argument from the admitted invocation and never from XML or Inject.
public final class ActionStateContext: Sendable {
    private let source: Mutex<FunctionInvocation?>
    package init(_ input: FunctionInvocation) { source = Mutex(input) }
    package func close() { source.withLock { $0 = nil } }

    public static func current(_ input: any FunctionInput) throws -> ActionStateContext {
        guard let context = (input as? FunctionInvocation)?.stateContext else { throw NodeError.unavailable }
        return context
    }

    package func input() throws -> FunctionInvocation {
        try Task.checkCancellation()
        guard let input = source.withLock({ $0 }) else { throw NodeError.staleReference }
        if let lease = input.channelLease { _ = try lease.snapshot() }
        return input
    }

    package func owner() throws -> OwnerCredential {
        let input = try input()
        guard let credential = input.channelLease?.credential ?? input.directCredential,
            credential.owner == input.executionOwner, let directory = input.stateDirectory
        else { throw NodeError.unavailable }
        try credential.check(directory)
        return credential
    }

    private func resolve<N, T>(_ key: StateKey<N, T>) throws -> (StateCell<T>, OwnerCredential?) {
        let input = try input()
        guard key.path.nodePath == input.call.actionPath.nodePath, let directory = input.stateDirectory,
            let field = try directory.state(key.path).field
        else { throw NodeError.unavailable }
        let credential = field.scope == .owner ? try owner() : nil
        let domain = credential?.domain ?? directory.sharedDomain
        _ = try field.bind(domain, credential)
        return (try domain.cell(key.path) { throw NodeError.unavailable }, credential)
    }

    /// A synchronous read-modify-write cannot interleave with another commit.
    @MainActor public func update<N, T: Equatable>(
        _ key: StateKey<N, T>,
        _ change: @Sendable (inout T) throws -> Void
    ) throws {
        let (cell, credential) = try resolve(key)
        guard !cell.committing, try credential?.persistence().readers[key.path] == nil else {
            throw ActionExecutionError.invalidInvocation
        }
        var next = cell.value
        try change(&next)
        _ = try input()
        try credential?.check()
        if next != cell.value {
            cell.value = next
            cell.changes.publish()
        }
    }

    /// External commits are serialized per field. A failed or retired operation never publishes a candidate.
    @MainActor package func commit<N, T: Equatable>(
        _ key: StateKey<N, T>,
        operation: @Sendable (T, OwnerPersistence, FunctionInvocation) async throws -> T
    ) async throws -> T {
        let (cell, credential) = try resolve(key)
        guard let credential, !cell.committing else { throw ActionExecutionError.invalidInvocation }
        cell.committing = true
        defer { cell.committing = false }
        let backing = try credential.persistence()
        func read() async throws -> T {
            guard let reader = backing.readers[key.path] else { return cell.value }
            guard let value = try await reader(credential.owner) as? T else { throw NodeError.typeMismatch }
            return value
        }
        let previous = try await read()
        try credential.check()
        let next = try await operation(previous, backing, input())
        let actual = backing.readers[key.path] == nil ? next : try await read()
        try credential.check()
        _ = try input()
        if previous != actual {
            if backing.readers[key.path] == nil { cell.value = actual }
            cell.changes.publish()
        }
        return actual
    }
}
