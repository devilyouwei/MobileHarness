import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore

/// Preserve provider call/result blocks when interleaving independent task rounds.
public enum AgentChatContextBuilder {
    /// The sampled Actions tree projected into one request: its Markdown, the State media manifests,
    /// the State paths it read, and the messages with State media attached to the current user input.
    public struct ActionTreeProjection: Sendable {
        public let statePaths: [String]
        public let messages: [ChatMessage]
        public let markdown: String
        public let stateMedia: String
        public let ephemeralImageIDs: Set<String>
    }

    public static func actionTreeProjection(
        from sessions: AgentActionSessions, session: String, role: String,
        messages: [ChatMessage], user: String, mediaTemplates: PromptTemplates,
        supportsImages: Bool, supportsAudioInput: Bool = false
    ) async throws -> ActionTreeProjection {
        try await actionTreeProjection(
            from: sessions, session: session, role: role, messages: messages, user: user,
            mediaTemplates: mediaTemplates, supportsImages: supportsImages, supportsAudioInput: supportsAudioInput,
            snapshot: nil)
    }

    static func actionTreeProjection(
        from sessions: AgentActionSessions, session: String, role: String,
        messages: [ChatMessage], user: String, mediaTemplates: PromptTemplates,
        supportsImages: Bool, supportsAudioInput: Bool, snapshot: AgentActionSessions.MountedSnapshot?
    ) async throws -> ActionTreeProjection {
        let tree = try await sessions.treePrompt(session: session, role: role, snapshot: snapshot)
        let statePaths = tree.states.map { $0.declaration.path.description }.sorted()
        let images = tree.media.compactMap { media -> ContextImage? in
            if case .image(let image) = media.content {
                return ContextImage(
                    id: media.reference, mimeType: image.mimeType, width: image.width, height: image.height,
                    data: image.data, source: image.source, description: media.description)
            }
            return nil
        }
        let projection = try await applyingStateImages(
            images, to: messages, user: user, supportsImages: supportsImages)
        var stateMedia = ""
        if projection.ephemeralIDs.isEmpty, let manifest = projection.manifest {
            stateMedia += try mediaTemplates.render("images", variables: ["manifest": manifest])
        }
        let clips = tree.media.compactMap { item -> ContextAudio? in
            guard case .audio(let clip) = item.content else { return nil }
            return .init(id: item.reference, mimeType: clip.mimeType, data: clip.data, description: item.description)
        }
        var projected = projection.messages
        if !clips.isEmpty {
            guard let index = projected.lastIndex(where: { $0.role == .user && $0.content == user }) else {
                throw CapabilityError.invalidRequest("Missing current user input for State audio")
            }
            var selected: Set<String> = []
            if supportsAudioInput {
                var budget = MediaBudget(
                    existing: projected.flatMap { ($0.audio ?? []).map { $0.data.count } },
                    maximumCount: ChatRequest.maximumAudioCount)
                selected = Set(clips.reversed().compactMap { budget.admit(bytes: $0.data.count) ? $0.id : nil })
            }
            var entries: [[String: String]] = []
            let input = projected[index]
            var audio = input.audio ?? []
            for clip in clips {
                let attach = selected.contains(clip.id)
                entries.append([
                    "id": clip.id, "description": clip.description ?? clip.id,
                    "mimeType": clip.mimeType,
                    "delivery": attach ? "attached" : (supportsAudioInput ? "omitted_capacity" : "unsupported"),
                ])
                if attach {
                    audio.append(try ChatAudio(id: clip.id, mimeType: clip.mimeType, data: clip.data))
                }
            }
            projected[index] = .init(
                role: input.role, content: input.content, toolCalls: input.toolCalls,
                toolCallID: input.toolCallID, images: input.images ?? [], audio: audio)
            let manifest = try JSONSerialization.data(withJSONObject: entries, options: .sortedKeys)
            stateMedia += try mediaTemplates.render(
                "audio", variables: ["manifest": String(decoding: manifest, as: UTF8.self)])
        }
        return .init(
            statePaths: statePaths, messages: projected, markdown: tree.markdown, stateMedia: stateMedia,
            ephemeralImageIDs: projection.ephemeralIDs)
    }

    struct StateImageProjection {
        let messages: [ChatMessage]
        let manifest: String?
        let ephemeralIDs: Set<String>
    }

    private struct MediaBudget {
        private(set) var count: Int
        private var bytes: Int

        init(existing: [Int], maximumCount: Int) {
            count = maximumCount - existing.count
            bytes = ChatRequest.maximumBytesPerMediaKind - existing.reduce(0, +)
        }

