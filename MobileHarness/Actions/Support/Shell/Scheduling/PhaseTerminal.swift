import Foundation
import FunctionContracts

/// One projection of a settled phase into the execution ledger, the result ledger and diagnostics.
struct PhaseTerminal {
    let completion: ActionCompletion?
    let executionPhase: ActionExecutionRecord.Phase
    let executionFailure: ActionExecutionRecord.Failure?
    let failureDescription: String?
    let status: ExecutionResult.Status
    let effect: ExecutionResult.Effect
    let resultFailure: ExecutionResult.Failure?
    /// Unconfirmed native cleanup that the scope must surface when it settles.
    let cleanupError: (any Error)?

    /// A queued phase removed before it started.
    static let discarded = PhaseTerminal(
        completion: nil, executionPhase: .cancelled, executionFailure: nil, failureDescription: nil,
        status: .cancelled, effect: .notStarted, resultFailure: .cancelled, cleanupError: nil)

    init(_ outcome: PhaseOutcome, started: Bool) {
        switch outcome {
        case .success(let completion):
            let report: ActionReport? = if case .report(let value) = completion { value } else { nil }
            let status = report?.status ?? .succeeded
            var issues =
                report?.entries.filter { $0.status == .failed }.map {
                    "\($0.path): \($0.code?.rawValue ?? "handlerFailed")"
                } ?? []
            if let failure = report?.executionFailure { issues.append("execution: \(failure.rawValue)") }
            self.init(
                completion: completion,
                executionPhase: status == .cancelled ? .cancelled : (status == .succeeded ? .succeeded : .failed),
                executionFailure: status == .succeeded || status == .cancelled ? nil : .operationFailed,
                failureDescription: report?.failureDescription ?? issues.joined(separator: "; "),
                status: status.executionResultStatus,
                effect: status == .succeeded ? .contractCompleted : .unknown,
                resultFailure: status == .succeeded ? nil : (status == .cancelled ? .cancelled : .handlerFailed),
                cleanupError: report.flatMap { $0.cleanupConfirmed ? nil : ActionReportedError($0) })
        case .failure(let error):
            let report = ActionReport.failureReport(for: error)
            let cancelled = report.isCancellationOnly
            let resourceFailure = error is ResourceError
            let missing = report.executionFailure?.rawValue == ActionExecutionFailureCode.missingDependency.rawValue
            self.init(
                completion: .report(report),
                executionPhase: cancelled ? .cancelled : .failed,
                executionFailure: cancelled
                    ? nil
                    : (error as? any ActionReportFailureProviding).map {
                        ActionExecutionRecord.Failure(rawValue: $0.actionExecutionFailure.rawValue)
                    } ?? (resourceFailure ? .resourceUnavailable : .operationFailed),
                failureDescription: cancelled ? nil : ActionReport.description(for: error),
                status: cancelled ? .cancelled : .failed,
                effect: started ? .unknown : .notStarted,
                resultFailure: cancelled
                    ? .cancelled
                    : (missing ? .missingDependency : (resourceFailure ? .resourceUnavailable : .handlerFailed)),
                cleanupError: report.cleanupConfirmed ? nil : error)
        }
    }

    private init(
        completion: ActionCompletion?, executionPhase: ActionExecutionRecord.Phase,
        executionFailure: ActionExecutionRecord.Failure?, failureDescription: String?,
        status: ExecutionResult.Status, effect: ExecutionResult.Effect, resultFailure: ExecutionResult.Failure?,
        cleanupError: (any Error)?
    ) {
        self.completion = completion
        self.executionPhase = executionPhase
        self.executionFailure = executionFailure
        self.failureDescription = failureDescription
        self.status = status
        self.effect = effect
        self.resultFailure = resultFailure
        self.cleanupError = cleanupError
    }

    var diagnosticPhase: ActionDiagnostics.Phase {
        switch status {
        case .succeeded: .succeeded
        case .cancelled: .cancelled
        default: .failed
        }
    }

    var diagnosticEffect: ActionDiagnostics.Effect {
        switch effect {
        case .contractCompleted: .contractCompleted
        case .notStarted: .notStarted
        default: .unknown
        }
    }
}
