import Foundation
import FunctionContracts

@Node(path: "Editor.Files", doc: "Editor.Files")
public final class ArtifactFiles: CapabilityModule {
    private let workspaceSource: any ArtifactCapability
    init(workspace: any ArtifactCapability) { self.workspaceSource = workspace }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @Action(name: "listFiles", parameters: [.init("path", required: false)], timeout: .seconds(60))
    public func listFiles(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "viewLines",
        parameters: [
            .init("path", required: false), .init("offset", type: .integer, required: false),
            .init("limit", type: .integer, required: false),
            .init("line", type: .integer, required: false),
        ], timeout: .seconds(60))
    public func viewLines(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "findText",
        parameters: [
            .init("query"), .init("type", required: false, values: ["content", "filename"]),
            .init("path", required: false), .init("offset", type: .integer, required: false),
            .init("caseSensitive", required: false),
        ],
        timeout: .seconds(60))
    public func findText(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "prepareEdit",
        parameters: [
            .init("path"), .init("instruction"), .init("reference", required: false),
            .init("start", required: false), .init("end", required: false),
            .init("contextReferences", required: false), .init("title", required: false),
        ], timeout: .seconds(60))
    public func prepareEdit(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(
        name: "replaceText", parameters: [.init("path"), .init("reference"), .init("oldText"), .init("newText")],
        timeout: .seconds(60))
    public func replaceText(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "deleteFile", parameters: [.init("path"), .init("reference")], timeout: .seconds(60))
    public func deleteFile(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "moveFile", parameters: [.init("path"), .init("destination")], timeout: .seconds(60))
    public func moveFile(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "deleteTree", parameters: [.init("path")], timeout: .seconds(60))
    public func deleteTree(invocation: any FunctionInput) async throws -> String {
        try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "openFile", parameters: [.init("path")], timeout: .seconds(60))
    public func openFile(invocation: any FunctionInput) async throws {
        _ = try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "closeFile", parameters: [.init("path")], timeout: .seconds(60))
    public func closeFile(invocation: any FunctionInput) async throws {
        _ = try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "createFile", parameters: [.init("path"), .init("content", required: false)], timeout: .seconds(60))
    public func createFile(invocation: any FunctionInput) async throws {
        _ = try await workspaceSource.perform(invocation: invocation)
    }

    @Action(name: "applyEdits", parameters: [.init("edits")], timeout: .seconds(60))
    public func applyEdits(invocation: any FunctionInput) async throws {
        _ = try await workspaceSource.perform(invocation: invocation)
    }
}
