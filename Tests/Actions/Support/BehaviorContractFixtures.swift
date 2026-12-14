import AgentCore
import Agents
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import StorageCore
import UI

@testable import Actions

// Test callers explicitly cross the same validated Gateway boundary as production.
extension FunctionInvocation {
    init(envelope: OutputEnvelope) throws {
        guard case .actionCall(let call) = envelope.output else { throw ActionExecutionError.invalidInvocation }
        self.init(call: call.functionRequest, context: envelope.executionContext, executionID: UUID().uuidString)
    }
    init(source: AgentID, input: AgentInput, call: ActionCall, sequence: UInt64 = 0) {
        self.init(
            call: call.functionRequest,
            context: OutputEnvelope(
                source: source, context: input.context,
                output: .actionCall(call), sequence: sequence, taskScope: input.taskScope
            ).executionContext,
            executionID: UUID().uuidString)
    }
}
extension ActionExecutionEngine {
    @discardableResult func enqueueFixture(invocation: ScheduledAction) async throws -> String {
        let request =
            try invocation.owner.map { invocation.usingRootChannel(try acquireRootChannel(for: $0)) } ?? invocation
        return try await enqueue(invocation: request)
    }
}
extension ChannelScheduler {
    @discardableResult func enqueueFixture(invocation: ScheduledAction) async throws -> String {
        let request =
            try invocation.owner.map { invocation.usingRootChannel(try acquireRootChannel(for: $0)) } ?? invocation
        return try await enqueue(invocation: request)
    }
    func finish(scope: ExecutionScope, source: AgentID) async throws {
        try await finish(scope: scope, source: .host(source.rawValue))
    }
    func cancel(scope: ExecutionScope, source: AgentID) async {
        await cancel(scope: scope, source: .host(source.rawValue))
    }
    func cancel(agent: AgentID, incarnation: String, sessionID: String? = nil) async {
        await cancel(endpoint: agent.rawValue, incarnation: incarnation, sessionID: sessionID)
    }
    @discardableResult func enqueue(invocation: any FunctionInput) async throws -> String {
        try await enqueue(invocation: ScheduledAction(envelope: invocation.testEnvelope))
    }
}
extension FunctionInput {
    var testEnvelope: OutputEnvelope {
        OutputEnvelope(
            source: AgentID(rawValue: context.source),
            context: (AgentInput(
                id: context.inputID, sessionID: context.sessionID, payload: .event("test"),
                turn: context.correlationID.flatMap { id in
                    context.ordinal.map { AgentTurn(id: id, ordinal: $0) }
                })).context,
            output: .actionCall(
                ActionCall(
                    actionPath: .init(
                        domain: call.actionPath.domain, module: call.actionPath.module,
                        function: call.actionPath.function), parameters: call.parameters)),
            sequence: context.sequence)
    }
}
extension FunctionExecutor {
    func execute(_ invocation: ScheduledAction) async throws -> ActionCompletion {
        try await execute(invocation.execution)
    }
}
extension ActionBinding {
    init(
        path: ActionIdentifier, displayName: String, kind: Kind, completion: String, resources: Set<ResourceID>,
        handler: @escaping ActionHandler
    ) {
        self.init(
            path: path, displayName: displayName,
            kind: kind,
            completion: completion,
            resources: Set(resources.map { ActionResource(rawValue: $0.rawValue) }),
            handler: handler)
    }
    init(
        path: ActionIdentifier, displayName: String, kind: Kind, completion: String, resources: Set<ResourceID>,
        completing: @escaping ActionCompletionHandler
    ) {
        self.init(
            path: path, displayName: displayName,
            kind: kind,
            completion: completion,
            resources: Set(resources.map { ActionResource(rawValue: $0.rawValue) }),
            completing: completing)
    }
}
extension DirectFixture {
    func execute(_ call: NodeInvocation, envelope: OutputEnvelope) async throws -> ToolResponse? {
        try await execute(call, context: envelope.executionContext)
    }
}
extension FunctionInvocation {
    init(call: NodeInvocation, envelope: OutputEnvelope) {
        self.init(tool: call, context: envelope.executionContext)
    }
}

extension FunctionInvocation {
    init(call: NodeInvocation, context: ActionExecutionContext) {
        self.init(tool: call, context: context)
    }
}

