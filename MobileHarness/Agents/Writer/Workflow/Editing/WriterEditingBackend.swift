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
    static let search = "Editor.searchWorkspaceCatalog"
    static let page = "Editor.pageWorkspaceCatalog"
    static let delete = "Editor.deleteWorkspace"
    static let openRender = "Web.openWorkspace"
    static let render = "Web.renderWorkspace"
    static let preview = "Web.previewWorkspace"
    static let closeRender = "Web.closeWorkspace"
    static let snapshot = "Web.snapshot"
    static let screenshot = "Web.screenshot"
    /// Web page Actions exposed for the render window while editing.
    static let webTools = ["Web.inspect": "web.inspect", "Web.navigate": "web.navigate"]
    static let internalPaths = [openRender, render, preview, closeRender, snapshot]
    /// States sampled for every control request, in rendering order.
    static let states = [
        "Editor.workspaceContext", "Editor.workspaceCatalog", "Editor.openWorkspaces", "Web.workspaces",
        "Editor.selectedWorkspace",
    ]
}
