import AgentCore
import Foundation
import FunctionContracts

/// Delivers Actions results to their original role without creating a Gateway Signal.
public actor AgentExecutionFeedbackDelivery {
    private let manager: AgentManager
    private var closed = false

    init(manager: AgentManager) {
        self.manager = manager
    }

    func close() { closed = true }

    /// Module-internal: returning Tools bind the original execution owner, never public external admission.
    func deliverToolResult(_ result: ToolResult, owner: ExecutionOwner, envelope: OutputEnvelope) async throws {
        guard owner.agent == envelope.source, owner.sessionID == envelope.sessionID else {
            throw CommunicationError.unauthorized
        }
        let agent = try await manager.agent(owner.agent)
        guard agent.descriptor.inputs.contains(.toolResult) else { return }
        let input = envelope.toolFeedbackInput(result)
        try await receiveExecutionInput(input, owner: owner, agent: agent, retryHandlerFailure: false)
    }

    func deliverExecutionFeedback(_ feedback: ExecutionFeedback, owner: ExecutionOwner, causality: ExecutionCausality)
        async throws
    {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        repeat {
            switch await deliverFeedback(.executionFeedback(feedback), owner: owner, causality: causality) {
            case .accepted: return
            case .closed: throw CommunicationError.scopeClosed
            case .retry: try await clock.sleep(for: .milliseconds(20))
            }
        } while clock.now < deadline
        throw CommunicationError.capacityExceeded
    }

    private func usesUnifiedActionFeedback(_ agent: any Agent) -> Bool {
        agent.descriptor.inputs.contains(.executionFeedback) && !agent.descriptor.inputs.contains(.actionResult)
    }

    private func usesUnifiedActionFeedback(_ owner: ExecutionOwner) async -> Bool {
        guard let agent = try? await manager.agent(owner.agent) else { return false }
        return usesUnifiedActionFeedback(agent)
    }

    private func actionResultPayload(_ result: ActionResult, unified: Bool) -> InputPayload {
        unified ? .executionFeedback(.actionFinished(result)) : .actionResult(result)
    }

    func receiveActionResult(_ result: ExecutionResult, deadline: ContinuousClock.Instant?) async throws {
        let owner = result.owner
        let causality = result.causality
        guard owner.sessionID == result.envelope.sessionID,
            owner.endpoint == result.envelope.source
        else { throw CommunicationError.unauthorized }

        let agent = try await manager.agent(owner.agent)
        let input = causality.feedbackInput(
            actionResultPayload(result.agentValue, unified: usesUnifiedActionFeedback(agent)),
            sessionID: owner.sessionID, deadline: deadline)
        try await receiveExecutionInput(input, owner: owner, agent: agent)
    }

    /// Deliver in-process feedback to the original role incarnation.
    private func receiveExecutionInput(
        _ input: AgentInput, owner: ExecutionOwner, agent: any Agent, retryHandlerFailure: Bool = true
    ) async throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        guard input.metadata.source == "runtime", input.metadata.origin == .runtime,
            input.metadata.incarnation == nil, input.sessionID == owner.sessionID,
            input.metadata.contract == InputMetadata(payload: input.payload, rootID: input.metadata.rootID).contract,
            input.metadata.version == 1,
            input.metadata.capturedAt.isFinite, input.metadata.capturedAt >= 0
        else { throw CommunicationError.invalidPayload }
        switch input.payload {
        case .actionResult(let result), .executionFeedback(.actionFinished(let result)):
            guard result.owner == owner, result.owner.agent.rawValue.utf8.count <= 64,
                result.path.domain.utf8.count <= 64, result.path.module.utf8.count <= 64,
                result.path.function.utf8.count <= 64,
                result.status != .succeeded || result.completion != nil,
                (result.status == .succeeded) == (result.failure == nil)
            else { throw CommunicationError.invalidPayload }
            if result.status != .succeeded, let completion = result.completion {
                // Failed/cancelled reports retain partial effects; success-only completion kinds are invalid.
                guard case .report = completion else { throw CommunicationError.invalidPayload }
            }
        case .activityEvent(let event):
            guard event.owner == owner, event.owner.agent.rawValue.utf8.count <= 64,
                event.sequence > 0
            else { throw CommunicationError.invalidPayload }
        case .toolResult, .executionFeedback: break
        default: throw CommunicationError.unsupportedContract
        }
        try await manager.validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
        try validateFeedbackReceiver(input, agent: agent)
        try Task.checkCancellation()
        guard !closed else { throw CommunicationError.scopeClosed }
        do {
            try await agent.receiveExecution(input)
        } catch {
            try Task.checkCancellation()
            guard retryHandlerFailure else { throw error }
            try await manager.validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
            guard !closed else { throw CommunicationError.scopeClosed }
            throw CommunicationError.capacityExceeded
        }
    }

    public func deliverActionResult(_ result: ActionResult) async -> ActionResultDelivery {
        let payload = actionResultPayload(result, unified: await usesUnifiedActionFeedback(result.owner))
        return await deliverFeedback(payload, owner: result.owner, causality: result.causality)
    }

    func deliverActionStart(_ started: ExecutionStart) async -> ActionResultDelivery {
        guard await usesUnifiedActionFeedback(started.owner) else { return .accepted }
        let causality = started.envelope.causality
        return await deliverFeedback(
            .executionFeedback(
                .actionStarted(
                    roundID: started.envelope.agentCorrelation?.roundID, callID: started.envelope.callID,
                    executionID: started.executionID, controlCapabilities: started.controlCapabilities,
                    path: started.path.map { .init(domain: $0.domain, module: $0.module, function: $0.function) })),
            owner: started.owner, causality: causality
        )
    }

    func deliverActionControl(_ control: ActionControlFeedback) async -> ActionResultDelivery {
        let feedback: ExecutionFeedback
        switch control.event {
        case .stateChanged(let change): feedback = .actionStateChanged(change)
        case .receipt(let receipt): feedback = .actionControlReceipt(receipt)
        }
        let causality = control.envelope.causality
        return await deliverFeedback(.executionFeedback(feedback), owner: control.owner, causality: causality)
    }

    public func deliverActivityEvent(_ event: ActivityEvent) async -> ActionResultDelivery {
        return await deliverFeedback(
            .activityEvent(event), owner: event.owner, causality: event.causality, sequence: event.sequence)
    }

    private func deliverFeedback(
        _ payload: InputPayload, owner: ExecutionOwner, causality: ExecutionCausality, sequence: UInt64? = nil
    ) async -> ActionResultDelivery {
        do {
            let agent = try await manager.agent(owner.agent)
            try await receiveExecutionInput(
                causality.feedbackInput(payload, sessionID: owner.sessionID, sequence: sequence),
                owner: owner, agent: agent)
            return .accepted
        } catch CommunicationError.capacityExceeded { return .retry } catch { return .closed }
    }

    private func validateFeedbackReceiver(_ input: AgentInput, agent: any Agent) throws {
        guard agent.descriptor.inputs.contains(input.payload.kind) else { throw CommunicationError.unsupportedContract }
        guard
            input.payload.kind == .activityEvent
                || agent.descriptor.executionContracts.contains(input.metadata.contract)
        else { throw CommunicationError.unsupportedContract }
    }
}
