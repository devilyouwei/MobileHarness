import Foundation

/// The shared caller-scoped workspace session, exposed to a second editing App.
///
/// The workspace owner keeps one draft, write lease, render evidence and publication path per editor identity.
/// A client App keeps its own buffers and commits whole text-file sets against the draft generation it read.
public protocol WorkspaceDraftAccess: ArtifactStreaming {
    /// Run a workspace lifecycle Action, such as create, open, save, render or publish, for its caller.
    func perform(invocation: any FunctionInput) async throws -> String
    /// The workspaces open for the caller, selected or not.
    func openWorkspaceIDs(editorID: String) async -> Set<String>
    /// The caller's selected draft, or nil when no workspace is selected.
    func draft(editorID: String) async throws -> WorkspaceDraftSnapshot?
    /// Replace the caller's text files when the draft is still at `generation`. Returns the new generation.
    func commitDraft(editorID: String, expecting generation: Int, files: [String: String], entry: String)
        async throws -> Int
    /// Save the caller's whole draft as the current workspace source.
    func saveDraft(editorID: String) async throws
    /// Create and remove workspace directories. Removal deletes the directory and everything below it.
    func changeDirectories(editorID: String, create: [String], remove: [String]) async throws
}

public struct WorkspaceDraftSnapshot: Sendable, Equatable {
    public let workspaceID: String
    public let title: String
    public let entry: String
    public let files: [String: String]
    /// Binary entries by path with their byte counts. Their content is not exposed to editors.
    public let binaryFiles: [String: Int]
    /// Every directory below the workspace root, including empty ones.
    public let directories: [String]
    public let generation: Int
    public let readOnly: Bool

    public init(
        workspaceID: String, title: String, entry: String, files: [String: String], binaryFiles: [String: Int],
        directories: [String], generation: Int, readOnly: Bool
    ) {
        self.workspaceID = workspaceID
        self.title = title
        self.entry = entry
        self.files = files
        self.binaryFiles = binaryFiles
        self.directories = directories
        self.generation = generation
        self.readOnly = readOnly
    }
}

/// Raised when a draft commit was based on an older generation.
public struct WorkspaceDraftConflict: Error, Sendable, CustomStringConvertible {
    public let current: Int
    public init(current: Int) { self.current = current }
    public var description: String { "conflict: the workspace draft changed; read it again." }
}
