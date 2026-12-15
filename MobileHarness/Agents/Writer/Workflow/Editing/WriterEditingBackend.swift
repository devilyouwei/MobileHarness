import Actions
import AgentCore
import Foundation

/// The Actions App Writer edits through. One backend is fixed for the lifetime of a Writer instance.
public enum WriterEditingBackend: String, Sendable, Codable, CaseIterable {
    case editor, vim

    /// Select the app runtime backend, defaulting to Vim when there is no valid override.
    public static func configured(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Self {
        environment["MH_WRITER_EDITING_BACKEND"].flatMap(Self.init(rawValue:)) ?? .vim
    }

    var root: String { self == .editor ? "Editor" : "Vim" }
    var files: String { root + ".Files" }
    func path(_ function: String) -> String { root + "." + function }

    func describe(subtitle: String) -> NodeInvocation {
        switch self {
        case .editor: Nodes.Editor.describeWorkspace(subtitle: subtitle).identified()
        case .vim: Nodes.Vim.describeWorkspace(subtitle: subtitle).identified()
        }
    }
    func deselect() -> NodeInvocation {
        switch self {
        case .editor: Nodes.Editor.deselectWorkspace().identified()
        case .vim: Nodes.Vim.deselectWorkspace().identified()
        }
    }
    func publish(summary: String, description: String?) -> NodeInvocation {
        switch self {
        case .editor: Nodes.Editor.publishWorkspace(summary: summary, description: description).identified()
        case .vim: Nodes.Vim.publishWorkspace(summary: summary, description: description).identified()
        }
    }
    func save(description: String?) -> NodeInvocation {
        switch self {
        case .editor: Nodes.Editor.saveWorkspace(description: description).identified()
        case .vim: Nodes.Vim.saveWorkspace(description: description).identified()
        }
    }
    /// Model-visible aliases of editing Actions shared by both backends.
    static let editingAliases: [String: String] = [
        "list": "listFiles",
        "read": "viewLines",
        "search": "findText",
        "edit": "prepareEdit",
        "replace": "replaceText",
        "remove": "deleteFile",
        "move": "moveFile",
        "removeTree": "deleteTree",
        "diff": "compareWithSavepoint",
        "savepoint": "createSavepoint",
        "restore": "restoreSavepoint",
        "rename": "renameWorkspace",
    ]

    /// Root Actions exposed as tools while editing, besides the Files child.
    var editingRootFunctions: Set<String> {
        let common: Set<String> = [
            "compareWithSavepoint", "createSavepoint", "restoreSavepoint", "renameWorkspace", "saveWorkspace",
        ]
        guard self == .vim else { return common }
        return common.union([
            "keys", "ex", "insert", "listBuffers", "openBuffer", "closeBuffer", "listLayout", "splitWindow",
            "focusWindow", "closeWindow", "openTab", "focusTab", "closeTab",
        ])
    }

    /// Backend Actions Writer invokes itself and never offers to the model.
    var lifecyclePaths: [String] {
        let lifecycle = ["describeWorkspace", "publishWorkspace", "deselectWorkspace"].map(path)
        return self == .vim ? lifecycle + [path("inspect")] : lifecycle
    }
}

/// Workspace directory and render-window Actions shared by both backends.
enum WriterWorkspaceActions {
    static let search = Nodes.Editor.Members.searchWorkspaceCatalog.path.description
    static let page = Nodes.Editor.Members.pageWorkspaceCatalog.path.description
    static let delete = Nodes.Editor.Members.deleteWorkspace.path.description
    static let open = Nodes.Workspace.Members.open.path.description
    static let create = Nodes.Workspace.Members.create.path.description
    static let close = Nodes.Workspace.Members.close.path.description
    static let render = Nodes.Workspace.Members.render.path.description
    static let preview = Nodes.Web.Members.previewWorkspace.path.description
    static let snapshot = Nodes.Web.Members.snapshot.path.description
    /// Web page Actions exposed for the render window while editing.
    static let webTools = ["Web.inspect": "web.inspect", "Web.navigate": "web.navigate"]
    static let internalPaths = [preview, snapshot]

}
