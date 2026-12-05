public struct ActionRequest: Equatable, Sendable {
    public let actionPath: ActionIdentifier
    public var channel: String { actionPath.nodePath }
    public let parameters: [String: String]
    public init(actionPath: ActionIdentifier, parameters: [String: String] = [:]) {
        self.actionPath = actionPath
        self.parameters = parameters
    }
    public var functionRequest: FunctionRequest { .init(actionPath: actionPath, parameters: parameters) }
}
