/// Per-ActionsContainer limits for the shared execution port and root lifecycle.
enum ActionsContainerLimits {
    // Counts retained one-use credentials, including reserved closing phases, until execution or discard.
    static let maximumPreparedInvocations = 1024

    // Counts tasks from submission to joined return, including cancellation cleanup.
    static let maximumActiveExecutions = 256

    // Counts workers configured at the root and started with the container.
    static let maximumWorkers = 8

    // Counts shutdown callbacks registered at configuration or added later. Shutdown runs them in reverse order.
    static let maximumCleanupCallbacks = 32
}
