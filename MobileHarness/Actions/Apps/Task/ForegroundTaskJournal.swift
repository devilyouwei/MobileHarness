import Foundation
import FunctionContracts
import StorageCore
import UI

public enum ForegroundTaskError: Error {
    case scopeClosed, invalidPayload, capacityExceeded
}

/// Foreground task intervals, their input associations and the committed presentation.
public struct ForegroundTaskJournal: Codable, Sendable {
    public struct TaskRecord: Codable, Sendable, Identifiable {
        public let id: String
        public let mode: String
        public let goal: String
        public let date: Date
        public var status: String
        public var summary: String?
        public var sessionID: String? = nil
        public var failure: String? = nil
        public var updatedAt: Date? = nil
        public var inputIDs: [String]
    }
    public var mode: String { activeTaskID == nil ? "default" : "task" }
    public var activeTaskID: String?
    public var tasks: [TaskRecord] = []
    public var inputBindings: [String: String] = [:]
    public init() {}

    public func taskID(for input: String) -> String? {
        inputBindings[input] ?? tasks.first(where: { $0.inputIDs.contains(input) })?.id
    }
    public mutating func bind(_ input: String, task: String?) throws {
        guard let task else { return }
        guard
            let index = tasks.firstIndex(where: {
                $0.id == task && !["completed", "cancelled", "failed", "interrupted"].contains($0.status)
            })
        else {
            throw ForegroundTaskError.scopeClosed
        }
        if !tasks[index].inputIDs.contains(input) {
            guard tasks[index].inputIDs.count < 256 else { throw ForegroundTaskError.capacityExceeded }
            tasks[index].inputIDs.append(input)
        }
        inputBindings[input] = task
        if inputBindings.count > 256 {
            let retained = Set(tasks.filter { $0.id == activeTaskID }.flatMap(\.inputIDs))
            for key in inputBindings.keys where !retained.contains(key) { inputBindings[key] = nil }
        }
        if tasks[index].status == "waitingUser" { tasks[index].status = "running" }
        tasks[index].updatedAt = Date()
    }
    /// Opens the interval record for the goal supplied to Task.begin.
    public mutating func beginTask(goal: String, taskID: String, sessionID: String?, inputID: String) throws {
        guard activeTaskID == nil else { throw ForegroundTaskError.scopeClosed }
        guard BusinessRecordID(rawValue: taskID)?.kind == .task else { throw ForegroundTaskError.invalidPayload }
        var next = self
        if next.tasks.count == 256 { next.tasks.removeFirst() }
        next.tasks.append(
            TaskRecord(
                id: taskID, mode: "task", goal: goal, date: Date(), status: "running", sessionID: sessionID,
                inputIDs: []))
        next.activeTaskID = taskID
        try next.bind(inputID, task: taskID)
        self = next
    }

    /// Marks the active interval as ending; `settleTask` completes it once its decision joins.
    public mutating func requestFinish(summary: String) throws {
        guard let id = activeTaskID, let index = tasks.firstIndex(where: { $0.id == id }),
            ["running", "waitingUser"].contains(tasks[index].status)
        else { throw ForegroundTaskError.scopeClosed }
        tasks[index].status = "finishing"
        tasks[index].summary = summary
    }

    /// Task closure is separate from input settlement: finishTask can continue to another goal.
    public mutating func settleTask(finishRequested: Bool = true, finishedAt: Date = Date()) throws {
        guard let id = activeTaskID, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var next = self
        next.tasks[index].updatedAt = finishedAt
        let status = next.tasks[index].status
        if finishRequested && status == "finishing" {
            next.tasks[index].status = "completed"
            next.activeTaskID = nil
        } else {
            next.tasks[index].status = "waitingUser"
            if status == "finishing" { next.tasks[index].summary = nil }
        }
        self = next
    }

    /// Execution interruption keeps the conversation, counters and unfinished business goal.
    public mutating func interruptSession(_ session: String? = nil, inputs: Set<String> = []) throws {
        var next = self
        if let task = next.tasks.first(where: { $0.id == next.activeTaskID }),
            session == nil || task.sessionID == session || !Set(task.inputIDs).isDisjoint(with: inputs)
        {
            try next.settleTask(finishRequested: false)
        }
        self = next
    }

    public mutating func recover() {
        for i in tasks.indices where !["completed", "cancelled", "failed", "interrupted"].contains(tasks[i].status) {
            tasks[i].status = "interrupted"
            tasks[i].updatedAt = Date()
        }
        activeTaskID = nil
    }
    public func validate() throws {
        guard tasks.count <= 256, inputBindings.count <= 256,
            Set(tasks.map(\.id)).count == tasks.count,
            tasks.allSatisfy({
                $0.inputIDs.count <= 256 && Set($0.inputIDs).count == $0.inputIDs.count
                    && [
                        "running", "waitingUser", "finishing", "cancelling", "completed", "cancelled", "failed",
                        "interrupted",
                    ].contains($0.status)
            }),
            activeTaskID == nil || tasks.contains(where: { $0.id == activeTaskID })
        else { throw ForegroundTaskError.invalidPayload }
    }
    private var activeRecord: TaskRecord? { tasks.first { $0.id == activeTaskID } }
    public var current: ForegroundTaskSnapshot? {
        activeRecord.map { ForegroundTaskSnapshot(id: $0.id, goal: $0.goal, status: $0.status) }
    }

    public var islandContent: IslandContent? {
        guard let task = activeRecord,
            !["completed", "succeeded", "cancelled", "failed", "interrupted"].contains(task.status)
        else { return nil }
        let status: String
        switch task.status {
        case "waitingUser": status = "Waiting for your action"
        case "finishing": status = "Finishing"
        default: status = "In progress"
        }
        return .init(
            title: String(task.goal.prefix(80)), subtitle: status,
            primary: .symbol(name: "scope"), tone: .blue, priority: .normal,
            secondary: task.status == "waitingUser" ? nil : .loading,
            liveActivity: true, expansionID: task.id,
            detail: .init(text: String(task.goal.prefix(320))))
    }
}

/// A single producer slot reflects the latest committed foreground task.
@MainActor
final class ForegroundTaskPresentation {
    private let island: IslandState
    private let owner = "Task.foreground"
    private var pending: (id: UUID, content: IslandContent?)?
    private var worker: Task<Void, Never>?
    private var stopped = false
    private var failureText: String?
    private let failures: any ExecutionFailureReporting

    init(island: IslandState, failures: any ExecutionFailureReporting) {
        self.island = island
        self.failures = failures
    }

    func submit(_ journal: ForegroundTaskJournal) {
        guard !stopped else { return }
        pending = (UUID(), journal.islandContent)
        if worker == nil {
            worker = Task { await publishLatest() }
        }
    }

    private func publishLatest() async {
        defer { worker = nil }
        while !Task.isCancelled, let update = pending {
            do {
                try await publish(update.content)
                failureText = nil
                if pending?.id == update.id { pending = nil }
            } catch {
                if Task.isCancelled { return }
                let message = String(String(describing: error).prefix(512))
                if failureText != message {
                    failureText = message
                    failures.recordFailure(
                        title: "Task progress", source: "Task", message: message, failureCode: nil, context: nil)
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    private func publish(_ content: IslandContent?) async throws {
        let generation = island.generation
        guard try island.publishSlot(owner: owner, content: content) != nil else { return }
        try await island.flushSystem(expectedGeneration: generation)
    }

    func stop() async throws {
        guard !stopped else { return }
        stopped = true
        pending = nil
        worker?.cancel()
        await worker?.value
        guard island.available else { return }
        try await publish(nil)
    }
}
