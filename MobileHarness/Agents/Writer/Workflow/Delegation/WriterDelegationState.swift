import Foundation

/// Writer-owned facts of one delegation: creation reservations and the workspaces it opened or edited. Which
/// workspaces are open or selected is never stored here; Writer samples that from Actions for every request.
struct WriterDelegationState: Sendable {
    let parkedContexts = WriterParkedContexts()

    struct CreationKey: Hashable, Sendable {
        let title: String
        let entry: String
    }
    /// A workspace allocated by `workspace.create`, reused if its initialization is retried.
    var creations: [CreationKey: String] = [:]
    /// Workspaces whose files this delegation changed.
    var edited: Set<String> = []
    /// Successful entry for this delegation. Valid only while Actions selects the same workspace.
    var enteredWorkspaceID: String?
    /// The workspace this delegation most recently opened or created, reported with its events.
    var lastWorkspaceID: String?
}
