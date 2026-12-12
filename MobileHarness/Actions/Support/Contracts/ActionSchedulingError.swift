public enum ActionSchedulingError: Error, Equatable, Sendable {
    case unavailable
    case feedbackAlreadyBound
    case resultDeliveryFailed(executionID: String, path: String, state: String)
    case cleanupUnconfirmed
    case resultCapacityExceeded
    case channelCapacityExceeded(String)
    case rootChannelUnavailable
    case rootChannelCapacityExceeded
    case channelCountExceeded
    case inputCapacityExceeded
    case directCapacityExceeded
    case inputSessionMismatch
    case inputClosing
    case duplicateFinish
    case shutdown
    case invalidSchedule
    case scopeActionLimitExceeded
    case groupLimitExceeded
}
