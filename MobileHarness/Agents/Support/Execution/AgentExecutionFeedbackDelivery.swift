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
        guard agent.descriptor.executionContracts.contains(ExecutionFeedback.toolResultContract) else { return }
        let input = envelope.toolReceipt(result)
        try await receiveReceipt(input, owner: owner, agent: agent, retryHandlerFailure: false)
    }

    func deliverExecutionFeedback(
        _ feedback: ExecutionFeedback, owner: ExecutionOwner, causality: ExecutionCausality,
        roundActions: [ActionResult] = []
    )
        async throws
    {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        repeat {
            switch await deliverFeedback(
                .executionFeedback(feedback), owner: owner, causality: causality, roundActions: roundActions)
            {
            case .accepted: return
            case .closed: throw CommunicationError.scopeClosed
            case .retry: try await clock.sleep(for: .milliseconds(20))
            }
        } while clock.now < deadline
        throw CommunicationError.capacityExceeded
    }

    func receiveActionResult(_ result: ExecutionResult, deadline: ContinuousClock.Instant?) async throws {
        let owner = result.owner
        let causality = result.causality
        guard owner.sessionID == result.envelope.sessionID,
            owner.endpoint == result.envelope.source
        else { throw CommunicationError.unauthorized }

        let agent = try await manager.agent(owner.agent)
        let input = ExecutionReceipt(
            sessionID: owner.sessionID, causality: causality,
            payload: .executionFeedback(.actionFinished(result.agentValue)), deadline: deadline)
        try await receiveReceipt(input, owner: owner, agent: agent)
    }

    /// Deliver in-process feedback to the original role incarnation.
    private func receiveReceipt(
        _ input: ExecutionReceipt, owner: ExecutionOwner, agent: any Agent, retryHandlerFailure: Bool = true
    ) async throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        guard input.deadline.map({ $0 > .now }) ?? true else { throw CommunicationError.expired }
        guard input.sessionID == owner.sessionID else { throw CommunicationError.unauthorized }
        var input = input
        switch input.payload {
        case .executionFeedback(.actionFinished(let result)):
            input.isShellProgress = result.executionID != nil && result.roundID != nil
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
        await deliverFeedback(
            .executionFeedback(.actionFinished(result)), owner: result.owner, causality: result.causality)
    }

    func deliverActionStart(_ started: ExecutionStart) async -> ActionResultDelivery {
        guard let agent = try? await manager.agent(started.owner.agent),
            agent.descriptor.executionContracts.contains(ExecutionFeedback.contract)
        else { return .accepted }
        let causality = started.envelope.causality
        return await deliverFeedback(
            .executionFeedback(
                .actionStarted(
                    roundID: started.envelope.agentCorrelation?.roundID, callID: started.envelope.callID,
                    executionID: started.executionID, controlCapabilities: started.controlCapabilities,
                    path: started.path)),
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
            .activityEvent(event), owner: event.owner, causality: event.causality)
    }

    private func deliverFeedback(
        _ payload: ExecutionReceipt.Payload, owner: ExecutionOwner, causality: ExecutionCausality,
        roundActions: [ActionResult] = []
    ) async -> ActionResultDelivery {
        do {
            let agent = try await manager.agent(owner.agent)
            var receipt = ExecutionReceipt(sessionID: owner.sessionID, causality: causality, payload: payload)
            receipt.roundActions = roundActions
            try await receiveReceipt(receipt, owner: owner, agent: agent)
            return .accepted
        } catch CommunicationError.capacityExceeded { return .retry } catch { return .closed }
    }

    private func validateFeedbackReceiver(_ input: ExecutionReceipt, agent: any Agent) throws {
        guard agent.descriptor.executionContracts.contains(input.payload.contract) else {
            throw CommunicationError.unsupportedContract
        }
    }
}
