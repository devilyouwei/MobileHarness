import Foundation
import FunctionContracts

/// Process-wide ownership shared by Actions, Tools and host lifecycle operations.
public actor ResourceCoordinator {
    public enum State: Sendable, Equatable {
        case unlocked
        case locked(ExecutionOwner?)
    }
    private enum HoldingKind: Equatable {
        case lease(String)
        case use(String)
        case handoff(String)
    }
    private struct Holding {
        let owner: ExecutionOwner?
        let kind: HoldingKind
    }
    private struct LeaseRecord {
        var lease: ResourceLease
        let scope: Set<ResourceID>
        let revoke: @Sendable (Set<ResourceID>) async -> Void
    }
    private struct Use {
        let resources: Set<ResourceID>
        let scope: Set<ResourceID>
        let owner: ExecutionOwner?
        let leaseID: String?
        let cancel: @Sendable () -> Void
        let join: @Sendable () async -> Void
    }
    private struct Cleanup {
        let resources: Set<ResourceID>
        let retiredUses: Set<String>
        var nextOwner: ExecutionOwner?
        var waiting = true
        var finished = false
        var observers = 0
        let task: Task<CleanupResult, Never>
    }
    private enum CleanupResult: Sendable {
        case success
        case failure(any Error)
    }
    private let admission: ActionsAdmission?
    private let definitions: [ResourceID: ResourceDefinition]
    // The sole authority for occupancy; leases/uses/cleanups retain lifecycle metadata only.
    private var holdings: [ResourceID: Holding] = [:]
    private var leases: [String: LeaseRecord] = [:]
    private var uses: [String: Use] = [:]
    private var cleanups: [String: Cleanup] = [:]
    private struct ReleaseWaiter {
        let resource: ResourceID
        let signal: AsyncStream<Void>.Continuation
    }
    private var releaseWaiters: [UUID: ReleaseWaiter] = [:]
    private var expiry: Task<Void, Never>?
    private var closed = false
    public private(set) var cleanupFailure: NativeCleanupFailure?

    public func stateSnapshot() async throws -> ExecutionRuntimeFacts {
        try Task.checkCancellation()
        return ExecutionRuntimeFacts(
            path: "actions.resources",
            runtime: [
                "holdings": .count(holdings.count), "leases": .count(leases.count),
                "uses": .count(uses.count), "cleanups": .count(cleanups.count),
                "scheduledWaiters": .count(releaseWaiters.count),
                "closed": .flag(closed),
            ], cleanupFailed: cleanupFailure != nil)
    }
    public init(definitions: [ResourceDefinition], admission: ActionsAdmission? = nil) throws {
        self.admission = admission
        guard definitions.count <= ExecutionLimits.Resources.definitions else {
            throw ResourceError.invalidDefinition
        }
        var catalog: [ResourceID: ResourceDefinition] = [:]
        for definition in definitions {
            guard !definition.id.rawValue.isEmpty,
                definition.id.rawValue.utf8.count <= ExecutionLimits.Resources.resourceIDBytes,
                definition.allowedOwners.count <= ExecutionLimits.Resources.ownerBindingsPerDefinition,
                catalog[definition.id] == nil,
                definition.executionGroup.map({
                    !$0.rawValue.isEmpty && $0.rawValue.utf8.count <= ExecutionLimits.Resources.executionGroupIDBytes
                }) ?? true,
                definition.preempts.count <= ExecutionLimits.Resources.preemptingOwnersPerDefinition,
                definition.preempts.allSatisfy({
                    $0.value.count <= ExecutionLimits.Resources.preemptedOwnersPerBinding && !$0.value.contains($0.key)
                })
            else { throw ResourceError.invalidDefinition }
            catalog[definition.id] = definition
        }
        self.definitions = catalog
    }

    deinit { expiry?.cancel() }

    public func snapshot() -> [ResourceID: State] {
        Dictionary(
            uniqueKeysWithValues: definitions.keys.map { id in
                (id, holdings[id].map { .locked($0.owner) } ?? .unlocked)
            })
    }
    /// A stable lease or an unoccupied resource has no transient handoff to await.
    /// This does not establish device completion or release of another owner's lease.
    public func isSettled(_ resource: ResourceID) -> Bool {
        guard definitions[resource] != nil else { return false }
        guard let holding = holdings[resource] else { return true }
        guard case .lease(let token) = holding.kind, let record = leases[token] else { return false }
        return record.scope.allSatisfy { holdings[$0]?.kind == .lease(token) }
    }
    public func runInCurrentContext<Value: Sendable>(
        resources: Set<ResourceID>,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let owner = ResourceExecutionContext.owner
        let lease = owner.flatMap { self.lease(for: $0, resources: resources) }
        return try await run(resources: resources, owner: owner, lease: lease, operation: operation)
    }
    public func activeCleanupCount() -> Int { cleanups.count }

    public func validate(resources: Set<ResourceID>, owner: ExecutionOwner?, lease: ResourceLease?) throws {
        try validate(resources: resources, owner: owner, lease: lease, admitting: false)
    }

    /// Later Actions from the reserved takeover owner may enter the existing bounded Channel.
    public func validateAdmission(resources: Set<ResourceID>, owner: ExecutionOwner?, lease: ResourceLease?) throws {
        try validate(resources: resources, owner: owner, lease: lease, admitting: true)
    }

    private func validate(
        resources: Set<ResourceID>, owner: ExecutionOwner?, lease: ResourceLease?, admitting: Bool
    ) throws {
        guard !closed else { throw ResourceError.shutdown }
        try admission?.check()
        guard resources.count <= FunctionContractLimits.resourcesPerInvocation else {
            throw ResourceError.capacityExceeded
        }
        for id in resources {
            guard let definition = definitions[id] else { throw ResourceError.unknownResource }
            if definition.requiresLease && lease == nil { throw ResourceError.staleLease }
        }
        if let lease {
            guard let record = leases[lease.id], record.lease.owner == owner, lease.owner == owner,
                record.lease.resources == lease.resources, record.lease.deadline > .now,
                resources.isSubset(of: record.lease.resources),
                record.scope.allSatisfy({ holdings[$0]?.kind == .lease(lease.id) })
            else { throw ResourceError.staleLease }
        }
        for id in executionScope(resources) {
            guard let holding = holdings[id] else { continue }
            switch holding.kind {
            case .lease(let token):
                guard lease?.id == token else { throw ResourceError.staleLease }
            case .use:
                // Actual use conflicts/preemption are decided atomically by run. Admission
                // preserves accepted Channel work, rather than creating a second lock queue.
                break
            case .handoff(let token):
                guard admitting, let owner, cleanups[token]?.nextOwner == owner, lease == nil,
                    resources.allSatisfy({ definitions[$0]?.requiresLease == false })
                else { throw ResourceError.busy }
            }
        }
    }

    public func lease(for owner: ExecutionOwner, resources: Set<ResourceID>) -> ResourceLease? {
        guard !resources.isEmpty else { return nil }
        return leases.values.first { record in
            record.lease.owner == owner && resources.isSubset(of: record.lease.resources)
                && record.scope.allSatisfy { holdings[$0]?.kind == .lease(record.lease.id) }
        }?.lease
    }

    /// Explicit lease takeover keeps its existing owner permissions and revocation policy.
    public func acquire(
        resources requested: Set<ResourceID>, owner: ExecutionOwner, duration: Duration,
        revoke: @escaping @Sendable (Set<ResourceID>) async -> Void
    ) async throws -> ResourceLease {
        try Task.checkCancellation()
        guard !closed else { throw ResourceError.shutdown }
        try admission?.check()
        try validateDuration(duration)
        guard !requested.isEmpty, requested.count <= ExecutionLimits.Resources.maximumResourcesPerLeaseRequest else {
            throw ResourceError.capacityExceeded
        }
        for id in requested {
            guard let definition = definitions[id] else { throw ResourceError.unknownResource }
            guard definition.allowedOwners.contains(owner.endpoint) else { throw ResourceError.unauthorized }
        }
        let affected = cleanupScope(executionScope(requested))
        try checkNoHandoff(affected)
        let victims = leases.values.filter { !$0.scope.isDisjoint(with: affected) }
        guard leases.count - victims.count < ExecutionLimits.Resources.activeLeases,
            cleanups.count < ExecutionLimits.Resources.retainedCleanupAttempts
        else { throw ResourceError.capacityExceeded }
        for victim in victims { leases[victim.lease.id] = nil }
        scheduleExpiry()
        let token = try await clean(affected, nextOwner: owner) { ids in
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await revoke(ids) }
                for victim in victims { group.addTask { await victim.revoke(ids) } }
            }
        }
        defer { finishHandoff(token) }
        try Task.checkCancellation()
        guard !closed else { throw ResourceError.shutdown }
        try admission?.check()
        let lease = ResourceLease(
            id: UUID().uuidString, owner: owner, resources: requested, deadline: .now.advanced(by: duration))
        let scope = executionScope(requested)
        finishHandoff(token)
        for id in scope { holdings[id] = Holding(owner: owner, kind: .lease(lease.id)) }
        leases[lease.id] = LeaseRecord(lease: lease, scope: scope, revoke: revoke)
        scheduleExpiry()
        return lease
    }

    public func renew(_ lease: ResourceLease, owner: ExecutionOwner, duration: Duration) throws -> ResourceLease {
        try Task.checkCancellation()
        guard !closed else { throw ResourceError.shutdown }
        try admission?.check()
        try validateDuration(duration)
        guard var record = leases[lease.id], record.lease.owner == owner, lease.owner == owner,
            record.lease.resources == lease.resources, record.lease.deadline > .now,
            record.scope.allSatisfy({ holdings[$0]?.kind == .lease(lease.id) })
        else { throw ResourceError.staleLease }
        record.lease = ResourceLease(
            id: lease.id, owner: owner, resources: lease.resources, deadline: .now.advanced(by: duration))
        leases[lease.id] = record
        scheduleExpiry()
        return record.lease
    }

    public func release(_ lease: ResourceLease, owner: ExecutionOwner) async throws {
        guard let record = leases[lease.id], record.lease.owner == owner, lease.owner == owner,
            record.lease.resources == lease.resources,
            record.scope.allSatisfy({ holdings[$0]?.kind == .lease(lease.id) })
        else { throw ResourceError.staleLease }
        let scope = cleanupScope(record.scope)
        try checkNoHandoff(scope)
        guard cleanups.count < ExecutionLimits.Resources.retainedCleanupAttempts else {
            throw ResourceError.capacityExceeded
        }
        leases[lease.id] = nil
        scheduleExpiry()
        let token = try await clean(scope, nextOwner: nil, revoke: record.revoke)
        finishHandoff(token)
    }

    public func run<Value: Sendable>(
        resources: Set<ResourceID>, owner: ExecutionOwner?, lease: ResourceLease?, scheduled: Bool = false,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        try validate(resources: resources, owner: owner, lease: lease)
        if scheduled, resources.count == 1, let resource = resources.first,
            definitions[resource]?.waitsForScheduledUse == true
        {
            while case .use = holdings[resource]?.kind {
                guard releaseWaiters.count < ExecutionLimits.Resources.activeUses else {
                    throw ResourceError.capacityExceeded
                }
                let id = UUID()
                let signal = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
                releaseWaiters[id] = ReleaseWaiter(resource: resource, signal: signal.continuation)
                var iterator = signal.stream.makeAsyncIterator()
                _ = await iterator.next()
                releaseWaiters[id] = nil
                try Task.checkCancellation()
                try validate(resources: resources, owner: owner, lease: lease)
            }
        }
        guard uses.count < ExecutionLimits.Resources.activeUses else { throw ResourceError.capacityExceeded }
        let scope = executionScope(resources)
        let victims = uses.values.filter { !$0.scope.isDisjoint(with: scope) }
        if !victims.isEmpty {
            guard lease == nil, let owner,
                victims.allSatisfy({ victim in
                    guard victim.leaseID == nil, let previous = victim.owner else { return false }
                    return resources.allSatisfy {
                        definitions[$0]?.preempts[owner.endpoint]?.contains(previous.endpoint) == true
                    }
                })
            else { throw ResourceError.busy }
            let affected = cleanupScope(scope)
            try checkNoHandoff(affected)
            guard
                affected.allSatisfy({ id in
                    if case .lease = holdings[id]?.kind { return false }
                    return true
                })
            else { throw ResourceError.busy }
            let token = try await clean(affected, nextOwner: owner, revoke: { _ in })
            // No suspension between retiring this handoff and installing the new writer.
            finishHandoff(token)
            try Task.checkCancellation()
            try validate(resources: resources, owner: owner, lease: lease)
        }
        let id = UUID().uuidString
        let permit = ResourceExecutionPermit { [self] requested in
            try Task.checkCancellation()
            do { try await validateUse(id, resources: requested) } catch {
                try Task.checkCancellation()
                throw error
            }
            try Task.checkCancellation()
        }
        let task = Task { [admission] in
            try Task.checkCancellation()
            try admission?.check()
            let value = try await ResourceExecutionContext.$owner.withValue(owner) {
                try await ResourceExecutionContext.$held.withValue(resources) {
                    try await ResourceExecutionContext.$permit.withValue(permit) { try await operation() }
                }
            }
            if (value as? any ExecutionFailurePreserving)?.hasExecutionFailure != true { try Task.checkCancellation() }
            return value
        }
        uses[id] = Use(
            resources: resources, scope: scope, owner: owner, leaseID: lease?.id,
            cancel: { task.cancel() }, join: { _ = await task.result })
        if lease == nil {
            for resource in scope { holdings[resource] = Holding(owner: owner, kind: .use(id)) }
        }
        defer { finishUse(id) }
        return try await withTaskCancellationHandler {
            let value = try await task.value
            if (value as? any ExecutionFailurePreserving)?.hasExecutionFailure == true { return value }
            try Task.checkCancellation()
            try validateUse(id, resources: resources)
            return value
        } onCancel: {
            task.cancel()
        }
    }

    private func validateUse(_ id: String, resources: Set<ResourceID>) throws {
        guard !closed else { throw ResourceError.shutdown }
        guard let use = uses[id], resources.isSubset(of: use.resources),
            use.scope.allSatisfy({ holdings[$0]?.kind == (use.leaseID.map { .lease($0) } ?? .use(id)) })
        else { throw ResourceError.staleUse }
        if let token = use.leaseID {
            guard let lease = leases[token]?.lease, lease.deadline > .now else { throw ResourceError.staleLease }
        }
    }

    private func finishUse(_ id: String) {
        guard let use = uses.removeValue(forKey: id) else { return }
        for resource in use.scope where holdings[resource]?.kind == .use(id) { holdings[resource] = nil }
        for waiter in releaseWaiters.values where use.scope.contains(waiter.resource) {
            waiter.signal.finish()
        }
    }

    private func executionScope(_ resources: Set<ResourceID>) -> Set<ResourceID> {
        let groups = Set(resources.compactMap { definitions[$0]?.executionGroup })
        return resources.union(
            definitions.values.compactMap { definition in
                guard let group = definition.executionGroup, groups.contains(group) else { return nil }
                return definition.id
            })
    }

    // A multi-resource execution/lease is retired as a whole, including shared writer siblings.
    private func cleanupScope(_ resources: Set<ResourceID>) -> Set<ResourceID> {
        var scope = resources
        while true {
            let previous = scope
            for use in uses.values where !use.scope.isDisjoint(with: scope) { scope.formUnion(use.scope) }
            for record in leases.values where !record.scope.isDisjoint(with: scope) { scope.formUnion(record.scope) }
            if scope == previous { return scope }
        }
    }

    private func checkNoHandoff(_ resources: Set<ResourceID>) throws {
        for id in resources { if case .handoff = holdings[id]?.kind { throw ResourceError.busy } }
    }

    public func close(endpoint: String, incarnation: String) async throws {
        try await close { $0.endpoint == endpoint && $0.incarnation == incarnation }
    }

    public func close(sessionID: String) async throws {
        try await close { $0.sessionID == sessionID }
    }

    private func close(where matches: (ExecutionOwner) -> Bool) async throws {
        let owned = Set(holdings.compactMap { id, holding in holding.owner.map(matches) == true ? id : nil })
        let scope = cleanupScope(owned)
        let handoffs = Set(
            scope.compactMap { id -> String? in
                if case .handoff(let token) = holdings[id]?.kind { return token }
                return nil
            })
        var errors: [any Error] = []
        var joins: [(String, Task<CleanupResult, Never>)] = []
        for token in handoffs {
            guard let cleanup = cleanups[token] else { continue }
            guard cleanup.observers < ExecutionLimits.Resources.cleanupObservers else {
                errors.append(ResourceError.capacityExceeded)
                continue
            }
            cleanups[token]?.observers += 1
            joins.append((token, cleanup.task))
        }
        let remaining = scope.filter {
            if case .handoff = holdings[$0]?.kind { return false }
            return true
        }
        if !remaining.isEmpty {
            do {
                guard cleanups.count < ExecutionLimits.Resources.retainedCleanupAttempts else {
                    throw ResourceError.capacityExceeded
                }
                let selected = leases.values.filter { !$0.scope.isDisjoint(with: remaining) }
                for record in selected { leases[record.lease.id] = nil }
                if !selected.isEmpty { scheduleExpiry() }
                let token = try await clean(remaining, nextOwner: nil) { _ in
                    await withTaskGroup(of: Void.self) { group in
                        for record in selected { group.addTask { await record.revoke(record.scope) } }
                    }
                }
                finishHandoff(token)
            } catch { errors.append(error) }
        }
        for (token, task) in joins {
            if case .failure(let error) = await task.value { errors.append(error) }
            cleanups[token]?.observers -= 1
        }
        if !errors.isEmpty {
            let failure = NativeCleanupFailure(errors: errors.flatMap { ($0 as? NativeCleanupFailure)?.errors ?? [$0] })
            cleanupFailure = cleanupFailure ?? failure
            throw failure
        }
    }

    /// Container lifecycle joins real cleanup and preserves native stop errors.
    func closeLifecycle(permanently: Bool) async throws {
        if permanently { closed = true }
        let expiring = expiry
        expiring?.cancel()
        expiry = nil
        var errors: [any Error] = []
        let active = Array(uses.values)
        for use in active { use.cancel() }
        let existing = cleanups.map { ($0.key, $0.value.task) }
        for record in Array(leases.values) {
            if record.scope.contains(where: {
                if case .handoff = holdings[$0]?.kind { return true }
                return false
            }) {
                leases[record.lease.id] = nil
                continue
            }
            do { try await release(record.lease, owner: record.lease.owner) } catch { errors.append(error) }
        }
        let remaining = Set(
            holdings.keys.filter {
                if case .handoff = holdings[$0]?.kind { return false }
                return true
            })
        if !remaining.isEmpty {
            do {
                let token = try await clean(cleanupScope(remaining), nextOwner: nil, revoke: { _ in })
                finishHandoff(token)
            } catch { errors.append(error) }
        }
        for (id, task) in existing {
            if case .failure(let error) = await task.value { errors.append(error) }
            finishHandoff(id)
        }
        for use in active { await use.join() }
        await expiring?.value
        if !errors.isEmpty {
            let failure = NativeCleanupFailure(errors: (cleanupFailure?.errors ?? []) + errors)
            cleanupFailure = cleanupFailure ?? failure
            throw failure
        }
        if let cleanupFailure { throw cleanupFailure }
    }

    /// Standalone compatibility entry point; lifecycle failures remain observable.
    public func shutdown() async {
        do { try await closeLifecycle(permanently: true) } catch {
            if cleanupFailure == nil {
                cleanupFailure = NativeCleanupFailure(errors: [error])
            }
        }
    }

    private func validateDuration(_ duration: Duration) throws {
        guard duration > .zero, duration <= ExecutionLimits.Resources.maximumLeaseDuration else {
            throw ResourceError.invalidDuration
        }
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = nil
        guard !closed, let deadline = leases.values.map({ $0.lease.deadline }).min() else { return }
        expiry = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: max(deadline, .now.advanced(by: .milliseconds(10)))) } catch {
                return
            }
            await self?.expireLeases()
        }
    }

    private func expireLeases() async {
        expiry = nil
        for record in leases.values.filter({ $0.lease.deadline <= .now }) {
            guard leases[record.lease.id]?.lease.deadline == record.lease.deadline else { continue }
            do { try await release(record.lease, owner: record.lease.owner) } catch {
                cleanupFailure = cleanupFailure ?? NativeCleanupFailure(errors: [error])
            }
        }
        scheduleExpiry()
    }

    /// Joins revocation, native stops and prior uses. Success leaves the handoff reserved for the caller.
    private func clean(
        _ resources: Set<ResourceID>, nextOwner: ExecutionOwner?,
        revoke: @escaping @Sendable (Set<ResourceID>) async -> Void
    ) async throws -> String {
        guard cleanups.count < ExecutionLimits.Resources.retainedCleanupAttempts else {
            throw ResourceError.capacityExceeded
        }
        try checkNoHandoff(resources)
        let selected = uses.filter { !$0.value.scope.isDisjoint(with: resources) }
        let active = Array(selected.values)
        let stops = resources.compactMap { definitions[$0]?.stop }
        let id = UUID().uuidString
        for resource in resources {
            holdings[resource] = Holding(owner: holdings[resource]?.owner ?? nextOwner, kind: .handoff(id))
        }
        for use in active { use.cancel() }
        let pair = AsyncStream<CleanupResult>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let task = Task {
            // Collect stop errors without cancelling sibling stop/join tasks. An error is an
            // outcome for this request, not proof that a completed writer remains occupied.
            let result: CleanupResult = await withTaskGroup(of: CleanupResult.self) { group in
                group.addTask {
                    await revoke(resources)
                    return .success
                }
                for stop in stops {
                    group.addTask {
                        do {
                            try await stop()
                            return .success
                        } catch { return .failure(error) }
                    }
                }
                for use in active {
                    group.addTask {
                        await use.join()
                        return .success
                    }
                }
                var errors: [any Error] = []
                for await value in group {
                    if case .failure(let error) = value { errors.append(error) }
                }
                guard let primary = errors.first else { return .success }
                if errors.count == 1 { return .failure(primary) }
                return .failure(
                    NativeCleanupFailure(errors: errors))
            }
            self.cleanupFinished(id, result: result)
            pair.continuation.yield(result)
            pair.continuation.finish()
            return result
        }
        cleanups[id] = Cleanup(resources: resources, retiredUses: Set(selected.keys), nextOwner: nextOwner, task: task)
        let acknowledgment = Task {
            var iterator = pair.stream.makeAsyncIterator()
            return await iterator.next()
        }
        switch await acknowledgment.value {
        case .success: return id
        case .failure(let error):
            abandonHandoff(id)
            throw error
        case nil:
            abandonHandoff(id)
            throw CancellationError()
        }
    }

    private func abandonHandoff(_ id: String) {
        guard var cleanup = cleanups[id] else { return }
        cleanup.waiting = false
        cleanup.nextOwner = nil
        cleanups[id] = cleanup
        if cleanup.finished { finishHandoff(id) }
    }

    private func cleanupFinished(_ id: String, result: CleanupResult) {
        guard var cleanup = cleanups[id] else { return }
        // Native writers have joined even if their run callers have not resumed yet. Retire
        // these exact identities now so lifecycle closure cannot mistake them for a new owner.
        for use in cleanup.retiredUses { finishUse(use) }
        cleanup.finished = true
        cleanups[id] = cleanup
        if !cleanup.waiting { finishHandoff(id) }
    }

    private func finishHandoff(_ id: String) {
        guard let cleanup = cleanups[id], cleanup.finished else { return }
        for resource in cleanup.resources where holdings[resource]?.kind == .handoff(id) { holdings[resource] = nil }
        cleanups[id] = nil
    }
}
