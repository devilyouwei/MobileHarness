import FunctionContracts

@usableFromInline
package enum ExecutionLimits {
    static let concurrentDirectCalls = 128
    // Owner-local queued phases and admissions in preparation.
    package static let rootChannelCapacity = 1024
    // Business prefixes share reservations. Round submissions wait for transient pressure.
    package static let businessChannelCapacity = 256
    @usableFromInline static let defaultRootLeases = FunctionContractLimits.rootChannels
    // Defaults for scopes retained by the scheduler and live named Channels.
    @usableFromInline static let defaultTrackedScopes = 64
    @usableFromInline package static let defaultNamedChannels = 16

    package enum Scheduling {
        // Count admitted logical scheduled calls for one scope, including completed calls, until it retires.
        package static let callsPerScope = ActionCallLimits.callsPerScope
        // Bounds the total paired groups and their nesting within a scope.
        package static let pairedGroupsPerScope = ActionCallLimits.pairedGroupsPerScope
        package static let pairedGroupDepth = ActionCallLimits.pairedGroupDepth
        // Root calls and pair boundaries, shared by all scopes. Every open pair reserves its close.
        static let bufferedBoundaryPhases = 2048
        static let channelWaitTimeout: Duration = .seconds(5)
        // Admission includes preparation through the admission task return.
        static let concurrentAdmissions = 128
        // Bounds the batch boundary tracker and UTF-8 correlation IDs.
        static let batchBoundaryRecords = 256
        static let executionIDBytes = 128
        static let batchIDBytes = 128
        // Retains recent owners for control of finished executions.
        static let finishedControlOwners = 256
    }

    enum Resources {
        // Counts refer to one coordinator. Capacity failures reject work instead of queuing another use.
        // Limits registered definitions, allowed owners and preemption policy entries.
        static let definitions = 64
        static let ownerBindingsPerDefinition = 128
        static let preemptingOwnersPerDefinition = 128
        static let preemptedOwnersPerBinding = 128
        // UTF-8 byte caps for resource and execution group IDs.
        static let resourceIDBytes = 64
        static let executionGroupIDBytes = 64
        // Bounds standalone lease acquisition before resource lookup.
        static let maximumResourcesPerLeaseRequest = 8
        // Counts active leases, retained handoffs, cleanup observers and active uses.
        static let activeLeases = 32
        static let retainedCleanupAttempts = 32
        static let cleanupObservers = 8
        static let activeUses = 256
        // Maximum duration accepted by lease acquisition and renewal.
        static let maximumLeaseDuration: Duration = .seconds(60)
    }

    // One terminal slot is reserved before admission for each feedback-producing action.
    @usableFromInline static let defaultResultCapacity = 1024
    /// Retry lifetime measured from completion of a scheduled Action result.
    @usableFromInline package static let defaultResultDeliveryTimeout: Duration = .seconds(60)

    enum Results {
        // Accepted override range for pending terminal delivery slots.
        static let capacityRange = 1...1024
        // Linear retry steps cap at one second while the delivery remains open.
        static let retryStepMilliseconds = 100
        static let maximumRetrySteps = 10
        // Bounds batch settlement records and the collected-batch and result histories.
        static let unsettledOrUncollectedBatches = 1024
        static let collectedBatchHistory = 256
        static let settledResultHistory = 256
        // Pending and settled invocation evidence have separate budgets, measured as retained UTF-8 bytes.
        static let pendingInvocationBytes = 32 * 1024 * 1024
        static let historicalInvocationBytes = 32 * 1024 * 1024
    }

    // Diagnostic and terminal histories evict oldest records.
    @usableFromInline static let defaultDiagnosticCapacity = 256

    enum Observation {
        // Accepted diagnostic and terminal history sizes, plus the execution observer cap.
        static let diagnosticCapacityRange = 1...4096
        static let defaultTerminalHistory = 100
        static let terminalHistoryRange = 1...1000
        static let executionObservers = 8
    }
}
