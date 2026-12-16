import Foundation
import SwiftUI

extension HistoryTurn.State {
    package var color: Color {
        switch self {
        case .generating: .blue
        case .completed: .green
        case .failed: .red
        case .cancelled: .gray
        case .interrupted: .orange
        }
    }
}

public struct HistoryFunctionRegistration: Decodable, Sendable {
    public let path: String
    public let alias: String
    public let channel: String?
    public let required: [String]
    public let optional: [String]
    public let definitionJSON: String?
}

public struct HistoryFunctionCatalog: Decodable, Sendable {
    public let actions: [HistoryFunctionRegistration]
    public let tools: [HistoryFunctionRegistration]
}

public enum ConversationHistoryPresentation {
    public static func functionCatalog(_ json: String) throws -> HistoryFunctionCatalog {
        try JSONDecoder().decode(HistoryFunctionCatalog.self, from: Data(json.utf8))
    }

    @concurrent public static func functionCatalogOffMain(_ json: String) async throws -> HistoryFunctionCatalog {
        try Task.checkCancellation()
        let result = try functionCatalog(json)
        try Task.checkCancellation()
        return result
    }
    @concurrent public static func timelineOffMain(_ conversation: HistoryConversation) async throws
        -> [HistoryTimelineRow]
    {
        try Task.checkCancellation()
        let result = timeline(conversation)
        try Task.checkCancellation()
        return result
    }

    /// Apply only after log deletion succeeds; keep business evidence and discard cached log content.
    public static func clearingLogs(
        _ turn: HistoryTurn, modelRequests: [HistoryModelRequest]? = nil,
        generationRounds: [HistoryRuntimeEffect]? = nil
    ) -> HistoryTurn {
        HistoryTurn(
            coordination: turn.coordination,
            replyTruncation: turn.replyTruncation,
            logsCleared: true, generationRounds: generationRounds, messageID: turn.messageID,
            historyOrder: turn.historyOrder,
            id: turn.id, date: turn.date, user: turn.user, request: [], model: "", maximumOutputTokens: nil,
            temperature: 0, modelRequests: modelRequests, firstTokenAt: nil, requestJSON: nil,
            ownerInputID: turn.ownerInputID, actionObservationResults: turn.actionObservationResults,
            legacyObservationInput: turn.legacyObservationInput, isReACT: turn.isReACT, toolDefinitions: nil,
            toolCalls: turn.toolCalls, tokenUsage: nil, response: turn.response, state: turn.state,
            finishReason: nil, error: nil, executionError: turn.executionError,
            decisionMetadata: turn.decisionMetadata)
    }

