import FunctionContracts

/// The Task App selects a transition. The conversation host applies it to its transaction and history.
public enum ForegroundTaskTransition: Equatable, Sendable {
    public enum Failure: Error, Equatable, Sendable { case replacementRequiresSettlement }

    case unchanged
    case begin(goal: String)
    case complete(summary: String, replacement: String?)
    case requestFinish(summary: String)

    public static func plan(
        active: Bool, goal: String?, summary: String?, canCompleteImmediately: Bool
    ) throws -> Self {
        guard active else {
            return goal.map { .begin(goal: $0) } ?? .unchanged
        }
        guard let summary, !summary.isEmpty else {
            throw ActionArguments.ValidationError.missing(goal == nil ? "summary" : "previousSummary")
        }
        if canCompleteImmediately { return .complete(summary: summary, replacement: goal) }
        guard goal == nil else { throw Failure.replacementRequiresSettlement }
        return .requestFinish(summary: summary)
    }
}
