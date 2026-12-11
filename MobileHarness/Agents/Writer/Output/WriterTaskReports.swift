import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

extension WriterAgent {
    /// Shows progress on the selected workspace's windows. Without a selected workspace there is nothing to label.
    func updateSubtitle(_ text: String, input: AgentInput) async {
        guard let run = input.taskScope?.id, delegations[run]?.lastWorkspaceID != nil else { return }
        // After `finish` or a close there is no selection, and a describe call would only fail.
        let directory = actionDirectory
        let selected = try? await EditorStatePublication.reading(editorID: AgentTaskScope.writerEditorID) {
            try await directory.readState(path: "Editor.selectedWorkspace").facts
        }
        guard let selected, String(decoding: selected, as: UTF8.self) != "null" else { return }
        do {
            _ = try await callAction(
                editingBackend.path("describeWorkspace"), args: ["subtitle": String(text.prefix(160))],
                command: "describe", input: input)
        } catch {
            guard !String(describing: error).contains("missingProject") else { return }
            deliveryFailures[run] = "Window state update pending: " + String(String(describing: error).prefix(256))
        }
    }
    func updateProgress(_ text: String, input: AgentInput, updateWindow: Bool = true) async {
        guard let id = input.taskScope?.id, requests[id] != nil, waiting[id] == nil, !cancelling.contains(id)
        else { return }
        lastSteps[id] = String(text.prefix(1000))
        if updateWindow, previews[id] != nil { await updateSubtitle(text, input: input) }
        await island.update(delegateID: id, phase: .running, step: text)
    }