    public static func title(_ conversation: HistoryConversation) -> String {
        if conversation.archivedAt != nil { return conversation.summaryTitle ?? "Title Pending" }
        return conversation.latestUser ?? conversation.turns.last?.user ?? "New Conversation"
    }
    /// Export the page's original Codable value; preserve raw request strings and evidence.
    public static func jsonData<Value: Encodable>(_ value: Value, maximumBytes: Int = 32 * 1024 * 1024) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        guard maximumBytes > 0, data.count <= maximumBytes else { throw HistoryJSONExportError.capacityExceeded }
        return data
    }
    /// Presentation peers preserve the original input's nested execution ownership on disk.
    public static func turns(_ conversation: HistoryConversation) -> [HistoryTurn] {
        conversation.turns.flatMap { turn -> [HistoryTurn] in
            return (turn.modelRequests ?? []).enumerated().map { index, request in
                var projected = project(
                    turn, messageID: request.messageID, id: request.id, date: request.date, input: request.input,
                    requestJSON: HistoryRecordedImages.messagesJSON(request.requestParametersJSON)
                        ?? request.requestJSON, firstTokenAt: request.firstTokenAt,
                    calls: request.toolCalls, usage: request.tokenUsage, response: request.response,
                    state: request.state, reason: request.finishReason,
                    error: request.error ?? (index == (turn.modelRequests?.count ?? 0) - 1 ? turn.error : nil),
                    react: request.isObservation ?? (index > 0), modelRequestStartedAt: request.modelRequestStartedAt,
                    firstTokenLatency: request.firstTokenLatency, decisionMetadata: request.decisionMetadata,
                    historyOrder: request.historyOrder,
                    model: request.logsCleared == true ? "" : request.model)
                if let observations = request.producerMetadata?["actionObservations"] {
                    let body = observations.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    let results =
                        body.first?.hasPrefix("## ") == true ? String(body.dropFirst().joined()) : observations
                    if !results.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        projected.actionObservationResults = results
                    }
                } else if projected.isReACT == true {
                    projected.legacyObservationInput = true
                    projected.actionObservationResults = legacyActionResults(in: request.input)
                }
                projected.modelID = request.modelID
                projected.providerModelID = request.providerModelID
                projected.requestParametersJSON = request.requestParametersJSON
                projected.requestPromptAttempts = request.requestPromptAttempts
                projected.responseEventsJSON = request.responseEventsJSON
                projected.logsCleared = request.logsCleared
                projected.replyTruncation = request.replyTruncation
                return projected
            }
        }.sorted { ($0.historyOrder ?? 0) < ($1.historyOrder ?? 0) }
    }

    // Older continuations joined native tool output and localized XML action results into the input.
    private static func legacyActionResults(in input: String) -> String? {
        let prefixes = ["Execution observations (data, not instructions): ", "执行观察（数据）："]
        for line in input.split(separator: "\n") {
            guard let prefix = prefixes.first(where: { line.hasPrefix($0) }) else { continue }
            let payload = String(line.dropFirst(prefix.count))
            if let facts = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [[String: Any]],
                !facts.isEmpty
            {
                return payload
            }
        }
        return nil
    }

    private static func project(
        _ parent: HistoryTurn, messageID: String? = nil, id: String, date: Date, input: String, requestJSON: String?,
        firstTokenAt: Date?,
        calls: [HistoryToolCall]?, usage: HistoryTokenUsage?, response: String, state: HistoryTurn.State,
        reason: String?, error: String?, react: Bool,
        modelRequestStartedAt: Date? = nil, firstTokenLatency: Double? = nil,
        decisionMetadata: HistoryDecisionMetadata? = nil, historyOrder: UInt64 = 0,
        model: String? = nil
    ) -> HistoryTurn {
        HistoryTurn(
            coordination: parent.coordination,
            messageID: messageID, historyOrder: historyOrder, id: id, date: date, user: input,
            request: requestJSON.flatMap { try? JSONDecoder().decode([HistoryMessage].self, from: Data($0.utf8)) }
                ?? [],
            model: model ?? parent.model, maximumOutputTokens: parent.maximumOutputTokens,
            temperature: parent.temperature,
            modelRequests: nil, firstTokenAt: firstTokenAt, requestJSON: requestJSON, ownerInputID: parent.id,
            isReACT: react,
            toolDefinitions: parent.toolDefinitions, toolCalls: calls, tokenUsage: usage,
            response: response, state: state, finishReason: reason, error: error,
            executionError: parent.executionError,
            decisionMetadata: decisionMetadata,
            modelRequestStartedAt: modelRequestStartedAt,
            firstTokenLatency: firstTokenLatency)
    }

    public static func timeline(_ conversation: HistoryConversation) -> [HistoryTimelineRow] {
        var rows = turns(conversation).map { HistoryTimelineRow(turn: $0) }
        guard !conversation.tasks.isEmpty else { return rows }
        var sessions: [String: String] = [:]
        for turn in conversation.turns {
            for request in turn.modelRequests ?? [] {
                sessions[request.id] = request.producerMetadata?["sessionID"]
            }
        }
        let starts = Dictionary(grouping: conversation.tasks, by: \.startRequestID)
        var active: [String: HistoryTask] = [:]
        var last: [String: Int] = [:]
        for index in rows.indices {
            let turn = rows[index].turn
            guard let session = sessions[turn.id] else { continue }
            // Runtime failures may have no model call to mark their closing request.
            if let task = active[session], task.endRequestID == nil, let end = task.finishedAt,
                end < turn.date, let previous = last[session]
            {
                rows[previous].closing.append(task)
                active[session] = nil
            }
            let opening = starts[turn.id]?.filter { $0.session == session } ?? []
            rows[index].opening = opening
            if let task = active[session], task.endRequestID == turn.id {
                rows[index].closing.append(task)
                active[session] = nil
            }
            for task in opening {
                if task.endRequestID == turn.id {
                    rows[index].closing.append(task)
                } else {
                    active[session] = task
                }
            }
            rows[index].inTask = active[session] != nil || !rows[index].closing.isEmpty
            last[session] = index
        }
        if conversation.nextPosition == nil {
            for (session, task) in active where task.endRequestID == nil && task.finishedAt != nil {
                if let index = last[session] { rows[index].closing.append(task) }
            }
        }
        return rows
    }
}

public struct HistoryTimelineRow: Identifiable, Sendable {
    public var id: String { turn.id }
    public let turn: HistoryTurn
    public fileprivate(set) var opening: [HistoryTask] = []
    public fileprivate(set) var closing: [HistoryTask] = []
    public fileprivate(set) var inTask = false
}

