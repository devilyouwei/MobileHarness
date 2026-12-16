import Foundation
import FunctionContracts
import ModelKit

/// Tool-name groups shared by the control loop, presentation and diagnostics. Names are the model-visible tool
/// aliases, which equal the Actions function name when the backend defines no alias.
enum WriterToolGroup {
    static let fileMutations: Set<String> = [
        "replace", "move", "remove", "removeTree", "restore", "applyEdits", "createFile", "keys", "ex", "insert",
        "moveDirectory", "createDirectory", "closeBuffer", "openBuffer",
    ]
    /// A Vim navigation, rejected command or identical replacement may complete with an empty range.
    static func changed(_ name: String, receipt: String) -> Bool {
        guard fileMutations.contains(name) else { return false }
        if name == "replace", receipt.trimmingCharacters(in: .whitespacesAndNewlines) == "[]" { return false }
        if let value = try? JSONSerialization.jsonObject(with: Data(receipt.utf8)) as? [String: Any],
            let ranges = value["changedRanges"] as? [[String: Any]]
        {
            return !ranges.isEmpty
        }
        return true
    }
    /// Tools whose completed calls can edit files. Navigation through them reports empty `changedRanges` and is not
    /// counted as an edit in the history of earlier delegations.
    static let historyEdits: [String] = [
        "replace", "move", "remove", "removeTree", "restore", "createFile", "createDirectory", "moveDirectory",
        "insert",
        "ex", "keys", "generateInsert", "edit",
    ]
    /// Calls that change the selected workspace and therefore the layer of the next request.
    static let transitions: Set<String> = ["workspace.open", "workspace.create", "workspace.close"]
    /// Calls that require a separate round and a check for late revisions before dispatch.
    static let boundaries: Set<String> = transitions.union([
        "update", "finish", "cancel", "send", "publishWorkspace", "saveWorkspace",
    ])
}

public struct WriterNeedsInput: Error, Sendable {
    public let question: String
    public let questionID: String
}

public enum WriterToolOutcome: Sendable {
    case observation(String)
    /// The selected workspace may have changed; the next request samples the new layer.
    case transitioned(String)
    case visual(String, ChatImage)
    case write(ArtifactEditPreparation)
    case finished(String)
}
