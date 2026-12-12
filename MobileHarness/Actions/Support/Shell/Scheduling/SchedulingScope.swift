import Foundation
import FunctionContracts

/// The owner of one root Channel. Ownerless calls share a root per source name.
struct SourceIdentity: Hashable {
    let source: String
    let incarnation: String?
    let sessionID: String?

    init(_ request: ScheduledAction) {
        source = request.envelope.source
        incarnation = request.owner?.incarnation
        sessionID = request.owner?.sessionID
    }
}

/// One retained scheduling scope: a source plus its input, batch or group scope.
struct SchedulingKey: Hashable {
    let source: ExecutionSource
    let scope: ExecutionScope

    init(source: ExecutionSource, scope: ExecutionScope) {
        self.source = source
        self.scope = scope
    }

    init(_ invocation: ScheduledAction) {
        self.init(
            source: .init(source: invocation.envelope.source, owner: invocation.owner),
            scope: invocation.envelope.schedulingScope)
    }
}

/// Terminal value of one executed phase before ledger projection.
enum PhaseOutcome: Sendable {
    case success(ActionCompletion)
    case failure(any Error)

    var failed: Bool {
        switch self {
        case .failure: true
        case .success(.report(let report)): report.status != .succeeded
        case .success: false
        }
    }

    var report: ActionReport {
        switch self {
        case .failure(let error): .failureReport(for: error)
        case .success(.report(let report)): report
        case .success: .empty
        }
    }

    func get() throws { if case .failure(let error) = self { throw error } }
}

/// Routing facts shared by every phase of one call, including both phases of a pair.
struct PhaseRoute {
    let scope: SchedulingKey
    let source: SourceIdentity
    /// Root first, destination last.
    let path: [ChannelID]
    let kind: ActionFunction.Kind
    let resources: Set<ResourceID>
    /// Execution IDs of the enclosing pairs, outermost first, exposed to handlers through ActionTagRuntime.
    let tagAncestors: [String]
}

/// One executable unit: an ordinary call, or the start or end of a paired call.
struct ScheduledPhase {
    let id: UUID
    /// Emission order within the Shell; removal and unwinding preserve it.
    let sequence: UInt64
    let invocation: ScheduledAction
    let boundary: CallScope?
    let route: PhaseRoute
    /// The innermost pair that lexically contains this phase.
    let enclosing: PairFrame?
    /// The pair this phase opens or closes.
    let frame: PairFrame?

    var executionID: String { invocation.executionID }
    var destination: ChannelID { route.path[route.path.count - 1] }
    /// A close travels on the reservations of its opening.
    var reservesChannels: Bool { boundary != .end }
    /// Root calls and pair boundaries share the global boundary buffer.
    var isBoundaryPhase: Bool { boundary != nil || route.path.count == 1 }
}

/// Lexical frame of one paired call. Its close runs after the opening and every body unit have finished.
final class PairFrame {
    enum Opening {
        case pending
        case succeeded
        case failed(PhaseOutcome)
        /// The opening was removed before it ran; the close is discarded with it.
        case discarded

        var isFinal: Bool {
            switch self {
            case .succeeded, .failed: true
            case .pending, .discarded: false
            }
        }

        var isDiscarded: Bool {
            if case .discarded = self { return true }
            return false
        }
    }

    let executionID: String
    let parent: PairFrame?
    let depth: Int
    let route: PhaseRoute
    let close: ScheduledAction
    let closeID = UUID()
    var opening = Opening.pending
    /// Unfinished body units: ordinary calls and nested frames, which finish with their close.
    var openBody = 0
    var closeReleased = false

    init(executionID: String, parent: PairFrame?, route: PhaseRoute, close: ScheduledAction) {
        self.executionID = executionID
        self.parent = parent
        self.depth = (parent?.depth ?? 0) + 1
        self.route = route
        self.close = close
    }

    /// True when this frame or an enclosing one can no longer run its body.
    var isDoomed: Bool {
        sequence(first: self, next: \.parent).contains {
            switch $0.opening {
            case .failed, .discarded: true
            case .pending, .succeeded: false
            }
        }
    }
}

/// State is owned exclusively by the scheduler actor; it never crosses an executor boundary.
final class ScopeState {
    let lifetime = UUID()
    let sessionID: String
    let source: SourceIdentity
    let completion: Task<PhaseOutcome, Never>
    let signal: AsyncStream<PhaseOutcome>.Continuation
    /// Pairs whose close the model has not emitted yet, innermost last.
    var stack: [PairFrame] = []
    /// Every unsettled pair, including closed pairs whose close has not finished.
    var frames: [PairFrame] = []
    var admittedPairs = 0
    var acceptedCalls = 0
    /// Admitted calls not yet settled, including credential disposal in flight.
    var unsettled = 0
    /// Unfinished root calls and pair boundaries counted against the shared buffer.
    var boundaryPhases = 0
    var failure: (any Error)?
    var cleanupErrors: [any Error] = []
    var finishing = false
    var cancelling = false
    var retainCancelledBoundary = false
    var admissionTickets: [String: ActionAdmissionTicket] = [:]
    // Failed scopes remain fenced until their producer finishes or explicit cancellation joins them.
    var settled = false

    /// Boundary buffer use including the close each open pair has reserved.
    var bufferedPhases: Int {
        boundaryPhases + frames.count { !$0.closeReleased && !$0.opening.isDiscarded }
    }

    init(sessionID: String, source: SourceIdentity) {
        self.source = source
        self.sessionID = sessionID
        let pair = AsyncStream<PhaseOutcome>.makeStream(bufferingPolicy: .bufferingOldest(1))
        signal = pair.continuation
        completion = Task {
            for await outcome in pair.stream { return outcome }
            return .failure(CancellationError())
        }
    }

    deinit { signal.finish() }
}
