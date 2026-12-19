import Synchronization

/// The runtime type owns the domain. Only the registered object holds a live grant.
public final class OwnerCredential: Sendable {
    public let typeName: String
    package let typeID: ObjectIdentifier
    let domain: StateDomain
    private let installation: ActionCapabilityDirectory.InstallationIdentity?
    private let lifetime: @Sendable () throws -> @Sendable () throws -> Void
    // Only identity is compared. Access to the weak reference is serialized by holder.
    private struct Holder: @unchecked Sendable {
        weak var object: AnyObject?
    }
    private let holder: Mutex<Holder>

    fileprivate init(
        object: AnyObject, domain: StateDomain,
        installation: ActionCapabilityDirectory.InstallationIdentity?,
        lifetime: @escaping @Sendable () throws -> @Sendable () throws -> Void
    ) {
        typeName = String(reflecting: type(of: object))
        typeID = ObjectIdentifier(type(of: object))
        self.domain = domain
        self.installation = installation
        self.lifetime = lifetime
        holder = Mutex(Holder(object: object))
    }

    fileprivate func matches(_ object: AnyObject) -> Bool { holder.withLock { $0.object === object } }
    var isLive: Bool { holder.withLock { $0.object != nil } }

    package func check(_ directory: ActionCapabilityDirectory? = nil) throws {
        guard isLive else { throw NodeError.staleReference }
        if let directory, let installation, directory.identity !== installation { throw NodeError.staleReference }
        _ = try lifetime()
    }

    fileprivate func revoke() { holder.withLock { $0.object = nil } }

    package func sample(_ state: BoundAppState, in directory: ActionCapabilityDirectory) async throws
        -> MultimodalContextSnapshot
    {
        let validate = try lifetime()
        try check(directory)
        let value = try await directory.state(state.declaration.path).resolved(for: self).read()
        try validate()
        try check(directory)
        return value
    }

    @MainActor package func read<N, T>(_ key: StateKey<N, T>, in directory: ActionCapabilityDirectory) async throws -> T
    {
        let validate = try lifetime()
        try check(directory)
        let value = try await directory.state(key.path).resolved(for: self).value(for: key)
        try validate()
        try check(directory)
        return value
    }
}

/// A single type entry serves both scheduled and direct callers until installation shutdown.
package final class OwnerRegistry: Sendable {
    private let installation: ActionCapabilityDirectory.InstallationIdentity?
    private let lifetime: @Sendable () throws -> @Sendable () throws -> Void
    private struct Entry: Sendable {
        let domain = StateDomain()
        var grant: OwnerCredential?
    }
    private let entries = Mutex<[ObjectIdentifier: Entry]?>([:])

    package init(
        installation: ActionCapabilityDirectory? = nil,
        lifetime: @escaping @Sendable () throws -> @Sendable () throws -> Void = { {} }
    ) {
        self.installation = installation?.identity
        self.lifetime = lifetime
    }

    /// Installation startup can seed a type's private values before a live instance registers.
    func initialDomain(for key: ObjectIdentifier) throws -> StateDomain {
        try entries.withLock { entries in
            guard let count = entries?.count else { throw NodeError.staleReference }
            if let entry = entries?[key] { return entry.domain }
            guard count < FunctionContractLimits.owners else { throw NodeError.capacity }
            let entry = Entry()
            entries?[key] = entry
            return entry.domain
        }
    }

    package func register(_ object: AnyObject) throws -> OwnerCredential {
        _ = try lifetime()
        // Use the metatype itself as the key, including its module and generic arguments.
        let key = ObjectIdentifier(type(of: object))
        return try entries.withLock { entries in
            guard let count = entries?.count else { throw NodeError.staleReference }
            let existing = entries?[key]
            if let grant = existing?.grant, grant.isLive {
                guard grant.matches(object) else { throw ActionExecutionError.invalidInvocation }
                return grant
            }
            guard existing != nil || count < FunctionContractLimits.owners else { throw NodeError.capacity }
            var entry = existing ?? Entry()
            let grant = OwnerCredential(
                object: object, domain: entry.domain, installation: installation,
                lifetime: lifetime)
            entry.grant = grant
            entries?[key] = entry
            return grant
        }
    }

    func validate(_ credential: OwnerCredential) throws {
        guard entries.withLock({ $0?[credential.typeID]?.grant === credential }) else { throw NodeError.staleReference }
        try credential.check()
    }

    package func revoke(_ credential: OwnerCredential) throws {
        try entries.withLock { entries in
            guard entries?[credential.typeID]?.grant === credential else { throw NodeError.staleReference }
            credential.revoke()
            entries?[credential.typeID]?.grant = nil
        }
    }

    package func shutdown() {
        let removed = entries.withLock { entries in
            defer { entries = nil }
            return entries
        }
        if let removed {
            for entry in removed.values {
                entry.grant?.revoke()
                entry.domain.discard()
            }
        }
    }
}

