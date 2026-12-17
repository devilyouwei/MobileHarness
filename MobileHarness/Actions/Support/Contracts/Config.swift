/// Call bounds shared by the Actions Shell and the callers that generate calls.
public enum ActionCallLimits {
    /// Scheduled calls admitted for one scheduling scope. Callers apply the same bound to one model response.
    public static let callsPerScope = 256
    public static let pairedGroupsPerScope = 128
    public static let pairedGroupDepth = 8
}

package enum FunctionContractLimits {
    // Action identifiers and named business Channels share this UTF-8 name grammar.
    static let identifierBytes = 64

    // Independent per-installation owner and root lease bounds, plus per-Channel round history. Overflow rejects new work.
    package static let owners = 64
    package static let rootChannels = 64
    static let roundIDBytes = 256
    static let activeRounds = 128
    static let recentRoundIDs = 128
    // Includes the active admission. The result stream reserves one start and finish per call plus settlement.
    static let roundAdmissions = 128
    static let roundObservers = 8
    static let executionWaiters = 64

    // Registration rejects oversized declarations. Invocation validation rejects excess arguments or oversized keys.
    static let parameters = 32
    static let parameterKeyBytes = 64
    static let parameterChoices = 32
    static let declarationTextBytes = 2048
    static let displayNameBytes = 256
    static let completionTextBytes = 512
    // Bounds UTF-8 input before numeric and enum parsing.
    static let scalarArgumentBytes = 4096

    // Snapshot construction checks its own argument count and encoded size before effects.
    // The byte count includes the JSON argument dictionary and the UTF-8 function path.
    static let snapshotArguments = 128
    static let snapshotBytes = 4 * 1024 * 1024
    // Threshold above which the caller archives the snapshot.
    static let inlineSnapshotBytes = 128 * 1024

    // The declaration, canonical catalog and its registration projections share these bounds.
    package static let resourcesPerInvocation = 8
    package static let catalogModules = 32
    package static let catalogFunctions = 256

    // Default and upper bound for the cooperative execution budget.
    static let defaultExecutionTimeout: Duration = .seconds(30)
    package static let maximumExecutionTimeout: Duration = .seconds(86_400)
}
