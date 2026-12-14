import AgentCore
import Foundation
import FunctionContracts
import ModelKit

/// Writer's two control layers. Editing requires a delegation entry matching the live selection.
enum WriterLayer: Equatable, Sendable {
    /// Before entry: search, open, create, close or delete workspaces.
    case workspaceEntry
    /// Editing the selected workspace. A nil ID means a host without workspace State, such as a test harness.
    case editing(workspaceID: String?)

    func guidance(using tools: WriterTools) throws -> String {
        switch self {
        case .workspaceEntry:
            try WriterWorkspaceEntryPrompt.guidance(instructions: tools.entryInstructions)
        case .editing(let id):
            try WriterEditingPrompt.guidance(instructions: tools.editingInstructions, workspaceID: id)
        }
    }

    var workspaceID: String? {
        if case .editing(let id) = self { return id }
        return nil
    }
}

/// The authoritative task outlives every layer's rolling history. Preserve corrections verbatim and in order.
struct WriterAssignment {
    let policy: ChatMessage
    let original: String
    private(set) var revisions: [String]
    private(set) var currentGoal: String

    init(goal: String, revisions: [String]) throws {
        guard !goal.isEmpty, goal.utf8.count <= WriterBudget.goal else { throw WriterFailure.capacity }
        let identity = try AgentConfigurations.identityInstructions(named: "Writer")
        let language = try AgentPrompts.text(
            "Writer/Prompts", "outputLanguage", ["default": AgentPrompts.defaultOutputLanguage])
        policy = .init(role: .system, content: identity + "\n\n" + language)
        original = goal
        self.revisions = revisions
        currentGoal = try Self.render(goal, revisions)
    }

    mutating func append(_ revision: String) throws {
        revisions.append(revision)
        currentGoal = try Self.render(original, revisions)
    }

    var contentGoal: String { ([original] + revisions).joined(separator: "\n") }

    private static func render(_ original: String, _ revisions: [String]) throws -> String {
        struct TaskData: Encodable {
            let originalRequest: String
            let revisions: [String]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(TaskData(originalRequest: original, revisions: revisions))
        guard data.count <= WriterBudget.context else { throw WriterFailure.capacity }
        return try AgentPrompts.text("Writer/Prompts", "currentGoal") + "\n" + String(decoding: data, as: UTF8.self)
    }
}

/// One State sample taken before a control request. Writer keeps no copy between requests.
struct WriterStateObservation: Sendable {
    let layer: WriterLayer
    /// History domain of the layer; editing domains are scoped per backend so tool schemas never cross.
    let domain: String
    /// Live State section of the trailing System message.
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
