import Foundation
import FunctionContracts

public actor AgentManager {
    private struct TaskGrant: Sendable {
        let scope: AgentTaskScope
        let admissionID = UUID().uuidString
        let requester: String
        let executor: String
        var owner: ExecutionOwner { .init(agent: scope.executor, incarnation: executor, sessionID: scope.sessionID) }
        var schedulingScopes: Set<ExecutionScope> = []
        var cancelling = false
        var finishing = false
    }
    private var taskGrants: [String: TaskGrant] = [:]
    public func grantReceivedTask(_ scope: AgentTaskScope, sender incarnation: String) throws -> String {
        try validate(scope.requester, incarnation: incarnation, sessionID: scope.sessionID)
        return try grantTask(scope, sender: scope.requester)
    }
    @discardableResult public func grantTask(_ scope: AgentTaskScope, sender: AgentID) throws -> String {
        guard sender == scope.requester, scope.requester != scope.executor,
            taskGrants[scope.id] == nil, taskGrants.count < 32,
            stopping[scope.requester] == nil, stopping[scope.executor] == nil,
            let requester = identities[scope.requester], let executor = identities[scope.executor]
        else { throw CommunicationError.unauthorized }
        try validate(scope.requester, incarnation: requester, sessionID: scope.sessionID)
        try validate(scope.executor, incarnation: executor, sessionID: scope.sessionID)
        if let parentID = scope.parentID, let parent = taskGrants[parentID] {
            try validateTaskInput(parent.scope, agent: scope.requester)
            guard parent.scope.executor == scope.requester else { throw CommunicationError.unauthorized }
            var visited: Set<String> = [scope.id]
            var ancestor: String? = parentID
            while let id = ancestor {
                guard visited.insert(id).inserted else { throw CommunicationError.unauthorized }
                ancestor = taskGrants[id]?.scope.parentID
            }
        }
        let grant = TaskGrant(scope: scope, requester: requester, executor: executor)
        taskGrants[scope.id] = grant
        return grant.admissionID
    }
    private func validatedGrant(_ id: String, agent: AgentID, sessionID: String) throws -> TaskGrant {
        guard let grant = taskGrants[id], grant.scope.sessionID == sessionID,
            agent == grant.scope.executor || agent == grant.scope.requester
        else { throw CommunicationError.scopeClosed }
        try validate(
            agent, incarnation: agent == grant.scope.executor ? grant.executor : grant.requester, sessionID: sessionID)
        return grant
    }
    public func validateTask(_ id: String, agent: AgentID, sessionID: String) throws {
        guard try !validatedGrant(id, agent: agent, sessionID: sessionID).finishing else {
            throw CommunicationError.scopeClosed
        }
    }
    public func beginTaskCompletion(_ scope: AgentTaskScope, executor: AgentID) throws
        -> (admissionID: String, owner: ExecutionOwner, schedulingScopes: Set<ExecutionScope>)
    {
        try validateTask(scope, agent: executor, sessionID: scope.sessionID)
        guard scope.executor == executor, let grant = taskGrants[scope.id], grant.scope == scope else {
            throw CommunicationError.unauthorized
        }
        taskGrants[scope.id]?.finishing = true
        return (grant.admissionID, grant.owner, grant.schedulingScopes)
    }
    public func beginTaskCompletionIfPresent(_ scope: AgentTaskScope, executor: AgentID, incarnation: String) throws
        -> (admissionID: String, owner: ExecutionOwner, schedulingScopes: Set<ExecutionScope>)?
    {
        guard scope.executor == executor else { throw CommunicationError.unauthorized }
        try validate(executor, incarnation: incarnation, sessionID: scope.sessionID)
        guard taskGrants[scope.id] != nil else { return nil }
        return try beginTaskCompletion(scope, executor: executor)
    }
    public func validateTask(_ scope: AgentTaskScope, agent: AgentID, sessionID: String) throws {
        guard let grant = taskGrants[scope.id] else { throw CommunicationError.scopeClosed }
        guard grant.scope == scope else { throw CommunicationError.unauthorized }
        try validateTask(scope.id, agent: agent, sessionID: sessionID)
    }
    public func validateTaskInput(_ scope: AgentTaskScope, agent: AgentID) throws {
        try validateTask(scope, agent: agent, sessionID: scope.sessionID)
        guard taskGrants[scope.id]?.cancelling == false else { throw CommunicationError.scopeClosed }
    }
    public func cancelTask(_ scope: AgentTaskScope, requester: AgentID) throws {
        try validateTask(scope, agent: requester, sessionID: scope.sessionID)
        guard requester == scope.requester else { throw CommunicationError.unauthorized }
        taskGrants[scope.id]?.cancelling = true
    }
    public func taskExecutions(_ scope: AgentTaskScope) throws -> Set<ExecutionScope> {
        let grant = try validatedGrant(scope.id, agent: scope.executor, sessionID: scope.sessionID)
        guard grant.scope == scope else { throw CommunicationError.unauthorized }
        return grant.schedulingScopes
    }
    public func registerExecution(_ schedulingScope: ExecutionScope, scope: AgentTaskScope, agent: AgentID)
        throws
    {
        try validateTaskInput(scope, agent: agent)
        guard agent == scope.executor, var grant = taskGrants[scope.id] else { throw CommunicationError.unauthorized }
        guard grant.schedulingScopes.contains(schedulingScope) || grant.schedulingScopes.count < 32 else {
            throw CommunicationError.capacityExceeded
        }
        grant.schedulingScopes.insert(schedulingScope)
        taskGrants[scope.id] = grant
    }
    public func failTask(
        _ scope: AgentTaskScope, executor: AgentID, incarnation: String, reason: String, admissionID: String? = nil
    ) throws
        -> Set<ExecutionScope>
    {
        let root = try validatedGrant(scope.id, agent: executor, sessionID: scope.sessionID)
        guard admissionID == nil || root.admissionID == admissionID else { throw CommunicationError.scopeClosed }
        guard root.scope == scope, scope.executor == executor, root.executor == incarnation else {
            throw CommunicationError.unauthorized
        }
        taskGrants[scope.id] = nil
        return root.schedulingScopes
    }
    @discardableResult public func retireTask(_ id: String, admissionID: String? = nil) -> Bool {
        if let admissionID, taskGrants[id]?.admissionID != admissionID { return false }
        return taskGrants.removeValue(forKey: id) != nil
    }
    private var identities: [AgentID: String] = [:]
    private var sessions: [AgentID: String] = [:]
    private var registry = AgentRegistry()
    private struct StopObserver: Sendable {
        let cancel: @Sendable (AgentID, String, [String]) async -> Void
        let finished: @Sendable (AgentID, String) async -> Void
    }
    private var stopObservers: [String: StopObserver] = [:]

    public func observeStops(
        id: String, observer: @escaping @Sendable (AgentID, String, [String]) async -> Void,
        finished: @escaping @Sendable (AgentID, String) async -> Void
    ) throws {
        if stopObservers[id] != nil { return }
        guard stopObservers.count < 4 else { throw CommunicationError.capacityExceeded }
        stopObservers[id] = StopObserver(cancel: observer, finished: finished)
    }

    public func removeStopObserver(_ id: String) { stopObservers[id] = nil }
    public init() {}
    public func register(_ agent: any Agent, sessionID: String? = nil) throws {
        guard stopping[agent.descriptor.id] == nil else { throw CommunicationError.scopeClosed }
        try registry.register(agent)
        identities[agent.descriptor.id] = UUID().uuidString
        sessions[agent.descriptor.id] = sessionID
    }
    public func agent(_ id: AgentID) throws -> any Agent {
        try registry.agent(id)
    }
    public func descriptors() -> [AgentDescriptor] {
        registry.all.map(\.descriptor).sorted { $0.id.rawValue < $1.id.rawValue }
    }
    public func start(_ id: AgentID) async throws { try await agent(id).start() }
    public func pause(_ id: AgentID) async throws { try await agent(id).pause() }
    public func resume(_ id: AgentID) async throws { try await agent(id).resume() }
    public func outputIdentity(for producer: any Agent) throws -> String {
        let registered = try agent(producer.descriptor.id)
        guard registered === producer else { throw CommunicationError.staleIncarnation }
        return try identity(producer.descriptor.id)
    }
    public func identity(_ id: AgentID) throws -> String {
        guard let identity = identities[id] else { throw CommunicationError.unavailableTarget }
        return identity
    }
    public func validate(_ id: AgentID, incarnation: String, sessionID: String) throws {
        guard identities[id] == incarnation else { throw CommunicationError.staleIncarnation }
        guard sessions[id].map({ $0 == sessionID }) ?? true else { throw CommunicationError.scopeClosed }
    }
    /// Validate and grant without yielding to incarnation replacement between the two operations.
    public func acquireRootChannel(for owner: ExecutionOwner, execution: any ActionScheduling) throws -> UUID {
        try validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
        return try execution.acquireRootChannel(for: owner)
    }
    private var stopping: [AgentID: Task<Void, Never>] = [:]
    public func stop(_ id: AgentID) async throws {
        if let existing = stopping[id] {
            await existing.value
            return
        }
        let target = try agent(id)
        guard let identity = identities[id] else { return }
        let affected = taskGrants.values.filter { $0.scope.executor == id && $0.executor == identity }
        let cleanup = Task {
            if target is any AgentReportingOnStop { await target.stop() }
            identities[id] = nil
            for grant in affected { _ = retireTask(grant.scope.id, admissionID: grant.admissionID) }
            let observers = Array(stopObservers.values)
            await withTaskGroup(of: Void.self) { group in
                if !(target is any AgentReportingOnStop) { group.addTask { await target.stop() } }
                for observer in observers {
                    group.addTask { await observer.cancel(id, identity, affected.map { $0.scope.id }) }
                }
            }
            for observer in observers { await observer.finished(id, identity) }
        }
        stopping[id] = cleanup
        await cleanup.value
        stopping[id] = nil
    }
    public func remove(_ id: AgentID) async throws {
        try await stop(id)
        registry.remove(id)
        sessions[id] = nil
    }
    public func stopAll() async {
        for agent in registry.all {
            do { try await stop(agent.descriptor.id) } catch {}
        }
    }
}

