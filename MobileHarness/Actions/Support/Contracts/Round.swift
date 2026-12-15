import Foundation

public struct NodeExecution<Output: Sendable>: Sendable {
    public let id: String
    fileprivate let output: NodeOutput
    fileprivate let engine: any ActionScheduling
    fileprivate let owner: ExecutionOwner

    public func wait() async throws -> Output {
        try output.decode(await output.wait(), as: Output.self)
    }
    private func send(_ command: ActionControl.Command) async throws {
        let number = output.controlSequence.withLock {
            $0 += 1
            return $0
        }
        let request = ActionControl(executionID: id, controlSequence: number, command: command)
        guard let receipt = try await engine.control(request, owner: owner) else { throw NodeError.unsupported }
        guard [.accepted, .applied, .alreadyInState].contains(receipt.status) else { throw NodeError.control(receipt) }
    }
    public func pause() async throws { try await send(.pause) }
    public func resume() async throws { try await send(.resume) }
    public func cancel() async throws { try await send(.cancel) }
}

public final class Round: Sendable {
    public let id: String
    public let batchID: String
    public let owner: ExecutionOwner
    public let inputID: String
    public let rootChannelID: UUID
    public let startedAt: ContinuousClock.Instant = .now
    private let context: ActionExecutionContext
    private let revision: UUID
    private let bindings: ChannelLease
    private let validate: @Sendable () throws -> Void
    private let engine: any ActionScheduling
    private let retireBody: @Sendable (Round) -> Void

    init(
        id: String, batchID: String, channelID: UUID, owner: ExecutionOwner, context: ActionExecutionContext,
        revision: UUID, bindings: ChannelLease, validate: @escaping @Sendable () throws -> Void,
        engine: any ActionScheduling, retire: @escaping @Sendable (Round) -> Void
    ) {
        self.id = id
        self.batchID = batchID
        self.owner = owner
        self.inputID = context.inputID
        self.revision = revision
        self.bindings = bindings
        self.validate = validate
        self.rootChannelID = channelID
        self.context = context
        self.engine = engine
        self.retireBody = retire
    }

    fileprivate func retire() { retireBody(self) }
    private let gate = RoundGate()
    fileprivate let collected = RoundResults()
    /// Partial evidence for interrupted or failed delivery. Never used to declare success.
    package var completedExecutions: [ExecutionResult] { collected.completed }
    public var events: AsyncThrowingStream<RoundEvent, any Error> { collected.events(self) }
    @discardableResult package func push(_ scheduled: ScheduledAction) async throws -> Result<
        ActionCompletion, any Error
    >? {
        try await admit(scheduled).promptResult
    }

    private func admit(_ scheduled: ScheduledAction) async throws -> Admission {
        guard scheduled.owner == owner, scheduled.envelope.inputID == inputID,
            scheduled.envelope.batchID == batchID
        else { throw NodeError.invalidRound }
        try validate()
        guard scheduled.call.actionPath.isValid else { throw ActionExecutionError.invalidInvocation }
        var request = scheduled.usingRootChannel(rootChannelID)
        request.roundResults = collected
        request.execution.channelLease = bindings
        request.execution.roundID = id
        return try await gate.admit(request, engine: engine, bindings: bindings, validate: validate)
    }

    private func submit<T>(_ call: FunctionRequest, scope: CallScope? = nil) async throws
        -> NodeExecution<T>
    {
        let output = NodeOutput()
        let envelope = ExecutionEnvelope(
            schedulingScope: .batch(batchID), callID: UUID().uuidString, context: context,
            invocationSnapshot: try ActionInvocationSnapshot(call))
        let scheduled = try ScheduledAction(envelope: envelope, call: call, owner: owner, results: output, scope: scope)
        let admission = try await admit(scheduled)
        guard let slot = admission.output else { throw NodeError.missingValue }
        return NodeExecution(id: admission.id, output: slot, engine: engine, owner: owner)
    }

    @discardableResult public func push<N, T>(_ request: NodeRequest<N, T>) async throws
        -> NodeExecution<T>
    {
        guard request.call.actionPath.nodePath == N.path else { throw NodeError.unavailable }
        return try await submit(request.call)
    }

    @discardableResult public func push(_ request: ResolvedAction) async throws -> NodeExecution<
        ActionCompletion
    > {
        guard request.member.node.generation == revision else { throw NodeError.staleReference }
        return try await submit(request.request, scope: request.scope)
    }

    public func end() async throws -> RoundSettlement {
        return try await gate.end(self, engine: engine)
    }

    public func cancel() async throws {
        try await gate.cancel(self, engine: engine)
    }
}

public struct RoundSettlement: Sendable {
    public let round: Round
    fileprivate let joined: Task<Void, Never>
    public func results() async throws -> RoundResult {
        _ = await joined.value
        return try round.collected.result(round)
    }
    public func wait() async throws { _ = try await results() }
}

private struct Admission: Sendable {
    let id: String
    let output: NodeOutput?
    let promptResult: Result<ActionCompletion, any Error>?
}

