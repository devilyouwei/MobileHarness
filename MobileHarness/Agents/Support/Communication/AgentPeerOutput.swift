import AgentCore
import Foundation
import FunctionContracts
import Gateway
import StorageTasks

/// A producer-bound route for role messages and delegated-task admission.
public struct AgentPeerOutputPort: Sendable {
    let submit: @Sendable (OutputEnvelope) async throws -> OutputExecutionResult
    let retireTask: @Sendable (AgentTaskSignal) async throws -> Void
    let authorizeReceivedTask: @Sendable (AgentTaskScope, AgentInput) async throws -> (@Sendable () async -> Void)

    public func send(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        guard case .communication = envelope.output else { throw HarnessError.forbiddenOutput }
        return try await submit(envelope)
    }
}

extension AgentOutputRouter {
    public func bindCommunications(_ repository: any AgentMessageRepository) throws {
        if let communications {
            guard communications.storageScope == repository.storageScope else {
                throw CommunicationError.invalidPayload
            }
            return
        }
        communications = repository
    }

    public func messaging(for source: AgentID) async throws -> AgentMessaging {
        let incarnation = try await manager.identity(source)
        guard policy?.agents[source] != nil else { throw CommunicationError.unauthorized }
        return AgentMessaging(
            subscribe: { [weak self] filter in
                guard let self else { throw CommunicationError.scopeClosed }
                return try await self.requests.subscribe(filter, consumer: source, incarnation: incarnation)
            },
            operation: { [weak self] observation, parent, target in
                guard let self else { throw CommunicationError.scopeClosed }
                return try await self.emit(
                    observation, parent: parent, source: source, incarnation: incarnation, target: target)
            })
    }

    func emit(
        _ observation: AgentMessage, parent: AgentInput, source: AgentID,
        incarnation: String, target: AgentID?, messageID: String? = nil
    ) async throws -> DeliveryReport {
        try await emit(
            observation, inputID: parent.id, sessionID: parent.sessionID,
            metadata: parent.metadata, turn: parent.turn, source: source, incarnation: incarnation, target: target,
            messageID: messageID)
    }

