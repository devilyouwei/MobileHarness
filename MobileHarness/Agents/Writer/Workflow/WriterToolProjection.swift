import AgentCore
import Foundation
import FunctionContracts
import ModelKit

/// The native tools of one Writer layer, projected from installed Actions and Writer-local declarations.
struct WriterToolProjection {
    let registry: CapabilityRegistry
    let instructions: String

    /// `aliases` maps canonical Action paths to model-visible names. Paths absent from the installed tree, such as
    /// an App without a bound host service, are omitted.
    init(
        directory: ActionCapabilityDirectory, selections: [[String]], aliases: [String: String],
        local: [ActionDeclaration], instructions: String = ""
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
        var tools = aliases.keys.sorted().compactMap { path in
            contexts[path].map { ToolRegistration(alias: aliases[path] ?? path, context: $0) }
        }
        tools += try AgentConfigurations.registry(
            local.map { .init(path: $0.path.description, alias: WriterLocalTools.alias($0)) }, root: .tool,
            owner: .writer
        ).tools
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

    /// The workspace-entry layer: directory search and deletion plus Writer's transitions, ask and finish.
    static func workspaceEntry(_ directory: ActionCapabilityDirectory) throws -> Self {
        try .init(
            directory: directory, selections: [["Editor"]],
            aliases: [
                WriterWorkspaceActions.search: "workspace.search", WriterWorkspaceActions.page: "workspace.page",
                WriterWorkspaceActions.delete: "workspace.delete",
            ],
            local: [
                WriterLocalTools.open, WriterLocalTools.create, WriterLocalTools.close, WriterLocalTools.ask,
                WriterLocalTools.finish,
            ])
    }

    /// The editing layer: the backend's editing Actions and Files child, the render window's page Actions and
    /// Writer's transitions, render, ask and finish.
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
        var local = [
            WriterLocalTools.open, WriterLocalTools.create, WriterLocalTools.close, WriterLocalTools.render,
            WriterLocalTools.ask, WriterLocalTools.finish,
        ]
        if backend == .vim { local.append(WriterLocalTools.generateInsert) }
        return try .init(
            directory: directory, selections: [[backend.root, backend.files], ["Web"]], aliases: aliases, local: local,
            instructions: try AgentPrompts.text("Writer/Prompts", "editingGuide." + backend.rawValue))
    }
}
