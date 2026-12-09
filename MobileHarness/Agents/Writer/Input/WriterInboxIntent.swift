import AgentCore
import Foundation
import ModelKit

/// How an accepted message from the requester relates to the active Writer assignment.
enum WriterInboxIntent: String {
    case followUp, stop, newWork

    /// Classifies one message with a bounded, tool-free model request. The message is data and is never executed.
    static func classify(
        _ text: String, goal: String, question: String?, model: any ChatCapability, language: String = "en"
    ) async throws -> WriterInboxIntent {
        let data = try JSONEncoder().encode(["goal": goal, "question": question ?? "", "message": text])
        let instructions = try AgentPrompts.load(role: "Writer", asset: "Prompts.json", language: language)
            .render("inboxIntent")
        let request = try ChatRequest(
            messages: [
                .init(role: .system, content: instructions),
                .init(role: .user, content: String(decoding: data, as: UTF8.self)),
            ], maximumOutputTokens: 24, temperature: 0)
        let session = try await model.chat(request)
        return try await session.withCleanup {
            try await withTaskCancellationHandler {
                var response = ""
                var finished = false
                for try await event in session.events {
                    try Task.checkCancellation()
                    switch event {
                    case .text(let text) where !finished:
                        response += text
                        guard response.utf8.count <= 96 else { throw WriterFailure.invalidOutput }
                    case .finished(.stop) where !finished: finished = true
                    case .usage: break
                    default: throw WriterFailure.invalidOutput
                    }
                }
                guard finished,
                    let intent = WriterInboxIntent(rawValue: response.trimmingCharacters(in: .whitespacesAndNewlines))
                else { throw WriterFailure.invalidOutput }
                return intent
            } onCancel: {
                session.cancel()
            }
        }
    }
}
