import AgentCore
import Foundation
import ModelKit
import StorageChat
import StorageCore

/// A resumed delegation: whole call/result groups of the conversation, and host notices for `Writer.runtime`.
struct WriterRestoredContext {
    var messages: [ChatMessage] = []
    var revisionCount = 0
    var trimmedPrefix = false
    var notices: [WriterRuntimeState.Kind: String] = [:]
}

/// Writer-owned audit journal backed by its private message store and the shared log port.
public actor WriterHistory {
    private var progressValues: [String: WriterRequestProgress] = [:]
    private var calls: [String: String] = [:]
    private var reasons: [String: String] = [:]
    let store: WriterHistoryStore
    let delegateID: String
    let goal: String
    let modelName: String
    let toolPaths: [String: String]
    public init(
        store: WriterHistoryStore, delegateID: String, goal: String,
        modelName: String? = nil, toolPaths: [String: String] = [:]
    ) {
        self.modelName = modelName ?? "Writer (model name unavailable)"
        self.store = store
        self.delegateID = delegateID
        self.goal = goal
        self.toolPaths = toolPaths
    }
    func restoredContext(domain: String? = nil, availableTools: Set<String>? = nil, revisions: [String] = [])
        async throws
        -> WriterRestoredContext
    {
        let archive = try await store.readCurrent()
        let controls = archive.current.turns.flatMap { $0.modelRequests ?? [] }.filter {
            $0.decisionMetadata?.delegateID == delegateID
                && $0.decisionMetadata?.mode == "Control request"
                && (domain == nil || $0.producerMetadata?["controlDomain"] == domain)
        }
        guard let last = controls.last else { return WriterRestoredContext() }
        var messages: [ChatMessage] = []
        var evidenceNotes: [String] = []
        var revisionCount = 0
        for record in controls {
            // Retries share an intake position. Equal text at different positions represents distinct events.
            if let raw = record.producerMetadata?["revisionCount"], let count = Int(raw),
                count > revisionCount, count <= revisions.count
            {
                for text in revisions[revisionCount..<count] {
                    messages.append(.init(role: .user, content: text))
                }
                revisionCount = count
            }
            if let availableTools, record.toolCalls.contains(where: { !availableTools.contains($0.name) }) {
                let evidence = record.toolCalls.filter { $0.state != .received }.map {
                    $0.name + " " + $0.argumentsJSON + "\n" + ($0.output ?? $0.error ?? "")
                }
                let body = ([record.response] + evidence).filter { !$0.isEmpty }.joined(separator: "\n")
                if !body.isEmpty { evidenceNotes.append(body) }
                continue
            }
            // Restore only complete call/result groups from durable business evidence.
            if record.toolCalls.allSatisfy({ $0.state != .received }) {
                if !record.response.isEmpty || !record.toolCalls.isEmpty {
                    messages.append(
                        .init(
                            role: .assistant, content: record.response,
                            toolCalls: record.toolCalls.map {
                                .init(id: $0.providerID, name: $0.name, argumentsJSON: $0.argumentsJSON)
                            }))
                }
                for call in record.toolCalls {
                    messages.append(
                        .init(role: .tool, content: call.output ?? call.error ?? "", toolCallID: call.providerID))
                }
            } else if !record.response.isEmpty {
                messages.append(.init(role: .assistant, content: record.response))
            }
        }
        var notices: [WriterRuntimeState.Kind: String] = [:]
        if last.state == .failed, let failure = last.failureDiagnostic {
            notices[.recovery] =
                try AgentPrompts.text("Writer/Recovery", "previousFailure")
                + String(decoding: try JSONEncoder().encode(failure), as: UTF8.self)
                + (try AgentPrompts.text("Writer/Recovery", "restoreGuidance"))
        }
        if !evidenceNotes.isEmpty {
            notices[.recoveredEvidence] =
                try AgentPrompts.text("Writer/Recovery", "earlierTools") + evidenceNotes.joined(separator: "\n")
        }
        // Trim whole assistant/tool groups; never keep an orphan tool response.
        var retained = messages.suffix(24)
        while retained.first?.role == .tool { retained = retained.dropFirst() }
        while retained.reduce(
            0,
            { total, message in
                total + message.content.utf8.count
                    + message.toolCalls.reduce(0) {
                        $0 + $1.argumentsJSON.utf8.count + $1.name.utf8.count + $1.id.utf8.count
                    }
            }) > 32000
        {
            retained = retained.dropFirst()
            while retained.first?.role == .tool { retained = retained.dropFirst() }
        }
        return WriterRestoredContext(
            messages: Array(retained), revisionCount: revisionCount, trimmedPrefix: retained.count < messages.count,
            notices: notices)
    }
    public func begin(
        _ request: ChatRequest, phase: String, attempt: Int = 1, path: String? = nil, domain: String? = nil,
        revisionCount: Int? = nil
    ) async throws
        -> String
    {
        let ownerID = try await store.readCurrent().current.id
        let workspaceID = domain.flatMap { value -> WorkspaceID? in
            guard let prefix = ["editing:", "amendment:"].first(where: { value.hasPrefix($0) }) else { return nil }
            return WorkspaceID(rawValue: String(value.dropFirst(prefix.count).prefix { $0 != "#" }))
        }?.rawValue
        let id = UUID().uuidString
        let label = "\(phase) · \(workspaceID ?? ownerID)\n" + String(goal.prefix(600))
        for attempt in 0..<4 {
            let snapshot = try await store.readCurrent()
            do {
                _ = try await store.begin(
                    id: id, user: label, request: [], expecting: snapshot.token,
                    model: modelName, maximumOutputTokens: request.maximumOutputTokens, temperature: request.temperature
                )
                break
            } catch WriterHistoryError.conflict where attempt < 3 { continue }
        }
        do {
            // Keep lightweight admission references; the shared recorder owns complete request bytes.
            var messages: [[String: Any]] = []
            for message in request.messages {
                var value: [String: Any] = ["role": message.role.rawValue, "content": message.content]
                value["toolCalls"] = message.toolCalls.map {
                    ["id": $0.id, "name": $0.name, "argumentsJSON": $0.argumentsJSON]
                }
                value["toolCallID"] = message.toolCallID
                var references: [[String: Any]] = []
                for image in message.images ?? [] {
                    references.append(["id": image.id, "mimeType": image.mimeType, "byteCount": image.data.count])
                }
                value["imageReferences"] = references
                messages.append(value)
            }
            let json = String(
                decoding: try JSONSerialization.data(withJSONObject: messages, options: [.sortedKeys]), as: UTF8.self)
            let registrations = try request.tools.map { tool -> [String: Any] in
                let declaration = try JSONSerialization.jsonObject(with: tool.declaration) as? [String: Any]
                let function = declaration?["function"] as? [String: Any]
                let schema = function?["parameters"] as? [String: Any]
                let required = schema?["required"] as? [String] ?? []
                let properties = schema?["properties"] as? [String: Any] ?? [:]
                return [
                    "path": toolPaths[tool.name] ?? tool.name, "alias": tool.name,
                    "required": required,
                    "optional": properties.keys.filter { !required.contains($0) }.sorted(),
                    "definitionJSON": String(decoding: tool.declaration, as: UTF8.self),
                ]
            }
            let catalog = String(
                decoding: try JSONSerialization.data(withJSONObject: ["actions": [], "tools": registrations]),
                as: UTF8.self)
            var metadata = WriterDecisionMetadata(
                workspaceID: workspaceID, mode: phase, catalogJSON: catalog,
                delegationGoal: String(goal.prefix(1000)), execution: "background")
            metadata.delegateID = delegateID
            let historyID = try await store.readCurrent().current.id
            let number = try await store.requestCount(historyID) + 1
            progressValues[id] = .init(inputID: id, number: number, phase: phase, attempt: attempt, path: path)
            var record = WriterModelRequest(
                id: UUID().uuidString, input: label, requestJSON: json, decisionMetadata: metadata)
            let inputStart = request.messages.lastIndex(where: { $0.role == .assistant }).map { $0 + 1 } ?? 0
            record.inputMessages = request.messages.dropFirst(inputStart).compactMap { message in
                guard let role = WriterInputMessage.Role(rawValue: message.role.rawValue) else { return nil }
                let name = request.messages.reversed().flatMap(\.toolCalls)
                    .first { $0.id == message.toolCallID }?.name
                return WriterInputMessage(
                    role: role, content: message.content,
                    toolCallID: message.toolCallID, toolName: name)
            }
            record.producerMetadata = [
                "number": String(number), "attempt": String(attempt), "phase": phase, "delegateID": delegateID,
            ]
            record.producerMetadata?["path"] = path
            record.producerMetadata?["controlDomain"] = domain
            if let revisionCount { record.producerMetadata?["revisionCount"] = String(revisionCount) }
            try await store.beginModelRequest(record, for: id, awaitingDispatch: true)
            try await store.checkpoint(inputID: id)
            return id
        } catch {
            let primary = error
            do { try await finish(id, error: primary) } catch {
                throw WriterCleanupFailure(primary: primary, cleanup: error)
            }
            throw primary
        }
    }
    public func progress(_ id: String) -> WriterRequestProgress? { progressValues.removeValue(forKey: id) }
    public func dispatched(_ id: String, model: InferenceModelIdentity? = nil) async throws {
        try await store.markModelRequestDispatched(id, modelID: model?.modelID, displayName: model?.displayName)
    }
    public func metadata(_ value: InferenceMetadata, id: String) async throws {
        guard value.startedAt != nil else { return }
        try await store.recordModelMetadata(
            providerModelID: value.providerModelID, startedAt: value.startedAt, firstOutputAt: value.firstOutputAt,
            firstOutputLatency: value.firstOutputLatency, completedAt: value.completedAt,
            usage: value.tokenUsage.map {
                .init(
                    input: $0.input, generated: $0.generated, total: $0.total,
                    cachedInput: $0.cachedInput, cacheWriteInput: $0.cacheWriteInput)
            }, finishReason: value.finishReason.map(String.init(describing:)), for: id)
    }
    public func event(_ event: ChatEvent, id: String) async throws {
        try await dispatched(id)
        switch event {
        case .text(let text): try await store.append(text, to: id)
        case .toolCall(let call):
            calls[call.id] = id
            try await store.recordToolCall(
                .init(id: call.id, providerID: call.id, name: call.name, argumentsJSON: call.argumentsJSON), for: id)
        case .usage(let usage):
            try await store.recordTokenUsage(
                .init(
                    input: usage.input, generated: usage.generated, total: usage.total,
                    cachedInput: usage.cachedInput, cacheWriteInput: usage.cacheWriteInput), for: id)
        case .finished(let reason): reasons[id] = String(describing: reason)
        }
    }
    public func toolOutcome(_ call: String, output: String?, error: (any Error)? = nil) async throws {
        guard let owner = calls[call] else { return }
        try await store.recordToolOutcome(
            call, for: owner,
            state: error == nil ? .completed : error is CancellationError ? .cancelled : .failed,
            output: output, error: error.map { String(describing: $0) },
            failureDiagnostic: error.map { WriterDiagnostics.make($0, stage: "Tool execution").storageValue })
        try await store.checkpoint(inputID: owner)
        calls.removeValue(forKey: call)
    }
    public func recording(_ value: AgentModelRequestRecording.Snapshot, id: String) async throws {
        if let update = value.transport {
            try await store.recordModelTransport(update, for: id)
            return
        }
        try await store.recordModelExchange(
            requestJSON: value.requestJSON, response: value.responseJSON, for: id, initial: value.initial)
    }
    public func timing(_ timing: ChatTiming.Snapshot, id: String) async throws {
        try await store.recordModelTiming(
            startedAt: timing.startedAt, firstTokenAt: timing.firstTokenAt, latency: timing.firstTokenLatency, for: id)
    }
    public func finish(_ id: String, error: (any Error)? = nil, diagnostic: AgentTaskFailure? = nil)
        async throws
    {
        let state: WriterRecord.State =
            error == nil ? .completed : error is CancellationError ? .cancelled : .failed
        let failure = diagnostic ?? error.map { WriterDiagnostics.make($0, stage: "Model request") }
        try await store.finish(
            id, state: state, reason: reasons.removeValue(forKey: id),
            error: failure.map(WriterDiagnostics.describe), failureDiagnostic: failure?.storageValue)
    }
}
