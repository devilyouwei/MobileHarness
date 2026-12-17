import Foundation
import FunctionContracts

/// Direct calls share Actions validation/execution while bypassing Channel ordering.
public actor DirectExecutionDispatcher {
    private let validateScope: @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void
    private let executor: ActionsExecutionPort
    private let resources: ResourceCoordinator
    private let admission: ActionsAdmission
    public func stateSnapshot() async throws -> ExecutionRuntimeFacts {
        try Task.checkCancellation()
        return ExecutionRuntimeFacts(
            path: "actions.direct", runtime: ["executing": .count(work.count), "closed": .flag(closed)])
    }
    private struct AdmissionKey: Hashable {
        let owner: ExecutionOwner?
        let executionID: String
        let inputID: String
        let roundID: String?
    }

    private var work: [AdmissionKey: Task<ActionCompletion, any Error>] = [:]
    private var closed = false
    init(
        executor: ActionsExecutionPort, resources: ResourceCoordinator, admission: ActionsAdmission,
        validateScope: @escaping @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void = { _, _ in }
    ) {
        self.validateScope = validateScope
        self.executor = executor
        self.resources = resources
        self.admission = admission
    }
    public func execute(_ request: FunctionInvocation, owner: ExecutionOwner) async throws -> ActionCompletion {
        guard request.context.source == owner.endpoint, request.context.sessionID == owner.sessionID,
            request.executionOwner == nil || request.executionOwner == owner
        else { throw ActionExecutionError.invalidInvocation }
        return try await dispatch(request, owner: owner)
    }

    /// Local Nodes have no endpoint, inherited lease, feedback route or Agent workspace grant.
    package func invokeNative(
        _ call: FunctionRequest, output: NodeOutput, dependencies: ChannelBindings? = nil,
        credential: OwnerCredential? = nil
    )
        async throws -> ActionCompletion
    {
        let id = UUID().uuidString
        var invocation = FunctionInvocation(
            call: call, context: .init(source: "", sessionID: "", inputID: id),
            executionID: id, results: output)
        invocation.directCredential = credential
        invocation.directBindings = dependencies
        return try await dispatch(invocation, owner: nil)
    }

    private func dispatch(_ request: FunctionInvocation, owner: ExecutionOwner?) async throws -> ActionCompletion {
        guard !closed else { throw ActionSchedulingError.shutdown }
        try admission.check()
        guard work.count < ExecutionLimits.concurrentDirectCalls else {
            throw ActionSchedulingError.directCapacityExceeded
        }
        var invocation = FunctionInvocation(
            call: request.call, context: request.context, executionID: request.executionID, results: request.results,
            attachment: request.attachment, executionOwner: owner, roundID: request.roundID)
        invocation.directCredential = request.directCredential
        invocation.directTask = request.directTask
        invocation.directBindings = request.directBindings
        let input = invocation
        let id = AdmissionKey(
            owner: owner, executionID: request.executionID, inputID: request.context.inputID,
            roundID: request.roundID)
        guard work[id] == nil else { throw ActionExecutionError.invalidInvocation }
        let executor = executor
        let resources = resources
        let admission = admission
        let validateScope = validateScope
        let task = ActionTagRuntime.$current.withValue(.init()) {
            Task {
                if let owner { try await validateScope(input, owner) }
                let prepared = try await executor.prepare(input, .tool)
                do {
                    try Task.checkCancellation()
                    try admission.check()
                    try input.checkDependencies(prepared.dependencies)
                    if let owner { try await validateScope(input, owner) }
                    let lease: ResourceLease?
                    if let owner {
                        lease = await resources.lease(for: owner, resources: prepared.resources)
                    } else {
                        lease = nil
                    }
                    let value = try await resources.run(resources: prepared.resources, owner: owner, lease: lease) {
                        try await executor.execute(prepared)
                    }
                    await executor.discard(prepared)
                    return value
                } catch {
                    await executor.discard(prepared)
                    throw error
                }
            }
        }
        work[id] = task
        defer { work[id] = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
    func suspend() async {
        let selected = Array(work.values)
        for task in selected { task.cancel() }
        for task in selected { _ = await task.result }
    }
    func shutdown() async {
        closed = true
        await suspend()
    }
}
