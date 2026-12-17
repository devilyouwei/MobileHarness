import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit

/// The native tools of one Writer layer, projected solely from the installed Capability Tree.
struct WriterToolProjection {
    let registry: CapabilityRegistry
    let instructions: String

    /// `aliases` maps canonical Action paths to model-visible names. Paths absent from the installed tree, such as
    /// an App without a bound host service, are omitted.
    init(
        directory: ActionCapabilityDirectory, selections: [[String]], aliases: [String: String],
        instructions: String = ""
    ) throws {
        var contexts: [String: ActionToolContext] = [:]
        var guides: [String] = []
        for selection in selections {
            // An App without a bound host service has no installed node; its tools are simply absent.
            guard
                let view = try? directory.project(ActionCapabilitySelection(selection), language: AgentPrompts.language)
            else { continue }
            if let root = selection.first { guides += view.instructions(under: root) }
            contexts.merge(view.toolContexts()) { current, _ in current }
        }
        let tools = aliases.keys.sorted().compactMap { path in
            contexts[path].map { ToolRegistration(alias: aliases[path] ?? path, context: $0) }
        }
        registry = try CapabilityRegistry(tools: tools)
        let installed = aliases.filter { contexts[$0.key] != nil }
        self.instructions = ([instructions] + guides.map { ActionWorkflowGuide.render($0, names: installed) })
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    func definitions() throws -> [ChatToolDefinition] {
        try registry.tools.map { tool in
            guard let definition = tool.definition else { throw WriterFailure.invalidOutput }
            return try ChatToolDefinition(declaration: JSONEncoder().encode(definition))
        }
    }

    static func workspaceEntry(_ directory: ActionCapabilityDirectory) throws -> Self {
        try .init(
            directory: directory, selections: [["Editor"], ["Workspace"]],
            aliases: [
                "send": "send", WriterWorkspaceActions.search: "workspace.search",
                WriterWorkspaceActions.page: "workspace.page", WriterWorkspaceActions.delete: "workspace.delete",
                WriterWorkspaceActions.open: "workspace.open", WriterWorkspaceActions.create: "workspace.create",
                WriterWorkspaceActions.close: "workspace.close",
            ])
    }

    static func ready(_ directory: ActionCapabilityDirectory) throws -> Self {
        try .init(
            directory: directory, selections: [["Workspace"], ["AgentTask"]],
            aliases: [
                "send": "send", "AgentTask.update": "update", WriterWorkspaceActions.close: "workspace.close",
            ])
    }

    /// Editing stays bound to the workspace that owns the declared task.
    static func editing(_ directory: ActionCapabilityDirectory, backend: WriterEditingBackend) throws -> Self {
        let view = try directory.project(
            ActionCapabilitySelection([backend.root, backend.files]), language: AgentPrompts.language)
        var aliases = WriterWorkspaceActions.webTools
        for context in view.toolContexts(under: backend.root).values {
            let path = context.path
            guard
                path.module == "Files" || (path.module.isEmpty && backend.editingRootFunctions.contains(path.function))
            else { continue }
            aliases[path.description] =
                WriterEditingBackend.editingAliases.first { $0.value == path.function }?.key ?? path.function
        }
        aliases["send"] = "send"
        aliases["AgentTask.finish"] = "finish"
        aliases["AgentTask.cancel"] = "cancel"
        aliases[WriterWorkspaceActions.render] = "render"
        if backend == .vim { aliases[Vim.Members.prepareInsert.path.description] = "generateInsert" }
        return try .init(
            directory: directory, selections: [[backend.root, backend.files], ["Web"], ["Workspace"], ["AgentTask"]],
            aliases: aliases,
            instructions: try AgentPrompts.text("Writer/Prompts", "editingGuide." + backend.rawValue))
    }
}
