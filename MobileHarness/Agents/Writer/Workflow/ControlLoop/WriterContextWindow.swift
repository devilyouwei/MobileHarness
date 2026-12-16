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
        for text in requirements.dropFirst(saved.requirementCount) { context.appendRequirement(text) }
        return context
    }
}

/// Only conversational messages are parked. The two System messages are supplied at dispatch.
struct WriterContextWindow {
    private(set) var messages: [ChatMessage]
    private var historicalMessages: Int

    init(history: [ChatMessage], assignment: WriterAssignment, restored: WriterRestoredContext = .init()) {
        messages = restored.trimmedPrefix ? [] : history
        historicalMessages = messages.count
        if !restored.trimmedPrefix { appendRequirement(assignment.original) }
        messages.append(contentsOf: restored.messages)
        for text in assignment.revisions.dropFirst(restored.revisionCount) { appendRequirement(text) }
    }

    /// Registration sees only accepted inputs that have not already been committed.
    init(amendments: ArraySlice<String>) {
        historicalMessages = 0
        messages = amendments.map { .init(role: .user, content: $0) }
    }

    mutating func append(_ message: ChatMessage) { messages.append(message) }

    mutating func appendRequirement(_ text: String) {
        messages.append(.init(role: .user, content: text))
    }

    /// Keeps only the newest screenshot so earlier images never accumulate in the request.
    mutating func appendScreenshot(_ message: ChatMessage) {
        messages = messages.map {
            .init(role: $0.role, content: $0.content, toolCalls: $0.toolCalls, toolCallID: $0.toolCallID)
        }
        messages.append(message)
    }

    /// Remove old delegation pairs, individual User inputs and whole native rounds in chronological order.
    /// Never send an incomplete receipt group or silently discard the latest result.
    mutating func trim(reserving systemBytes: Int = 0) throws {
        var retained = Self.bytes(messages) + systemBytes
        var start = 0
        while messages.count - start + 2 > WriterBudget.contextMessages || retained > WriterBudget.context {
            guard start < messages.count else { throw WriterFailure.capacity }
            var end = start + 1
            if start < historicalMessages {
                end += 1
            } else if messages[start].role == .assistant {
                while end < messages.count, messages[end].role == .tool { end += 1 }
            }
            guard end < messages.count else { throw WriterFailure.capacity }
            retained -= Self.bytes(messages[start..<end])
            start = end
        }
        if start > 0 {
            messages.removeFirst(start)
            historicalMessages = max(0, historicalMessages - start)
        }
    }

    static func bytes(_ messages: some Sequence<ChatMessage>) -> Int {
        messages.reduce(0) { total, message in
            total + message.content.utf8.count + (message.toolCallID?.utf8.count ?? 0)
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
