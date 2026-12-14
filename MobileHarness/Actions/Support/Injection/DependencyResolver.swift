import FunctionContracts
import Synchronization

/// Path values contain only the declaration and a typed factory, never a host reference.
public struct DependencyPath<Route, Value: Sendable>: Sendable {
    package let slot: DependencySlot
    let resolve: @Sendable (Route) throws -> Value
    public static var agent: AgentPaths { AgentPaths() }
    public static var gateway: GatewayPaths { GatewayPaths() }
}

public struct AgentPaths: Sendable {
    public let prompt = DependencyPath<PromptInjection, any PromptContext>(slot: .prompt) { $0 }
    public let tasks = DependencyPath<ScheduledInjection, any TaskAccess>(slot: .tasks) { scope in
        try scope.check(.tasks)
        return TaskAdapter(scope: scope)
    }
    public let speaking = DependencyPath<ScheduledInjection, any SpeakingAccess>(slot: .speaking) { scope in
        try scope.check(.speaking)
        return SpeakingAdapter(scope: scope)
    }
}

public struct GatewayPaths: Sendable {
    public let sender = DependencyPath<ScheduledInjection, any GatewayAccess>(slot: .sender) { scope in
        try scope.check(.sender)
        return SenderAdapter(scope: scope)
    }
}

public final class PromptInjection: PromptContext {
    private let transaction: Mutex<(any PromptContext)?>
    package init(_ prompt: any PromptContext) { transaction = Mutex(prompt) }
    package func invalidate() { transaction.withLock { $0 = nil } }
    private func port() throws -> any PromptContext {
        try transaction.withLock {
            guard let prompt = $0 else { throw NodeError.staleReference }
            return prompt
        }
    }
    package func require<T>(_ path: DependencyPath<PromptInjection, T>) throws -> T { try path.resolve(self) }
    public func load(_ path: String) throws { try port().load(path) }
    public func unload(_ path: String, recursive: Bool) throws { try port().unload(path, recursive: recursive) }
    public func set(_ value: String, for key: String) throws { try port().set(value, for: key) }
    public func unset(_ key: String) throws { try port().unset(key) }
}

/// Released by the generated adapter on every return, even if a handler saved a capability.
public final class ScheduledInjection: Sendable {
    private let input: Mutex<FunctionInvocation?>
    package init(_ input: any FunctionInput) { self.input = Mutex(input as? FunctionInvocation) }
    package func invalidate() { input.withLock { $0 = nil } }
    package func require<T>(_ path: DependencyPath<ScheduledInjection, T>) throws -> T { try path.resolve(self) }

    fileprivate func check(_ slot: DependencySlot) throws {
        guard let invocation = input.withLock({ $0 }) else { throw slot.missing }
        try invocation.checkDependencies([slot])
    }

    fileprivate func current() throws -> (ChannelBindings, FunctionInvocation) {
        try Task.checkCancellation()
        guard let input = input.withLock({ $0 }), let lease = input.channelLease else {
            throw NodeError.staleReference
        }
        return (try lease.snapshot(), input)
    }
}

private struct TaskAdapter: TaskAccess {
    let scope: ScheduledInjection
    func begin(goal: String, previousSummary: String?) async throws {
        let (ports, input) = try scope.current()
        guard let tasks = ports.tasks else { throw DependencySlot.tasks.missing }
        try await tasks.beginTask(goal: goal, previousSummary: previousSummary, input: input)
    }
    func finish(summary: String) async throws {
        let (ports, input) = try scope.current()
        guard let tasks = ports.tasks else { throw DependencySlot.tasks.missing }
        try await tasks.finishTask(summary: summary, input: input)
    }
}

private struct SpeakingAdapter: SpeakingAccess {
    let scope: ScheduledInjection
    func set(enabled: Bool, wakeCondition: String?) async throws {
        let (ports, input) = try scope.current()
        guard let speaking = ports.speaking else { throw DependencySlot.speaking.missing }
        try await speaking.setSpeaking(enabled: enabled, wakeCondition: wakeCondition, input: input)
        input.channelLease?.speakingEvents?.emit(.init(enabled: enabled, wakeCondition: wakeCondition))
    }
}

private struct SenderAdapter: GatewayAccess {
    let scope: ScheduledInjection
    func send(to target: String, text: String) async throws {
        let (ports, input) = try scope.current()
        guard let sender = ports.sender else { throw DependencySlot.sender.missing }
        try await sender.send(to: target, text: text, input: input)
    }
}

package enum InjectionPaths {
    package static let agent = AgentPaths()
    package static let gateway = GatewayPaths()
}
