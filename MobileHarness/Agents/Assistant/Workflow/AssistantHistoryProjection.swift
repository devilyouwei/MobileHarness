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
        try project(
            system: system, user: user, conversation: conversation, nativeHistory: nativeHistory,
            templates: templates
        ).messages
    }

    static func project(
        system: String, user: String, conversation: AssistantConversation, nativeHistory: Bool = true,
        templates: PromptTemplates
    ) throws -> (messages: [ChatMessage], hasCurrentObservations: Bool, protectedSuffixCount: Int) {
        var messages = [ChatMessage(role: .system, content: system)]
        let history = conversation.indexedHistory().filter {
            $0.request.state != .generating && $0.request.awaitingDispatch != true
        }
        var hasCurrentObservations = false
        var protectedSuffixCount = 1
        for item in history.suffix(10) {
            let start = messages.count
            let request = item.request
            let failed =
                request.state == .failed
                || (item.input.state == .failed
                    && item.input.modelRequests?.last(where: { $0.awaitingDispatch != true })?.id == request.id)
            let paired =
                (request.state == .completed || request.replyTruncation != nil || failed)
                && request.toolCalls.allSatisfy { $0.state != .received }
            messages += try Self.messages(
                for: request, nativeHistory: nativeHistory && paired, templates: templates, turn: item.input)
            // Recover only the final, dispatched round that never produced a continuation.
            hasCurrentObservations = false
            protectedSuffixCount = 1
            let recovery: JournalScope
            if let cut = request.replyTruncation {
                protectedSuffixCount += messages.count - start
                guard cut.roundID == request.id, let ids = cut.completedCallIDs, !ids.isEmpty else { continue }
                recovery = .interrupted(Set(ids))
            } else if failed {
                recovery = .failed
            } else {
                continue
            }
            if let round = item.input.generationRounds?.first(where: { $0.id == request.id }),
                let section = try journalObservations(round.resultsJSON, templates: templates, scope: recovery)
            {
                messages.append(.init(role: .system, content: section))
                hasCurrentObservations = true
                protectedSuffixCount = messages.count - start + 1
            }
        }
        messages.append(.init(role: .user, content: user))
        return (messages, hasCurrentObservations, protectedSuffixCount)
    }

    private enum JournalScope {
        case legacy, failed
        case interrupted(Set<String>)
    }

    private static func journalObservations(
        _ journal: String, templates: PromptTemplates, scope: JournalScope = .legacy
    ) throws -> String? {
        guard let rows = try? JSONSerialization.jsonObject(with: Data(journal.utf8)) as? [[String: Any]] else {
            return nil
        }
        let facts = rows.compactMap { row -> [String: Any]? in
            guard row["protocol"] as? String == "action", row["requiresReasoning"] as? Bool == true,
                row["internal"] as? Bool == false, let path = row["path"] as? String,
                let result = row["result"] as? String
            else { return nil }
            switch scope {
            case .legacy: break
            case .failed, .interrupted:
                guard let id = row["callID"] as? String, !id.isEmpty,
                    row["status"] as? String == "succeeded", row["effect"] as? String == "contractCompleted"
                else { return nil }
                if case .interrupted(let ids) = scope, !ids.contains(id) { return nil }
            }
            let outcome = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any]
            let failed = (row["status"] as? String).map { $0 != "succeeded" } ?? (outcome?["isError"] as? Bool == true)
            let value = failed ? outcome?["value"] as? String ?? result : result
            let receipt = ToolResult(
                callID: "", value: value, isError: failed,
                failureCode: failed ? outcome?["failureCode"] as? String : nil)
            var fact = AgentChatContextBuilder.observationEntry(name: path, result: receipt)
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
        let observations = invocation.producerMetadata?["actionObservations"]
        if let observations {
            messages.append(.init(role: .system, content: observations))
        }
        if invocation.producerMetadata?["joinedInput"] == "true" {
            messages.append(.init(role: .user, content: invocation.input))
        } else if observations == nil, let turn,
            let requests = turn.modelRequests,
            let index = requests.firstIndex(where: { $0.id == invocation.id }), index > 0
        {
            // Recover facts from the settled journal. Old input text can mix native results and XML.
            if !invocation.input.isEmpty,
                let round = turn.generationRounds?.first(where: { $0.id == requests[index - 1].id }),
                let section = try journalObservations(round.resultsJSON, templates: templates)
            {
                messages.append(.init(role: .system, content: section))
            }
        } else if observations == nil, invocation.isObservation != true {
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
    func build(state: AgentDecisionContext<State>, batch: SignalBatch) throws -> AssistantConversation {
        let input = try state.selected(by: batch)
        var conversation = state.snapshot.state.history.current
        if batch.signalIDs.count > 1 {
            let members = Set(batch.signalIDs)
            conversation.turns.removeAll { members.contains($0.id) }
        }
        if let task = input.taskScope {
            let ids = Set(
                state.snapshot.records.filter { $0.taskID == task.id }.compactMap {
                    try? JSONDecoder().decode(SignalEvidence.self, from: $0.data).signalID
                })
            conversation.turns = conversation.turns.filter { ids.contains($0.id) }
        }
        return conversation
    }
}
