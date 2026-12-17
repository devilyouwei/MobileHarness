import AgentCore
import FunctionContracts

/// Scoped by the producer-bound consumer; child execution tasks inherit the result owner.
enum AgentToolFeedbackDelivery { @TaskLocal static var returnsToCaller = false }

/// Native calls bypass Channel/wait. Results return directly from Actions.
struct ToolDispatcher: Sendable {
    let catalog: ActionCatalogSnapshot
    let executor: any DirectNodeExecuting
    let feedback: AgentExecutionFeedbackDelivery

    private static func executionAttachment(_ image: ImageInput?, sequence: UInt64) throws -> (any Sendable)? {
        guard let image else { return nil }
        guard image.sequence == sequence, let captured = image.capturedAt,
            captured.duration(to: .now) >= .zero, captured.duration(to: .now) < .milliseconds(750)
        else { throw CommunicationError.expired }
        return image.attachment
    }
    private static func executionAttachment(_ envelope: OutputEnvelope) throws -> (any Sendable)? {
        if let attachment = envelope.executionAttachment {
            guard envelope.roundID == nil, envelope.taskScope == nil, envelope.media == nil,
                envelope.inputMetadata.origin == .local
            else { throw CommunicationError.unauthorized }
            return attachment
        }
        return try executionAttachment(envelope.media, sequence: envelope.sequence)
    }
    func dispatch(
        _ call: NodeInvocation, envelope: OutputEnvelope, owner: ExecutionOwner, dependencies: ChannelBindings? = nil,
        credential: OwnerCredential? = nil,
        task: (@Sendable (TaskMutation, any FunctionInput) async throws -> Void)? = nil
    ) async throws -> ToolResponse? {
        let request = call.functionRequest
        let descriptor = catalog.descriptor(for: request.actionPath, route: .tool)
        let snapshot =
            try envelope.invocation
            ?? (request.actionPath.isValid ? ActionInvocationSnapshot(request) : nil)
        let result: ToolResponse?
        if let descriptor {
            do {
                let attachment = try Self.executionAttachment(envelope)
                let node = NodeClient<ActionIdentifier>(member: request.actionPath) { [executor] request, output in
                    try await executor.invokeNode(
                        request, output: output, owner: owner, context: envelope.executionContext,
                        executionID: call.id, attachment: attachment,
                        roundID: envelope.roundID, dependencies: dependencies, credential: credential, task: task)
                }
                let completion = try await node.call(request)
                result = try ToolResponse.response(
                    completion,
                    policy: envelope.roundID != nil || AgentToolFeedbackDelivery.returnsToCaller
                        ? .returning : descriptor.directResultPolicy, callID: call.id)
            } catch ResourceError.busy {
                result = ToolResponse(
                    callID: call.id, value: "Resource busy", isError: true, failureCode: .resourceBusy)
            } catch {
                let report = ActionReport.failureReport(for: error)
                if !report.hasFailures { try Task.checkCancellation() }
                let completion = ActionCompletion.report(report)
                result = ToolResponse(
                    callID: call.id, value: report.failureDescription ?? ActionReport.description(for: error),
                    isError: true, failureCode: ToolResponse.failureCode(completion, isError: true),
                    completion: completion)
            }
        } else {
            result = ToolResponse(
                callID: call.id, value: "Unknown tool: \(call.path)", isError: true, failureCode: .unknownTool)
        }
        guard let result else { return nil }
        if Task.isCancelled, result.completion?.hasExecutionFailure == true { return result }
        try Task.checkCancellation()
        if AgentToolFeedbackDelivery.returnsToCaller { return result }
        if envelope.roundID == nil, descriptor?.directResultPolicy == .completionOnly { return result }
        let failure: String?
        do {
            try await feedback.deliverToolResult(
                result.agentResult(roundID: envelope.roundID, invocation: snapshot),
                owner: owner, envelope: envelope)
            failure = nil
        } catch {
            try Task.checkCancellation()
            failure = String(describing: error)
        }
        return ToolResponse(
            callID: result.callID, value: result.value, isError: result.isError, deliveryFailure: failure,
            failureCode: result.failureCode, completion: result.completion)
    }
}