struct ScheduledFunctionFixture: FixtureRoutes {
    let definitions: [ActionBinding]
    init(_ module: any CapabilityModule) {
        definitions = module.definitions.map { ActionBinding(function: $0) }
    }
}

extension ScheduledAction {
    init(source: AgentID, input: AgentInput, call: ActionCall, sequence: UInt64 = 0, executionID: String) {
        let envelope = OutputEnvelope(
            source: source, context: input.context, output: .actionCall(call), sequence: sequence,
            taskScope: input.taskScope)
        // Parser/Agent construction has validated the Channel; error is surfaced by enqueue for external calls.
        self = Self.validatedFixture(envelope: envelope.schedulingEnvelope, call: call, executionID: executionID)
    }
    private static func validatedFixture(envelope: ExecutionEnvelope, call: ActionCall, executionID: String) -> Self {
        // Kept out of production API after test callers migrate to the throwing initializer.
        do {
            return try Self(
                envelope: envelope, call: call.functionRequest,
                executionID: executionID)
        } catch { preconditionFailure("Invalid scheduled invocation: \(error)") }
    }
}

// Test-only partial hosts select real instance Node functions, not production compatibility modules.
/// Each fixture installs the Actions bound by its real NexArm App ports.
struct NexArmGestureModule: CapabilityModule {
    private let perform: @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void
    init(perform: @escaping @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void) {
        self.perform = perform
    }
    var definitions: [ActionFunction] {
        NexArmActionApp(
            gestures: ArmGestures(perform: perform),
            motion: NexArmMotion(perform: perform, move: { _, _ in throw ActionExecutionError.invalidInvocation })
        ).definitions.filter { $0.path.function != "shakeBase" }
    }
}
struct NexArmBaseModule: CapabilityModule {
    private let move: @Sendable (Int, any FunctionInput) async throws -> Void
    init(move: @escaping @Sendable (Int, any FunctionInput) async throws -> Void) { self.move = move }
    var definitions: [ActionFunction] {
        NexArmActionApp(
            motion: NexArmMotion(perform: { _, _ in throw ActionExecutionError.invalidInvocation }, move: move)
        )
        .definitions.filter { $0.path.function == "shakeBase" }
    }
}

struct NexArmTrackingModule: CapabilityModule {
    private let aim: @Sendable (Double, Double, any FunctionInput) async throws -> Void
    init(aim: @escaping @Sendable (Double, Double, any FunctionInput) async throws -> Void) { self.aim = aim }
    var definitions: [ActionFunction] { NexArmActionApp(tracking: NexArmTracking(send: aim)).definitions }
}

