import Foundation

/// Operations granted by the trusted caller for this workspace interaction.
public enum WorkspaceAccess: Sendable, Equatable {
    case browse, delegatedEdit, nativeWindow
}

/// Caller-projected presentation identity used by individual handlers.
public struct ActionExecutionContext: Equatable, Sendable {
    public let source: String
    /// Transitional metadata for native requests and diagnostics. Never an execution key.
    public let sessionID: String
    public let inputID: String
    public let sequence: UInt64
    public let correlationID: String?
    public let ordinal: UInt64?
    public let replyRequestID: String?
    public let replyGroupID: String?
    public let delegationID: String?
    public let workspaceAccess: WorkspaceAccess?
    public let workspaceEditorID: String?
    public init(
        source: String, sessionID: String = "", inputID: String, sequence: UInt64 = 0, correlationID: String? = nil,
        ordinal: UInt64? = nil, replyRequestID: String? = nil, replyGroupID: String? = nil,
        delegationID: String? = nil, workspaceEditorID: String? = nil, workspaceAccess: WorkspaceAccess? = nil
    ) {
        self.delegationID = delegationID
        self.source = source
        self.sessionID = sessionID
        self.inputID = inputID
        self.sequence = sequence
        self.correlationID = correlationID
        self.ordinal = ordinal
        self.replyRequestID = replyRequestID
        self.replyGroupID = replyGroupID
        self.workspaceAccess = workspaceAccess
        self.workspaceEditorID = workspaceEditorID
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
