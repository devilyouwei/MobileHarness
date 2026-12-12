import Foundation
import FunctionContracts

@Node(path: "Vim.Files", doc: "Vim.Files")
public final class VimFiles: CapabilityModule {
    private let service: VimService
    init(service: VimService) { self.service = service }

    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(name: "tree", type: Optional<VimTreeFacts>.stateSchema)
    public func tree() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(await service.treeFacts(editorID: try VimStatePublication.caller()))
    }

    @Action(
        name: "listFiles", parameters: [.init("path", required: false), .init("after", required: false)],
        timeout: .seconds(30))
    public func listFiles(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "showTree",
        parameters: [
            .init("path", required: false), .init("depth", type: .integer, required: false),
            .init("after", required: false),
        ], timeout: .seconds(30))
    public func showTree(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "setDirectoryExpanded",
        parameters: [.init("path"), .init("expanded", type: .boolean), .init("treeRevision", type: .integer)],
        timeout: .seconds(30))
    public func setDirectoryExpanded(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "createFile", parameters: [.init("path"), .init("treeRevision", type: .integer)], timeout: .seconds(60))
    public func createFile(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "createDirectory", parameters: [.init("path"), .init("treeRevision", type: .integer)],
        timeout: .seconds(60))
    public func createDirectory(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "moveFile", parameters: [.init("path"), .init("destination"), .init("treeRevision", type: .integer)],
        timeout: .seconds(60))
    public func moveFile(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "moveDirectory",
        parameters: [.init("path"), .init("destination"), .init("treeRevision", type: .integer)],
        timeout: .seconds(60))
    public func moveDirectory(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "deleteFile", parameters: [.init("path"), .init("treeRevision", type: .integer)], timeout: .seconds(60))
    public func deleteFile(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "deleteTree", parameters: [.init("path"), .init("treeRevision", type: .integer)], timeout: .seconds(60))
    public func deleteTree(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "findText",
        parameters: [
            .init("query"), .init("type", required: false, values: ["content", "filename"]),
            .init("path", required: false), .init("caseSensitive", type: .boolean, required: false),
            .init("after", required: false),
        ], timeout: .seconds(30))
    public func findText(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "viewLines",
        parameters: [
            .init("path", required: false), .init("line", type: .integer, required: false),
            .init("count", type: .integer, required: false),
        ], timeout: .seconds(30))
    public func viewLines(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "replaceText", parameters: [.init("path"), .init("reference"), .init("oldText"), .init("newText")],
        timeout: .seconds(60))
    public func replaceText(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "openMatch", parameters: [.init("matchID")], timeout: .seconds(30))
    public func openMatch(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }
}
