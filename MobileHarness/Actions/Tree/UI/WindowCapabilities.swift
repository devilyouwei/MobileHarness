import Foundation

public enum UIActions {}

extension UIActions {
    public enum PresentationError: Error, Equatable, Sendable, ActionExecutionFailureProviding {
        case invalidText
        case invalidCall
        public var executionFailureCode: ActionExecutionFailureCode { .invalidArguments }
    }
}

public enum WindowOperation: String, Sendable { case focus, minimize, maximize, restore, move, close }
public protocol WindowControlCapability: Sendable {
    func performWindow(_ operation: WindowOperation, id: String, x: Double?, y: Double?, invocation: any FunctionInput)
        async throws
}
