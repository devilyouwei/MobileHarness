import AgentCore
import Foundation
import FunctionContracts
import Gateway
import UI

/// Role registration and protected output ownership; UI requests are consumed by the Agent.
public actor MemoryExecutionSession {
    public nonisolated let agent: MemoryAgent
    public private(set) var cleanupFailure: AgentFailure?
    private let manager: AgentManager
    private let output: AgentOutputRouter
    private var starting: Task<Void, Error>?
    private var pump: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var started = false
    private var registered = false
    private var closed = false
    public private(set) var lastExecutionFailure: String?

    public init(manager: AgentManager, output: AgentOutputRouter, agent: MemoryAgent) {
        self.manager = manager
        self.output = output
        self.agent = agent
    }
    public func prepareForInteraction() async throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        if started { return }
        if let starting { return try await starting.value }
        let operation = Task {
            try await manager.register(agent)
            registered = true
            do {
                try Task.checkCancellation()
                let binding = try await output.bindOutput(for: agent)
                await agent.bindExecution(binding.execution)
                try await manager.start(.memory)
                try Task.checkCancellation()
                guard !closed else { throw CommunicationError.scopeClosed }
                started = true
                pump = Task {
                    for await envelope in agent.outputs {
                        do {
                            let result =
                                if case .toolCall = envelope.output {
                                    try await agent.executeHistoryOutput(envelope, using: binding.execution)
                                } else {
                                    try await binding.route(envelope)
                                }
                            if result.isError {
                                throw HistoryIntentFailure.execution(
                                    result.failure ?? result.tool?.value ?? "History operation failed")
                            }
                            if case .toolCall = envelope.output {
                                try await agent.completeFixedTask(inputID: envelope.inputID, value: result.tool?.value)
                            }
                        } catch {
                            await self.recordFailure(error)
                            do {
                                try await agent.clearPending(for: envelope.inputID)
                                try await agent.completeFixedTask(
                                    inputID: envelope.inputID, value: nil, failure: String(describing: error))
                            } catch { await self.recordFailure(error) }
                        }
                    }
                    await closeResources()
                }
            } catch {
                let original = error
                do {
                    try await manager.remove(.memory)
                    registered = false
                } catch { throw NativeCleanupFailure(errors: [original, error]) }
                throw original
            }
        }
        starting = operation
        defer { starting = nil }
        try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
        }
    }
    private func recordFailure(_ error: any Error) {
        lastExecutionFailure = String(String(describing: error).prefix(512))
    }
    public func shutdown() async {
        await closeResources()
        await pump?.value
        pump = nil
    }
    private func closeResources() async {
        if let closing { return await closing.value }
        closed = true
        let cleanup = Task {
            starting?.cancel()
            _ = await starting?.result
            if registered {
                do { try await manager.remove(.memory) } catch {
                    lastExecutionFailure = String(describing: error)
                    cleanupFailure = AgentFailure(
                        component: "memory", operation: "stop",
                        underlying: error, code: .cleanupFailed)
                }
                registered = false
            }
            pump?.cancel()
        }
        closing = cleanup
        await cleanup.value
    }
}
public enum HistoryIntentFailure: Error, Sendable {
    case execution(String)
}
