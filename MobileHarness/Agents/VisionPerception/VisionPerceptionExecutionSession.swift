import AgentCore
import Foundation
import FunctionContracts
import Gateway

/// Role-owned output pump and capture cleanup. UI owns request receipts.
public actor VisionPerceptionExecutionSession {
    public nonisolated let agent: VisionPerceptionAgent
    public private(set) var cleanupFailure: AgentFailure?
    private var registeredForCleanup = false
    private let manager: AgentManager
    private let output: AgentOutputRouter
    private var outputBinding: AgentOutputBinding?
    private let report: @Sendable (String) async -> Void
    private var started = false
    private var closed = false
    private var pump: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var starting: Task<Void, Error>?
    public init(
        manager: AgentManager, output: AgentOutputRouter, agent: VisionPerceptionAgent,
        report: @escaping @Sendable (String) async -> Void = { _ in }
    ) {
        self.manager = manager
        self.output = output
        self.agent = agent
        self.report = report
    }
    public func prepareForInteraction() async throws { try await prepare() }
    func boundOutput() throws -> AgentOutputBinding {
        guard let outputBinding else { throw CommunicationError.scopeClosed }
        return outputBinding
    }
    private func prepare() async throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        if started { return }
        if let starting {
            try await starting.value
            return
        }
        let task = Task {
            try await manager.register(agent)
            registeredForCleanup = true
            do {
                try Task.checkCancellation()
                let bound = try await output.bindOutput(for: agent)
                outputBinding = bound
                await agent.bindUIExecution(bound.execution)
                try await manager.start(.visionPerception)
                guard !closed else { throw CommunicationError.scopeClosed }
                started = true
                pump = Task.detached { [agent] in
                    do {
                        try await IndependentOutputWorkflow.consumeOutputs(
                            agent.outputs, publicationChannels: agent.descriptor.publicationChannels
                        ) { envelope in
                            await self.consume(envelope)
                        }
                    } catch is CancellationError {} catch {
                        await self.report("VisionPerception output transport stopped: \(error)")
                    }
                }
            } catch {
                let original = error
                await removeRegistration()
                if let cleanupFailure {
                    throw AgentFailure(
                        component: "visionPerception", operation: "start",
                        underlying: original, cleanupErrors: [cleanupFailure])
                }
                throw original
            }
        }
        starting = task
        do {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            starting = nil
            throw error
        }
        starting = nil
    }
    private func consume(_ envelope: OutputEnvelope) async {
        guard !closed, envelope.source == .visionPerception else { return }
        do {
            let binding = try boundOutput()
            if case .toolCall = envelope.output {
                _ = try await agent.executeCameraTool(envelope, using: binding.execution)
            } else {
                _ = try await binding.route(envelope)
            }
        } catch {
            await report("VisionPerception output failed: \(error)")
        }
    }
    public func finishCapture(sessionID: String) async {
        do { try await output.cancel(sessionID: sessionID) } catch {
            await report("Camera capture cleanup failed: \(error)")
        }
    }
    private func removeRegistration() async {
        guard registeredForCleanup else { return }
        do {
            await agent.finishPresentation()
            try await manager.remove(.visionPerception)
            registeredForCleanup = false
        } catch {
            cleanupFailure = AgentFailure(
                component: "visionPerception", operation: "stop",
                underlying: error, code: .cleanupFailed)
        }
    }
    public func shutdown() async {
        if let closing { return await closing.value }
        closed = true
        let task = Task {
            starting?.cancel()
            _ = await starting?.result
            if registeredForCleanup { await removeRegistration() }
            pump?.cancel()
            await pump?.value
            pump = nil
        }
        closing = task
        await task.value
    }
}
public enum CameraIntentFailure: Error, Sendable, LocalizedError {
    case execution(OutputExecutionResult)
    public var errorDescription: String? {
        switch self {
        case .execution(let result):
            if case .report(let report)? = result.tool?.completion, let message = report.failureDescription {
                return String(message.prefix(512))
            }
            return String((result.failure ?? result.tool?.value ?? "Camera operation failed").prefix(512))
        }
    }
}
