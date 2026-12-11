import AgentCore
import Foundation
import ModelKit

/// UTF-8 byte and message budgets for one Writer assignment.
enum WriterBudget {
    static let request = 12_000
    static let goal = 13_000
    static let revision = 4096
    static let context = 120_000
    static let contextMessages = 160
    /// Consecutive editing rounds without progress that receive an advisory, and the count that ends the delegation.
    static let stallAdvisories: Set<Int> = [6, 12]
    static let stalledRounds = 20
    /// Most recent workspace transitions repeated to the model after its context is rebuilt.
    static let transitionNotes = 12
}

/// Keep Entry and the six most recently used editing windows for one delegation.
actor WriterParkedContexts {
    private struct Saved {
        let layer: WriterLayer
        let fingerprint: String?
        let requirementCount: Int
        let context: WriterContextWindow
    }
    private var windows: [Saved] = []

    func park(_ context: WriterContextWindow, observation: WriterStateObservation, requirements: Int) throws {
        var bounded = context
        try bounded.trim()
        windows.removeAll { $0.layer == observation.layer }
        windows.append(
            Saved(
                layer: observation.layer, fingerprint: observation.fingerprint, requirementCount: requirements,
                context: bounded))
        if windows.count > 7, let oldest = windows.firstIndex(where: { $0.layer != .workspaceEntry }) {
            windows.remove(at: oldest)
        }
    }

    func take(_ observation: WriterStateObservation, requirements: [String]) -> WriterContextWindow? {
        guard let index = windows.firstIndex(where: { $0.layer == observation.layer }) else { return nil }
        let saved = windows.remove(at: index)
        guard observation.layer == .workspaceEntry || saved.fingerprint == observation.fingerprint else { return nil }
        var context = saved.context
        if observation.layer == .workspaceEntry {
            for text in requirements.dropFirst(saved.requirementCount) { context.appendRequirement(text) }
        }
        return context
    }
}

/// The bounded message history of one layer. Requirement messages are pinned; native call groups are trimmed oldest
/// first and always removed whole.
struct WriterContextWindow {
    private(set) var messages: [ChatMessage]
    private var pinned: Set<String>
    /// Index of the goal message. Messages before it are earlier-delegation history and never trimmed.
    let goalIndex: Int

    init(_ messages: [ChatMessage], pinned: Set<String>, goalIndex: Int = 1) {
        self.messages = messages
        self.pinned = pinned
        self.goalIndex = goalIndex
    }

    var goalMessage: ChatMessage { messages[goalIndex] }
    /// The fixed head: system, earlier history and the goal.
    var head: [ChatMessage] { Array(messages.prefix(goalIndex + 1)) }

    mutating func append(_ message: ChatMessage) { messages.append(message) }
    mutating func append(contentsOf values: [ChatMessage]) { messages += values }

    /// A requirement the model must keep seeing after compaction.
    mutating func appendRequirement(_ text: String) {
        pinned.insert(text)
        messages.append(.init(role: .user, content: text))
    }

    mutating func replaceGoal(_ message: ChatMessage) {
        pinned.insert(message.content)
        messages[goalIndex] = message
    }

    /// Keeps only the newest screenshot so earlier images never accumulate in the request.
    mutating func appendScreenshot(_ message: ChatMessage) {
        messages = messages.map {
            .init(role: $0.role, content: $0.content, toolCalls: $0.toolCalls, toolCallID: $0.toolCallID)
        }
        messages.append(message)
    }

    /// Drops the oldest complete assistant/tool groups and unpinned notes until the history fits its budgets.
    mutating func trim() throws {
        while messages.count > WriterBudget.contextMessages || Self.bytes(messages) > WriterBudget.context {
            guard
                let start = messages.indices.dropFirst(goalIndex + 1).first(where: {
                    messages[$0].role != .user || !pinned.contains(messages[$0].content)
                })
            else { throw WriterFailure.capacity }
            var end = start + 1
            if messages[start].role == .assistant {
                while end < messages.count, messages[end].role == .tool { end += 1 }
            }
            guard end < messages.count else { throw WriterFailure.capacity }
            messages.removeSubrange(start..<end)
        }
    }

    static func bytes(_ messages: [ChatMessage]) -> Int {
        messages.reduce(0) { total, message in
            total + message.content.utf8.count
                + message.toolCalls.reduce(0) { $0 + $1.id.utf8.count + $1.name.utf8.count }
        }
    }

    /// Only the request projection is shortened; the original result has already been checkpointed.
    static func excerpt(_ value: String, budget: Int) throws -> String {
        guard value.utf8.count > budget else { return value }
        let marker = try AgentPrompts.text("Writer/Prompts", "excerpt")
        let available = max(0, budget - marker.utf8.count)
        func valid(_ bytes: ArraySlice<UInt8>, prefix: Bool) -> String {
            var bytes = bytes
            while !bytes.isEmpty {
                if let result = String(bytes: bytes, encoding: .utf8) { return result }
                if prefix { bytes = bytes.dropLast() } else { bytes = bytes.dropFirst() }
            }
            return ""
        }
        let bytes = Array(value.utf8)
        return valid(bytes.prefix(available * 3 / 4), prefix: true) + marker
            + valid(bytes.suffix(available / 4), prefix: false)
    }
}
