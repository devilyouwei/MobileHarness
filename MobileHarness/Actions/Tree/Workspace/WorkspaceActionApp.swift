import Foundation
import FunctionContracts
import StorageCore

/// One admitted operation across the editing and rendering services. No nested Node dispatch.
@Node(path: "Workspace", doc: "Workspace")
public final class WorkspaceActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .all
    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    private let editor: ArtifactService
    private let vim: VimService?
    private let renderer: any WorkspaceRendering

    init(editor: ArtifactService, vim: VimService? = nil, renderer: any WorkspaceRendering) {
        self.editor = editor
        self.vim = vim
        self.renderer = renderer
    }

    static func bind(editor: ArtifactService, vim: VimService?, renderer: any WorkspaceRendering) -> ActionAppBinding {
        .init(Self.self, [Self(editor: editor, vim: vim, renderer: renderer)])
    }

    @Action(name: "open", timeout: .seconds(60))
    public func open(
        @Inject(.agent.workspace) _ assignment: any WorkspaceAssignment, invocation: any FunctionInput,
        workspaceID: String
    ) async throws -> String {
        try await select(assignment, invocation, .open(try Self.id(workspaceID).rawValue))
    }

    @Action(name: "create", timeout: .seconds(60))
    public func create(
        @Inject(.agent.workspace) _ assignment: any WorkspaceAssignment, invocation: any FunctionInput,
        title: String, entry: String?
    ) async throws -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = entry?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "index.html"
        guard !title.isEmpty else {
            throw ActionExecutionFailure(code: .init(rawValue: "emptyTitle"), message: "A workspace title is required.")
        }
        guard ArtifactFilePath.isFile(entry) else {
            throw ActionExecutionFailure(
                code: .init(rawValue: "invalidEntry"), message: "Expected a workspace-relative path such as index.html."
            )
        }
        return try await select(assignment, invocation, .create(title: title, entry: entry))
    }

    @Action(name: "close", timeout: .seconds(60))
    public func close(
        @Inject(.agent.workspace) _ assignment: any WorkspaceAssignment, invocation: any FunctionInput,
        workspaceID: String
    ) async throws -> String {
        let editorID = try Self.owner(invocation)
        let id = try Self.id(workspaceID)
        let grant = try await assignment.authorize(.close(workspaceID))
        guard grant.workspaceID == workspaceID else { throw ActionExecutionError.invalidInvocation }
        let view = await editor.selection(editorID: editorID)
        if view.open.contains(workspaceID) {
            let request =
                grant.backend == .editor
                ? Nodes.Editor.closeWorkspace(workspaceID: workspaceID).call
                : Nodes.Vim.closeWorkspace(workspaceID: workspaceID).call
            _ = try await perform(request, grant, invocation)
            if view.selected == workspaceID { try await assignment.attribute(nil) }
        } else if !(await renderer.workspaceFacts()).contains(where: { $0.workspaceID == workspaceID }) {
            throw ActionExecutionFailure(
                code: .init(rawValue: "notOpen"), message: "Workspace " + workspaceID + " is not open.")
        }
        try await renderer.close(id)
        return try Self.encode(["workspaceID": workspaceID, "status": "closed"])
    }

    @Action(name: "render", timeout: .seconds(60))
    public func render(
        @Inject(.agent.workspace) _ assignment: any WorkspaceAssignment, invocation: any FunctionInput
    ) async throws -> String {
        let editorID = try Self.owner(invocation)
        let grant = try await assignment.authorize(.render)
        guard await editor.selection(editorID: editorID).selected == grant.workspaceID else {
            throw ActionExecutionError.invalidInvocation
        }
        return try await renderer.render(try Self.id(grant.workspaceID))
    }

    private func select(
        _ assignment: any WorkspaceAssignment, _ input: any FunctionInput, _ intent: WorkspaceIntent
    ) async throws -> String {
        let editorID = try Self.owner(input)
        let grant = try await assignment.authorize(intent)
        let id = try Self.id(grant.workspaceID)
        let view = await editor.selection(editorID: editorID)
        let selected = view.selected == grant.workspaceID
        let request: FunctionRequest
        let status: String
        switch intent {
        case .open(let target) where target == grant.workspaceID:
            status = selected ? "selected" : "opened"
            request =
                grant.backend == .editor
                ? Nodes.Editor.resumeWorkspace(workspaceID: target, createWorkspace: "false", subtitle: grant.subtitle)
                    .call
                : Nodes.Vim.resumeWorkspace(workspaceID: target, createWorkspace: "false", subtitle: grant.subtitle)
                    .call
        case .create(let title, let entry):
            status = "created"
            request =
                grant.backend == .editor
                ? Nodes.Editor.createWorkspace(
                    workspaceID: grant.workspaceID, createWorkspace: "true",
                    title: title, entry: entry, subtitle: grant.subtitle
                ).call
                : Nodes.Vim.createWorkspace(
                    workspaceID: grant.workspaceID, createWorkspace: "true",
                    title: title, entry: entry, subtitle: grant.subtitle
                ).call
        default: throw ActionExecutionError.invalidInvocation
        }
        let source = try await perform(request, grant, input)
        try await assignment.attribute(grant.workspaceID)
        var fields = (try? JSONDecoder().decode([String: String].self, from: Data(source.utf8))) ?? [:]
        fields.removeValue(forKey: "windowID")
        fields["workspaceID"] = grant.workspaceID
        fields["status"] = status
        fields["openWorkspaces"] = view.open.union([grant.workspaceID])
            .sorted { $0.compare($1, options: .numeric) == .orderedAscending }.joined(separator: ",")
        if selected || view.open.contains(grant.workspaceID) { fields["alreadyOpen"] = "true" }
        // The editor remains selected even when its companion render window cannot be raised.
        do {
            try Task.checkCancellation()
            let response = try await renderer.open(id)
            let window = try JSONDecoder().decode([String: String].self, from: Data(response.utf8))
            fields["renderWindowID"] = window["windowID"]
            fields["renderWindowStatus"] = window["status"]
        } catch {
            try Task.checkCancellation()
            fields["renderWindowStatus"] = "unavailable"
            fields["renderWindowError"] = String(String(describing: error).prefix(256))
        }
        return try Self.encode(fields)
    }

    private func perform(_ request: FunctionRequest, _ grant: WorkspaceGrant, _ input: any FunctionInput)
        async throws -> String
    {
        try Task.checkCancellation()
        let operation = FunctionInvocation(
            call: request, context: input.context, executionID: input.executionID,
            executionOwner: input.executionOwner)
        switch grant.backend {
        case .editor: return try await editor.perform(invocation: operation)
        case .vim:
            guard let vim else { throw ActionExecutionError.invalidInvocation }
            return try await vim.handle(operation)
        }
    }

    private static func id(_ raw: String) throws -> WorkspaceID {
        guard let id = WorkspaceID(rawValue: raw) else {
            throw ActionExecutionFailure(code: .init(rawValue: "workspaceID"), message: "Expected workspace_N.")
        }
        return id
    }

    private static func owner(_ input: any FunctionInput) throws -> String {
        guard input.context.workspaceAccess == .delegatedEdit, let editorID = input.context.workspaceEditorID else {
            throw ActionExecutionError.invalidInvocation
        }
        return editorID
    }

    private static func encode(_ fields: [String: String]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(fields), as: UTF8.self)
    }
}
