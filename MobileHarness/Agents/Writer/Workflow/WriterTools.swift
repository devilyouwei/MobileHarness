import FunctionContracts
import ModelKit

/// Tool-name groups shared by the control loop, presentation and diagnostics.
enum WriterToolGroup {
    static let fileMutations: Set<String> = [
        "replace", "move", "remove", "removeTree", "restore", "applyEdits", "createFile", "keys", "ex", "insert",
        "moveDirectory", "createDirectory", "closeBuffer", "openBuffer",
    ]
    /// Calls after which late user revisions must be applied before acting.
    static let boundaries: Set<String> = ["finish", "workspace.enter", "workspace.create"]
    /// Calls that must be the only call in their model round.
    static let exclusive: Set<String> = boundaries.union(["ask"])
}

/// Host ports bind authenticated request identity. Writer may select its work, never its execution owner.
public struct WriterTools: Sendable {
    public let definitions: [ChatToolDefinition]
    let library: [ChatToolDefinition]?
    let instructions: [String: String]
    public let execute: @Sendable (ChatToolCall) async throws -> WriterToolOutcome
    public let append: @Sendable (String, String) async throws -> Void
    public let complete: @Sendable (String) async throws -> String
    public let refresh: @Sendable () async -> Void
    public let abort: @Sendable (String) async throws -> Void
    /// The current editor observation, sampled before every editing control request when bound.
    let context: (@Sendable () async throws -> String)?
    public init(
        definitions: [ChatToolDefinition],
        execute: @escaping @Sendable (ChatToolCall) async throws -> WriterToolOutcome,
        append: @escaping @Sendable (String, String) async throws -> Void,
        complete: @escaping @Sendable (String) async throws -> String,
        abort: @escaping @Sendable (String) async throws -> Void,
        refresh: @escaping @Sendable () async -> Void = {},
        context: (@Sendable () async throws -> String)? = nil,
        library: [ChatToolDefinition]? = nil, instructions: [String: String] = [:]
    ) {
        self.definitions = definitions
        self.execute = execute
        self.append = append
        self.complete = complete
        self.abort = abort
        self.refresh = refresh
        self.context = context
        self.library = library
        self.instructions = instructions
    }
}
public struct WriterWorkspaceContext: Sendable, Encodable {
    let workspaceID: String
    let title: String
    let entry: String
    let entryExists: Bool
    let entryEmpty: Bool
    let presentationStatus: String
    var editingBackend = WriterEditingBackend.editor

    /// History is scoped per backend so tool schemas and references never cross backends.
    var domain: String { "workspace:" + workspaceID + (editingBackend == .editor ? "" : "#" + editingBackend.rawValue) }
}

enum WriterMilestone: Sendable {
    case draftUpdated, recovering, renderIssue
}

public struct WriterNeedsInput: Error, Sendable { public let question: String }
public enum WriterToolOutcome: Sendable {
    case waiting(String)
    case observation(String)
    case entered(WriterWorkspaceContext, evidence: String)
    case visual(String, ChatImage)
    case write(ArtifactEditPreparation)
    case finished(String)
}