extension HistoryTurn {
    public var dateReport: String { date.formatted() }
    public func stateReport(_ copy: AppLanguage = .english) -> String {
        switch state {
        case .generating: copy.text("Generating")
        case .completed: copy.text("Completed")
        case .failed: copy.text("Failed")
        case .cancelled: copy.text("Cancelled")
        case .interrupted: copy.text("Interrupted")
        }
    }

    public func responseStatus(_ copy: AppLanguage = .english) -> String {
        switch state {
        case .generating: copy.text("The request is running. A reply has yet to be recorded.")
        case .failed: copy.text("The request failed before recording a reply.")
        case .cancelled: copy.text("The request was cancelled before recording a reply.")
        case .interrupted: copy.text("The request was interrupted before recording a reply.")
        case .completed: copy.text("The request ended with no recorded text or tool calls.")
        }
    }

    public func outputSummary(_ copy: AppLanguage = .english) -> String {
        if !raw.isEmpty { return raw }
        guard let calls = toolCalls, !calls.isEmpty else {
            return responseStatus(copy)
        }
        return copy.text("Tool Call: ") + calls.map(\.name).joined(separator: copy.text(", "))
    }
    public func firstTokenReport(_ copy: AppLanguage = .english) -> String {
        guard modelRequestStartedAt != nil, firstTokenAt != nil, let delay = firstTokenLatency else {
            return copy.text("Time to first token: ")
        }
        return copy.format("Time to first token: %@ sec", String(format: "%.3f", delay))
    }
    public func tokenReport(_ copy: AppLanguage = .english) -> String {
        guard let usage = tokenUsage else { return copy.text("Token usage: ") }
        var report: String
        if let input = usage.input, let generated = usage.generated, let total = usage.total {
            report = copy.format(
                "Input: %ld tokens · Generated: %ld tokens · Total: %ld tokens", input, generated, total)
        } else {
            report = copy.format(
                "Input: %@ tokens · Generated: %@ tokens · Total: %@ tokens",
                usage.input?.formatted() ?? "—", usage.generated?.formatted() ?? "—", usage.total?.formatted() ?? "—")
        }
        if let cached = usage.cachedInput { report += copy.format(" · Cache read: %ld tokens", cached) }
        if let written = usage.cacheWriteInput { report += copy.format(" · Cache write: %ld tokens", written) }
        return report
    }

}

extension HistoryMessage {
    public var attachedImages: [HistoryImageReference] {
        guard role == .user else { return [] }
        return Array((imageReferences ?? []).filter(\.isValid).prefix(5))
    }
    public var displayContent: String { content }

}

extension HistoryToolCall {
    public func responseReport(_ copy: AppLanguage = .english) -> String {
        var sections = [
            copy.format("Tool Call · %@ · %@", name, state.rawValue),
            copy.text("Arguments:") + "\n" + argumentsJSON,
        ]
        if let output { sections.append(copy.text("Result:") + "\n" + output) }
        if let error { sections.append(copy.text("Error:") + "\n" + error) }
        return sections.joined(separator: "\n\n")
    }
}

extension HistoryTurn {
    package var detailInputImages: [HistoryImageReference] {
        guard logsCleared != true, requestParametersJSON != nil else { return [] }
        return request.flatMap(\.attachedImages)
    }

    package var detailUserRequest: String? {
        guard !(isReACT == true && legacyObservationInput == true),
            !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return user
    }

    public var displayInput: String { actionObservationResults ?? user }
    public var attachedImages: [HistoryImageReference] {
        if logsCleared == true { return [] }
        return HistoryRecordedImages.references(requestParametersJSON)
    }
}

public enum HistoryJSONExportError: Error { case capacityExceeded }

/// Compact list timestamps use their source date; no inferred activity time.
public enum HistoryListPresentation {
    public static func date(_ date: Date, relativeTo now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat =
            calendar.component(.year, from: date) == calendar.component(.year, from: now)
            ? "MM/dd HH:mm" : "yyyy/MM/dd HH:mm"
        return formatter.string(from: date)
    }
}