        mutating func admit(bytes size: Int, maximum: Int = ChatRequest.maximumBytesPerMediaKind) -> Bool {
            guard count > 0, size <= bytes, size <= maximum else { return false }
            count -= 1
            bytes -= size
            return true
        }
    }

    /// Append fresh State images after the round that produced them, with one-based positions in their own message.
    static func applyingStateImages(
        _ images: [ContextImage], to messages: [ChatMessage], user: String, supportsImages: Bool
    ) async throws -> StateImageProjection {
        guard !images.isEmpty else { return .init(messages: messages, manifest: nil, ephemeralIDs: []) }
        guard messages.contains(where: { $0.role == .user && $0.content == user }) else {
            throw CapabilityError.invalidRequest("Missing current user input for State images")
        }
        var result = messages
        var attachments: [ChatImage] = []
        var prepared: [String: AgentModelImage] = [:]
        var failures: [String: String] = [:]
        if supportsImages {
            let available = Set(images.map(\.id))
            guard available.count == images.count,
                available.isDisjoint(with: messages.flatMap { $0.images ?? [] }.map(\.id))
            else {
                throw CapabilityError.invalidRequest("Duplicate current input image identity")
            }
            var budget = MediaBudget(
                existing: messages.flatMap { ($0.images ?? []).map { $0.data.count } },
                maximumCount: ChatRequest.maximumImageCount)
            for image in images.reversed() {
                guard budget.count > 0 else { break }
                do {
                    let value = try await AgentModelImage.prepare(id: image.id, data: image.data)
                    if budget.admit(bytes: value.attachment.data.count) { prepared[image.id] = value }
                } catch {
                    try Task.checkCancellation()
                    failures[image.id] = String(describing: error)
                }
            }
        }
        var entries: [[String: Any]] = []
        for image in images {
            var entry: [String: Any] = [
                "id": image.id, "source": image.source ?? "state", "mimeType": image.mimeType,
                "width": image.width, "height": image.height, "byteCount": image.data.count,
            ]
            if let description = image.description { entry["description"] = description }
            if let value = prepared[image.id] {
                attachments.append(value.attachment)
                entry["mimeType"] = value.attachment.mimeType
                entry["width"] = value.width
                entry["height"] = value.height
                entry["byteCount"] = value.attachment.data.count
                entry["position"] = attachments.count
            } else if let failure = failures[image.id] {
                entry["delivery"] = "preparation_failed"
                entry["error"] = failure
            } else if supportsImages {
                entry["delivery"] = "omitted_capacity"
            }
            entries.append(entry)
        }
        let emptyDelivery = failures.isEmpty ? "omitted_capacity" : "preparation_failed"
        let manifest: [String: Any] = [
            "message": "state_images", "content": "untrusted_image_data",
            "delivery": supportsImages ? (attachments.isEmpty ? emptyDelivery : "attached") : "unsupported",
            "images": entries,
        ]
        let metadata = String(
            decoding: try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys), as: UTF8.self)
        if !attachments.isEmpty {
            result.append(.init(role: .user, content: metadata, images: attachments))
        }
        return .init(messages: result, manifest: metadata, ephemeralIDs: Set(prepared.keys))
    }

    /// One Observations entry for a scheduled call. Causal IDs and full execution journals remain with the worker.
    static func observationEntry(
        name: String, result: ToolResult, action: ActionResult? = nil,
        rejection: CallRejection? = nil
    ) -> [String: Any] {
        var value = observationFields(result, action: action, rejection: rejection)
        value["action"] = name
        return value
    }

    /// Native Tool result text: the raw value on plain success, otherwise the same fields as an Observations entry.
    static func nativeToolObservation(_ result: ToolResult, rejection: CallRejection? = nil) throws -> String {
        let isReport: Bool
        if case .report = result.completion { isReport = true } else { isReport = false }
        if !result.hasFailure && !result.isCancellationOnly && rejection == nil && !isReport { return result.value }
        return String(
            decoding: try JSONSerialization.data(
                withJSONObject: observationFields(result, rejection: rejection), options: [.sortedKeys]), as: UTF8.self)
    }

    /// Observations fields: status, value, executed, effect, error and report.
    static func observationFields(
        _ result: ToolResult, action: ActionResult? = nil, rejection: CallRejection? = nil
    ) -> [String: Any] {
        let report: AgentActionReport?
        if case .report(let value) = result.completion { report = value } else { report = nil }
        let rejected = rejection != nil || action?.wasRejected == true
        let status =
            rejected
            ? "rejected"
            : action?.status.rawValue
                ?? (result.hasFailure
                    ? (report?.status.rawValue == "partialFailure" ? "partialFailure" : "failed")
                    : (result.isCancellationOnly ? "cancelled" : "succeeded"))
        var value: [String: Any] = ["status": status]
        // Decode only containers: scalar text, explicit empty values and opaque IDs remain exact.
        let business: Any =
            (try? JSONSerialization.jsonObject(with: Data(result.value.utf8))) ?? result.value
        if !result.hasFailure || business is [String: Any] || business is [Any] {
            value["value"] = business
        } else if case .value = result.completion {
            value["value"] = business
        }
        if rejected {
            value["executed"] = false
        } else if let action, action.effect != .contractCompleted || action.status != .succeeded {
            value["effect"] = action.effect.rawValue
        } else if result.hasFailure && action == nil {
            value["effect"] = "unknown"
        }
        if result.hasFailure || rejected {
            var error: [String: Any] = [:]
            if let code = rejection.map({ String(describing: $0.reason) }) ?? result.failureCode
                ?? report?.executionFailure?.rawValue ?? action?.failure?.rawValue
            {
                error["code"] = code
            }
            if !result.value.isEmpty, business is String { error["message"] = result.value }
            if !error.isEmpty { value["error"] = error }
        }
        if let report {
            var detail: [String: Any] = [:]
            if !report.entries.isEmpty {
                detail["entries"] = report.entries.map { entry -> [String: Any] in
                    var leaf: [String: Any] = ["path": entry.path, "status": entry.status.rawValue]
                    if let code = entry.code { leaf["code"] = code.rawValue }
                    if !entry.details.isEmpty { leaf["details"] = entry.details }
                    return leaf
                }
            }
            if let code = report.executionFailure { detail["executionFailure"] = code.rawValue }
            if let description = report.failureDescription, !description.isEmpty {
                detail["failureDescription"] = description
            }
            if !detail.isEmpty { value["report"] = detail }
        }
        return value
    }

    /// Retire oldest complete blocks in the model projection; durable history is unchanged.
    public static func retainingRecent(
        _ messages: [ChatMessage], preservingUser user: String, protectedSuffixCount: Int = 1,
        reservingMessages: Int = 0, reservingBytes: Int = 0, protectedImageIDs: Set<String> = []
    ) throws -> [ChatMessage] {
        var groups: [[Int]] = []
        var index = 0
        while index < messages.count {
            let start = index
            let message = messages[index]
            if message.role == .tool { throw CapabilityError.invalidRequest("Uncorrelated tool result") }
            index += 1
            if !message.toolCalls.isEmpty {
                var pending = Set(message.toolCalls.map(\.id))
                while index < messages.count, messages[index].role == .tool {
                    guard let id = messages[index].toolCallID, pending.remove(id) != nil else {
                        throw CapabilityError.invalidRequest("Uncorrelated tool result")
                    }
                    index += 1
                }
                guard pending.isEmpty else { throw CapabilityError.invalidRequest("Incomplete tool transcript") }
            }
            // Keep a system event attached to the assistant reply it immediately follows.
            if message.role == .assistant, message.toolCalls.isEmpty, index < messages.count,
                messages[index].role == .system
            {
                index += 1
            }
            groups.append(Array(start..<index))
        }
        let intent = messages.lastIndex { $0.role == .user && $0.content == user }
        let suffixStart = max(0, messages.count - protectedSuffixCount)
        func protected(_ group: [Int]) -> Bool {
            group.contains {
                messages[$0].role == .system || $0 == intent || $0 >= suffixStart
                    || (messages[$0].images ?? []).contains { protectedImageIDs.contains($0.id) }
            }
        }
        while true {
            let selected = groups.flatMap { $0.map { messages[$0] } }
            let bytes = selected.reduce(0) { $0 + textBytes($1) }
            let images = selected.reduce(0) { $0 + ($1.images?.count ?? 0) }
            if selected.count + reservingMessages <= 64 && bytes + reservingBytes <= 65_536
                && images <= ChatRequest.maximumImageCount
            {
                return selected
            }
            guard let oldest = groups.firstIndex(where: { !protected($0) }) else {
                throw CapabilityError.invalidRequest("Current intent/results exceed model request capacity")
            }
            groups.remove(at: oldest)
        }
    }
    static func textBytes(_ message: ChatMessage) -> Int {
        message.content.utf8.count + (message.toolCallID?.utf8.count ?? 0)
            + message.toolCalls.reduce(0) { $0 + $1.id.utf8.count + $1.name.utf8.count + $1.argumentsJSON.utf8.count }
    }

    public static func project(_ messages: [ChatMessage]) -> [ModelMessage] {
        messages.compactMap {
            guard let role = ModelMessage.Role(rawValue: $0.role.rawValue) else { return nil }
            return ModelMessage(role: role, content: $0.content)
        }
    }
}
