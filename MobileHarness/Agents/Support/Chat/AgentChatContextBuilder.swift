import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore

/// Preserve provider call/result blocks when interleaving independent task rounds.
public enum AgentChatContextBuilder {
    /// The sampled Actions tree projected into one request: its Markdown, the manifest of presented declarations, the
    /// State media manifests, the State paths it read, and the messages with State media attached to the current
    /// user input.
    public struct ActionTreeProjection: Sendable {
        public let statePaths: [String]
        public let messages: [ChatMessage]
        public let markdown: String
        public let manifest: ActionCallManifest
    }

    public static func actionTreeProjection(
        from snapshot: ActionCapabilitySnapshot,
        messages: [ChatMessage], hasCurrentInput: Bool, hasObservations: Bool, mediaTemplates: PromptTemplates,
        supportsImages: Bool, supportsAudioInput: Bool = false
    ) async throws -> ActionTreeProjection {
        let tree = snapshot.prompt
        // Render the unsampled view so optional fields cannot change the declaration prefix.
        let declarations = try ActionTreePrompt(view: snapshot.view)
        var values = try tree.states.map { state in
            let path = state.declaration.path
            guard let sample = tree.samples[path], let facts = String(data: sample.facts, encoding: .utf8) else {
                throw CapabilityError.invalidRequest("Missing State sample for \(path)")
            }
            return "- `\(path)` " + facts
        }
        let statePaths = tree.states.map { $0.declaration.path.description }.sorted()
        let media = tree.media
        for item in media {
            switch item.content {
            case .image(let image): values.append("- `\(item.reference)` (\(image.id))")
            case .audio(let audio): values.append("- `\(item.reference)` (\(audio.id))")
            }
        }
        let images = media.compactMap { media -> ContextImage? in
            if case .image(let image) = media.content {
                return ContextImage(
                    id: media.reference, mimeType: image.mimeType, width: image.width, height: image.height,
                    data: image.data, source: image.source, description: media.description)
            }
            return nil
        }
        let projection = try await prepareStateImages(
            images, messages: messages, currentImageCount: hasCurrentInput ? messages.last?.images?.count ?? 0 : 0,
            supportsImages: supportsImages)
        var stateMedia = ""
        if let manifest = projection.manifest {
            stateMedia += try mediaTemplates.render("images", variables: ["manifest": manifest])
        }
        let clips = media.compactMap { item -> ContextAudio? in
            guard case .audio(let clip) = item.content else { return nil }
            return .init(id: item.reference, mimeType: clip.mimeType, data: clip.data, description: item.description)
        }
        var audio: [ChatAudio] = []
        if !clips.isEmpty {
            var selected: Set<String> = []
            if supportsAudioInput {
                var budget = MediaBudget(
                    existing: messages.flatMap { ($0.audio ?? []).map { $0.data.count } },
                    maximumCount: ChatRequest.maximumAudioCount)
                selected = Set(clips.reversed().compactMap { budget.admit(bytes: $0.data.count) ? $0.id : nil })
            }
            var entries: [[String: String]] = []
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
            let manifest = try JSONSerialization.data(withJSONObject: entries, options: .sortedKeys)
            stateMedia += try mediaTemplates.render(
                "audio", variables: ["manifest": String(decoding: manifest, as: UTF8.self)])
        }
        let latest = try mediaTemplates.render("latest", variables: ["values": values.joined(separator: "\n")])
        let projected = try assemblingState(
            latest + stateMedia, in: messages, hasCurrentInput: hasCurrentInput, hasObservations: hasObservations,
            images: projection.attachments, audio: audio)
        return .init(
            statePaths: statePaths, messages: projected, markdown: declarations.markdown,
            manifest: declarations.manifest)
    }

    /// Only the current request receives the sample. Never search historical text for an attachment target.
    static func assemblingState(
        _ state: String, in messages: [ChatMessage], hasCurrentInput: Bool, hasObservations: Bool,
        images: [ChatImage], audio: [ChatAudio]
    ) throws -> [ChatMessage] {
        var result = messages
        let input = hasCurrentInput ? result.popLast() : nil
        let observation = hasObservations ? result.popLast() : nil
        guard !hasCurrentInput || input?.role == .user,
            !hasObservations || observation?.role == .system, result.first?.role == .system
        else { throw CapabilityError.invalidRequest("Invalid current request suffix") }
        result.append(.init(role: .system, content: state))
        if let observation { result.append(observation) }
        if input != nil || !images.isEmpty || !audio.isEmpty {
            result.append(
                .init(
                    role: .user, content: input?.content ?? "",
                    images: (input?.images ?? []) + images, audio: (input?.audio ?? []) + audio))
        }
        return result
    }

    struct StateImageProjection {
        let attachments: [ChatImage]
        let manifest: String?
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

    static func prepareStateImages(
        _ images: [ContextImage], messages: [ChatMessage], currentImageCount: Int = 0, supportsImages: Bool
    ) async throws -> StateImageProjection {
        guard !images.isEmpty else { return .init(attachments: [], manifest: nil) }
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
                entry["position"] = currentImageCount + attachments.count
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
        return .init(attachments: attachments, manifest: metadata)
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
        _ messages: [ChatMessage], preservingUser user: String, protectedSuffixCount: Int = 1
    ) throws -> [ChatMessage] {
        let suffixStart = max(0, messages.count - protectedSuffixCount)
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
            // Keep old events with their replies without pinning history to the current State.
            while message.role == .assistant, index < suffixStart,
                messages[index].role == .system
            {
                index += 1
            }
            groups.append(Array(start..<index))
        }
        let intent = messages.lastIndex { $0.role == .user && $0.content == user }
        func protected(_ group: [Int]) -> Bool {
            group.contains {
                $0 == 0 || $0 == intent || $0 >= suffixStart
            }
        }
        while true {
            let selected = groups.flatMap { $0.map { messages[$0] } }
            let bytes = selected.reduce(0) { $0 + textBytes($1) }
            let images = selected.reduce(0) { $0 + ($1.images?.count ?? 0) }
            if selected.count <= 64 && bytes <= 65_536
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
