import Foundation
import Synchronization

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
    private let prompt: ChannelPrompt?
    private let validate: @Sendable () throws -> Void
    private let engine: any ActionScheduling
    private let retireBody: @Sendable (Round) -> Void

    fileprivate init(
        id: String, batchID: String, channelID: UUID, owner: ExecutionOwner, context: ActionExecutionContext,
        revision: UUID, prompt: ChannelPrompt?, validate: @escaping @Sendable () throws -> Void,
        engine: any ActionScheduling, retire: @escaping @Sendable (Round) -> Void
    ) {
        self.id = id
        self.batchID = batchID
        self.owner = owner
        self.inputID = context.inputID
        self.revision = revision
        self.prompt = prompt
        self.validate = validate
        self.rootChannelID = channelID
        self.context = context
        self.engine = engine
        self.retireBody = retire
    }

    fileprivate func retire() { retireBody(self) }
    fileprivate let gate = RoundGate()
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
        return try await gate.admit(request, engine: engine, prompt: prompt, validate: validate)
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
        guard request.route != .context || prompt != nil else { throw NodeError.unsupported }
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
        _ request: ScheduledAction, engine: any ActionScheduling, prompt: ChannelPrompt?,
        validate: @Sendable () throws -> Void
    ) async throws -> Admission {
        guard cancellation == nil, joined == nil else { throw NodeError.invalidRound }
        guard queued.count < 127 else { throw NodeError.capacity }
        try Task.checkCancellation()
        if admitting { await withCheckedContinuation { queued.append($0) } } else { admitting = true }
        defer { advance() }
        try Task.checkCancellation()
        guard cancellation == nil else { throw CancellationError() }
        try validate()
        if let prompt, try prompt.handles(request.call) {
            guard request.scope == nil, groups.isEmpty, let owner = request.owner, let collected = request.roundResults
            else { throw NodeError.invalidRound }
            try collected.reserve(request)
            let id = request.executionID
            let slot = request.results as? NodeOutput
            collected.started(
                .init(executionID: id, owner: owner, envelope: request.envelope, path: request.call.actionPath))
            let result = Result { try prompt.apply(request.call) }
            let completion: ActionCompletion
            let status: ExecutionResult.Status
            switch result {
            case .success(let value):
                completion = value
                status = .succeeded
            case .failure(let error):
                completion = .report(ActionReport.failureReport(for: error))
                status = .failed
            }
            collected.finished(
                .init(
                    executionID: id, owner: owner, path: request.call.actionPath,
                    envelope: request.envelope, status: status,
                    effect: status == .succeeded ? .contractCompleted : .notStarted,
                    completion: completion, failure: status == .succeeded ? nil : .handlerFailed,
                    invocation: request.envelope.invocationSnapshot))
            slot?.finish(status: status, completion: completion, failure: nil)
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
                round.collected.settle(round, cancelled: true)
                _ = try round.collected.result(round)
            } catch {
                round.collected.settle(round, error: error)
                throw error
            }
        }
        cancellation = task
        try await task.value
    }
}

/// One registry per host. The engine owns admission, resources and root lease generations.
public actor ActionShell {
    package nonisolated let engine: any ActionScheduling
    package nonisolated let revision: UUID
    private var channels: [ExecutionOwner: RootChannel] = [:]
    private var retiring: Set<ExecutionOwner> = []
    private var closed = false

    private let installation: ActionCapabilityDirectory?
    private let lifetime: @Sendable () throws -> @Sendable () throws -> Void
    private let release: @Sendable (ExecutionOwner, UUID) -> Void

    package init(
        engine: any ActionScheduling, revision: UUID, installation: ActionCapabilityDirectory? = nil,
        lifetime: @escaping @Sendable () throws -> @Sendable () throws -> Void = { {} },
        release: @escaping @Sendable (ExecutionOwner, UUID) -> Void = { _, _ in }
    ) {
        self.installation = installation
        self.lifetime = lifetime
        self.release = release
        self.engine = engine
        self.revision = revision
    }

    private func check(_ owner: ExecutionOwner, prompt: ChannelPrompt?) throws {
        guard !closed, !retiring.contains(owner) else { throw NodeError.staleReference }
        if let prompt {
            guard installation == nil || installation === prompt.directory else { throw NodeError.staleReference }
            try prompt.validate(owner)
            guard !channels.values.contains(where: { $0.owner != owner && $0.prompt?.identity == prompt.identity })
            else { throw ActionExecutionError.invalidInvocation }
        }
        _ = try lifetime()
    }

    package func registerTrusted(owner: ExecutionOwner, prompt: ChannelPrompt? = nil) throws -> RootChannel {
        try check(owner, prompt: prompt)
        if channels[owner] == nil && channels.count >= 64 { throw NodeError.capacity }
        return try install(owner: owner, id: engine.acquireRootChannel(for: owner), prompt: prompt)
    }

    package func install(owner: ExecutionOwner, id: UUID, prompt: ChannelPrompt? = nil) throws -> RootChannel {
        try check(owner, prompt: prompt)
        if let existing = channels[owner], existing.id == id {
            guard existing.prompt?.identity == prompt?.identity else { throw ActionExecutionError.invalidInvocation }
            return existing
        }
        guard channels[owner] != nil || channels.count < 64 else { throw NodeError.capacity }
        let channel = RootChannel(id: id, owner: owner, shell: self, prompt: prompt, lifetime: lifetime)
        channels[owner]?.invalidate()
        channels[owner] = channel
        return channel
    }

    public func cancel(_ channel: RootChannel) async throws {
        guard channels[channel.owner] === channel else { throw NodeError.staleReference }
        try await channel.cancel()
    }

    public func unregister(_ channel: RootChannel) async throws {
        let owner = channel.owner
        guard channels[owner] === channel else { throw NodeError.staleReference }
        channels[owner] = nil
        retiring.insert(owner)
        defer { retiring.remove(owner) }
        channel.invalidate()
        let result = await channel.drain()
        release(owner, channel.id)
        try result.get()
    }

    package func retire(where matches: @Sendable (ExecutionOwner) -> Bool) {
        for (owner, channel) in channels where matches(owner) {
            channel.invalidate()
            channels[owner] = nil
        }
    }

    package func shutdown() async throws {
        closed = true
        let active = Array(channels.values)
        channels.removeAll()
        for channel in active { channel.invalidate() }
        var failures: [any Error] = []
        for channel in active {
            if case .failure(let error) = await channel.drain() { failures.append(error) }
        }
        if !failures.isEmpty { throw NativeCleanupFailure(errors: failures) }
    }
}