    func report(
        _ text: String, scope: AgentTaskScope, input: AgentInput, status: AgentTaskSignal.Status? = nil,
        interactionID: String? = nil, kind: AgentTaskEvent.Kind? = nil,
        failure: AgentTaskFailure? = nil, persistedStatus: String? = nil, cancellationReason: String? = nil,
        publish: Bool = true
    )
        async throws
    {
        // The workspace the delegation worked in last, even after `finish` cleared its selection.
        let execution = try await executions.request(scope.id, agent: "writer")
        let workspaceID =
            delegations[scope.id]?.lastWorkspaceID ?? (execution.workspaceID.isEmpty ? nil : execution.workspaceID)
        let artifact =
            status == .succeeded ? try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) : nil
        let savedSummary = artifact?["summary"] ?? presentationCopy.text(text)
        let unverified =
            artifact?["workspaceID"] != nil
            && ["deferred", "unavailable", "unverified"].contains(artifact?["verification"] ?? "unverified")
        let summary =
            unverified
            ? savedSummary + "\n" + presentationCopy.text("The project was saved without visual verification.")
            : savedSummary
        let eventKind =
            kind
            ?? (status == nil
                ? .userInput
                : status == .succeeded ? .completed : status == .cancelled ? .cancelled : .failed)
        let displayPhase: WriterIslandPresentation.Phase =
            eventKind == .declined
            ? .declined
            : persistedStatus == "interrupted"
                ? .interrupted
                : status == .succeeded
                    ? .completed
                    : status == .failed
                        ? .failed
                        : status == .cancelled ? .cancelled : interactionID == nil ? .running : .waitingUser
        let eventSequence = (eventSequences[scope.id] ?? 0) + 1
        eventSequences[scope.id] = eventSequence
        taskPhases[scope.id] = status == .cancelled ? "cancelling" : interactionID == nil ? "running" : "waitingUser"
        lastSteps[scope.id] = String(summary.prefix(1000))
        let event = AgentTaskEvent(
            sequence: eventSequence, kind: eventKind,
            goal: requests[scope.id].map { String($0.goal.prefix(240)) },
            windowID: await renderWindowID(scope.id), failure: failure)
        let content = try AgentTaskContent(
            text: String(summary.prefix(1000)),
            stage: status == nil ? (interactionID == nil ? .running : .waitingUser) : .completed,
            interactionID: interactionID, artifactID: workspaceID, event: event)
        if let status {
            let signal = try content.signal(.result, scope: scope, status: status)
            let completion = try AgentTaskResponse(signal)
            let data = try JSONEncoder().encode(completion)
            // All model/file cleanup has joined. Release creation immediately, before awaiting
            // the independent metadata transaction or any Assistant/Gateway delivery.
            requests.removeValue(forKey: scope.id)
            pendingRevisions.removeValue(forKey: scope.id)
            waiting.removeValue(forKey: scope.id)
            pendingReports.removeValue(forKey: scope.id)
            heldModels.removeValue(forKey: scope.id)
            inputs.removeValue(forKey: scope.id)
            taskPhases.removeValue(forKey: scope.id)
            try await executions.completeRequest(
                scope.id, eventID: event.eventID, result: data,
                status: persistedStatus ?? (status == .succeeded ? "completed" : status.rawValue),
                failure: status == .failed ? failure.map(WriterDiagnostics.describe) ?? summary : nil,
                cancellationReason: cancellationReason)
            if let workspaceID, eventKind != .declined {
                switch status {
                case .succeeded: workspaceOutcomes.removeValue(forKey: workspaceID)
                case .cancelled: workspaceOutcomes[workspaceID] = .cancelled
                case .failed: workspaceOutcomes[workspaceID] = .failed
                }
            }
            await island.update(delegateID: scope.id, phase: displayPhase, step: summary)
            forget(scope.id)
            // Published once; a missed report is not resent.
            do {
                if publish { try await sendReport(completion, reference: scope.id) }
            } catch {
                deliveryFailures[scope.id] =
                    "Writer report not delivered: " + String(String(describing: error).prefix(256))
            }
            var retirement: String?
            do {
                guard let peerOutput else { throw WriterFailure.unavailable }
                try await peerOutput.retireTask(signal)
            } catch {
                retirement = String(String(describing: error).prefix(1024))
            }
            // Completion is persisted; a failed retirement is recorded, never retried as another completion.
            do { try await executions.retireRequest(scope.id, failure: retirement) } catch {
                failures[scope.id] = "Writer retirement not recorded: " + String(String(describing: error).prefix(256))
            }
            return
        }
        if let interactionID {
            try await executions.saveInteraction(
                delegateID: scope.id, interactionID: interactionID, data: JSONEncoder().encode(content))
        }
        if previews[scope.id] != nil { await updateSubtitle(summary, input: input) }
        await island.update(delegateID: scope.id, phase: displayPhase, step: summary)
        if let interactionID {
            await stopQuestionDelivery()
            guard waiting[scope.id] == interactionID, lifecycle == .running, !cancelling.contains(scope.id) else {
                return
            }
            let question = AgentTaskQuestion(scope: scope, content: content)
            let task = Task { await sendQuestion(question, interactionID: interactionID, input: input) }
            questionDelivery = (interactionID, task)
            return
        }
        enqueueReport(content, scope: scope, input: input, kind: eventKind)
    }

    func stopQuestionDelivery() async {
        guard let delivery = questionDelivery else { return }
        delivery.task.cancel()
        await delivery.task.value
    }

    private func sendQuestion(_ question: AgentTaskQuestion, interactionID: String, input: AgentInput) async {
        let scope = question.scope
        defer {
            if questionDelivery?.interactionID == interactionID { questionDelivery = nil }
        }
        do {
            guard let messaging else { throw WriterFailure.unavailable }
            let reply = try await messaging.send(question.message, parent: input, to: scope.requester)
            guard reply.reference == scope.id, reply.state == "received" else {
                throw CommunicationError.invalidPayload
            }
        } catch {
            guard !Task.isCancelled, waiting[scope.id] == interactionID else { return }
            deliveryFailures[scope.id] =
                "Writer question not acknowledged: " + String(String(describing: error).prefix(256))
        }
    }

    func reportMilestone(_ milestone: WriterMilestone, input: AgentInput) async {
        // Read the window first so the event sequence below advances without suspension.
        var window: String?
        if let id = input.taskScope?.id { window = await renderWindowID(id) }
        guard let scope = input.taskScope, let request = requests[scope.id],
            waiting[scope.id] == nil, !cancelling.contains(scope.id), !suspending.contains(scope.id)
        else { return }
        let kind: AgentTaskEvent.Kind
        let text: String
        switch milestone {
        case .draftUpdated:
            kind = .draftUpdated
            text = "The first changes are in the draft. Work continues."
        case .recovering:
            kind = .recovering
            text = "A writing step failed. Retrying."
        case .renderIssue:
            kind = .recovering
            text = "The render check found a problem. Fixing it."
        }
        guard reportedMilestones[scope.id, default: []].insert(kind).inserted else { return }
        let sequence = (eventSequences[scope.id] ?? 0) + 1
        eventSequences[scope.id] = sequence
        let event = AgentTaskEvent(
            sequence: sequence, kind: kind, goal: String(request.goal.prefix(240)), windowID: window)
        do {
            enqueueReport(
                try AgentTaskContent(
                    text: presentationCopy.text(text), artifactID: delegations[scope.id]?.lastWorkspaceID,
                    event: event),
                scope: scope, input: input, kind: kind)
        } catch {
            deliveryFailures[scope.id] =
                "Writer report preparation failed: " + String(String(describing: error).prefix(256))
        }
    }

    func enqueueReport(
        _ content: AgentTaskContent, scope: AgentTaskScope, input: AgentInput, kind: AgentTaskEvent.Kind
    ) {
        var queue = pendingReports[scope.id] ?? []
        queue.removeAll {
            $0.content.event?.kind == kind
        }
        queue.append(PendingReport(content: content, scope: scope, input: input))
        pendingReports[scope.id] = queue
        startReports()
    }

    func startReports() {
        guard reportWorker == nil, lifecycle != .paused, !pendingReports.isEmpty else { return }
        reportWorker = Task { await pumpReports() }
    }
    private func pumpReports() async {
        defer {
            reportWorker = nil
            if lifecycle == .running { startReports() }
        }
        while !Task.isCancelled, lifecycle != .paused,
            let id = pendingReports.keys.sorted().first, let pending = pendingReports[id]?.first
        {
            pendingReports[id]?.removeFirst()
            if pendingReports[id]?.isEmpty == true { pendingReports.removeValue(forKey: id) }
            do {
                try await deliver(pending)
                deliveryFailures.removeValue(forKey: id)
            } catch {
                if Task.isCancelled || lifecycle == .paused { return }
                // Published once; a missed report is not resent.
                deliveryFailures[id] =
                    "Writer report not delivered: " + String(String(describing: error).prefix(256))
            }

        }
    }
    func deliver(_ pending: PendingReport) async throws {
        guard let messaging else { throw WriterFailure.unavailable }
        let content = pending.content
        let scope = pending.scope
        let report = try AgentTaskResponse(content.signal(.progress, scope: scope))
        try await messaging.publish(report.message, parent: pending.input)
    }
    func presentIsland(_ operation: String, parameters: [String: String], sessionID: String) async throws {
        guard let executionPort else { throw WriterFailure.unavailable }
        let call = ToolCall(id: UUID().uuidString, toolPath: operation, arguments: parameters)
        sequence += 1
        let result = try await executionPort.callInternalTool(
            .init(
                source: .writer, context: ProcessingContext(sessionID: sessionID, source: "writer"),
                output: .toolCall(call), sequence: sequence))
        if result.isCancellationOnly { throw CancellationError() }
        guard !result.isError, result.tool != nil else {
            throw WriterToolFailure(result.failure ?? "Island presentation rejected", context: ["tool": call.toolPath])
        }
    }
    private func sendReport(_ report: AgentTaskResponse, reference: String) async throws {
        guard let messaging else { throw WriterFailure.unavailable }
        let parent = AgentInput(
            id: report.signal.scope.id, sessionID: report.signal.scope.sessionID,
            payload: .observation(report.message))
        try await messaging.publish(report.publication(scope: reference), parent: parent)
    }

    /// The render window of the workspace the delegation opened last, read from the Web State.
    func renderWindowID(_ delegateID: String) async -> String? {
        guard let workspaceID = delegations[delegateID]?.lastWorkspaceID else { return nil }
        let directory = actionDirectory
        guard let facts = try? await directory.readState(path: "Web.workspaces").facts,
            let windows = try? JSONDecoder().decode([WriterRenderWindow].self, from: facts)
        else { return nil }
        return windows.first { $0.workspaceID == workspaceID }?.windowID
    }

    /// Refreshes the render window with a script-free view while content streams.
    func previewSelectedWorkspace(input: AgentInput) async throws -> String {
        guard let id = input.taskScope?.id, let workspaceID = delegations[id]?.lastWorkspaceID else {
            return #"{"status":"unavailable","reason":"closed"}"#
        }
        return try await callAction(
            WriterWorkspaceActions.preview, args: ["workspaceID": workspaceID], command: "preview", input: input)
    }
}
