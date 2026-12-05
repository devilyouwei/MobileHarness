import Foundation

/// A State source's meaningful value. An absent value encodes as null and is omitted from the model context.
public struct ContainerContextValue<Value: Encodable & Sendable>: Encodable, Sendable {
    public let value: Value?
    public init(_ value: Value? = nil) { self.value = value }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// Request-only immutable media, excluded from ordinary JSON state inspection and durable audit bytes.
public struct ContextImage: Sendable {
    public let description: String?
    public let source: String?
    public let id: String
    public let mimeType: String
    public let width: Int
    public let height: Int
    public let data: Data
    public init(
        id: String, mimeType: String = "image/jpeg", width: Int, height: Int, data: Data, source: String? = nil,
        description: String? = nil
    ) {
        self.description = description
        self.source = source
        self.id = id
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.data = data
    }
}
/// Ephemeral audio from a State reader. The format and session accompany the bytes.
public struct ContextAudio: Sendable {
    public let description: String?
    public let id: String
    public let mimeType: String
    public let data: Data
    public init(id: String, mimeType: String, data: Data, description: String? = nil) {
        self.description = description
        self.id = id
        self.mimeType = mimeType
        self.data = data
    }
}

public struct MultimodalContextSnapshot: Sendable {
    public let facts: Data
    public let revision: UInt64
    public let audio: [ContextAudio]
    public let images: [ContextImage]
    public init(
        facts: Data, revision: UInt64 = 0, images: [ContextImage] = [], audio: [ContextAudio] = []
    ) {
        self.facts = facts
        self.revision = revision
        self.audio = audio
        self.images = images
    }
}

/// Optional per-State inspection remains available independently of the final context outputs.
public struct ActionMultimodalState: Sendable {
    public let path: String
    public let description: String
    public let images: [ContextImage]
    public let audio: [ContextAudio]

    public init(path: String, description: String, images: [ContextImage], audio: [ContextAudio]) {
        self.path = path
        self.description = description
        self.images = images
        self.audio = audio
    }
}

/// Complete capability text, ready to append to the caller's own context.
public protocol ActionTextContext: Sendable {
    func toMarkdown() -> String
}

/// Original media plus its ready-to-use description, independent of the Actions tree.
public protocol ActionMultimodalContext: Sendable {
    var media: [ActionContextMedia] { get }
}

public struct ActionsContext: ActionTextContext, ActionMultimodalContext {
    public let text: String
    public let media: [ActionContextMedia]

    public init(text: String, media: [ActionContextMedia]) {
        self.text = text
        self.media = media
    }

    public func toMarkdown() -> String { text }
}

public struct ActionContextMedia: Sendable {
    public enum Content: Sendable {
        case image(ContextImage)
        case audio(ContextAudio)
    }
    /// Opaque identifier shared with the text; consumers do not parse it as an Action path.
    public let reference: String
    public let description: String
    public let content: Content

    public init(reference: String, description: String, content: Content) {
        self.reference = reference
        self.description = description
        self.content = content
    }
}

/// Uniform property conversion; multimodal values preserve media rather than JSON-encoding Data.
public enum ActionStateProjection {
    public static func snapshot<Value: Encodable>(_ value: Value) throws -> MultimodalContextSnapshot {
        .init(facts: try JSONEncoder().encode(value))
    }
    public static func snapshot(_ value: MultimodalContextSnapshot) -> MultimodalContextSnapshot { value }
}