/// Typed effect substitutes for instance Node tests. Unconfigured effects fail explicitly.
struct ClosureExpressionPort: ExpressionPresentationCapability {
    func setReplyWaiting(_ enabled: Bool, requestID: String, invocation: any FunctionInput) async throws {
        throw ActionExecutionError.invalidInvocation
    }
    var onPresent: @Sendable (UIActions.Emotion, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onRestore: @Sendable (any FunctionInput) async throws -> Void = { _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onSet: @Sendable (UIActions.Emotion, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        try await onPresent(emotion, invocation)
    }
    func restoreExpression(invocation: any FunctionInput) async throws { try await onRestore(invocation) }
    func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        try await onSet(emotion, invocation)
    }
}
struct ClosureAvatarUpdates: AvatarPresentationCapability {
    var onText: @Sendable (String, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onTranscript: @Sendable (String, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onFinish: @Sendable (any FunctionInput) async throws -> Void = { _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onBegin: @Sendable (any FunctionInput) async throws -> Void = { _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onGaze: @Sendable (UIActions.Gaze, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onVoiceState: @Sendable (UIActions.VoiceState, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    func present(_ text: String, invocation: any FunctionInput) async throws { try await onText(text, invocation) }
    func presentTranscript(_ text: String, invocation: any FunctionInput) async throws {
        try await onTranscript(text, invocation)
    }
    func finishTranscript(invocation: any FunctionInput) async throws { try await onFinish(invocation) }
    func beginReplyTurn(invocation: any FunctionInput) async throws { try await onBegin(invocation) }
    func present(_ target: UIActions.Gaze, invocation: any FunctionInput) async throws {
        try await onGaze(target, invocation)
    }
    func presentVoiceState(_ state: UIActions.VoiceState, invocation: any FunctionInput) async throws {
        try await onVoiceState(state, invocation)
    }
}
struct ClosureFeedbackPort: UIFeedbackCapability {
    var onCue: @Sendable (UIActions.CueRequest, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    var onHaptic: @Sendable (UIActions.HapticRequest, any FunctionInput) async throws -> Void = { _, _ in
        throw ActionExecutionError.invalidInvocation
    }
    func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws {
        try await onCue(request, invocation)
    }
    func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws {
        try await onHaptic(request, invocation)
    }
}
struct UnusedProviderSettings: ProviderSettingsCapability {
    func restoreSettings(requestID: String, sessionID: String) async throws {
        throw ActionExecutionError.invalidInvocation
    }
    func saveSettings(requestID: String, sessionID: String) async throws {
        throw ActionExecutionError.invalidInvocation
    }
}
struct UnusedResourceInventory: ModelResourceInventoryCapability {
    func snapshotResources() async throws -> [ModelResourceFact] { throw ActionExecutionError.invalidInvocation }
}

struct ClosurePosePort: PosePresentationCapability {
    let apply: @Sendable (Actions.PoseOverlay) async throws -> Void
    func present(_ overlay: Actions.PoseOverlay, sessionID: String) async throws {
        try await apply(overlay)
    }
}

typealias ActionValueHandler = @Sendable (any FunctionInput) async throws -> String

// Synthetic functions for scheduler and isolated direct invocation tests.
extension ActionBinding {
    var handler: ActionCompletionHandler { function.handler }
    var timeout: Duration { function.timeout }
    var resources: Set<ActionResource> { function.resources }
    var completion: String { function.completion }
    init(
        path: ActionIdentifier, displayName: String, kind: Kind, completion: String,
        protocols: Set<CallProtocol> = [.action], executionPolicy: ExecutionPolicy = .scheduled,
        directResultPolicy: DirectResultPolicy = .completionOnly,
        resources: Set<ActionResource> = [], timeout: Duration? = nil,
        resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
        dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil,
        handler: @escaping ActionHandler
    ) {
        self.init(
            path: path, displayName: displayName, kind: kind, completion: completion,
            protocols: protocols, executionPolicy: executionPolicy,
            directResultPolicy: directResultPolicy, resources: resources,
            timeout: timeout,
            resolvingResources: resolvingResources, dynamicTimeout: dynamicTimeout,
            completing: { invocation in
                try await handler(invocation)
                return .completed
            })
    }
    init(
        path: ActionIdentifier, displayName: String, kind: Kind, completion: String,
        protocols: Set<CallProtocol> = [.action], executionPolicy: ExecutionPolicy = .scheduled,
        directResultPolicy: DirectResultPolicy = .completionOnly,
        resources: Set<ActionResource> = [], timeout: Duration? = nil,
        resolvingResources: (@Sendable (FunctionRequest) throws -> Set<ActionResource>)? = nil,
        dynamicTimeout: (@Sendable (FunctionRequest) throws -> ActionExecutionBudget)? = nil,
        completing: @escaping ActionCompletionHandler
    ) {
        self.init(
            function: ActionFunction(
                path: path, displayName: displayName, kind: kind, completion: completion,
                resources: resources, timeout: timeout,
                resolvingResources: resolvingResources, dynamicTimeout: dynamicTimeout, completing: completing),
            protocols: protocols, executionPolicy: executionPolicy, directResultPolicy: directResultPolicy)
    }
    init(
        path: String, displayName: String? = nil, resources: Set<ActionResource> = [], timeout: Duration? = nil,
        handler: @escaping ActionValueHandler
    ) {
        self.init(
            path: Self.address(path), displayName: displayName ?? path, kind: .finite,
            completion: "Return after joined execution.",
            protocols: [.tool], executionPolicy: .direct, directResultPolicy: .returning,
            resources: resources,
            timeout: timeout, completing: { .value(try await handler($0)) })
    }
    init(
        path: String, displayName: String? = nil, resources: Set<ActionResource> = [], timeout: Duration? = nil,
        completing: @escaping ActionHandler
    ) {
        self.init(
            path: Self.address(path), displayName: displayName ?? path, kind: .finite,
            completion: "Complete after joined execution.",
            protocols: [.tool], executionPolicy: .direct, resources: resources,
            timeout: timeout, handler: completing)
    }
    private static func address(_ path: String) -> ActionIdentifier {
        ActionIdentifier(path: path) ?? .init(domain: "", module: "", function: path)
    }
}
