import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import StorageCore
import StorageTasks

import struct Actions.ForegroundTaskJournal
import enum Actions.ForegroundTaskTransition

extension AssistantChatWorker {
    func changeTask(goal: String?, summary: String?, sessionID: String, inputID: String, decisionID: String?)
        async throws
    {
        _ = try liveActionInput(sessionID: sessionID, inputID: inputID, decisionID: decisionID)
        guard !taskControlInProgress else { throw AssistantHistoryError.busy }
        taskControlInProgress = true
        defer { taskControlInProgress = false }
        try await validateTaskContinuity(decisionID)
        try await applyTaskChange(
            goal: goal, summary: summary, sessionID: sessionID, inputID: inputID,
            decisionID: decisionID)
    }

    func publishTaskState(_ tasks: ForegroundTaskJournal) async {
        taskContinuation.yield(tasks)
        await foregroundTaskChanges?.publish()
    }

    /// Opens a goal interval or closes the existing one and compresses its history.
    func applyTaskChange(
        goal: String?, summary: String?, sessionID: String, inputID: String, decisionID: String?
    ) async throws {
        let hasActive = try await contextRepository.snapshot().state.taskState?.activeTaskID != nil
        let transition = try ForegroundTaskTransition.plan(
            active: hasActive, goal: goal, summary: summary, canCompleteImmediately: fullDuplex || decisionID == nil)
        switch transition {
        case .unchanged:
            return
        case .begin(let goal):
            try await beginForegroundTask(goal: goal, sessionID: sessionID, inputID: inputID, decisionID: decisionID)
        case .complete(let summary, let replacement):
            try await completeForegroundTask(summary: summary, inputID: inputID, requestID: decisionID)
            if let replacement {
                try await beginForegroundTask(
                    goal: replacement, sessionID: sessionID, inputID: inputID, decisionID: decisionID)
            }
        case .requestFinish(let summary):
            try await requestForegroundFinish(summary: summary, inputID: inputID)
        }
    }

    private func beginForegroundTask(goal: String, sessionID: String, inputID: String, decisionID: String?)
        async throws
    {
        guard var preview = try await contextRepository.snapshot().state.taskState else {
            throw CommunicationError.invalidPayload
        }
        // Validate against a copy before any record is created.
        try preview.beginTask(goal: goal, taskID: "task_1", sessionID: sessionID, inputID: inputID)
        guard let taskRecords else { throw RecordStorageError.missingRecord }
        let dialog = try await conversations.readCurrent().current.id
        let taskID = try await taskRecords.createTask(
            dialog: BusinessRecordID(rawValue: dialog)?.kind == .dialog ? dialog : nil,
            agent: descriptor.id.rawValue, goal: goal)
        do {
            try await contextRepository.transaction { context in
                guard var tasks = context.state.taskState else { throw CommunicationError.invalidPayload }
                try tasks.beginTask(goal: goal, taskID: taskID, sessionID: sessionID, inputID: inputID)
                if let decisionID {
                    try context.state.history.assignHistoryTask(taskID, inputID: inputID, requestID: decisionID)
                }
                context.state.taskState = tasks
                context.state.reconcileTaskCompressions()
            }
        } catch {
            try await taskRecords.endTask(taskID, status: "failed", failure: String(describing: error))
            throw error
        }
        if let committed = try await contextRepository.snapshot().state.taskState {
            await publishTaskState(committed)
        }
        try await conversations.checkpoint(inputID: inputID)
    }

    /// Non-duplex model-driven end: the interval is marked finishing and settles when its decision joins.
    private func requestForegroundFinish(summary: String, inputID: String) async throws {
        try await contextRepository.transaction { context in
            guard var tasks = context.state.taskState else { throw CommunicationError.invalidPayload }
            try tasks.requestFinish(summary: summary)
            context.state.taskState = tasks
        }
        if let committed = try await contextRepository.snapshot().state.taskState {
            await publishTaskState(committed)
        }
        try await conversations.checkpoint(inputID: inputID)
    }

    func completeForegroundTask(summary: String, inputID: String, requestID: String?) async throws {
        guard var tasks = try await contextRepository.snapshot().state.taskState,
            let task = tasks.tasks.first(where: { $0.id == tasks.activeTaskID }),
            requestID == nil || tasks.taskID(for: inputID) == task.id
        else { throw CommunicationError.scopeClosed }
        try tasks.requestFinish(summary: summary)
        let finishedAt = Date()
        try await conversations.completeForegroundTask(
            task.id, goal: task.goal, summary: summary, finishedAt: finishedAt, inputID: inputID, requestID: requestID
        ) { [contextRepository] archive, persist in
            try await contextRepository.transaction(beforePublishing: persist) { context in
                guard var tasks = context.state.taskState, tasks.activeTaskID == task.id,
                    context.state.history.revision == archive.revision - 1
                else { throw CommunicationError.scopeClosed }
                try tasks.requestFinish(summary: summary)
                try tasks.settleTask(finishedAt: finishedAt)
                context.state.taskState = tasks
                context.state.history = archive
            }
        }
        if let tasks = try await contextRepository.snapshot().state.taskState { await publishTaskState(tasks) }
    }
}
