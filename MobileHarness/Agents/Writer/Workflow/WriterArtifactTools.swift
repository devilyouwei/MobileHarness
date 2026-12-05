import AgentCore
import Foundation
import FunctionContracts
import ModelKit

enum WriterControlDomain: String {
    case library
    case editing = "workspace"

    /// Library selection and editing share one caller identity and differ only in visible tools.
    func projection(tree: ActionCapabilityNode) throws -> (registry: CapabilityRegistry, instructions: String) {
        let access = try AgentConfigurations.appAccess(named: "Writer")
        let libraryAliases = [
            "Artifacts.searchWorkspaces": "workspace.search",
            "Artifacts.open": "workspace.open",
            "Artifacts.delete": "workspace.delete",
        ]
        let edits: Set<String> = ["diff", "savepoint", "restore", "rename", "render"]
        var mount = try ActionCapabilityMount(root: tree, startup: access.startup)
        if self == .editing { try mount.load("Artifacts.Files") }
        let view = mount.view(language: AgentPrompts.language)
        let declarations = view.loadedDeclarations.filter { declaration in
            let path = declaration.path
            return libraryAliases[path.description] != nil
                || (self == .editing && path.domain == "Artifacts"
                    && (path.module == "Files" || (path.module.isEmpty && edits.contains(path.function))))
        }
        var tools = declarations.map {
            ToolRegistration(alias: libraryAliases[$0.path.description] ?? $0.path.function, declaration: $0)
        }
        let local = WriterLocalTools.declarations.map { declaration in
            let name = declaration.path.function
            return AgentConfigurations.Binding(
                path: declaration.path.description,
                alias: ["enter", "create"].contains(name) ? "workspace." + name : name)
        }
        tools += try AgentConfigurations.registry(local, root: .tool, owner: .writer).tools
        var instructions: [String] = []
        func collect(_ node: ActionCapabilityMount.View) {
            guard node.expanded else { return }
            if node.path.hasPrefix("Artifacts"), let text = node.instructions { instructions.append(text) }
            for child in node.children { collect(child) }
        }
        collect(view)
        return (try CapabilityRegistry(tools: tools), instructions.joined(separator: "\n\n"))
    }

    func definitions(_ registry: CapabilityRegistry) throws -> [ChatToolDefinition] {
        try registry.tools.map { tool in
            guard let definition = tool.definition else { throw WriterFailure.invalidOutput }
            return try ChatToolDefinition(
                declaration: JSONEncoder().encode(definition),
                integerStringParameters: tool.path == "Artifacts.Files.read" ? ["line", "offset", "limit"] : [])
        }
    }

    func toolDefinitions(_ tools: WriterTools) -> [ChatToolDefinition] {
        switch self {
        case .library: tools.library ?? []
        case .editing: tools.definitions
        }
    }
}
