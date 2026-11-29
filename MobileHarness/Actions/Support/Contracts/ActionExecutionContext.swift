import Foundation

/// Caller-projected presentation identity and capability grants used by individual handlers.
public struct ActionExecutionContext: Equatable, Sendable {
    public let resourceBindings: [String: String]
    public let source: String
    public let sessionID: String
    public let inputID: String
    public let sequence: UInt64
    public let correlationID: String?
    public let ordinal: UInt64?
    public let replyRequestID: String?
    public let replyGroupID: String?
    public let workspaceEditorID: String?
    public let allowsSessionControl: Bool
    public init(
        source: String, sessionID: String, inputID: String, sequence: UInt64 = 0, correlationID: String? = nil,
        ordinal: UInt64? = nil, replyRequestID: String? = nil, replyGroupID: String? = nil,
        workspaceEditorID: String? = nil, allowsSessionControl: Bool = false,
        resourceBindings: [String: String] = [:]
    ) {
        self.resourceBindings = resourceBindings
        self.source = source
        self.sessionID = sessionID
        self.inputID = inputID
        self.sequence = sequence
        self.correlationID = correlationID
        self.ordinal = ordinal
        self.replyRequestID = replyRequestID
        self.replyGroupID = replyGroupID
        self.workspaceEditorID = workspaceEditorID
        self.allowsSessionControl = allowsSessionControl
    }
}

public struct ConversationTurn: Sendable, Equatable {
    public let id: String
    public let ordinal: UInt64
    public init(id: String, ordinal: UInt64) {
        self.id = id
        self.ordinal = ordinal
    }
}
