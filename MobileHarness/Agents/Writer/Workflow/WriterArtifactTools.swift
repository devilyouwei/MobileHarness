import AgentCore
import Foundation
import FunctionContracts
import ModelKit

enum WriterControlDomain: String {
    case library
    case editing = "workspace"

    static let functions = [
        "list": "listFiles",
        "read": "viewLines",
        "search": "findText",
        "edit": "prepareEdit",
        "replace": "replaceText",
        "remove": "deleteFile",
        "move": "moveFile",
        "removeTree": "deleteTree",
        "open": "openWorkspace",
        "delete": "deleteWorkspace",
        "diff": "compareWithSavepoint",
        "savepoint": "createSavepoint",
        "restore": "restoreSavepoint",
        "rename": "renameWorkspace",
        "render": "renderWorkspace",
        "start": "createWorkspace",
        "resume": "resumeWorkspace",
        "describe": "describeWorkspace",
        "preview": "previewWorkspace",
        "publish": "publishWorkspace",
    ]

    /// Library selection and editing share one caller identity and differ only in visible tools.
    func projection(tree: ActionCapabilityNode) throws -> (registry: CapabilityRegistry, instructions: String) {
        let access = try AgentConfigurations.appAccess(named: "Writer")
        let libraryAliases = [
            "Editor.searchWorkspaces": "workspace.search",
            "Editor.openWorkspace": "workspace.open",
            "Editor.deleteWorkspace": "workspace.delete",
        ]
        let edits: Set<String> = [
            "compareWithSavepoint", "createSavepoint", "restoreSavepoint", "renameWorkspace", "renderWorkspace",
            "saveWorkspace",
        ]
        var mount = try ActionCapabilityMount(root: tree, startup: access.startup)
        if self == .editing { try mount.load("Editor.Files") }
        let view = mount.view(language: AgentPrompts.language)
        let contexts = view.toolContexts(under: "Editor").values.filter { context in
            let path = context.path
            return libraryAliases[path.description] != nil
                || (self == .editing
                    && (path.module == "Files" || (path.module.isEmpty && edits.contains(path.function))))
        }
        var tools = contexts.sorted { $0.path.description < $1.path.description }.map { context in
            let function = context.path.function
            let alias =
                libraryAliases[context.path.description] ?? Self.functions.first { $0.value == function }?.key
                ?? function
            return ToolRegistration(alias: alias, context: context)
        }
        let local = WriterLocalTools.declarations.map { declaration in
            let name = declaration.path.function
            return AgentConfigurations.Binding(
                path: declaration.path.description,
                alias: ["enter", "create"].contains(name) ? "workspace." + name : name)
        }
        tools += try AgentConfigurations.registry(local, root: .tool, owner: .writer).tools
        return (try CapabilityRegistry(tools: tools), view.instructions(under: "Editor").joined(separator: "\n\n"))
    }

    func definitions(_ registry: CapabilityRegistry) throws -> [ChatToolDefinition] {
        try registry.tools.map { tool in
            guard let definition = tool.definition else { throw WriterFailure.invalidOutput }
            return try ChatToolDefinition(declaration: JSONEncoder().encode(definition))
        }
    }

    func toolDefinitions(_ tools: WriterTools) -> [ChatToolDefinition] {
        switch self {
        case .library: tools.library ?? []
        case .editing: tools.definitions
        }
    }
}