public final class RootChannel: Sendable {
    public let id: UUID
    public let owner: ExecutionOwner
    private let host: @Sendable () throws -> ActionShell
    private struct State: Sendable {
        var active: [String: Round] = [:]
        var recent: [String] = []
        var closed = false
        var cancelling = false
    }
    private let state = Mutex(State())

    fileprivate let prompt: ChannelPrompt?
    private let lifetime: @Sendable () throws -> @Sendable () throws -> Void

    fileprivate init(
        id: UUID, owner: ExecutionOwner, shell: ActionShell, prompt: ChannelPrompt?,
        lifetime: @escaping @Sendable () throws -> @Sendable () throws -> Void
    ) {
        self.prompt = prompt
        self.lifetime = lifetime
        self.id = id
        self.owner = owner
        host = { [weak shell] in
            guard let shell else { throw NodeError.staleReference }
            return shell
        }
    }

    public func start(roundID: String) async throws -> Round {
        try await start(
            roundID: roundID,
            context: .init(source: owner.endpoint, sessionID: owner.sessionID, inputID: roundID),
            batchID: UUID().uuidString)
    }

    package func start(roundID: String, context: ActionExecutionContext, batchID: String) async throws -> Round {
        let shell = try host()
        guard context.source == owner.endpoint, context.sessionID == owner.sessionID, !context.inputID.isEmpty,
            (1...256).contains(roundID.utf8.count)
        else { throw NodeError.invalidRound }
        try Task.checkCancellation()
        let validInstallation = try lifetime()
        let validate: @Sendable () throws -> Void = { [weak self] in
            guard let self, state.withLock({ !$0.closed && !$0.cancelling }) else { throw NodeError.staleReference }
            try validInstallation()
            try prompt?.validate(owner)
        }
        try validate()
        let round = Round(
            id: roundID, batchID: batchID, channelID: id, owner: owner, context: context,
            revision: shell.revision, prompt: prompt, validate: validate, engine: shell.engine
        ) {
            [weak self] value in self?.retire(value)
        }
        try state.withLock { state in
            guard !state.closed, !state.cancelling else { throw NodeError.staleReference }
            guard state.active.count < 128 else { throw NodeError.capacity }
            guard state.active[roundID] == nil, !state.recent.contains(roundID) else { throw NodeError.invalidRound }
            state.active[roundID] = round
        }
        let boundary = ExecutionBoundary(batchID: batchID, scope: .start)
        do {
            _ = try await shell.engine.scopeBoundary(boundary, owner: owner)
            try Task.checkCancellation()
            try validate()
            guard state.withLock({ !$0.closed && !$0.cancelling && $0.active[roundID] === round })
            else { throw CancellationError() }
            return round
        } catch {
            await shell.engine.cancel(scope: .batch(batchID), source: .endpoint(owner))
            state.withLock { state in
                if state.active[roundID] === round { state.active[roundID] = nil }
            }
            throw error
        }
    }

    private func retire(_ round: Round) {
        state.withLock { state in
            guard state.active[round.id] === round else { return }
            state.active[round.id] = nil
            if state.recent.count == 128 { state.recent.removeFirst() }
            state.recent.append(round.id)
        }
    }

    fileprivate func invalidate() { state.withLock { $0.closed = true } }

    fileprivate func drain() async -> Result<Void, any Error> {
        let rounds = state.withLock { Array($0.active.values) }
        var failures: [any Error] = []
        for round in rounds {
            do { try await round.cancel() } catch { failures.append(error) }
        }
        return failures.isEmpty ? .success(()) : .failure(NativeCleanupFailure(errors: failures))
    }

    public func cancel() async throws {
        try state.withLock { state in
            guard !state.closed, !state.cancelling else { throw NodeError.staleReference }
            state.cancelling = true
        }
        defer { state.withLock { $0.cancelling = false } }
        try await drain().get()
    }

    public func close() async throws { try await host().unregister(self) }
}
