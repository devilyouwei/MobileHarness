import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    public func receiveRequest(_ request: AgentProtocolRequest) async throws -> AgentRequestReply {
        let input = request.input
        guard case .observation(let message) = input.payload, message.operation == request.operation else {
            throw CommunicationError.invalidPayload
        }
        if let query = message.content(as: AgentTaskQuery.self) {
            guard query.scope.executor == .writer, query.scope.sessionID == input.sessionID,
                query.scope.requester.rawValue == input.metadata.source,
                let original = try await communications.agentMessage(query.scope.id),
                original.sender == input.metadata.source, original.receiver == "writer",
                original.sourceSessionID == query.scope.sessionID
            else { throw CommunicationError.unauthorized }
            let reference = original.replyTo ?? original.id
            if request.operation == .status {
                guard let status = try await executions.requestStatus(reference, agent: "writer") else {
                    throw CommunicationError.scopeClosed
                }
                return AgentRequestReply(requestID: input.id, reference: reference, state: status)
            }
            guard request.operation == .cancel, let originalInput = inputs[reference],
                let scope = originalInput.taskScope, input.metadata.origin == .agent, input.metadata.incarnation != nil,
                originalInput.metadata.incarnation == input.metadata.incarnation || waiting[reference] != nil,
                scope.requester == query.scope.requester,
                scope.executor == query.scope.executor, scope.sessionID == query.scope.sessionID
            else { throw CommunicationError.scopeClosed }
            try await acceptCancellation(input.id, scope: scope, reason: query.reason ?? "Task cancelled")
            return AgentRequestReply(requestID: input.id, reference: reference, state: "cancelling")
        }
        guard [.submit, .update, .answer].contains(request.operation) else {
            throw CommunicationError.unsupportedContract
        }
        guard case .submission = request.body else { throw CommunicationError.unsupportedContract }
        return try await admit(input)
    }

    public func receive(_ input: AgentInput) async throws {
        _ = try await admit(input)
    }

    private func admit(_ input: AgentInput) async throws -> AgentRequestReply {
        guard lifecycle == .running, !modelChanging else { throw WriterFailure.unavailable }
        guard case .observation(let message) = input.payload, input.metadata.origin == .agent,
            !input.metadata.source.isEmpty, input.metadata.incarnation != nil,
            let content = message.content(as: AgentTaskRequest.self), input.id == content.id, input.taskScope == nil
        else { throw CommunicationError.unauthorized }
        try content.validate()
        try Task.checkCancellation()
        guard admission == nil else { throw WriterFailure.capacity }
        let operation = Task { try await decide(content, input: input) }
        admission = operation
        defer { admission = nil }
        return try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
        }
    }

    private func decide(_ content: AgentTaskRequest, input: AgentInput) async throws -> AgentRequestReply {
        try await communications.enqueueAgentMessage(
            .init(
                id: content.id, sender: input.metadata.source, receiver: descriptor.id.rawValue,
                contract: AgentTaskRequest.contract, payload: try content.message.encodedContent(),
                correlationID: content.replyTo ?? content.id, replyTo: content.replyTo,
                senderContext: content.senderContext, sourceSessionID: input.sessionID, dedupeKey: content.id))
        if try await communications.isAgentMessageConsumed(content.id) {
            // A repeated delivery cannot start another worker.
            if let state = try await executions.requestStatus(content.id, agent: "writer") {
                guard !["failed", "interrupted", "requested"].contains(state) else {
                    throw WriterToolFailure("Writer request is " + state + ".")
                }
                return .init(requestID: input.id, reference: content.id, state: "accepted")
            }
            throw WriterToolFailure("Writer already processed this message.")
        }
        try await communications.receiveAgentMessage(content.id, receiver: descriptor.id.rawValue, consumed: false)
        do {
            try Task.checkCancellation()
            guard lifecycle == .running, !modelChanging else { throw WriterFailure.unavailable }
            return try await processMessage(content, input: input)
        } catch {
            try await communications.receiveAgentMessage(content.id, receiver: descriptor.id.rawValue, consumed: true)
            throw error
        }
    }
}
