import Actions
import AgentCore
import Foundation
import StorageChat
import StorageTasks

extension AssistantChatWorker {
    @discardableResult func changeTask(_ change: TaskMutation, sessionID: String, inputID: String, decisionID: String?)
        async throws -> TaskReceipt
    {
        _ = try liveActionInput(sessionID: sessionID, inputID: inputID, decisionID: decisionID)
        guard !taskControlInProgress else { throw AssistantHistoryError.busy }
        taskControlInProgress = true
        defer { taskControlInProgress = false }
        guard promptRegistry != nil else { throw CommunicationError.unavailableTarget }
        let receipt = try await conversations.tasks.apply(
            change, session: sessionID, agent: descriptor.id.rawValue, requestID: decisionID)
        switch change {
        case .update: taskSessions.insert(sessionID)
        case .finish, .cancel: taskSessions.remove(sessionID)
        }
        try await taskPublication?.publish(session: sessionID, from: conversations.tasks)
        return receipt
    }

    func failTask(session: String, reason: String) async throws {
        guard taskSessions.contains(session) else { return }
        let settled = try await conversations.tasks.settle(
            session: session, agent: descriptor.id.rawValue, outcome: .failed(String(reason.prefix(512))),
            ifActive: true)
        taskSessions.remove(session)
        if let settled, let stateCredential {
            try await ActiveAgentTask.retire(settled, from: AgentTask.States.list, credential: stateCredential)
        }
        try await taskPublication?.publish(session: session, from: conversations.tasks)
    }

}
