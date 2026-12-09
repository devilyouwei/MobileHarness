import Foundation

/// The Actions App Writer edits through. One backend is fixed for the lifetime of a Writer instance.
public enum WriterEditingBackend: String, Sendable, Codable, CaseIterable {
    case editor, vim

    /// Read from `MH_WRITER_EDITING_BACKEND`; the established Editor route is the default.
    public static func configured(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Self {
        environment["MH_WRITER_EDITING_BACKEND"].flatMap(Self.init(rawValue:)) ?? .editor
    }

    var root: String { self == .editor ? "Editor" : "Vim" }
    var files: String { root + ".Files" }
    var workspacePath: String { root + "." }

    /// Root Actions exposed as tools while editing, besides the Files child.
    var editingRootFunctions: Set<String> {
        let common: Set<String> = [
            "compareWithSavepoint", "createSavepoint", "restoreSavepoint", "renameWorkspace", "renderWorkspace",
            "saveWorkspace",
        ]
        guard self == .vim else { return common }
        return common.union([
            "keys", "ex", "insert", "listBuffers", "openBuffer", "closeBuffer", "listLayout", "splitWindow",
            "focusWindow", "closeWindow", "openTab", "focusTab", "closeTab",
        ])
    }

    /// Actions Writer invokes itself and never offers to the model.
    var internalFunctions: [String] {
        let lifecycle = ["start", "resume", "describe", "preview", "publish"]
        return self == .vim ? lifecycle + ["inspect", "beginInsert"] : lifecycle
    }
}
