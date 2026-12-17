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
        // After a close there is no selection, and a describe call would only fail.
        let tree = capabilityTree
        let selected = try? await EditorStatePublication.reading(editorID: AgentTaskScope.writerEditorID) {
            try await tree.node(Editor.self).read(Editor.States.selectedWorkspace).facts
        }
        guard let selected, String(decoding: selected, as: UTF8.self) != "null" else { return }
        do {
            _ = try await invokeTool(
                editingBackend.describe(subtitle: String(text.prefix(160))),
                command: "describe", input: input)
        } catch {
            guard !String(describing: error).contains("missingProject") else { return }
            deliveryFailures[run] = "Window state update pending: " + String(String(describing: error).prefix(256))
        }
    }
    func updateProgress(_ text: String, input: AgentInput, updateWindow: Bool = true) async {
        guard let id = input.taskScope?.id, requests[id] != nil, waiting[id] == nil, cancellationReasons[id] == nil
        else { return }
        lastSteps[id] = String(text.prefix(1000))
        if updateWindow, previews[id] != nil { await updateSubtitle(text, input: input) }
        await island.update(delegateID: id, phase: .running, step: text)
    }

    func report(
        _ text: String, scope: AgentTaskScope, input: AgentInput, status: AgentTaskSignal.Status,
        failure: AgentTaskFailure? = nil, persistedStatus: String? = nil,
        publish: Bool = true
    )
        async throws
    {
        let execution = try await executions.request(scope.id, agent: "writer")
        let workspaceID =
            delegations[scope.id]?.lastWorkspaceID ?? (execution.workspaceID.isEmpty ? nil : execution.workspaceID)
        let summary = presentationCopy.text(text)
        let eventKind: AgentTaskEvent.Kind =
            status == .succeeded ? .completed : status == .cancelled ? .cancelled : .failed
        let cancellationReason: String?
        if status == .cancelled, case .cancelled(let reason) = finalizing[scope.id] {
            cancellationReason = reason
        } else {
            cancellationReason = status == .cancelled ? cancellationReasons[scope.id] : nil
        }
        let displayPhase: WriterIslandPresentation.Phase =
            persistedStatus == "interrupted"
            ? .interrupted : status == .succeeded ? .completed : status == .failed ? .failed : .cancelled
        let eventSequence = (eventSequences[scope.id] ?? 0) + 1
        eventSequences[scope.id] = eventSequence
        taskPhases[scope.id] = status == .cancelled ? "cancelling" : "finishing"
        lastSteps[scope.id] = String(summary.prefix(1000))
        let event = AgentTaskEvent(
            sequence: eventSequence, kind: eventKind,
            windowID: await renderWindowID(scope.id), failure: failure)
        let content = try AgentTaskContent(
            text: status == .succeeded ? "Scope closed" : String(summary.prefix(1000)),
            stage: .completed,
            artifactID: workspaceID, event: event)
        do {
            if status != .succeeded, finalizing[scope.id] == nil {
                let outcome: AgentTaskOutcome =
                    status == .cancelled
                    ? .cancelled(cancellationReason ?? summary)
                    : .failed(String((failure?.message ?? summary).prefix(512)))
                let settled = try await tasks.settle(
                    session: scope.sessionID, agent: scope.executor.rawValue, outcome: outcome, ifActive: true)
                if let settled, let stateCredential {
                    try await ActiveAgentTask.retire(settled, from: AgentTask.States.list, credential: stateCredential)
                }
                try await taskPublication?.publish(session: scope.sessionID, from: tasks)
            }
            let signal = try content.signal(.result, scope: scope, status: status)
            let completion = try AgentTaskResponse(signal)
            // All model/file cleanup has joined. Release creation immediately, before awaiting
            // the independent metadata transaction or any Assistant/Gateway delivery.
            requests.removeValue(forKey: scope.id)
            pendingRevisions.removeValue(forKey: scope.id)
            waiting.removeValue(forKey: scope.id)
            heldModels.removeValue(forKey: scope.id)
            inputs.removeValue(forKey: scope.id)
            taskPhases.removeValue(forKey: scope.id)
            try await executions.completeRequest(
                scope.id, eventID: event.eventID,
                status: persistedStatus ?? (status == .succeeded ? "completed" : status.rawValue),
                failure: status == .failed ? failure.map(WriterDiagnostics.describe) ?? summary : nil,
                cancellationReason: cancellationReason)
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
    }

    func presentIsland(_ call: NodeInvocation, sessionID: String) async throws {
        guard let executionPort else { throw WriterFailure.unavailable }
        sequence += 1
        let result = try await executionPort.call(
            .init(
                source: .writer, context: ProcessingContext(sessionID: sessionID, source: "writer"),
                output: .nodeRequest(call), sequence: sequence), delivery: .internalCompletion)
        if result.isCancellationOnly { throw CancellationError() }
        guard !result.isError, result.tool != nil else {
            throw WriterToolFailure(result.failure ?? "Island presentation rejected", context: ["tool": call.path])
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
        let tree = capabilityTree
        guard let facts = try? await tree.node(Web.self).read(Web.States.workspaces).facts,
            let windows = try? JSONDecoder().decode([WriterRenderWindow].self, from: facts)
        else { return nil }
        return windows.first { $0.workspaceID == workspaceID }?.windowID
    }

    /// Refreshes the render window with a script-free view while content streams.
    func previewSelectedWorkspace(input: AgentInput) async throws -> String {
        guard let id = input.taskScope?.id, let workspaceID = delegations[id]?.lastWorkspaceID else {
            return #"{"status":"unavailable","reason":"closed"}"#
        }
        return try await invokeTool(
            Web.previewWorkspace(workspaceID: workspaceID).identified(), command: "preview", input: input)
    }
}
