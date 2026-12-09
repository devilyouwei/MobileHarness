import FunctionContracts
import ModelKit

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
