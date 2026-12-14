import Foundation
import Synchronization

/// One registry per host. The engine owns admission, resources and root lease generations.
public actor ActionShell {
    package nonisolated let engine: any ActionScheduling
    package nonisolated let revision: UUID
    private var channels: [ExecutionOwner: RootChannel] = [:]
    private var retiring: Set<ExecutionOwner> = []
    private var closed = false

    private var installation: ActionCapabilityDirectory?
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
            guard !channels.values.contains(where: { $0.owner != owner && $0.bindings.promptID == prompt.identity })
            else { throw ActionExecutionError.invalidInvocation }
        }
        _ = try lifetime()
    }

    /// A trusted router may already hold the manager-issued lease for this owner.
    package func install(
        owner: ExecutionOwner, id suppliedID: UUID? = nil, bindings: ChannelBindings
    ) throws -> RootChannel {
        try check(owner, prompt: bindings.prompt)
        guard channels[owner] != nil || channels.count < FunctionContractLimits.rootChannels else {
            throw NodeError.capacity
        }
        let id = try suppliedID ?? engine.acquireRootChannel(for: owner)
        if let existing = channels[owner], existing.id == id {
            guard try existing.bindings.snapshot().matches(bindings) else {
                throw ActionExecutionError.invalidInvocation
            }
            return existing
        }
        let channel = RootChannel(
            id: id, owner: owner, shell: self, bindings: ChannelLease(bindings, directory: installation),
            lifetime: lifetime)
        if let previous = channels[owner] {
            previous.invalidate()
            Task { @MainActor [observations = previous.bindings.observations] in observations.cancelAll() }
        }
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
        await channel.bindings.observations.cancelAll()
        let result = await channel.drain()
        release(owner, channel.id)
        try result.get()
    }

    package func retire(where matches: @Sendable (ExecutionOwner) -> Bool) async {
        let removed = channels.filter { matches($0.key) }
        for (owner, channel) in removed {
            channel.invalidate()
            channels[owner] = nil
        }
        for channel in removed.values { await channel.bindings.observations.cancelAll() }
    }

    package func suspendObservers() async {
        let leases = channels.values.map(\.bindings)
        for lease in leases {
            lease.speakingEvents?.finishSubscribers()
            await lease.observations.cancelAll()
        }
    }

    package func shutdown() async throws {
        closed = true
        installation = nil
        let active = Array(channels.values)
        channels.removeAll()
        for channel in active { channel.invalidate() }
        var failures: [any Error] = []
        for channel in active {
            await channel.bindings.observations.cancelAll()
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

    package let bindings: ChannelLease
    private let lifetime: @Sendable () throws -> @Sendable () throws -> Void

    fileprivate init(
        id: UUID, owner: ExecutionOwner, shell: ActionShell, bindings: ChannelLease,
        lifetime: @escaping @Sendable () throws -> @Sendable () throws -> Void
    ) {
        self.bindings = bindings
        self.lifetime = lifetime
        self.id = id
        self.owner = owner
        host = { [weak shell] in
            guard let shell else { throw NodeError.staleReference }
            return shell
        }
    }

    /// Validate both the original installation generation and the live owner before delivering private data.
    package func stateValidator() throws -> @Sendable () throws -> Void {
        let validate = try lifetime()
        try bindings.snapshot().prompt?.validate(owner)
        return { [bindings, owner] in
            try validate()
            try bindings.snapshot().prompt?.validate(owner)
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
            (1...FunctionContractLimits.roundIDBytes).contains(roundID.utf8.count)
        else { throw NodeError.invalidRound }
        try Task.checkCancellation()
        let validInstallation = try lifetime()
        let validate: @Sendable () throws -> Void = { [weak self] in
            guard let self, state.withLock({ !$0.closed && !$0.cancelling }) else { throw NodeError.staleReference }
            try validInstallation()
            try self.bindings.snapshot().prompt?.validate(owner)
        }
        try validate()
        let round = Round(
            id: roundID, batchID: batchID, channelID: id, owner: owner, context: context,
            revision: shell.revision, bindings: bindings, validate: validate, engine: shell.engine
        ) {
            [weak self] value in self?.retire(value)
        }
        try state.withLock { state in
            guard !state.closed, !state.cancelling else { throw NodeError.staleReference }
            guard state.active.count < FunctionContractLimits.activeRounds else { throw NodeError.capacity }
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
            if state.recent.count == FunctionContractLimits.recentRoundIDs { state.recent.removeFirst() }
            state.recent.append(round.id)
        }
    }

    fileprivate func invalidate() {
        state.withLock { $0.closed = true }
        bindings.invalidate()
    }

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
