import AgentCore
import CallRuntime
import ExecutionRuntime
import FunctionContracts
import Gateway
import PlatformKit

@testable import Actions
@testable import Agents

extension FunctionInvocation {
    /// Model the bounded invocation lifetime installed by ActionsContainer for direct endpoint fixtures.
    func admittedForTest() -> Self {
        var value = self
        value.stateContext = ActionStateContext(value)
        return value
    }
}

/// Explicit implementation metadata for generic scheduler fixtures, not production registration.
func testActionRegistry(handlers: [ActionIdentifier: ActionHandler]) throws -> ScheduledFixture {
    try ScheduledFixture(
        definitions: handlers.map { path, handler in
            ActionBinding(
                path: path, displayName: "测试动作", kind: .finite, completion: "Fixture acknowledgment completed.",
                handler: handler)
        })
}

// Tests enter speech through the same argument decoder as the registered production Action.
extension SpeechPlayback {
    func play(
        _ invocation: any FunctionInput,
        using playback: @escaping @Sendable (AudioStream, any FunctionInput) async throws -> Void
    ) async throws {
        try await SpeechPlaybackOperation.play(invocation: invocation) { id, invocation in
            guard case .cached(let id) = id else { throw SpeechActionError.missingAudio }
            try await self.play(audioID: id, invocation: invocation, using: playback)
        }
    }
}

protocol FixtureRoutes: Sendable { var definitions: [ActionBinding] { get } }
struct FixtureProjection: FixtureRoutes { let definitions: [ActionBinding] }
extension FixtureRoutes {
    var actions: FixtureProjection { .init(definitions: definitions.filter { $0.protocols.contains(.action) }) }
    var tools: FixtureProjection { .init(definitions: definitions.filter { $0.protocols.contains(.tool) }) }
}
struct FixtureCatalog: FixtureRoutes {
    let definitions: [ActionBinding]
    init(definitions: [ActionBinding]) throws {
        _ = try FunctionRegistry(definitions: definitions.map(\.function))
        _ = try ActionBinding.grouped(definitions)
        self.definitions = definitions
    }
}

struct ScheduledFixture: Sendable {
    let functions: FunctionRegistry
    let bindings: [ActionBinding]
    init() {
        functions = .init()
        bindings = []
    }
    init(installed: BehaviorAssembly) {
        functions = installed.functions
        bindings = installed.bindings.filter { $0.protocols.contains(.action) }
    }
    init(modules: [any CapabilityModule]) throws {
        try self.init(definitions: CapabilityCatalog(modules: modules).definitions.map { ActionBinding(function: $0) })
    }
    init(modules: [any FixtureRoutes], functions: FunctionRegistry? = nil) throws {
        guard modules.count <= FunctionContractLimits.catalogModules else {
            throw ActionExecutionError.definitionCapacityExceeded
        }
        try self.init(definitions: modules.flatMap(\.definitions), functions: functions)
    }
    init(definitions: [ActionBinding], functions: FunctionRegistry? = nil) throws {
        for binding in definitions where !binding.protocols.contains(.action) {
            throw ActionExecutionError.invalidDefinition(binding.path)
        }
        let store = try functions ?? FunctionRegistry(definitions: definitions.map(\.function))
        self.init(installed: try BehaviorAssembly(bindings: definitions, functions: store, appStates: []))
    }
    func definition(for path: ActionIdentifier) throws -> ActionBinding {
        guard let binding = bindings.first(where: { $0.path == path }) else {
            throw ActionExecutionError.missingHandler(path)
        }
        return binding
    }
    func handler(for path: ActionIdentifier) throws -> ActionCompletionHandler { try definition(for: path).handler }
}
extension FunctionExecutor {
    init(registry: ScheduledFixture) { self.init(registry: registry.functions) }
}
enum FixtureRouteError: Error, Equatable {
    case invalidDefinition(String)
    case queueFull, duplicateHandler
}

