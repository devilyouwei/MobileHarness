import Foundation

public struct ToolRequest: Equatable, Sendable {
    public let id: String
    public let toolPath: String
    public let scalarArguments: [String: ActionArgumentValue]
    public var arguments: [String: String] { scalarArguments.mapValues(\.text) }
    public init(id: String, toolPath: String, arguments: [String: String] = [:]) {
        self.init(id: id, toolPath: toolPath, scalarArguments: arguments.mapValues(ActionArgumentValue.string))
    }
    public init(id: String, toolPath: String, scalarArguments: [String: ActionArgumentValue]) {
        self.id = id
        self.toolPath = toolPath
        self.scalarArguments = scalarArguments
    }
}

/// Native wire adapter; business handlers receive only the normalized invocation.

extension FunctionInvocation {
    public init(
        tool: ToolRequest, context: ActionExecutionContext, attachment: (any Sendable)? = nil, batchID: String? = nil
    ) {
        let address = ActionIdentifier(path: tool.toolPath) ?? .init(domain: "", module: "", function: tool.toolPath)
        self.init(
            call: .init(actionPath: address, scalarArguments: tool.scalarArguments),
            context: context,
            executionID: tool.id, results: ActionReportStore(), attachment: attachment, batchID: batchID)
    }
}

extension ActionInvocation {
    public init(tool: ToolRequest, context: ActionExecutionContext) {
        let input = FunctionInvocation(tool: tool, context: context)
        self.init(
            functionRequest: input.call,
            context: context, executionID: tool.id)
    }
}
