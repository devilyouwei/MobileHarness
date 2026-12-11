import AgentCore
import Foundation
import ModelKit
import StorageTasks

/// Earlier delegations of a workspace, projected from their persisted terminal records into history messages. The
/// user message is the delegation's goal. The assistant message is labelled as a projection: it is never presented as
/// something the model said in this request, and it claims edits only where the records hold completed edit calls.
extension WriterAgent {
    static let historyDelegations = 5
    static let historyBytes = 6 * 1024
    static let historyGoalCharacters = 500
    static let historySummaryCharacters = 800

    func workspaceHistory(_ workspaceID: String, current delegateID: String) async throws -> [ChatMessage] {
        let records = try await executions.workspaceHistory(
            workspaceID: workspaceID, excluding: delegateID, limit: Self.historyDelegations,
            editTools: WriterToolGroup.historyEdits)
        var pairs: [(user: ChatMessage, assistant: ChatMessage)] = []
        for record in records {
            guard let projection = try Self.projection(of: record) else { continue }
            pairs.append(
                (
                    .init(role: .user, content: String(record.request.goal.prefix(Self.historyGoalCharacters))),
                    .init(role: .assistant, content: projection)
                ))
        }
        // The newest delegations matter most, so the oldest are dropped first to fit the byte budget.
        while pairs.count > 1, Self.bytes(pairs) > Self.historyBytes { pairs.removeFirst() }
        return pairs.flatMap { [$0.user, $0.assistant] }
    }

    private static func bytes(_ pairs: [(user: ChatMessage, assistant: ChatMessage)]) -> Int {
        pairs.reduce(0) { $0 + $1.user.content.utf8.count + $1.assistant.content.utf8.count }
    }

    /// The labelled assistant text of one record, or nil when a completed record carries no summary.
    static func projection(of record: WriterWorkspaceHistoryRecord) throws -> String? {
        let request = record.request
        let edits =
            record.editCalls > 0
            ? try AgentPrompts.text("Writer/Prompts", "historyEdits", ["count": String(record.editCalls)])
            : try AgentPrompts.text("Writer/Prompts", "historyNoEdits")
        switch request.status {
        case "completed":
            guard let summary = deliveredSummary(request) else { return nil }
            return try AgentPrompts.text(
                "Writer/Prompts", "historyCompleted",
                ["summary": String(summary.prefix(historySummaryCharacters))])
        case "failed":
            return try AgentPrompts.text(
                "Writer/Prompts", "historyFailed",
                [
                    "reason": failureReason(request),
                    "edits": ([edits] + [record.repairEvidence].compactMap { $0 }).joined(separator: "\n"),
                ])
        case "cancelled":
            return try AgentPrompts.text("Writer/Prompts", "historyCancelled", ["edits": edits])
        default:
            return try AgentPrompts.text("Writer/Prompts", "historyInterrupted", ["edits": edits])
        }
    }

    private static func deliveredSummary(_ request: WriterRequestRecord) -> String? {
        guard let raw = request.result,
            let response = try? JSONDecoder().decode(AgentTaskResponse.self, from: Data(raw.utf8)),
            let text = try? AgentTaskContent.decode(response.signal).text
        else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The first line of the recorded failure message.
    private static func failureReason(_ request: WriterRequestRecord) -> String {
        guard let raw = request.failure else { return "unknown" }
        let message = (try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)))?["message"] ?? raw
        let line = message.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? message
        return String(line.prefix(200))
    }
}