public enum StateScope: Sendable { case shared, owner }

/// An immutable declaration. Only a live invocation can obtain a writer.
public struct StateField<Value: Encodable & Sendable & Equatable>: Sendable {
    let make: @Sendable () -> Value
    typealias Projection =
        @Sendable (StateDomain, ActionIdentifier) throws -> (ActionStateChanges, @Sendable () throws -> Value)
    private let projection: Projection?

    public init(_ make: @escaping @Sendable () -> Value) {
        self.make = make
        projection = nil
    }

    init(initial: @escaping @Sendable () -> Value, projection: @escaping Projection) {
        make = initial
        self.projection = projection
    }

    public func initialSnapshot(scope: StateScope) throws -> MultimodalContextSnapshot {
        guard scope == .shared else { throw NodeError.unavailable }
        return try ActionStateProjection.snapshot(make())
    }

    public func bound<Node>(to definition: ReadOnlyAppState<Node>, scope: StateScope) -> BoundAppState {
        let path = definition.declaration.path
        let field = ManagedField(scope: scope) { domain, credential in
            let changes: ActionStateChanges
            let value: @MainActor @Sendable () throws -> Value
            if let projection {
                let source = try projection(domain, path)
                changes = source.0
                value = { try source.1() }
            } else {
                let cell = try domain.cell(path, make: make)
                changes = cell.changes
                value = { [weak cell] in
                    guard let cell else { throw NodeError.staleReference }
                    return cell.value
                }
            }
            let read: @MainActor @Sendable () async throws -> Value = {
                try credential?.check()
                return try value()
            }
            return BoundAppState(
                translations: definition.translations, declaration: definition.declaration,
                read: { try ActionStateProjection.snapshot(await read()) }, changeSource: changes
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

/// A domain is bounded by the installed field inventory. Cells live until installation shutdown.
final class StateDomain: Sendable {
    private let cells = Mutex<[ActionIdentifier: any Sendable]?>([:])
    func cell<T: Sendable>(_ path: ActionIdentifier, make: () throws -> T) throws -> StateCell<T> {
        try storage(path) { try StateCell(make()) }
    }

    func storage<T: Sendable>(_ path: ActionIdentifier, make: () throws -> T) throws -> T {
        try cells.withLock { cells in
            guard cells != nil else { throw NodeError.staleReference }
            if let existing = cells?[path] {
                guard let cell = existing as? T else { throw NodeError.typeMismatch }
                return cell
            }
            let cell = try make()
            cells?[path] = cell
            return cell
        }
    }
    func discard() { cells.withLock { $0 = nil } }
}

/// The macro supplies this argument from the admitted invocation and never from XML or Inject.
public final class ActionStateContext: Sendable {
    private let source: Mutex<FunctionInvocation?>
    private let parent: ActionStateContext?
    package init(_ input: FunctionInvocation, parent: ActionStateContext? = nil) {
        source = Mutex(input)
        self.parent = parent
    }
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

    /// Nested effects depend on the parent lifetime without acquiring its State permissions.
    func activeInput() throws -> FunctionInvocation {
        let call = try input()
        _ = try parent?.activeInput()
        try (call.channelLease?.credential ?? call.directCredential)?.check(call.stateDirectory)
        return call
    }

    package func owner() throws -> OwnerCredential {
        let input = try input()
        guard let credential = input.channelLease?.credential ?? input.directCredential,
            let directory = input.stateDirectory
        else { throw NodeError.unavailable }
        try credential.check(directory)
        return credential
    }

    func resolve<N, T>(_ key: StateKey<N, T>) throws -> (StateCell<T>, OwnerCredential?) {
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
        guard !cell.committing else {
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
}
