import AgentCore
import Foundation
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

extension AssistantChatWorker {
    func prepareSignal(_ input: AgentInput) async throws {
        let snapshot = try await contextRepository.snapshot()
        let disposition = try State.preprocess(input, state: snapshot.state)
        if input.payload.kind == .audio || input.payload.kind == .image { return }
        if usesActionTree { try actionSessions?.open(session: input.sessionID) }
        let consumed: Bool
        if case .text = input.payload {
            consumed = false
        } else if case .transcript(_, final: true)? = input.payload.perception {
            consumed = false
        } else {
            consumed = disposition == .control
        }
        try await contextRepository.recordSignal(
            input, disposition: disposition, admissionSequence: snapshot.revision + 1,
            consumed: consumed, retainingLast: 4096
        ) { context in
            context.state.admissionSequence += 1
            if var tasks = context.state.taskState {
                if input.payload.kind == .text || AssistantInputMessage.isUser(input) {
                    try tasks.bind(input.id, task: tasks.activeTaskID)
                }
                context.state.taskState = tasks
            }
            if case .text = input.payload {
                try context.beginWork(input.id, sessionID: input.sessionID)
            } else if case .transcript(_, final: true)? = input.payload.perception {
                try context.beginWork(input.id, sessionID: input.sessionID)
            }
        }
        if usesActionTree,
            input.payload.kind == .text
                || {
                    if case .transcript(_, final: true)? = input.payload.perception { return true }
                    return false
                }(), let tasks = try await contextRepository.snapshot().state.taskState
        {
            await publishTaskState(tasks)
        }
    }
}
