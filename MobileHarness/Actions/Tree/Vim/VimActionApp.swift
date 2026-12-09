import Foundation
import FunctionContracts

/// The caller whose Vim session State readers project. Hosts set it around a State read.
public enum VimStatePublication {
    @TaskLocal public static var editorID: String?

    public static func reading<Value: Sendable>(editorID: String, _ read: () async throws -> Value) async rethrows
        -> Value
    {
        try await $editorID.withValue(editorID) { try await read() }
    }

    static func caller() throws -> String {
        guard let editorID else {
            throw VimError.invalidArgument("Vim State is caller-scoped; read it with a publication context")
        }
        return editorID
    }
}

@Node(path: "Vim", doc: "Vim")
public final class VimActionApp: CapabilityModule, CompiledActionApp {
    static func modules(using host: ActionAppHost) -> [any CapabilityModule] {
        host.vim.map { [VimActionApp(service: $0)] } ?? []
    }

    private let service: VimService
    private let filesNode: VimFiles

    init(service: VimService) {
        self.service = service
        filesNode = VimFiles(service: service)
    }

    public static var childDefinitions: [ActionNodeDefinition] { [VimFiles.nodeDefinition] }
    public var definitions: [ActionFunction] { nodeFunctions + filesNode.definitions }
    public var appStates: [BoundAppState] { nodeStates + filesNode.appStates }

    // MARK: States

    @State(name: "workspace", type: Optional<VimWorkspaceFacts>.stateSchema)
    public func workspace() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(await service.workspaceFacts(editorID: try VimStatePublication.caller()))
    }

    @State(name: "context", type: Optional<VimContext>.stateSchema)
    public func context() async throws -> MultimodalContextSnapshot {
        try ActionStateProjection.snapshot(await service.context(editorID: try VimStatePublication.caller()))
    }

    // MARK: Editing

    @Action(name: "inspect", parameters: [], timeout: .seconds(30))
    public func inspect(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "keys", parameters: [.init("reference"), .init("keys")], timeout: .seconds(30))
    public func keys(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "ex", parameters: [.init("reference"), .init("command")], timeout: .seconds(30))
    public func ex(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "insert", parameters: [.init("reference"), .init("entry"), .init("text")], timeout: .seconds(60))
    public func insert(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "beginInsert", parameters: [.init("reference"), .init("entry")], timeout: .seconds(30))
    public func beginInsert(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "insertText",
        parameters: [.init("editingID"), .init("chunkSequence", type: .integer), .init("text")], timeout: .seconds(60))
    public func insertText(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "finishInsert", parameters: [.init("editingID")], timeout: .seconds(60))
    public func finishInsert(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "cancelInsert", parameters: [.init("editingID")], timeout: .seconds(30))
    public func cancelInsert(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    // MARK: Buffers, windows and tabs

    @Action(name: "listBuffers", parameters: [.init("after", required: false)], timeout: .seconds(30))
    public func listBuffers(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "openBuffer", parameters: [.init("path"), .init("reference")], timeout: .seconds(30))
    public func openBuffer(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "closeBuffer",
        parameters: [.init("bufferID"), .init("reference"), .init("discard", type: .boolean, required: false)],
        timeout: .seconds(30))
    public func closeBuffer(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "writeBuffer", parameters: [.init("reference")], timeout: .seconds(60))
    public func writeBuffer(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "listLayout", parameters: [], timeout: .seconds(30))
    public func listLayout(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "splitWindow",
        parameters: [
            .init("reference"), .init("orientation", values: ["horizontal", "vertical"]),
            .init("path", required: false),
        ], timeout: .seconds(30))
    public func splitWindow(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "focusWindow", parameters: [.init("windowID"), .init("reference")], timeout: .seconds(30))
    public func focusWindow(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "closeWindow", parameters: [.init("reference")], timeout: .seconds(30))
    public func closeWindow(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "openTab", parameters: [.init("reference"), .init("path", required: false)], timeout: .seconds(30))
    public func openTab(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "focusTab", parameters: [.init("tabID"), .init("reference")], timeout: .seconds(30))
    public func focusTab(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "closeTab", parameters: [.init("reference")], timeout: .seconds(30))
    public func closeTab(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    // MARK: Workspace lifecycle

    @Action(
        name: "searchWorkspaces", parameters: [.init("query"), .init("before", required: false)], timeout: .seconds(60))
    public func searchWorkspaces(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "createWorkspace",
        parameters: [
            .init("workspaceID", required: false), .init("createWorkspace", required: false),
            .init("title", required: false), .init("entry", required: false), .init("subtitle", required: false),
        ], timeout: .seconds(60))
    public func createWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "openWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func openWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "resumeWorkspace",
        parameters: [
            .init("workspaceID"), .init("createWorkspace", required: false), .init("title", required: false),
            .init("entry", required: false), .init("subtitle", required: false),
        ], timeout: .seconds(60))
    public func resumeWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "renameWorkspace", parameters: [.init("title")], timeout: .seconds(60))
    public func renameWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "describeWorkspace", parameters: [.init("subtitle", required: false)], timeout: .seconds(60))
    public func describeWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "saveWorkspace", parameters: [], timeout: .seconds(60))
    public func saveWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "closeWorkspace", parameters: [], timeout: .seconds(60))
    public func closeWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "deleteWorkspace", parameters: [.init("workspaceID")], timeout: .seconds(60))
    public func deleteWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "createSavepoint", parameters: [], timeout: .seconds(60))
    public func createSavepoint(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(
        name: "compareWithSavepoint",
        parameters: [
            .init("savepoint"), .init("path", required: false), .init("offset", type: .integer, required: false),
        ],
        timeout: .seconds(60))
    public func compareWithSavepoint(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "restoreSavepoint", parameters: [.init("savepoint")], timeout: .seconds(60))
    public func restoreSavepoint(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "previewWorkspace", parameters: [], timeout: .seconds(60))
    public func previewWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "renderWorkspace", parameters: [], timeout: .seconds(60))
    public func renderWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }

    @Action(name: "publishWorkspace", parameters: [.init("summary")], timeout: .seconds(60))
    public func publishWorkspace(invocation: any FunctionInput) async throws -> String {
        try await service.handle(invocation)
    }
}