/// Reserve the admission position before yielding. End closes admission and joins the reserved tail before sealing.
private actor RoundGate {
    private var admitting = false
    private var queued: [CheckedContinuation<Void, Never>] = []
    private var drain: [CheckedContinuation<Void, Never>] = []
    private var groups: [(path: ActionIdentifier, admission: Admission)] = []
    private var joined: Task<Void, Never>?
    private var cancellation: Task<Void, any Error>?

    private func waitForAdmissions() async {
        if admitting { await withCheckedContinuation { drain.append($0) } }
    }

    private func advance() {
        if !queued.isEmpty {
            queued.removeFirst().resume()
            return
        }
        admitting = false
        for waiter in drain { waiter.resume() }
        drain.removeAll()
    }

    func admit(
        _ request: ScheduledAction, engine: any ActionScheduling, bindings: ChannelLease,
        validate: @Sendable () throws -> Void
    ) async throws -> Admission {
        guard cancellation == nil, joined == nil else { throw NodeError.invalidRound }
        guard queued.count + 1 < FunctionContractLimits.roundAdmissions else { throw NodeError.capacity }
        try Task.checkCancellation()
        if admitting { await withCheckedContinuation { queued.append($0) } } else { admitting = true }
        defer { advance() }
        try Task.checkCancellation()
        guard cancellation == nil else { throw CancellationError() }
        try validate()
        if try bindings.handles(request.call) {
            guard request.scope == nil, groups.isEmpty, let owner = request.owner, let collected = request.roundResults
            else { throw NodeError.invalidRound }
            try collected.reserve(request)
            let id = request.executionID
            let slot = request.results as? NodeOutput
            let result = Result {
                guard let prompt = try bindings.snapshot().prompt else { throw DependencySlot.prompt.missing }
                collected.started(
                    .init(executionID: id, owner: owner, envelope: request.envelope, path: request.call.actionPath))
                return try prompt.apply(request.call)
            }
            let failure: ExecutionResult.Failure?
            let completion: ActionCompletion
            let status: ExecutionResult.Status
            switch result {
            case .success(let value):
                completion = value
                status = .succeeded
                failure = nil
            case .failure(let error):
                failure =
                    (error as? ActionExecutionFailure)?.executionFailureCode == .missingDependency
                    ? .missingDependency : .handlerFailed
                completion = .report(ActionReport.failureReport(for: error))
                status = .failed
            }
            collected.finished(
                .init(
                    executionID: id, owner: owner, path: request.call.actionPath,
                    envelope: request.envelope, status: status,
                    effect: status == .succeeded ? .contractCompleted : .notStarted,
                    completion: completion, failure: failure,
                    invocation: request.envelope.invocationSnapshot))
            slot?.finish(status: status, completion: completion, failure: failure?.rawValue)
            return Admission(id: id, output: slot, promptResult: result)
        }
        if request.scope == .end {
            guard let group = groups.last, group.path == request.call.actionPath else {
                throw ActionSchedulingError.invalidSchedule
            }
            _ = try await engine.enqueue(invocation: request)
            groups.removeLast()
            return group.admission
        }
        guard let collected = request.roundResults else { throw NodeError.invalidRound }
        try collected.reserve(request)
        let id: String
        do { id = try await engine.enqueue(invocation: request) } catch {
            collected.rollback(request)
            throw error
        }
        let admission = Admission(id: id, output: request.results as? NodeOutput, promptResult: nil)
        if request.scope == .start { groups.append((request.call.actionPath, admission)) }
        return admission
    }

    func end(_ round: Round, engine: any ActionScheduling) throws -> RoundSettlement {
        if let joined { return RoundSettlement(round: round, joined: joined) }
        guard cancellation == nil else { throw CancellationError() }
        let join = Task {
            defer { round.retire() }
            await waitForAdmissions()
            if let cancellation {
                _ = await cancellation.result
                return
            }
            do {
                let boundary = ExecutionBoundary(batchID: round.batchID, scope: .end)
                guard let settlement = try await engine.scopeBoundary(boundary, owner: round.owner) else {
                    throw NodeError.invalidRound
                }
                try await settlement.wait()
                if let cancellation { _ = await cancellation.result }
                round.collected.settle(round)
            } catch {
                await engine.cancel(scope: .batch(round.batchID), source: .endpoint(round.owner))
                if let cancellation { _ = await cancellation.result }
                round.collected.settle(round, error: error)
            }
        }
        joined = join
        return RoundSettlement(round: round, joined: join)
    }

    func cancel(_ round: Round, engine: any ActionScheduling) async throws {
        if let cancellation { return try await cancellation.value }
        let task = Task {
            defer { round.retire() }
            await engine.cancel(scope: .batch(round.batchID), source: .endpoint(round.owner))
            await waitForAdmissions()
            do {
                try await engine.finishBatchDelivery(round.batchID, owner: round.owner)
            } catch {
                round.collected.settle(round, error: error)
                throw error
            }
            round.collected.settle(round, cancelled: true)
            do {
                _ = try round.collected.result(round)
            } catch is CancellationError {
                // Endpoint interruption can settle end() first. Its waiter still sees cancellation,
                // but the stop and delivery above have completed and every admission has a terminal.
                return
            }
        }
        cancellation = task
        try await task.value
    }
}
