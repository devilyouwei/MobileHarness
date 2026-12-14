import AgentCore
import Foundation
import StorageCore

@testable import Agents

/// Tests inspect the text-to-handle boundary without running a model or device.
actor SpeechRequestProbe: AssistantSpeechProducing {
    var requests: [String: String] = [:]
    private(set) var cancelledInputs: Set<String> = []
    var playing: Bool?
    var beforePrepare: (@Sendable () async throws -> Void)?
    var prepared: (@Sendable (String, String) async -> Void)?
    init(
        beforePrepare: (@Sendable () async throws -> Void)? = nil,
        prepared: (@Sendable (String, String) async -> Void)? = nil
    ) {
        self.beforePrepare = beforePrepare
        self.prepared = prepared
    }
    func prepare(text: String, input: AgentInput) async throws -> String {
        try await beforePrepare?()
        let id = UUID().uuidString
        requests[id] = text
        await prepared?(id, text)
        return id
    }
    func cancel(audioID: String, input: AgentInput) {}
    func cancel(input: AgentInput) { cancelledInputs.insert(input.id) }
    func stop() {}
    func isPlaying(sessionID: String) -> Bool? { playing }
    func setPlaying(_ value: Bool) { playing = value }
    func text(_ id: String) -> String? { requests[id] }
    func restored(_ output: AgentOutput) -> AgentOutput {
        guard case .actionCall(let call) = output, let id = call.parameters["audioID"], let text = requests[id] else {
            return normalizeToolID(output)
        }
        return .actionCall(ActionCall(actionPath: call.actionPath, parameters: ["text": text]))
    }
    func restored(_ outputs: [AgentOutput]) -> [AgentOutput] { outputs.map(restored) }
}
private protocol FixtureSpeechBindable: Sendable {
    func bindSpeechOutput(_ value: any AssistantSpeechProducing) async throws
}
extension AssistantChatWorker: FixtureSpeechBindable {}
func bindSpeechRequests(_ agent: any Agent, probe: SpeechRequestProbe = .init()) async throws -> SpeechRequestProbe {
    guard let target = agent as? any FixtureSpeechBindable else { throw HarnessError.unsupportedInput }
    try await target.bindSpeechOutput(probe)
    try await bindFixtureCommunications(
        agent, port: AgentMessaging { _, _, target in DeliveryReport(delivered: target.map { [$0] } ?? []) })
    return probe
}

func openFixtureRound(_ agent: any Agent) async throws {
    var outputs = fixtureOutputs(agent).makeAsyncIterator()
    guard let start = await outputs.next(), case .roundStarted = start.output else {
        throw HarnessError.invalidTransition
    }
    try await acknowledgeFixtureStart(start, agent: agent)
}

func acknowledgeFixtureStart(_ envelope: OutputEnvelope, agent: any Agent) async throws {
    guard case .roundStarted(let id) = envelope.output else { return }
    try await agent.receiveExecution(
        .init(
            sessionID: envelope.sessionID, causality: .init(envelope: envelope),
            payload: .executionFeedback(.roundStarted(id))))
}

/// Synthetic execution adapter for Agent-only tests. Integration round tests use the real Gateways.
struct FixtureGenerationOutputs: AsyncSequence {
    typealias Element = OutputEnvelope
    let agent: any Agent
    let observer: @Sendable (OutputEnvelope) async -> Void
    let actionCompletion: @Sendable (ActionCall) -> (AgentActionCompletion, ActionResult.Failure?)
    init(
        agent: any Agent, observer: @escaping @Sendable (OutputEnvelope) async -> Void = { _ in },
        actionCompletion: @escaping @Sendable (ActionCall) -> (AgentActionCompletion, ActionResult.Failure?) = {
            _ in (.completed, nil)
        }
    ) {
        self.agent = agent
        self.observer = observer
        self.actionCompletion = actionCompletion
    }
    func makeAsyncIterator() -> Iterator {
        Iterator(
            base: fixtureOutputs(agent).makeAsyncIterator(), agent: agent, observer: observer,
            actionCompletion: actionCompletion)
    }
    struct Iterator: AsyncIteratorProtocol {
        var base: AsyncStream<OutputEnvelope>.Iterator
        let agent: any Agent
        let observer: @Sendable (OutputEnvelope) async -> Void
        let actionCompletion: @Sendable (ActionCall) -> (AgentActionCompletion, ActionResult.Failure?)
        mutating func next() async throws -> OutputEnvelope? {
            while let envelope = await base.next() {
                await observer(envelope)
                if case .communication = envelope.output { continue }
                if let roundID = envelope.roundID {
                    let payload: ExecutionReceipt.Payload?
                    switch envelope.output {
                    case .actionCall(let call):
                        let (completion, failure) = actionCompletion(call)
                        let owner = ExecutionOwner(
                            agent: envelope.source, incarnation: UUID().uuidString,
                            sessionID: envelope.sessionID)
                        payload = .executionFeedback(
                            .actionFinished(
                                .init(
                                    executionID: UUID().uuidString, owner: owner, path: call.actionPath,
                                    causality: ExecutionCausality(envelope: envelope),
                                    status: failure == nil ? .succeeded : .failed,
                                    effect: failure == nil ? .contractCompleted : .unknown,
                                    completion: completion, failure: failure,
                                    callID: envelope.callID, roundID: roundID)))
                    case .roundStarted:
                        payload = .executionFeedback(.roundStarted(roundID))
                    case .roundAborted:
                        payload = .executionFeedback(.roundFinished(.init(id: roundID, reason: .failed)))
                    case .roundFinished:
                        payload = .executionFeedback(.roundFinished(.init(id: roundID)))
                    default: payload = nil
                    }
                    if let payload {
                        do {
                            try await agent.receiveExecution(
                                .init(
                                    sessionID: envelope.sessionID, causality: .init(envelope: envelope),
                                    payload: payload))
                        } catch CommunicationError.unauthorized {
                            // A failed producer can leave an already-emitted prefix for inspection.
                            guard case .actionCall = envelope.output else { throw CommunicationError.unauthorized }
                        }
                    }
                    switch envelope.output {
                    case .roundStarted, .roundFinished, .roundAborted: continue
                    default: break
                    }
                }
                return envelope
            }
            return nil
        }
    }
}

extension AssistantChatWorker {
    func holdDispatchForFixture() { executionCancellationBarrier = true }
    func hasReadyRoundSettlementForFixture() -> Bool { !readyRoundSettlements.isEmpty }

    func bindFixtureInputInterruption(_ work: @escaping @Sendable (String) async throws -> Void) {
        bindInputInterruption { [weak self] session, id in
            guard let self else { throw CommunicationError.unavailableTarget }
            func receipt(_ feedback: ExecutionFeedback) -> ExecutionReceipt {
                .init(sessionID: session, causality: .root(id: id), payload: .executionFeedback(feedback))
            }
            try await self.receiveExecution(receipt(.interruptionStarted(id)))
            try await work(session)
            try await self.interruptionGenerationJoined(id)
            if await self.activeInterruption?.id == id {
                try await self.receiveExecution(receipt(.interruptionFinished(.init(id: id, reason: .interrupted))))
            }
        }
    }
}

extension GenerationEvent {
    /// Offline parser assertions compare the intended speech with the text restored by SpeechRequestProbe.
    var previewCall: ActionCall? {
        if case .presentationText(let text) = self {
            return ActionCall(actionPath: AssistantAgent.playback.path, parameters: ["text": text])
        }
        return actionCall
    }
}
