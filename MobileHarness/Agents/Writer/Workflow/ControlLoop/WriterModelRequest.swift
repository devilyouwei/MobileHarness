import AgentCore
import Foundation
import ModelKit
import UI

/// Identity and phase of an actual model request, used by Writer presentation.
public struct WriterRequestProgress: Codable, Sendable, Equatable {
    public let inputID: String
    public let number: Int
    public let phase: String
    public let attempt: Int
    public let path: String?
    public init(inputID: String, number: Int, phase: String, attempt: Int, path: String? = nil) {
        self.inputID = inputID
        self.number = number
        self.phase = phase
        self.attempt = attempt
        self.path = path
    }
}

/// Model request dispatch, bounded retry and request recording for the control loop.
extension WriterControlLoop {
    struct Response {
        var text = ""
        var calls: [ChatToolCall] = []
    }
    /// Sends the conversation followed by one dynamic System message: the editor and workspace State sections, then
    /// the runtime notices. A failed attempt is retried with a `retry` notice instead of extra conversation messages.
    func control(
        _ request: ChatRequest, dynamic: [String], runtime: WriterRuntimeState, domain: String?,
        progress: @escaping @Sendable (String) async -> Void
    ) async throws -> Response {
        var runtime = runtime
        for attempt in 1...WriterRecovery.attempts {
            do {
                let sections = dynamic + (try runtime.section().map { [$0] } ?? [])
                let next = try ChatRequest(
                    messages: request.messages
                        + (sections.isEmpty ? [] : [.init(role: .system, content: sections.joined(separator: "\n\n"))]),
                    context: request.context,
                    maximumOutputTokens: request.maximumOutputTokens, temperature: request.temperature,
                    tools: request.tools)
                return try await controlAttempt(next, attempt: attempt, domain: domain)
            } catch {
                try Task.checkCancellation()
                guard WriterRecovery.retryable(error) else { throw error }
                guard attempt < WriterRecovery.attempts else {
                    throw WriterRecoveryFailure(phase: "Control request", attempts: attempt, underlying: error)
                }
                runtime.set(.retry, try WriterRecovery.retryNotice(error, attempt: attempt))
                await milestone(.recovering)
                await progress(
                    AppLanguage(preferredLanguage: AgentPrompts.language).format(
                        "Model request failed. Retrying (%@/%@).", String(attempt + 1), String(WriterRecovery.attempts))
                )
                try await WriterRecovery.delay(attempt)
            }
        }
        throw WriterFailure.incomplete
    }
    private func controlAttempt(_ request: ChatRequest, attempt: Int, domain: String?) async throws -> Response {
        return try await recorded(request, phase: "Control request", attempt: attempt, domain: domain) {
            record, request, evidence in
            let session = try await model.chat(request)
            return try await session.withCleanup {
                return try await withTaskCancellationHandler {
                    defer { session.cancel() }
                    var response = Response()
                    var finished = false
                    for try await event in session.events {
                        evidence.record(event)
                        if let record { try await history?.event(event, id: record) }
                        try Task.checkCancellation()
                        guard !finished else {
                            if case .usage = event { continue }
                            throw WriterFailure.invalidOutput
                        }
                        switch event {
                        case .text(let text):
                            response.text += text
                        case .toolCall(let call):
                            guard response.calls.count < 8, request.tools.contains(where: { $0.name == call.name }),
                                !response.calls.contains(where: { $0.id == call.id })
                            else { throw WriterFailure.invalidOutput }
                            response.calls.append(call)
                        case .finished(let reason):
                            guard reason == .stop || reason == .toolCalls else { throw WriterFailure.incomplete }
                            finished = true
                        case .usage: break
                        }
                    }
                    guard finished else { throw WriterFailure.incomplete }
                    return response
                } onCancel: {
                    session.cancel()
                }
            }
        }
    }
    func recorded<T: Sendable>(
        _ request: ChatRequest, phase: String, attempt: Int, path: String? = nil, domain: String? = nil,
        operation: @Sendable (String?, ChatRequest, AgentModelRequestRecording) async throws -> T
    ) async throws -> T {
        let started = ContinuousClock.now
        var request = request
        let timing = ChatTiming()
        request.timing = timing
        request = request.measuringInference()
        let recordedRequest = request
        let evidence = try AgentModelRequestRecording(request)
        var id: String?
        var stage = "History write"
        do {
            id = try await history?.begin(request, phase: phase, attempt: attempt, path: path, domain: domain)
            if let id {
                request.onDispatch = { [history] in
                    if recordedRequest.metadata?.model == nil { try await history?.dispatched(id) }
                }
                request.onModelDispatch = { [history] model in try await history?.dispatched(id, model: model) }
                try await history?.recording(try evidence.snapshot(initial: true), id: id)
                request.transportCapture = evidence.transportRecorder { [history] value in
                    try await history?.recording(value, id: id)
                }
            }
            let counter = await requestCounter.next()
            let recordedProgress: WriterRequestProgress?
            if let id { recordedProgress = await history?.progress(id) } else { recordedProgress = nil }
            let fact =
                recordedProgress
                ?? WriterRequestProgress(
                    inputID: id ?? UUID().uuidString, number: counter, phase: phase, attempt: attempt, path: path)
            await requestCounter.remember(fact)
            await requestProgress(fact)
            stage = phase
            let result = try await operation(id, request, evidence)
            stage = "History save"
            if let id {
                if let metadata = recordedRequest.metadata { try await history?.metadata(metadata, id: id) }
                try await history?.recording(try evidence.snapshot(), id: id)
                try await history?.finish(id)
            }
            await diagnostics?.clear()
            return result
        } catch {
            let primary = error
            let duration = started.duration(to: .now).components
            var details = [
                "requestPhase": phase, "attempt": String(attempt), "maximumAttempts": String(WriterRecovery.attempts),
                "elapsedSeconds": String(
                    format: "%.3f", Double(duration.seconds) + Double(duration.attoseconds) / 1e18),
            ]
            details["inputID"] = id
            details["model"] = history?.modelName
            let diagnosticError: any Error =
                attempt == WriterRecovery.attempts && WriterRecovery.retryable(primary)
                ? WriterRecoveryFailure(phase: phase, attempts: attempt, underlying: primary) : primary
            let failure = WriterDiagnostics.make(diagnosticError, stage: stage, details: details)
            await diagnostics?.record(failure)
            if let id {
                do {
                    try await Task {
                        if let metadata = recordedRequest.metadata { try await history?.metadata(metadata, id: id) }
                        try await history?.recording(try evidence.snapshot(), id: id)
                        try await history?.finish(id, error: primary, diagnostic: failure)
                    }.value
                } catch {
                    throw WriterCleanupFailure(primary: primary, cleanup: error)
                }
            }
            throw primary
        }
    }
}

actor WriterRequestCounter {
    private var value = 0
    private var current: WriterRequestProgress?
    private var reported: String?
    func takeCompleted() -> WriterRequestProgress? {
        guard let current, current.inputID != reported else { return nil }
        reported = current.inputID
        return current
    }
    func remember(_ fact: WriterRequestProgress) { current = fact }
    func next() -> Int {
        value += 1
        return value
    }
}
