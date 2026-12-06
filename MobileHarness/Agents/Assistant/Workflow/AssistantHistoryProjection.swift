import AgentCore
import Foundation
import ModelKit
import StorageChat
import StorageCore

/// Assistant-owned selection and reconstruction of durable conversation evidence.
public enum AssistantHistoryProjection {
    static func replyText(_ response: String, marker: String) -> String {
        guard response.contains(marker) else { return response }
        let text = response.replacingOccurrences(of: marker, with: "")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
    }

    public static func request(
        system: String, user: String, conversation: AssistantConversation, nativeHistory: Bool = true,
        templates: PromptTemplates
    ) throws -> [ChatMessage] {
        var selected: [[ChatMessage]] = []
        for item in try conversation.indexedHistory().filter({ item in
            if case .request(_, let request) = item { return request.state != .generating }
            return true
        }).suffix(10) {
            switch item {
            case .task(let compression):
                selected.append([try compressionMessage(compression)])
            case .request(let turn, let request):
                guard request.state != .generating, request.awaitingDispatch != true else { continue }
                let paired = request.state == .completed && request.toolCalls.allSatisfy({ $0.state != .received })
                selected.append(
                    try messages(for: request, nativeHistory: nativeHistory && paired, templates: templates, turn: turn)
                )
            }
        }
        return [ChatMessage(role: .system, content: system)] + selected.suffix(10).flatMap { $0 }
            + [ChatMessage(role: .user, content: user)]
    }
    public static func compressionMessage(_ compression: AssistantTaskCompression) throws -> ChatMessage {
        var value = [
            "taskID": compression.taskID, "goal": compression.goal, "status": compression.status.rawValue,
        ]
        if let summary = compression.reportedSummary { value["reportedSummary"] = summary }
        if let failure = compression.failure { value["failure"] = failure }
        value["sourceRequestCount"] = String(compression.sources.count)
        return .init(
            role: .user,
            content: try AgentPrompts.text("Assistant/Prompts", "taskHistory")
                + String(
                    decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self))
    }

    private static func legacyObservations(_ journal: String, templates: PromptTemplates) throws -> String? {
        guard let rows = try? JSONSerialization.jsonObject(with: Data(journal.utf8)) as? [[String: Any]] else {
            return nil
        }
        let facts = rows.compactMap { row -> [String: Any]? in
            guard row["protocol"] as? String == "action", row["requiresReasoning"] as? Bool == true,
                row["internal"] as? Bool == false, let path = row["path"] as? String,
                let result = row["result"] as? String
            else { return nil }
            let outcome = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any]
            let failed = (row["status"] as? String).map { $0 != "succeeded" } ?? (outcome?["isError"] as? Bool == true)
            let value = failed ? outcome?["value"] as? String ?? result : result
            let receipt = ToolResult(
                callID: "", value: value, isError: failed,
                failureCode: failed ? outcome?["failureCode"] as? String : nil)
            var fact = AgentChatContextBuilder.actionObservation(name: path, result: receipt)
            if let status = row["status"] as? String { fact["status"] = status }
            if failed {
                fact["effect"] = row["effect"]
                fact["report"] = outcome?["report"]
            }
            return fact
        }
        guard !facts.isEmpty else { return nil }
        let data = try JSONSerialization.data(withJSONObject: facts, options: .sortedKeys)
        return try templates.render("actionObservations", variables: ["data": String(decoding: data, as: UTF8.self)])
    }

    public static func messages(
        for invocation: AssistantModelRequest, nativeHistory: Bool = true, templates: PromptTemplates,
        turn: AssistantRecord? = nil
    ) throws -> [ChatMessage] {
        let marker = try templates.render("replyInterruptedMarker")
        // Only structured settlement evidence can create the system event.
        let reply = replyText(invocation.response, marker: marker)
        var messages: [ChatMessage] = []
        if let observations = invocation.producerMetadata?["actionObservations"] {
            messages.append(.init(role: .system, content: observations))
        } else if let turn, let requests = turn.modelRequests,
            let index = requests.firstIndex(where: { $0.id == invocation.id }), index > 0
        {
            // Recover facts from the settled journal. Old input text can mix native results and XML.
            if !invocation.input.isEmpty,
                let round = turn.generationRounds?.first(where: { $0.id == requests[index - 1].id }),
                let section = try legacyObservations(round.resultsJSON, templates: templates)
            {
                messages.append(.init(role: .system, content: section))
            }
        } else if invocation.isObservation != true {
            messages.append(.init(role: .user, content: invocation.input))
        }
        let includeEmptyReply = invocation.response == reply && invocation.replyTruncation == nil
        if !nativeHistory {
            let evidence = try invocation.toolCalls.map { call in
                try templates.render(
                    "historicalExecution",
                    variables: [
                        "name": call.name, "state": call.state.rawValue, "arguments": call.argumentsJSON,
                        "result": call.output ?? "", "error": call.error ?? "",
                    ])
            }.joined(separator: "\n")
            let text = [reply, evidence].filter { !$0.isEmpty }.joined(separator: "\n")
            if !text.isEmpty || includeEmptyReply || invocation.replyTruncation != nil {
                messages.append(.init(role: .assistant, content: text))
            }
            if invocation.replyTruncation != nil { messages.append(.init(role: .system, content: marker)) }
        } else {
            let calls = invocation.toolCalls.map {
                ChatToolCall(id: $0.providerID, name: $0.name, argumentsJSON: $0.argumentsJSON)
            }
            if invocation.replyTruncation != nil {
                messages.append(.init(role: .assistant, content: reply))
                messages.append(.init(role: .system, content: marker))
                if !calls.isEmpty { messages.append(.init(role: .assistant, content: "", toolCalls: calls)) }
            } else if !reply.isEmpty || !calls.isEmpty || includeEmptyReply {
                messages.append(.init(role: .assistant, content: reply, toolCalls: calls))
            }
            for call in invocation.toolCalls {
                let content: String
                if call.state == .failed || call.state == .cancelled {
                    content = try templates.render(
                        "toolFailure", variables: ["error": call.error ?? "unknown", "output": call.output ?? ""])
                } else {
                    content = call.output ?? ""
                }
                messages.append(ChatMessage(role: .tool, content: content, toolCallID: call.providerID))
            }
        }
        return messages
    }
}

struct AssistantChatRequestBuilder<State: AssistantChatState>: ContextBuilder {
    struct Request: Sendable {
        let input: AgentInput
        let state: State
        let batch: SignalBatch
        let conversation: AssistantConversation
        func messages(system: String, user: String) throws -> [ChatMessage] {
            try State.buildChatMessages(system: system, user: user, conversation: conversation)
        }
    }
    func build(state: AgentDecisionContext<State>, batch: SignalBatch) throws -> Request {
        let input = try state.selected(by: batch)
        var conversation = state.snapshot.state.history.current
        if batch.signalIDs.count > 1 {
            let members = Set(batch.signalIDs)
            conversation.turns.removeAll { members.contains($0.id) }
            conversation.taskCompressions.removeAll { compression in
                compression.sources.contains { members.contains($0.inputID) }
            }
        }
        if let task = input.taskScope {
            let ids = Set(
                state.snapshot.records.filter { $0.taskID == task.id }.compactMap {
                    try? JSONDecoder().decode(SignalEvidence.self, from: $0.data).signalID
                })
            conversation.turns = conversation.turns.filter { ids.contains($0.id) }
            conversation.taskCompressions.removeAll { !$0.sources.allSatisfy { ids.contains($0.inputID) } }
        }
        return Request(input: input, state: state.snapshot.state, batch: batch, conversation: conversation)
    }
}
