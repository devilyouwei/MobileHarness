import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import StorageTasks
import UI

/// Cancellation and background-execution expiry of a running delegation.
extension WriterAgent {
    func acceptCancellation(_ messageID: String, scope: AgentTaskScope, reason: String) async throws {
        let id = scope.id
        guard lifecycle != .stopped, let original = inputs[id], requests[id] != nil else {
            throw CommunicationError.scopeClosed
        }
        guard finalizing[id] == nil, cancellationReasons[id] == nil, cancellationAdmissions[id] == nil else {
            throw CommunicationError.scopeClosed
        }
        let admission = Task {
            let accepted = try await executions.acceptWriterCancellation(messageID, requestID: id, reason: reason)
            if accepted, requests[id] != nil {
                await cancelExecution(scope, original: original, reason: reason)
            }
        }
        cancellationAdmissions[id] = admission
        defer { cancellationAdmissions[id] = nil }
        try await admission.value
    }

    func cancelExecution(_ scope: AgentTaskScope, original: AgentInput, reason: String) async {
        let id = scope.id
        guard finalizing[id] == nil, cancellationReasons[id] == nil else { return }
        cancellationReasons[id] = reason
        taskPhases[id] = "cancelling"
        if let worker = workers[id] {
            worker.cancel()
            await streaming.revoke(editorID: AgentTaskScope.writerEditorID)
        } else {
            workers[id] = Task {
                await streaming.revoke(editorID: AgentTaskScope.writerEditorID)
                do {
                    try await streaming.settle(editorID: AgentTaskScope.writerEditorID)
                    try await report(
                        "Writing was cancelled. The draft was kept.", scope: scope, input: original, status: .cancelled)
                } catch {
                    failures[id] = String(describing: error)
                    do {
                        try await report(
                            "Cancellation cleanup failed: " + String(describing: error), scope: scope, input: original,
                            status: .failed)
                    } catch { failures[id] = String(describing: error) }
                }
                workers.removeValue(forKey: id)
            }
        }
        if cancellationReasons[id] != nil {
            await island.update(
                delegateID: id, phase: .cancelling, step: "Stopping the model and closing file operations.")
        }
    }

    func beginBackground(for id: String) async -> WriterBackgroundExecution? {
        guard lifecycle == .running, sceneActive, !Task.isCancelled, let startBackground else { return nil }
        let token = UUID()
        backgroundRuns[id] = token
        backgroundFailure = nil
        return await startBackground(
            { [weak self] in await self?.expireBackground(id, token: token) },
            { [weak self] failure in await self?.recordBackgroundFailure(failure, id: id, token: token) })
    }
    private func recordBackgroundFailure(_ failure: String, id: String, token: UUID) {
        guard backgroundRuns[id] == token else { return }
        backgroundFailure = String(failure.prefix(256))
    }
    private func expireBackground(_ id: String, token: UUID) async {
        guard lifecycle == .running, backgroundRuns[id] == token, let worker = workers[id],
            finalizing[id] == nil, cancellationReasons[id] == nil, !suspending.contains(id),
            expiredBackgroundRuns.insert(id).inserted
        else { return }
        worker.cancel()
        await streaming.revoke(editorID: AgentTaskScope.writerEditorID)
    }
}