/// Manager-owned registry; mutations are isolated by AgentManager, not by a second actor.
private struct AgentRegistry {
    private var agents: [AgentID: any Agent] = [:]
    var all: [any Agent] { Array(agents.values) }

    mutating func register(_ agent: any Agent) throws {
        guard agents[agent.descriptor.id] == nil else { throw HarnessError.duplicateAgent }
        guard agents.count < 64 else { throw HarnessError.queueFull }
        agents[agent.descriptor.id] = agent
    }

    mutating func remove(_ id: AgentID) { agents[id] = nil }

    func agent(_ id: AgentID) throws -> any Agent {
        guard let agent = agents[id] else { throw HarnessError.unknownAgent }
        return agent
    }
}

/// A task observer can see peer delivery and local retirement independently.
public enum AgentTaskDiagnostic: Identifiable, Sendable {
    case delivery(SignalTraceRecord)
    case retirement(id: String, task: AgentTaskSignal, owner: ExecutionOwner)

    public var id: String {
        switch self {
        case .delivery(let record): record.id
        case .retirement(let id, _, _): id
        }
    }
}

public struct AgentTaskDiagnosticsSnapshot: Sendable {
    public let revision: UInt64
    public let records: [AgentTaskDiagnostic]
    public let evictedCount: UInt64

    public init(revision: UInt64, records: [AgentTaskDiagnostic], evictedCount: UInt64) {
        self.revision = revision
        self.records = records
        self.evictedCount = evictedCount
    }
}
