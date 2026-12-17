import Foundation

public struct ExecutionBoundary: Sendable {
    public let batchID: String
    public let scope: CallScope

    public init(batchID: String, scope: CallScope) {
        self.batchID = batchID
        self.scope = scope
    }
}

public struct ExecutionSettlement: Sendable {
    private let task: Task<Void, any Error>

    public init(task: Task<Void, any Error>) {
        self.task = task
    }

    public func wait() async throws { try await task.value }
}

/// Endpoint-identity check and feedback exit supplied by application composition.
public struct ActionExecutionFeedback: Sendable {
    public let validate: @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void
    public let deliver: @Sendable (ExecutionResult) async -> ActionResultDelivery
    public let deliverControl: @Sendable (ActionControlFeedback) async -> ActionResultDelivery
    public let deliverStart: @Sendable (ExecutionStart) async -> ActionResultDelivery
    public init(
        validate: @escaping @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void = { _, _ in },
        deliver: @escaping @Sendable (ExecutionResult) async -> ActionResultDelivery,
        deliverStart: @escaping @Sendable (ExecutionStart) async -> ActionResultDelivery,
        deliverControl: @escaping @Sendable (ActionControlFeedback) async -> ActionResultDelivery = { _ in .closed }
    ) {
        self.validate = validate
        self.deliver = deliver
        self.deliverStart = deliverStart
        self.deliverControl = deliverControl
    }
}

/// App-injected management of actions, resources, and joined cleanup.
public protocol ActionExecutionManagement: Sendable {
    func finish(scope: ExecutionScope, source: ExecutionSource) async throws
    func cancel(scope: ExecutionScope, source: ExecutionSource) async
    func cancel(sessionID: String) async
    /// Joins selected work and returns whether its native cleanup was confirmed.
    @discardableResult func cancel(endpoint: String, incarnation: String, sessionID: String?) async -> Bool
    func finishBatchDelivery(_ batchID: String, owner: ExecutionOwner) async throws
    func executionSnapshot() async -> ActionExecutionSnapshot
    func lease(for owner: ExecutionOwner, resources: Set<ResourceID>) async -> ResourceLease?
    func acquireLease(resources: Set<ResourceID>, owner: ExecutionOwner, duration: Duration) async throws
        -> ResourceLease
    func renewLease(_ lease: ResourceLease, owner: ExecutionOwner, duration: Duration) async throws -> ResourceLease
    func releaseLease(_ lease: ResourceLease, owner: ExecutionOwner) async throws
    func closeResources(endpoint: String, incarnation: String) async throws
    func closeResources(sessionID: String) async throws
}

/// Actions-owned execution and the corresponding caller port.
public protocol ActionScheduling: ActionExecutionManagement {
    /// Trusted host operation. Submit the returned generation with calls from this owner.
    func acquireRootChannel(for owner: ExecutionOwner) throws -> UUID
    func scopeBoundary(
        _ boundary: ExecutionBoundary, owner: ExecutionOwner
    ) async throws -> ExecutionSettlement?
    func control(_ control: ActionControl, owner: ExecutionOwner) async throws -> ActionControlReceipt?
    func enqueue(invocation: ScheduledAction) async throws -> String
}

public protocol DirectNodeExecuting: Sendable {
    func execute(_ input: FunctionInvocation, owner: ExecutionOwner) async throws -> ActionCompletion
}

public protocol ActionExecutionEngine: ActionScheduling, DirectNodeExecuting {}

extension DirectNodeExecuting {
    package func invokeNode(
        _ request: FunctionRequest, output: NodeOutput, owner: ExecutionOwner, context: ActionExecutionContext,
        executionID: String, attachment: (any Sendable)?, roundID: String? = nil, dependencies: ChannelBindings? = nil,
        credential: OwnerCredential? = nil,
        task: (@Sendable (TaskMutation, any FunctionInput) async throws -> Void)? = nil
    ) async throws -> ActionCompletion {
        var input = FunctionInvocation(
            call: request, context: context, executionID: executionID, results: output, attachment: attachment,
            executionOwner: owner, roundID: roundID)
        input.directCredential = credential
        input.directTask = task
        input.directBindings = dependencies
        return try await execute(input, owner: owner)
    }
}

public protocol ActionExecutionHost: ActionExecutionEngine {
    /// Binds once; a second binding fails so results retain a single delivery owner.
    func bindFeedback(_ binding: ActionExecutionFeedback) throws
}

extension ActionExecutionManagement {
    /// Join execution and delivery even when unwinding a malformed scope or a failed closing phase.
    public func settleBatch(_ id: String, owner: ExecutionOwner) async throws {
        do {
            try await finish(scope: .batch(id), source: .endpoint(owner))
        } catch let primary {
            await cancel(scope: .batch(id), source: .endpoint(owner))
            do { try await finishBatchDelivery(id, owner: owner) } catch let secondary {
                // The ledger also records the scope's unconfirmed cleanup. Keep the original detail once.
                let extra =
                    (secondary as? NativeCleanupFailure)?.errors.filter {
                        ($0 as? ActionSchedulingError) != .cleanupUnconfirmed || !(primary is NativeCleanupFailure)
                    } ?? [secondary]
                if !extra.isEmpty {
                    throw NativeCleanupFailure(
                        errors: ((primary as? NativeCleanupFailure)?.errors ?? [primary]) + extra)
                }
            }
            throw primary
        }
        try await finishBatchDelivery(id, owner: owner)
    }
}

extension ActionScheduling {
    public func scopeBoundary(
        _ boundary: ExecutionBoundary, owner: ExecutionOwner
    ) async throws -> ExecutionSettlement? {
        guard boundary.scope == .end else { return nil }
        return ExecutionSettlement(
            task: Task {
                try await self.settleBatch(boundary.batchID, owner: owner)
            })
    }

    public func control(_ control: ActionControl, owner: ExecutionOwner) async throws -> ActionControlReceipt? {
        .init(control, status: .unsupported)
    }
}
