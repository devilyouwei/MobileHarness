import AgentCore
import Foundation
import Gateway
import PlatformKit
import StorageCore
import UI

/// Application-owned entry transport. Admission never waits for reasoning or child completion.
public actor AssistantExecutionSession {
    public nonisolated let agent: AssistantAgent
    public private(set) var cleanupFailure: AgentFailure?
    let speech: AssistantSpeechOutput?
    private let waitingIsland = AgentIslandPublication()
    private let decisionIsland = AgentIslandPublication()
    private var decisionExpiry: Task<Void, Never>?
    private var decisionRevision: UInt64 = 0
    private var allowsDecisionPresentation = true
    public var presentationFailure: String? {
        get async {
            let failures = [
                await waitingIsland.lastFailure, await decisionIsland.lastFailure,
                await speech?.snapshot().presentationFailure,
            ]
            .compactMap { $0 }
            return failures.isEmpty ? nil : failures.joined(separator: "; ")
        }
    }
    private let releaseEditor: @Sendable () async throws -> Void
    private var registeredForCleanup = false
    private let manager: AgentManager
    private let output: AgentOutputRouter
    private let report: @Sendable (String) async -> Void
    private var starting: Task<Void, Error>?
    private var closing: Task<Void, Never>?
    private var pump: Task<Void, Never>?
    private var started = false
    private var closed = false

    public init(
        agent: AssistantAgent, manager: AgentManager, output: AgentOutputRouter,
        report: @escaping @Sendable (String) async -> Void = { _ in }
    ) {
        self.releaseEditor = {}
        self.speech = nil
        self.agent = agent
        self.manager = manager
        self.output = output
        self.report = report
    }

    init(
        agent: AssistantAgent, manager: AgentManager, output: AgentOutputRouter, speech: AssistantSpeechOutput,
        releaseEditor: @escaping @Sendable () async throws -> Void = {},
        report: @escaping @Sendable (String) async -> Void
    ) {
        self.agent = agent
        self.manager = manager
        self.output = output
        self.releaseEditor = releaseEditor
        self.speech = speech
        self.report = report
    }

    private struct AgentDeliveryFailure: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    private func failDelivery(_ envelope: OutputEnvelope, error: any Error, execution: AgentExecutionPort) async {
        var detail = "Agent output failed: " + String(describing: error)
        if let id = envelope.roundID, !(await agent.hasClosedExecutionRound(id)) {
            do {
                let abort = OutputEnvelope(
                    source: envelope.source, context: envelope.context, output: .roundAborted(id, failure: detail),
                    sequence: envelope.sequence, roundID: id, taskScope: envelope.taskScope)
                let outcome = try await execution.execute(abort)
                if let failure = outcome.failure { detail += "; cleanup: " + failure }
            } catch { detail += "; cleanup: " + String(describing: error) }
            await agent.failRoundDelivery(envelope, failure: detail)
        }
        await report(detail)
    }

    private func transportFailed(_ error: any Error) async {
        guard !closed else { return }
        closed = true
        await report("Agent output transport stopped: " + String(describing: error))
        do { try await manager.stop(.assistant) } catch {
            await report("Agent output cleanup failed: " + String(describing: error))
        }
    }

    public func start() async throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        if started { return }
        if let starting {
            try await starting.value
            return
        }
        let operation = Task { [self, agent, output] in
            try await manager.register(agent)
            registeredForCleanup = true
            do {
                try Task.checkCancellation()
                try await manager.start(.assistant)
                let binding = try await output.bindOutput(for: agent)
                let execution = binding.execution
                await agent.bindScheduledSessionClose { [weak agent, weak output] session in
                    guard let agent, let output else { throw CommunicationError.unavailableTarget }
                    try await output.cancelCalls(for: agent, sessionID: session)
                }
                await agent.bindInputInterruption { [weak self] session, id in
                    guard let self else { throw CommunicationError.unavailableTarget }
                    try await self.performInterruption(sessionID: session, id: id)
                }
                await waitingIsland.bind(consumer: execution, source: .assistant)
                await waitingIsland.start()
                await decisionIsland.bind(consumer: execution, source: .assistant)
                await decisionIsland.start()
                await agent.bindInterruptionFeedback { [weak self] _ in
                    await self?.presentInputDecision()
                }
                await speech?.bindPresentation(execution)
                await agent.bindReplyWaiting(deliver: { [report] envelope in
                    do {
                        let result = try await execution.call(envelope, delivery: .internalCompletion)
                        if result.isError {
                            await report(result.failure ?? result.tool?.value ?? "Request wait failed")
                        }
                    } catch { await report("Request wait failed: \(error)") }
                }) { [waitingIsland] waiting in
                    await waitingIsland.submit(waiting ? Self.waitingContent : nil)
                }
                pump = Task {
                    do {
                        try await AssistantGenerationTransport.consume(
                            agent.outputs, publicationChannels: agent.descriptor.publicationChannels
                        ) { envelope in
                            do {
                                let outcome: OutputExecutionResult
                                if case .nodeRequest(let call) = envelope.output, envelope.roundID == nil,
                                    call.path == AssistantAgent.wakePlayback.path, call.arguments["fileID"] != nil
                                {
                                    outcome = try await execution.call(envelope, delivery: .internalIfAvailable)
                                    if outcome.isResourceBusy { return }
                                } else if case .nodeRequest = envelope.output {
                                    outcome = try await self.agent.executeNativeTool(envelope, using: execution)
                                } else {
                                    outcome = try await binding.route(envelope)
                                }
                                if let failure = outcome.failure {
                                    switch envelope.output {
                                    case .roundStarted, .actionsSubmitted, .roundFinished, .roundAborted:
                                        throw AgentDeliveryFailure(message: failure)
                                    default:
                                        if outcome.failureCode == .deliveryFailed {
                                            throw AgentDeliveryFailure(message: failure)
                                        }
                                    }
                                }
                                if outcome.isError {
                                    await self.report(
                                        outcome.failure ?? outcome.tool?.value ?? "Agent execution failed")
                                }
                            } catch is CancellationError {
                                // Explicit host cancellation releases a playback seal without closing this reader.
                                try Task.checkCancellation()
                            } catch {
                                await self.failDelivery(envelope, error: error, execution: execution)
                            }
                            if case .control(let value) = envelope.output,
                                value == "agent.finished" || value == "agent.cancelled"
                                    || value.hasPrefix("agent.error:")
                            {
                                // The execution boundary has drained or rejected its effects. Retire orphaned handles too.
                                await self.speech?.cancel(
                                    input: AgentInput(
                                        id: envelope.inputID, sessionID: envelope.sessionID, payload: .text("")))
                            }
                        }
                    } catch is CancellationError {
                        if !Task.isCancelled { await self.transportFailed(CancellationError()) }
                    } catch { await self.transportFailed(error) }
                }
                guard !closed else { throw CommunicationError.scopeClosed }
                started = true
            } catch {
                await speech?.stop()
                await decisionIsland.stop()
                await waitingIsland.stop()
                await removeRegistration()
                pump?.cancel()
                await pump?.value
                pump = nil
                if let cleanupFailure {
                    throw AgentFailure(
                        component: "assistant", operation: "start", underlying: error,
                        cleanupErrors: [cleanupFailure])
                }
                throw error
            }
        }
        starting = operation
        defer { starting = nil }
        try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
        }
    }

    /// Only the Assistant is affected; peer lifecycle belongs to the module root.
    public func setForeground(_ foreground: Bool) async throws {
        try await start()
        allowsDecisionPresentation = foreground
        if !foreground {
            await clearInputDecision()
        }
        let state = await agent.status().lifecycle
        if foreground, state == .paused { try await agent.resume() }
        if !foreground, state == .running { try await agent.pause() }
    }

    /// Stop accepted execution without ending the conversation or its public State scope.
    public func interruptConversation(sessionID: String) async throws {
        guard started, !closed else { return }
        _ = try await agent.requestInterrupt(AssistantInterrupt(), sessionID: sessionID)
    }

    func interruptReplyAtListeningRevocation(sessionID: String) async throws {
        guard started, !closed else { return }
        try await agent.interruptReplyAtListeningRevocation(sessionID: sessionID)
    }

    private func performInterruption(sessionID: String, id: String) async throws {
        guard started, !closed else { throw CommunicationError.unavailableTarget }
        async let calls: Void = output.cancelCalls(for: agent, sessionID: sessionID, interruptionID: id)
        try await agent.applySessionControl(.interruptSession, sessionID: sessionID, id: id)
        try await agent.interruptionGenerationJoined(id)
        try await calls
    }

    private func presentInputDecision() async {
        guard started, !closed, allowsDecisionPresentation else { return }
        decisionExpiry?.cancel()
        decisionRevision &+= 1
        let revision = decisionRevision
        decisionExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            await self?.expireInputDecision(revision: revision)
        }
        await decisionIsland.submit(Self.inputDecisionContent)
    }

    static var inputDecisionContent: IslandContent {
        .init(
            title: "Reply interrupted", primary: .symbol(name: "stop.circle"), tone: .warning, priority: .attention,
            liveActivity: false, localizedLabels: true)
    }

    private func expireInputDecision(revision: UInt64) async {
        guard decisionRevision == revision else { return }
        decisionExpiry = nil
        await decisionIsland.submit(nil)
    }

    private func clearInputDecision() async {
        decisionRevision &+= 1
        let expiry = decisionExpiry
        decisionExpiry = nil
        expiry?.cancel()
        await decisionIsland.submit(nil)
        await expiry?.value
    }

    static var waitingContent: IslandContent {
        .init(
            title: "Thinking", primary: .symbol(name: "sparkles"), priority: .low, secondary: .loading,
            localizedLabels: true)
    }
    private func removeRegistration() async {
        guard registeredForCleanup else { return }
        do {
            try await manager.remove(.assistant)
            try await releaseEditor()
            registeredForCleanup = false
        } catch {
            cleanupFailure = AgentFailure(
                component: "assistant", operation: "stop",
                underlying: error, code: .cleanupFailed)
        }
    }
    public func shutdown() async {
        if let closing { return await closing.value }
        closed = true
        let task = Task {
            starting?.cancel()
            _ = await starting?.result
            await speech?.stop()
            await clearInputDecision()
            await decisionIsland.stop()
            await waitingIsland.stop()
            await removeRegistration()
            pump?.cancel()
            await pump?.value
            pump = nil
        }
        closing = task
        await task.value
    }
}