/// Mutable test handlers for isolated hosts. Installed functions always use the production executor.
actor DirectFixture {
    private var routes: [String: ActionBinding] = [:]
    init() {}
    init(installed: BehaviorAssembly) {
        for route in installed.bindings where route.protocols.contains(.tool) { routes[route.path.description] = route }
    }
    init(modules: [any CapabilityModule]) throws {
        try self.init(modules: [
            FixtureProjection(
                definitions: CapabilityCatalog(modules: modules).definitions.map {
                    ActionBinding(function: $0, protocols: [.tool], executionPolicy: .direct)
                })
        ])
    }
    init(modules: [any FixtureRoutes], functions: FunctionRegistry? = nil) throws {
        guard modules.count <= FunctionContractLimits.catalogModules else { throw FixtureRouteError.queueFull }
        for binding in modules.flatMap(\.definitions) {
            let function = try functions?.definition(for: binding.path) ?? binding.function
            try Self.insert(
                ActionBinding(
                    function: function, protocols: binding.protocols, executionPolicy: binding.executionPolicy,
                    directResultPolicy: binding.directResultPolicy), into: &routes)
        }
    }
    private static func insert(_ binding: ActionBinding, into routes: inout [String: ActionBinding]) throws {
        let path = binding.path
        guard routes.count < FunctionContractLimits.catalogFunctions else { throw FixtureRouteError.queueFull }
        guard routes[path.description] == nil else { throw FixtureRouteError.duplicateHandler }
        guard case .direct = binding.executionPolicy, binding.protocols.contains(.tool),
            (try? binding.validate()) != nil
        else {
            throw FixtureRouteError.invalidDefinition(path.domain.isEmpty ? path.function : path.description)
        }
        routes[path.description] = binding
    }
    func register(
        _ name: String, resources: Set<ActionResource> = [], timeout: Duration? = nil,
        handler: @escaping ActionValueHandler
    ) throws {
        try Self.insert(.init(path: name, resources: resources, timeout: timeout, handler: handler), into: &routes)
    }
    func registerCompletion(
        _ name: String, resources: Set<ActionResource> = [], timeout: Duration? = nil, handler: @escaping ActionHandler
    ) throws {
        try Self.insert(.init(path: name, resources: resources, timeout: timeout, completing: handler), into: &routes)
    }
    func bindings() -> [ActionBinding] { Array(routes.values) }
    func handler(for path: String) -> ActionBinding? { routes[path] }
    func resources(for path: String) -> Set<ActionResource> { routes[path]?.resources ?? [] }
    func resources(for call: NodeInvocation) throws -> Set<ActionResource> {
        try routes[call.path]?.requiredResources(for: call.functionRequest) ?? []
    }
    func timeout(for call: NodeInvocation) throws -> Duration? {
        try routes[call.path]?.function.executionBudget(for: call.functionRequest).timeout
    }
    nonisolated func execute(
        _ call: NodeInvocation, context: ActionExecutionContext, returning: Bool = false,
        attachment: (any Sendable)? = nil
    ) async throws -> ToolResponse? {
        try Task.checkCancellation()
        guard let route = await handler(for: call.path) else {
            return ToolResponse(
                callID: call.id, value: "Unknown tool: \(call.path)", isError: true, failureCode: .unknownTool)
        }
        do {
            let invocation = FunctionInvocation(tool: call, context: context, attachment: attachment).admittedForTest()
            defer { invocation.stateContext?.close() }
            let value = try await FunctionExecutor.perform(invocation, definition: route.function)
            if !value.hasExecutionFailure { try Task.checkCancellation() }
            return try ToolResponse.response(
                value, policy: returning ? .returning : route.directResultPolicy, callID: call.id)
        } catch {
            let report = ActionReport.failureReport(for: error)
            if !report.hasFailures { try Task.checkCancellation() }
            let value = ActionCompletion.report(report)
            return ToolResponse(
                callID: call.id, value: report.failureDescription ?? ActionReport.description(for: error),
                isError: true, failureCode: ToolResponse.failureCode(value, isError: true), completion: value)
        }
    }
}
extension BehaviorAssembly {
    var actions: ScheduledFixture { ScheduledFixture(installed: self) }
    var tools: DirectFixture { DirectFixture(installed: self) }
    var toolPaths: Set<String> { Set(bindings.filter { $0.protocols.contains(.tool) }.map { $0.path.description }) }
    init(
        actionModules: [any FixtureRoutes], toolModules: [any FixtureRoutes], functions: FunctionRegistry? = nil,
        appStates: [BoundAppState] = []
    ) throws {
        let routes =
            actionModules.flatMap(\.definitions).map { $0.exposed(as: [.action]) }
            + toolModules.flatMap(\.definitions).map { $0.exposed(as: [.tool]) }
        try self.init(
            bindings: routes, functions: functions ?? FunctionRegistry(definitions: routes.map(\.function)),
            appStates: appStates)
    }
}
