import FunctionContracts
import ModelKit

/// Tool-name groups shared by the control loop, presentation and diagnostics. Names are the model-visible tool
/// aliases, which equal the Actions function name when the backend defines no alias.
enum WriterToolGroup {
    static let fileMutations: Set<String> = [
        "replace", "move", "remove", "removeTree", "restore", "applyEdits", "createFile", "keys", "ex", "insert",
        "moveDirectory", "createDirectory", "closeBuffer", "openBuffer",
    ]
    /// Calls after which late user revisions must be applied before acting.
    static let boundaries: Set<String> = ["finish", "workspace.enter", "workspace.create"]
    /// Calls that must be the only call in their model round.
    static let exclusive: Set<String> = boundaries.union(["ask"])
}

public struct WriterNeedsInput: Error, Sendable { public let question: String }

public enum WriterToolOutcome: Sendable {
    case waiting(String)
    case observation(String)
    case entered(WriterWorkspaceContext, evidence: String)
    case visual(String, ChatImage)
    case write(ArtifactEditPreparation)
    case finished(String)
}
