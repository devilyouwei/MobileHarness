import Foundation
import FunctionContracts

@Node(path: "Editor", doc: "Editor")
public final class EditorActionApp: CapabilityModule, CompiledActionApp {
    static func modules(using host: ActionAppHost) -> [any CapabilityModule] {
        [
            EditorActionApp(workspace: host.artifacts)
        ]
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

    @Action(
        name: "searchWorkspaces", parameters: [.init("query"), .init("before", required: false)], timeout: .seconds(60))
    public func searchWorkspaces(invocation: any FunctionInput) async throws -> String {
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

    @Action(name: "renderWorkspace", parameters: [], timeout: .seconds(60))
    public func renderWorkspace(invocation: any FunctionInput) async throws -> String {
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

    @Action(name: "previewWorkspace", parameters: [], timeout: .seconds(60))
    public func previewWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "publishWorkspace", parameters: [.init("summary")], timeout: .seconds(60))
    public func publishWorkspace(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "saveWorkspace", parameters: [], timeout: .seconds(60))
    public func saveWorkspace(invocation: any FunctionInput) async throws {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        _ = try await source.perform(invocation: invocation)
    }

    @Action(name: "closeWorkspace", parameters: [], timeout: .seconds(60))
    public func closeWorkspace(invocation: any FunctionInput) async throws {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        _ = try await source.perform(invocation: invocation)
    }
}
