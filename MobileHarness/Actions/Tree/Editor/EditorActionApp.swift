import Foundation
import FunctionContracts

/// The editor identity whose catalog view, open workspaces and selection Editor State readers project. Hosts set it around a read.
public enum EditorStatePublication {
    @TaskLocal public static var editorID: String?

    public static func reading<Value: Sendable>(editorID: String, _ read: () async throws -> Value) async rethrows
        -> Value
    {
        try await $editorID.withValue(editorID) { try await read() }
    }

    static func caller() throws -> String {
        guard let editorID else {
            throw ArtifactWorkspaceError.invalidPath
        }
        return editorID
    }
}

@Node(path: "Editor", doc: "Editor")
public final class EditorActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .all

    static func bind(
        artifacts: (any ArtifactCapability)?
    ) -> ActionAppBinding {
        .init(
            EditorActionApp.self,
            [
                EditorActionApp(workspace: artifacts)
            ])
    }

    private let workspaceSource: (any ArtifactCapability)?
    private let filesSource: ArtifactFiles?
    init(
        workspace: (any ArtifactCapability)? = nil
    ) {
        self.workspaceSource = workspace
        self.filesSource = workspace.map { ArtifactFiles(workspace: $0) }
    }

    public static var childDefinitions: [ActionNodeDefinition] { [ArtifactFiles.nodeDefinition] }

    public var definitions: [ActionFunction] {
        (workspaceSource == nil ? [] : nodeFunctions) + (filesSource?.definitions ?? [])
    }

    public var appStates: [BoundAppState] { nodeStates + (filesSource?.appStates ?? []) }

    private var service: ArtifactService {
        get throws {
            guard let service = workspaceSource as? ArtifactService else {
                throw ActionExecutionError.invalidInvocation
            }
            return service
        }
    }

    // MARK: States

    @State(name: "workspaceCatalog", type: WorkspaceCatalogFacts.stateSchema)
    public func workspaceCatalog() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(
            await service.catalogFacts(owner: try EditorStatePublication.caller()))
    }

    @State(name: "workspaceContext", type: WorkspaceContextFacts.stateSchema)
    public func workspaceContext() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(await service.contextFacts())
    }

    @State(name: "openWorkspaces", type: OpenWorkspacesFacts.stateSchema)
    public func openWorkspaces() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(
            await service.openFacts(editorID: try EditorStatePublication.caller()))
    }

    @State(name: "selectedWorkspace", type: Optional<SelectedWorkspaceFacts>.stateSchema)
    public func selectedWorkspace() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(
            await service.selectedFacts(editorID: try EditorStatePublication.caller()))
    }

    // MARK: Workspace lifecycle

    @Action(
        name: "searchWorkspaceCatalog",
        parameters: [
            .init("query", required: false), .init("page", type: .integer, required: false),
            .init(
                "order", required: false,
                values: [
                    "createdAtDesc", "createdAtAsc", "updatedAtDesc", "updatedAtAsc", "openedAtDesc", "openedAtAsc",
                ]),
            .init("type", required: false, values: ["html", "markdown", "text", "source", "other"]),
            .init("from", required: false), .init("to", required: false),
        ], timeout: .seconds(30))
    public func searchWorkspaceCatalog(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "pageWorkspaceCatalog", parameters: [.init("number", type: .integer)], timeout: .seconds(30))
    public func pageWorkspaceCatalog(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "openWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func openWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "deleteWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func deleteWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "compareWithSavepoint",
        parameters: [.init("savepoint"), .init("path", required: false), .init("offset", required: false)],
        timeout: .seconds(60))
    public func compareWithSavepoint(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "createSavepoint", parameters: [], timeout: .seconds(60))
    public func createSavepoint(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "restoreSavepoint", parameters: [.init("savepoint")], timeout: .seconds(60))
    public func restoreSavepoint(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "renameWorkspace", parameters: [.init("title")], timeout: .seconds(60))
    public func renameWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "createWorkspace",
        parameters: [
            .init("workspaceID", required: false), .init("createWorkspace", required: false),
            .init("title", required: false),
            .init("entry", required: false), .init("subtitle", required: false),
        ], timeout: .seconds(60))
    public func createWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "resumeWorkspace",
        parameters: [
            .init("workspaceID"), .init("createWorkspace", required: false), .init("title", required: false),
            .init("entry", required: false), .init("subtitle", required: false),
        ], timeout: .seconds(60))
    public func resumeWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "describeWorkspace", parameters: [.init("subtitle", required: false)], timeout: .seconds(60))
    public func describeWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "publishWorkspace", parameters: [.init("summary"), .init("description", required: false)],
        timeout: .seconds(60))
    public func publishWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "saveWorkspace", parameters: [.init("description", required: false)], timeout: .seconds(60))
    public func saveWorkspace(invocation: any FunctionInput) async throws {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        _ = try await source.perform(invocation: invocation)
    }

    @Action(name: "deselectWorkspace", parameters: [], timeout: .seconds(60))
    public func deselectWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "closeWorkspace", parameters: [.init("workspaceID", required: false)], timeout: .seconds(60))
    public func closeWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }
}
