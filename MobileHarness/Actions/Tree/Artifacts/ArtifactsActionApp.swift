import Foundation
import FunctionContracts

@Node(path: "Artifacts", doc: "Artifacts")
public final class ArtifactsActionApp: CapabilityModule, CompiledActionApp {
    static func modules(using host: ActionAppHost) -> [any CapabilityModule] {
        [
            ArtifactsActionApp(workspace: host.artifacts)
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

    @Action(name: "open", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func open(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "delete", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func delete(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "diff",
        parameters: [.init("savepoint"), .init("path", required: false), .init("offset", required: false)],
        timeout: .seconds(60))
    public func diff(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "savepoint", parameters: [], timeout: .seconds(60))
    public func savepoint(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "restore", parameters: [.init("savepoint")], timeout: .seconds(60))
    public func restore(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "rename", parameters: [.init("title")], timeout: .seconds(60))
    public func rename(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "render", parameters: [], timeout: .seconds(60))
    public func render(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "start",
        parameters: [
            .init("workspaceID"), .init("createWorkspace", required: false), .init("title", required: false),
            .init("entry", required: false), .init("subtitle", required: false),
        ], timeout: .seconds(60))
    public func start(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(
        name: "resume",
        parameters: [
            .init("workspaceID"), .init("createWorkspace", required: false), .init("title", required: false),
            .init("entry", required: false), .init("subtitle", required: false),
        ], timeout: .seconds(60))
    public func resume(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "describe", parameters: [.init("subtitle", required: false)], timeout: .seconds(60))
    public func describe(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "preview", parameters: [], timeout: .seconds(60))
    public func preview(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

    @Action(name: "publish", parameters: [.init("summary")], timeout: .seconds(60))
    public func publish(invocation: any FunctionInput) async throws -> String {
        guard let source = workspaceSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.perform(invocation: invocation)
    }

}
