import Foundation
import FunctionContracts

@Node(path: "Artifacts.Files", doc: "Artifacts.Files")
public final class ArtifactFiles: CapabilityModule {
    private let workspaceSource: any ArtifactCapability
    init(workspace: any ArtifactCapability) { self.workspaceSource = workspace }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @Action(name: "list", parameters: [.init("path", required: false)], timeout: .seconds(60))
    public func list(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "read",
        parameters: [
            .init("path"), .init("offset", required: false), .init("limit", required: false),
            .init("line", required: false),
        ], timeout: .seconds(60))
    public func read(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "search", parameters: [.init("query"), .init("path", required: false), .init("offset", required: false)],
        timeout: .seconds(60))
    public func search(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "edit",
        parameters: [
            .init("path"), .init("instruction"), .init("reference", required: false),
            .init("start", required: false), .init("end", required: false),
            .init("contextReferences", required: false), .init("title", required: false),
        ], timeout: .seconds(60))
    public func edit(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "replace", parameters: [.init("path"), .init("reference"), .init("oldText"), .init("newText")],
        timeout: .seconds(60))
    public func replace(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "remove", parameters: [.init("path"), .init("reference")], timeout: .seconds(60))
    public func remove(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "move", parameters: [.init("path"), .init("destination")], timeout: .seconds(60))
    public func move(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "removeTree", parameters: [.init("path")], timeout: .seconds(60))
    public func removeTree(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

}
