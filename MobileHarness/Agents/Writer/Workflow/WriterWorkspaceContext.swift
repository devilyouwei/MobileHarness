import Foundation

/// The workspace a Writer delegation is editing, projected into each control request.
public struct WriterWorkspaceContext: Sendable, Encodable {
    let workspaceID: String
    let title: String
    let entry: String
    let entryExists: Bool
    let entryEmpty: Bool
    let presentationStatus: String
    var editingBackend = WriterEditingBackend.editor

    /// History is scoped per backend so tool schemas and references never cross backends.
    var domain: String { "workspace:" + workspaceID + (editingBackend == .editor ? "" : "#" + editingBackend.rawValue) }
}