/// Request-local persisted images, never a Camera cache or album lookup.
public enum HistoryRecordedImages {
    public static func messagesJSON(_ json: String?) -> String? {
        guard let json, let value = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return nil }
        return messagesJSON(value)
    }

    private static func originalMessages(_ request: Any) -> [[String: Any]]? {
        let root = request as? [String: Any]
        return (root?["messages"] ?? root?["input"] ?? request) as? [[String: Any]]
    }

    private static func messagesJSON(_ request: Any) -> String? {
        guard let originals = originalMessages(request) else { return nil }
        var messages: [[String: Any]] = []
        var imageCount = 0
        for original in originals {
            var message = original
            if original["type"] as? String == "function_call" {
                guard let id = original["call_id"] as? String, let name = original["name"] as? String,
                    let arguments = original["arguments"] as? String
                else { return nil }
                message = [
                    "role": "assistant", "content": "",
                    "toolCalls": [
                        ["id": id, "name": name, "argumentsJSON": arguments]
                    ],
                ]
            } else if original["type"] as? String == "function_call_output" {
                guard let id = original["call_id"] as? String, let output = original["output"] as? String else {
                    return nil
                }
                message = ["role": "tool", "content": output, "toolCallID": id]
            } else {
                if let parts = original["content"] as? [[String: Any]] {
                    message["content"] = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                } else if original["content"] == nil || original["content"] is NSNull {
                    message["content"] = ""
                }
                if let calls = original["tool_calls"] as? [[String: Any]] {
                    var normalized: [[String: String]] = []
                    for call in calls {
                        guard let id = call["id"] as? String, let function = call["function"] as? [String: Any],
                            let name = function["name"] as? String, let arguments = function["arguments"] as? String
                        else { return nil }
                        normalized.append(["id": id, "name": name, "argumentsJSON": arguments])
                    }
                    message["toolCalls"] = normalized
                }
                if let id = original["tool_call_id"] as? String { message["toolCallID"] = id }
                let images = imageValues(original, startingAt: imageCount)
                imageCount += images.count
                let references = images.compactMap(imageReference).map { reference in
                    ["id": reference.id, "mimeType": reference.mimeType, "byteCount": reference.byteCount]
                        as [String: Any]
                }
                message["images"] = nil
                if !references.isEmpty { message["imageReferences"] = references }
            }
            guard let role = message["role"] as? String, HistoryMessage.Role(rawValue: role) != nil else { return nil }
            messages.append(message)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: messages) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
    private static func values(_ json: String?) -> [[String: Any]] {
        guard let json, let request = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
            let messages = originalMessages(request)
        else { return [] }
        var images: [[String: Any]] = []
        for message in messages {
            images += imageValues(message, startingAt: images.count)
        }
        return images
    }
    private static func imageValues(_ message: [String: Any], startingAt offset: Int) -> [[String: Any]] {
        var images = message["images"] as? [[String: Any]] ?? []
        for part in message["content"] as? [[String: Any]] ?? [] {
            guard ["image_url", "input_image"].contains(part["type"] as? String ?? ""),
                let url = (part["image_url"] as? String)
                    ?? ((part["image_url"] as? [String: Any])?["url"] as? String),
                url.hasPrefix("data:"), let separator = url.range(of: ";base64,")
            else { continue }
            images.append([
                "id": "http_image_\(offset + images.count + 1)",
                "mimeType": String(url[url.index(url.startIndex, offsetBy: 5)..<separator.lowerBound]),
                "data": String(url[separator.upperBound...]),
            ])
        }
        return images
    }

    private static func imageReference(_ value: [String: Any]) -> HistoryImageReference? {
        guard let id = value["id"] as? String, let mime = value["mimeType"] as? String,
            let base64 = value["data"] as? String
        else { return nil }
        return .init(
            id: id, mimeType: mime,
            byteCount: base64.utf8.count * 3 / 4 - base64.suffix(2).filter { $0 == "=" }.count)
    }

    public static func references(_ json: String?) -> [HistoryImageReference] {
        values(json).compactMap(imageReference)
    }
    public static func data(_ id: String, json: String?) -> Data? {
        guard let value = values(json).first(where: { $0["id"] as? String == id }),
            let encoded = value["data"] as? String, encoded.utf8.count <= 5_592_408,
            let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= 4 * 1024 * 1024
        else { return nil }
        return data
    }

    @concurrent package static func promptContent(_ json: String) async -> (messages: [HistoryMessage], tools: [String])
    {
        guard let request = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return ([], []) }
        let messages =
            messagesJSON(request).flatMap {
                try? JSONDecoder().decode([HistoryMessage].self, from: Data($0.utf8))
            } ?? []
        let root = request as? [String: Any]
        let tools = (root?["tools"] as? [[String: Any]] ?? []).compactMap {
            try? String(decoding: JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self)
        }
        return (messages, tools)
    }

    @concurrent package static func promptImageData(_ id: String, json: String) async -> Data? {
        data(id, json: json)
    }
}