    private func emit(
        _ observation: AgentMessage, inputID: String, sessionID: String,
        metadata: InputMetadata, turn: AgentTurn?, source: AgentID, incarnation: String, target: AgentID?,
        messageID: String? = nil
    ) async throws -> DeliveryReport {
        var target = target ?? observation.eventOwner
        if target == nil, let reference = observation.eventScope,
            let record = try await communications?.agentMessage(reference)
        {
            guard record.receiver == source.rawValue else { throw CommunicationError.unauthorized }
            target = AgentID(rawValue: record.sender)
        }
        guard !closed else { throw CommunicationError.scopeClosed }
        let kind = observation.taskSignal?.kind
        if kind != .cancel && kind != .result {
            try admission?.check()
        }
        var issuedGrant: (String, String)?
        do {
            try Task.checkCancellation()
            guard let policy, let declaration = policy.agents[source] else {
                throw CommunicationError.unauthorized
            }
            guard emitting[source, default: 0] < 16 else { throw CommunicationError.capacityExceeded }
            emitting[source, default: 0] += 1
            defer { emitting[source, default: 1] -= 1 }
            try await manager.validate(source, incarnation: incarnation, sessionID: sessionID)
            _ = try policy.contracts.validatedSize(observation)
            guard let contract = policy.contracts[observation.contract] else {
                throw CommunicationError.unsupportedContract
            }
            let channel: String
            if contract.isPublication {
                guard let binding = declaration.publications.first(where: { $0.protocol == observation.contract })
                else {
                    throw CommunicationError.unauthorized
                }
                channel = binding.channel
            } else if let target {
                guard policy.agents[target] != nil else { throw CommunicationError.unknownTarget }
                guard policy.agents[target]?.requests.contains(observation.contract) == true else {
                    throw CommunicationError.unsupportedContract
                }
                guard let name = policy.sendChannel(for: observation.contract, from: source) else {
                    throw SignalTransportError.channelUnavailable(observation.contract)
                }
                channel = name
            } else {
                throw CommunicationError.unknownTarget
            }
            if let signal = observation.content(as: AgentTaskResponse.self)?.signal {
                guard source == signal.scope.executor, target == signal.scope.requester,
                    sessionID == signal.scope.sessionID
                else { throw CommunicationError.unauthorized }
                if signal.kind == .progress {
                    try await manager.validateTask(signal.scope, agent: source, sessionID: sessionID)
                }
            }
            // These commands are newly produced work, not forwarded sensor observations. Their
            // admission deadline starts now; the accepted input may outlive its original routing TTL.
            let task = observation.content(as: AgentTaskSignal.self)
            if let task {
                try task.validate()
                let incoming = task.kind == .request || task.kind == .input || task.kind == .cancel
                guard incoming || source != .writer else { throw CommunicationError.unauthorized }
                guard sessionID == task.scope.sessionID,
                    source == (incoming ? task.scope.requester : task.scope.executor),
                    target == (incoming ? task.scope.executor : task.scope.requester)
                else { throw CommunicationError.unauthorized }
                if task.kind == .request {
                    let token = try await manager.grantTask(task.scope, sender: source)
                    issuedGrant = (task.scope.id, token)
                } else {
                    try await manager.validateTask(task.scope, agent: source, sessionID: sessionID)
                    if task.kind == .input { try await manager.validateTaskInput(task.scope, agent: source) }
                    if task.kind == .cancel { try await manager.cancelTask(task.scope, requester: source) }
                    if task.kind == .result {
                        let completion = try await manager.beginTaskCompletion(task.scope, executor: source)
                        try await joinTaskCompletion(
                            task.scope, owner: completion.owner, schedulingScopes: completion.schedulingScopes,
                            succeeded: task.status == .succeeded)
                    }
                }
            }
            let generatedCommand = contract.startsNewWork
            guard (0..<8).contains(metadata.hops) else { throw CommunicationError.hopLimitExceeded }
            guard generatedCommand || !metadata.expired else { throw CommunicationError.expired }
            sequences[source, default: 0] += 1
            let payload = InputPayload.observation(observation)
            var eventID = observation.id
            if eventID == nil, let signal = observation.content(as: AgentTaskResponse.self)?.signal {
                eventID = try AgentTaskContent.decode(signal).event?.eventID
                guard eventID != nil else { throw CommunicationError.invalidPayload }
            }
            let communicationID = task?.kind == .request ? task?.scope.id : eventID ?? messageID
            let durableID = communicationID ?? UUID().uuidString
            let input = AgentInput(
                id: durableID,
                sessionID: sessionID, payload: payload,
                metadata: InputMetadata(
                    payload: payload, source: source.rawValue, incarnation: incarnation, origin: .agent,
                    capturedAt: metadata.capturedAt, sequence: sequences[source]!, rootID: metadata.rootID,
                    parentID: inputID, hops: metadata.hops + 1,
                    deadline: generatedCommand ? nil : metadata.deadline, generation: metadata.generation,
                    topic: channel),
                turn: turn,
                taskScope: task.flatMap {
                    ($0.kind == .request || $0.kind == .input || $0.kind == .cancel) ? $0.scope : nil
                })
            let report: DeliveryReport
            if contract.isPublication {
                if observation.content(as: AgentTaskResponse.self) != nil,
                    let reference = observation.eventScope,
                    let record = try await communications?.agentMessage(reference)
                {
                    guard record.sender == target?.rawValue, record.receiver == source.rawValue,
                        record.sourceSessionID == nil || record.sourceSessionID == sessionID
                    else { throw CommunicationError.unauthorized }
                }
                let observe: (@Sendable (AgentInput) async throws -> Void)? =
                    observedContracts.contains(observation.contract) ? observeEvent : nil
                report = try await requests.publishInternal(
                    input, observe: observe, scope: observation.eventScope,
                    audience: target.map { [$0] })
            } else {
                guard let target else { throw CommunicationError.unknownTarget }
                report = try await requests.sendInternal(
                    input, to: target, incarnation: try await manager.identity(target))
            }
            if let task {
                if task.kind == .result
                    || (task.kind == .request && (report.delivered.isEmpty || !report.rejected.isEmpty))
                {
                    await manager.retireTask(task.scope.id)
                }
            }
            return report
        } catch {
            if let issuedGrant { await manager.retireTask(issuedGrant.0, admissionID: issuedGrant.1) }
            throw error
        }
    }
}
