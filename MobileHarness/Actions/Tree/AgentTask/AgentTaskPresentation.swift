import Foundation
import FunctionContracts
import StorageCore
import UI

public struct TaskActivity: Sendable {
    public let tasks: [ActiveAgentTask]
    public init(tasks: [ActiveAgentTask] = []) { self.tasks = tasks }
    public var islandContent: IslandContent? {
        guard let task = tasks.first else { return nil }
        let detail = tasks.map { "\($0.agent) · " + $0.requirements.joined(separator: "\n") }.joined(separator: "\n")
        return .init(
            title: String((task.requirements.first ?? "").prefix(80)), subtitle: task.agent,
            primary: .symbol(name: "scope"), tone: .blue, priority: .normal, secondary: .loading,
            liveActivity: true, expansionID: task.id, detail: .init(text: String(detail.prefix(320))))
    }
}

/// A single producer slot reflects the active tasks of the current session.
@MainActor
final class AgentTaskPresentation {
    private let island: IslandState
    private let owner = "AgentTask.list"
    private var pending: (id: UUID, content: IslandContent?)?
    private var worker: Task<Void, Never>?
    private var stopped = false
    private var failureText: String?
    private let failures: any ExecutionFailureReporting

    init(island: IslandState, failures: any ExecutionFailureReporting) {
        self.island = island
        self.failures = failures
    }

    func submit(_ activity: TaskActivity) {
        guard !stopped else { return }
        pending = (UUID(), activity.islandContent)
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
                        title: "Task progress", source: "AgentTask", message: message, failureCode: nil, context: nil)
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
