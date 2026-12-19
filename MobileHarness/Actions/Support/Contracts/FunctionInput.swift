import Foundation

/// Business handlers see only this shared interface, never a call protocol or Channel.
public protocol FunctionInput: Sendable {
    var results: any FunctionReporting { get }
    var executionID: String { get }
    var executionOwner: ExecutionOwner? { get }
    var context: ActionExecutionContext { get }
    var call: FunctionRequest { get }
    var attachment: (any Sendable)? { get }
}
extension FunctionInput {
    public var attachment: (any Sendable)? { nil }
    public var executionOwner: ExecutionOwner? { nil }

    /// Endpoints admit effects only while the enclosing Actions invocation is alive.
    /// A shared operation does not require a private State grant.
    package func requireActiveCall() throws {
        let call = try ActionStateContext.current(self).activeInput()
        guard call.executionID == executionID, call.call.actionPath == self.call.actionPath else {
            throw ActionExecutionError.invalidInvocation
        }
    }
}

public protocol FunctionReporting: Sendable {
    func record(_ report: ActionReport) async throws
    func snapshot() async -> ActionReport?
}
public struct FunctionInvocation: FunctionInput {
    package var stateDirectory: ActionCapabilityDirectory?
    package var stateContext: ActionStateContext?
    package var directCredential: OwnerCredential?
    package var channelLease: ChannelLease?

    /// Supplied only by the authorized producer. A direct call never inherits a Channel.
    package var directBindings: ChannelBindings?

    package func invocationBindings() throws -> ChannelBindings? {
        if let channelLease { return try channelLease.snapshot() }
        return directBindings
    }

    package func checkDependencies(_ slots: [DependencySlot]) throws {
        guard !slots.isEmpty else { return }
        let bindings = try invocationBindings()
        for slot in slots where bindings?.contains(slot) != true { throw slot.missing }
    }

    public let results: any FunctionReporting
    public let executionID: String
    public let executionOwner: ExecutionOwner?
    public internal(set) var roundID: String?
    public let context: ActionExecutionContext
    public let call: FunctionRequest
    public let attachment: (any Sendable)?
    public init(
        call: FunctionRequest, context: ActionExecutionContext, executionID: String,
        results: any FunctionReporting = ActionReportStore(), attachment: (any Sendable)? = nil,
        executionOwner: ExecutionOwner? = nil,
        roundID: String? = nil
    ) {
        self.attachment = attachment
        self.call = call
        self.context = context
        self.executionID = executionID
        self.executionOwner = executionOwner
        self.roundID = roundID
        self.results = results
    }
}
public typealias ActionHandler = @Sendable (any FunctionInput) async throws -> Void
public typealias ActionCompletionHandler = @Sendable (any FunctionInput) async throws -> ActionCompletion
