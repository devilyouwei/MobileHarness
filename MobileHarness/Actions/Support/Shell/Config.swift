@usableFromInline
enum ExecutionLimits {
    // Named business Channels include preparing, queued and running calls. Overflow rejects admission.
    @usableFromInline static let defaultPendingCallsPerChannel = 32
    @usableFromInline static let defaultTrackedScopes = 64
    @usableFromInline static let defaultNamedChannels = 16

    enum Scheduling {
        // Count admitted logical scheduled calls for one scope, including completed calls, until it retires.
        static let callsPerScope = 120
        static let pairedGroupsPerScope = 32
        static let pairedGroupDepth = 8
        // Shared by all scopes. Every open group reserves the phase needed for its close.
        static let bufferedMainAndGroupPhases = 256
        static let concurrentAdmissions = 128
        static let concurrentPreparations = 128
        static let concurrentDirectCalls = 128
        static let batchBoundaryRecords = 256
        static let executionIDBytes = 128
        static let batchIDBytes = 128
        static let finishedControlOwners = 256
    }

    enum Resources {
        // Counts refer to one coordinator. Capacity failures reject work instead of queuing another use.
        static let definitions = 64
        static let ownerBindingsPerDefinition = 128
        static let preemptingOwnersPerDefinition = 128
        static let preemptedOwnersPerBinding = 128
        static let resourceIDBytes = 64
        static let executionGroupIDBytes = 64
        static let activeLeases = 32
        static let retainedCleanupAttempts = 32
        static let cleanupObservers = 8
        static let activeUses = 256
        static let maximumLeaseDuration: Duration = .seconds(60)
    }

    // One terminal slot is reserved before admission for each feedback-producing action.
    @usableFromInline static let defaultResultCapacity = 512
    @usableFromInline static let defaultResultDeliveryTimeout: Duration = .seconds(60)

    enum Results {
        static let capacityRange = 1...1024
        // Linear retry steps cap at one second while the delivery remains open.
        static let retryStepMilliseconds = 100
        static let maximumRetrySteps = 10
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
        static let diagnosticCapacityRange = 1...4096
        static let defaultTerminalHistory = 100
        static let terminalHistoryRange = 1...1000
        static let executionObservers = 8
    }
}
