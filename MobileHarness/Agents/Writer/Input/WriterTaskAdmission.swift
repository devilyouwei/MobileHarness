import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

/// Admission of new delegations and of follow-ups, answers and stop requests for the active one.
extension WriterAgent {
    func processMessage(_ content: AgentTaskRequest, input: AgentInput) async throws -> AgentRequestReply {
        if let active = inputs.values.first, let scope = active.taskScope {
            guard scope.sessionID == input.sessionID, scope.requester.rawValue == input.metadata.source,
                active.metadata.incarnation == input.metadata.incarnation || waiting[scope.id] != nil,
                let request = requests[scope.id]
            else { throw WriterToolFailure("Writer is working on another assignment.") }
            guard !cancelling.contains(scope.id), cancellationAdmissions[scope.id] == nil,
                !finalizing.contains(scope.id)
            else { throw WriterToolFailure("Writer is finishing the current assignment. Wait for cleanup.") }
            let question = waiting[scope.id]
            if let replyTo = content.replyTo {
                guard replyTo == scope.id, content.operation == .update || content.interactionID == question
                else { throw WriterToolFailure("That question has closed. Send your request again.") }
            }
            let direction: WriterInboxIntent
            if content.operation == .update || content.operation == .answer {
                direction = .followUp
            } else {
                let held = heldModels[scope.id]
                let selected: ChatModel
                if let held { selected = held } else { selected = try await model() }
                direction = try await WriterInboxIntent.classify(
                    content.text, goal: request.text,
                    question: question == nil ? nil : lastSteps[scope.id], model: selected.capability,
                    language: request.language)
            }
            guard direction != .newWork else {
                throw WriterToolFailure("Wait for Writer to finish before starting a new assignment.")
            }
            try Task.checkCancellation()
            guard lifecycle == .running else { throw CancellationError() }
            guard inputs[scope.id]?.taskScope == scope, waiting[scope.id] == question, !finalizing.contains(scope.id)
            else { throw WriterToolFailure("The assignment or question changed. Send the message again.") }
            if direction == .followUp, question != nil, content.replyTo != nil, content.interactionID != question {
                throw WriterToolFailure("Wait for Writer’s question before answering.")
            }
            try await communications.associateAgentMessage(content.id, receiver: "writer", replyTo: scope.id)
            if direction == .stop {
                try await acceptCancellation(content.id, scope: scope, reason: content.text)
            } else {
                try await acceptInput(
                    AgentTaskContent(text: content.text, interactionID: question), messageID: content.id, scope: scope)
            }
            return .init(
                requestID: input.id, reference: scope.id,
                state: direction == .stop ? "cancelling" : (question == nil ? "updated" : "answered"))
        }
        guard content.replyTo == nil, content.operation == nil || content.operation == .submit else {
            throw WriterToolFailure("This Writer assignment has ended.")
        }
        guard let peerOutput else { throw WriterFailure.unavailable }
        let scope = AgentTaskScope(
            id: input.id, requester: AgentID(rawValue: input.metadata.source),
            executor: descriptor.id, sessionID: input.sessionID, execution: .background)
        let release = try await peerOutput.authorizeReceivedTask(scope, input)
        do {
            try Task.checkCancellation()
            try await startRequest(
                Request(goal: content.text),
                input: AgentInput(
                    id: input.id, sessionID: input.sessionID, payload: input.payload, metadata: input.metadata,
                    turn: input.turn, taskScope: scope), scope: scope)
            return .init(requestID: input.id, reference: scope.id, state: "accepted")
        } catch {
            await release()
            throw error
        }
    }

    private func acceptInput(_ content: AgentTaskContent, messageID: String, scope: AgentTaskScope) async throws {
        let id = scope.id
        guard !finalizing.contains(id) else { throw CommunicationError.scopeClosed }
        guard content.interactionID == waiting[id] else { throw CommunicationError.invalidPayload }
        guard requests[id] != nil, !cancelling.contains(id), cancellationAdmissions[id] == nil,
            (pendingRevisions[id]?.count ?? 0) < 8
        else { throw WriterFailure.capacity }
        if let interaction = waiting[id] {
            guard var request = requests[id], let original = inputs[id] else {
                throw CommunicationError.invalidPayload
            }
            request.followUps.append(
                try AgentPrompts.text("Writer/Prompts", "clarification", ["text": content.text]))
            guard request.text.utf8.count <= WriterBudget.request else { throw WriterFailure.capacity }
            guard
                try await executions.acceptWriterInput(
                    messageID, requestID: id, questionID: interaction)
            else { throw CommunicationError.scopeClosed }
            questionDelivery?.task.cancel()
            requests[id] = request
            waiting.removeValue(forKey: id)
            taskPhases[id] = "running"
            if lifecycle == .running, workers[id] == nil {
                launchWorker(request, input: original, scope: scope, userInitiated: true)
            }
            let event = AgentTaskEvent(
                sequence: (eventSequences[id] ?? 0) + 1, kind: .inputAccepted)
            eventSequences[id] = event.sequence
            enqueueReport(
                try AgentTaskContent(
                    text: presentationCopy.text("Got your update. Continuing the project."), event: event),
                scope: scope, input: original, kind: .inputAccepted)
            await island.update(delegateID: id, phase: .running, step: "Got your update. Continuing the project.")
        } else {
            let pendingBytes = pendingRevisions[id, default: []].reduce(0) { $0 + $1.utf8.count + 32 }
            guard
                (requests[id]?.text.utf8.count ?? 0) + pendingBytes + content.text.utf8.count + 32
                    <= WriterBudget.request
            else {
                throw WriterFailure.capacity
            }
            guard
                try await executions.acceptWriterInput(messageID, requestID: id, questionID: nil)
            else { return }
            pendingRevisions[id, default: []].append(content.text)
            await island.update(
                delegateID: id, phase: .running, step: "Got your update. It will be used in the next editing step.")
        }
    }

    private func startRequest(_ request: Request, input: AgentInput, scope: AgentTaskScope) async throws {
        var request = request
        request.language = AgentPrompts.normalizedLanguage(language())
        let id = scope.id
        guard lifecycle == .running, requests[id] == nil
        else { throw WriterFailure.unavailable }
        guard request.goal.utf8.count <= WriterBudget.request,
            !request.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw WriterFailure.capacity }
        let goal = request.goal
        let delegation = try await executions.beginRequest(
            delegateID: id, workspaceID: nil, goal: goal, input: goal, sourceDialog: nil, agent: "writer")
        guard delegation.status == "running" else { throw WriterFailure.unavailable }
        delegations[id] = .init()
        requests[id] = request
        inputs[id] = input
        pendingRevisions[id] = []
        taskPhases[id] = "starting"
        guard lifecycle == .running, !Task.isCancelled else {
            try await report(
                "Writer stopped during admission; no creative effects ran.", scope: scope, input: input,
                status: .failed, persistedStatus: "interrupted", publish: false)
            throw WriterFailure.unavailable
        }
        launchWorker(request, input: input, scope: scope, userInitiated: true)
        processedInputs += 1
    }
}
