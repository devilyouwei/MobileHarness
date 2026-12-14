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
    func close(workspaceID: String) -> NodeInvocation {
        switch self {
        case .editor: Nodes.Editor.closeWorkspace(workspaceID: workspaceID).identified()
        case .vim: Nodes.Vim.closeWorkspace(workspaceID: workspaceID).identified()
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
    func enter(workspaceID: String, creating: Bool, ready: Bool, title: String?, entry: String?, subtitle: String)
        -> NodeInvocation
    {
        let create = String(creating && !ready)
        switch (self, creating) {
        case (.editor, true):
            return Nodes.Editor.createWorkspace(
                workspaceID: workspaceID, createWorkspace: create, title: title, entry: entry, subtitle: subtitle
            ).identified()
        case (.editor, false):
            return Nodes.Editor.resumeWorkspace(
                workspaceID: workspaceID, createWorkspace: create, title: title, entry: entry, subtitle: subtitle
            ).identified()
        case (.vim, true):
            return Nodes.Vim.createWorkspace(
                workspaceID: workspaceID, createWorkspace: create, title: title, entry: entry, subtitle: subtitle
            ).identified()
        case (.vim, false):
            return Nodes.Vim.resumeWorkspace(
                workspaceID: workspaceID, createWorkspace: create, title: title, entry: entry, subtitle: subtitle
            ).identified()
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
        let lifecycle = [
            "createWorkspace", "resumeWorkspace", "describeWorkspace", "publishWorkspace", "deselectWorkspace",
            "closeWorkspace",
        ].map(path)
        return self == .vim ? lifecycle + [path("inspect"), path("beginInsert")] : lifecycle
    }
}

/// Workspace directory and render-window Actions shared by both backends.
enum WriterWorkspaceActions {
    static let search = Nodes.Editor.Members.searchWorkspaceCatalog.path.description
    static let page = Nodes.Editor.Members.pageWorkspaceCatalog.path.description
    static let delete = Nodes.Editor.Members.deleteWorkspace.path.description
    static let openRender = Nodes.Web.Members.openWorkspace.path.description
    static let render = Nodes.Web.Members.renderWorkspace.path.description
    static let preview = Nodes.Web.Members.previewWorkspace.path.description
    static let closeRender = Nodes.Web.Members.closeWorkspace.path.description
    static let snapshot = Nodes.Web.Members.snapshot.path.description
    /// Web page Actions exposed for the render window while editing.
    static let webTools = ["Web.inspect": "web.inspect", "Web.navigate": "web.navigate"]
    static let internalPaths = [openRender, render, preview, closeRender, snapshot]

}
