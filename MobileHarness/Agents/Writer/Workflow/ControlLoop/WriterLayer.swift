import FunctionContracts
import ModelKit

/// Writer's two control layers. Editing requires a delegation entry matching the live selection.
enum WriterLayer: Equatable, Sendable {
    /// Before entry: search, open, create, close or delete workspaces.
    case workspaceEntry
    /// Editing the selected workspace. A nil ID means a host without workspace State, such as a test harness.
    case editing(workspaceID: String?)

    var workspaceID: String? {
        if case .editing(let id) = self { return id }
        return nil
    }
}

/// One State sample taken before a control request. Writer keeps no copy between requests.
struct WriterStateObservation: Sendable {
    let layer: WriterLayer
    /// History domain of the layer; editing domains are scoped per backend so tool schemas never cross.
    let domain: String
    /// Rendered State system message, appended last to the request.
    let message: String
    /// Identity of the edited content, its render evidence and selection; nil outside the editing layer. A round that
    /// leaves it unchanged made no progress.
    var progress: String? = nil
    var fingerprint: String? = nil
}

/// Host ports bind authenticated request identity. Writer may select its work, never its execution owner.
public struct WriterTools: Sendable {
    /// Editing-layer tool definitions.
    public let definitions: [ChatToolDefinition]
    /// Workspace-entry tool definitions, present when the host reflects workspace State.
    let entryDefinitions: [ChatToolDefinition]?
    let entryInstructions: String
    let editingInstructions: String
    public let execute: @Sendable (ChatToolCall) async throws -> WriterToolOutcome
    public let append: @Sendable (String, String) async throws -> Void
    public let complete: @Sendable (String) async throws -> String
    public let refresh: @Sendable () async -> Void
    public let abort: @Sendable (String) async throws -> Void
    /// The current editor view, sampled before every editing control request when bound.
    let editingObservation: (@Sendable () async throws -> String)?
    /// Samples the Actions workspace State that selects the layer.
    let observe: (@Sendable () async throws -> WriterStateObservation)?
    /// Earlier delegations of a workspace as history messages, read when its editing conversation starts.
    var workspaceHistory: (@Sendable (String) async throws -> [ChatMessage])? = nil
    public init(
        definitions: [ChatToolDefinition],
        execute: @escaping @Sendable (ChatToolCall) async throws -> WriterToolOutcome,
        append: @escaping @Sendable (String, String) async throws -> Void,
        complete: @escaping @Sendable (String) async throws -> String,
        abort: @escaping @Sendable (String) async throws -> Void,
        refresh: @escaping @Sendable () async -> Void = {},
        editingObservation: (@Sendable () async throws -> String)? = nil
    ) {
        self.init(
            definitions: definitions, entryDefinitions: nil, editingInstructions: "", execute: execute,
            append: append, complete: complete, abort: abort, refresh: refresh,
            editingObservation: editingObservation, observe: nil)
    }
    init(
        definitions: [ChatToolDefinition], entryDefinitions: [ChatToolDefinition]?, entryInstructions: String = "",
        editingInstructions: String,
        execute: @escaping @Sendable (ChatToolCall) async throws -> WriterToolOutcome,
        append: @escaping @Sendable (String, String) async throws -> Void,
        complete: @escaping @Sendable (String) async throws -> String,
        abort: @escaping @Sendable (String) async throws -> Void,
        refresh: @escaping @Sendable () async -> Void,
        editingObservation: (@Sendable () async throws -> String)?,
        observe: (@Sendable () async throws -> WriterStateObservation)?
    ) {
        self.definitions = definitions
        self.entryDefinitions = entryDefinitions
        self.entryInstructions = entryInstructions
        self.editingInstructions = editingInstructions
        self.execute = execute
        self.append = append
        self.complete = complete
        self.abort = abort
        self.refresh = refresh
        self.editingObservation = editingObservation
        self.observe = observe
    }

    func definitions(for layer: WriterLayer) -> [ChatToolDefinition] {
        layer == .workspaceEntry ? entryDefinitions ?? [] : definitions
    }
}
