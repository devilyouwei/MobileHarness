import Foundation
import FunctionContracts
import ModelKit
import UI

extension WriterControlLoop {
    func write(
        _ call: ChatToolCall, initial: ArtifactEditPreparation, goal: String, scope: String, tools: WriterTools,
        progress: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        var edit = initial
        var previousFailure: String?
        for attempt in 1...WriterRecovery.attempts {
            let streamID = edit.streamID
            do {
                try await content(
                    goal: goal, edit: edit, scope: scope,
                    tools: tools, attempt: attempt, previousFailure: previousFailure)
            } catch {
                do { try await Task { try await tools.abort(streamID) }.value } catch let cleanup {
                    throw WriterCleanupFailure(primary: error, cleanup: cleanup)
                }
                try Task.checkCancellation()
                guard WriterRecovery.retryable(error) else { throw error }
                guard attempt < WriterRecovery.attempts else {
                    throw WriterRecoveryFailure(phase: "File content request", attempts: attempt, underlying: error)
                }
                previousFailure = try WriterRecovery.retryNotice(error, attempt: attempt, content: true)
                await milestone(.recovering)
                await progress(
                    AppLanguage(preferredLanguage: AgentPrompts.language).format(
                        "File generation stopped. Partial changes were cleared. Retrying (%@/%@).",
                        String(attempt + 1), String(WriterRecovery.attempts)))
                try await WriterRecovery.delay(attempt)
                guard case .write(let nextEdit) = try await tools.execute(call) else {
                    throw WriterFailure.invalidOutput
                }
                edit = nextEdit
                continue
            }
            // A commit may already have changed the draft. Never regenerate or replay it on uncertainty.
            do { return try await tools.complete(streamID) } catch {
                do { try await Task { try await tools.abort(streamID) }.value } catch let cleanup {
                    throw WriterCleanupFailure(primary: error, cleanup: cleanup)
                }
                throw error
            }
        }
        throw WriterFailure.incomplete
    }

    /// A failed attempt reaches the retry only as a `retry` runtime notice, never as a conversation message.
    private static func retryMessage(_ notice: String?) throws -> ChatMessage? {
        guard let notice else { return nil }
        var runtime = WriterRuntimeState()
        runtime.set(.retry, notice)
        return try runtime.section().map { .init(role: .system, content: $0) }
    }

    private func content(
        goal: String, edit: ArtifactEditPreparation, scope: String,
        tools: WriterTools, attempt: Int, previousFailure: String?
    ) async throws {
        let streamID = edit.streamID
        let request = try ChatRequest(
            messages: [
                .init(
                    role: .system,
                    content: Self.contentInstructions(edit.path, retry: attempt > 1)
                ),
                .init(
                    role: .user,
                    content: try AgentPrompts.text(
                        "Writer/ContentPrompts", "request",
                        [
                            "goal": goal, "path": edit.path, "instruction": edit.instruction,
                            "context": Self.contentContext(edit),
                        ])),
            ] + (try Self.retryMessage(previousFailure).map { [$0] } ?? []), context: .init(scopeID: scope),
            temperature: 0.3)
        try await recorded(request, phase: "File content request", attempt: attempt, path: edit.path) {
            record, request, evidence in
            let session = try await model.chat(request)
            try await session.withCleanup {
                try await withTaskCancellationHandler {
                    defer { session.cancel() }
                    var finished = false
                    var prefix = WriterContentPrefix(path: edit.path)
                    for try await event in session.events {
                        evidence.record(event)
                        if let record { try await history?.event(event, id: record) }
                        try Task.checkCancellation()
                        if finished {
                            if case .usage = event { continue }
                            throw WriterFailure.invalidOutput
                        }
                        switch event {
                        case .text(let chunk):
                            let content = try prefix.consume(chunk)
                            if !content.isEmpty { try await tools.append(streamID, content) }
                        case .finished(let reason):
                            guard reason == .stop else { throw WriterFailure.incomplete }
                            let tail = prefix.finish()
                            if !tail.isEmpty { try await tools.append(streamID, tail) }
                            finished = true
                        case .toolCall: throw WriterFailure.invalidOutput
                        case .usage: break
                        }
                    }
                    guard finished else { throw WriterFailure.incomplete }
                } onCancel: {
                    session.cancel()
                }
            }
        }
    }

    private static func contentContext(_ edit: ArtifactEditPreparation) throws -> String {
        let templates = try AgentPrompts.load(role: "Writer", asset: "ContentPrompts.json")
        let target: String
        if let selection = edit.selection {
            target = try templates.render(
                "selection",
                variables: [
                    "start": String(selection.start), "end": String(selection.end),
                    "leadingNewline": String(selection.selected.hasPrefix("\n")),
                    "trailingNewline": String(selection.selected.hasSuffix("\n")),
                    "before": selection.before, "selected": selection.selected, "after": selection.after,
                ])
        } else {
            target = try templates.render("newFile", variables: ["files": edit.projectFiles.joined(separator: ", ")])
        }
        let related = try edit.relatedFiles.map { file in
            try templates.render(
                "relatedFile",
                variables: [
                    "path": file.path, "version": String(file.version), "start": String(file.start),
                    "end": String(file.end), "text": file.text,
                ])
        }
        return target + related.joined()
    }
    static func contentInstructions(_ path: String, retry: Bool = false) throws -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        let format: String
        switch ext {
        case "html", "css", "js": format = "web"
        case "md": format = "markdown"
        case "json": format = "json"
        case "svg": format = "svg"
        default: format = "text"
        }
        let templates = try AgentPrompts.load(role: "Writer", asset: "ContentPrompts.json")
        return try templates.render("instructions") + " " + templates.render("format." + format)
            + " "
            + AgentPrompts.text("Writer/Prompts", "outputLanguage", ["default": AgentPrompts.defaultOutputLanguage])
            + (retry ? templates.render("retry") : "")
    }
}

/// Reject an outer Markdown wrapper before committing code. Markdown/text retain their own syntax.
struct WriterContentPrefix {
    private var checking: Bool
    private var ticks = ""
    init(path: String) {
        checking = ["html", "css", "js", "json", "svg"].contains((path as NSString).pathExtension.lowercased())
    }
    mutating func consume(_ chunk: String) throws -> String {
        guard checking else { return chunk }
        var output = ""
        for character in chunk {
            if !checking {
                output.append(character)
                continue
            }
            if ticks.isEmpty, character.isWhitespace {
                output.append(character)
                continue
            }
            if character == "`" {
                ticks.append(character)
                if ticks.count == 3 { throw WriterContentFormatFailure() }
                continue
            }
            checking = false
            output += ticks
            ticks = ""
            output.append(character)
        }
        return output
    }
    mutating func finish() -> String {
        let value = ticks
        ticks = ""
        checking = false
        return value
    }
}
struct WriterContentFormatFailure: Error, Sendable {}
