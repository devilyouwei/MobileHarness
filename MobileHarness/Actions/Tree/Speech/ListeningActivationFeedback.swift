import ExecutionRuntime
import Foundation
import FunctionContracts

/// Bounded staged child composition. Only a successful stage permits the next native effect.
public enum ListeningActivationFeedback {
    public struct Failure: Error, Sendable, ActionReportProviding {
        public let actionReport: ActionReport
    }
    public static func run(
        invocation: any FunctionInput, configuration: SpeechActions.ListeningFeedback,
        feedback: any UIFeedbackCapability,
        prepare: @escaping @Sendable () async throws -> Void,
        capture: @escaping @Sendable () async throws -> Void
    ) async throws {
        let definitions = AvatarActionApp(feedback: FeedbackControl(feedback: feedback)).nodeFunctions
        let vibration = AvatarActionApp.Requests.vibrate(
            style: configuration.haptic.style.rawValue, intensity: configuration.haptic.intensity,
            count: configuration.haptic.count, intervalMS: configuration.haptic.intervalMS
        ).call
        let sound = AvatarActionApp.Requests.playCue(
            cue: configuration.cue.cue.rawValue, volume: configuration.cue.volume
        ).call
        guard let haptic = definitions.first(where: { $0.path == vibration.actionPath }),
            let cue = definitions.first(where: { $0.path == sound.actionPath })
        else { throw UIActions.FeedbackError.unavailable }
        func child(_ request: FunctionRequest) -> FunctionInvocation {
            FunctionInvocation(
                call: request, context: invocation.context, executionID: UUID().uuidString,
                results: ActionReportStore())
        }
        let stages: [(String, ActionComposition)] = [
            (
                "preparation",
                try ActionComposition(
                    .action("prepare", [], budget: .default) {
                        try await prepare()
                        return .completed
                    })
            ),
            (
                "capture",
                try ActionComposition(
                    .action("open", [], budget: .default) {
                        try await capture()
                        return .completed
                    })
            ),
            (
                "feedback",
                try ActionComposition(
                    .parallel([
                        .action(function: cue, invocation: child(sound)),
                        .action(function: haptic, invocation: child(vibration)),
                    ]))
            ),
        ]
        var entries: [ActionReport.Entry] = []
        for (name, composition) in stages {
            let stage = try await composition.run()
            entries += stage.entries.map {
                .init(path: name + "." + $0.path, status: $0.status, code: $0.code, details: $0.details)
            }
            var accumulated = try ActionReport(entries: entries)
            if let executionFailure = stage.executionFailure {
                accumulated = accumulated.withExecutionFailure(executionFailure, description: stage.failureDescription)
            }
            if stage.hasFailures || stage.isCancelled || Task.isCancelled {
                if Task.isCancelled, accumulated.executionFailure == nil {
                    accumulated = accumulated.withExecutionFailure(.cancelled)
                }
                try await invocation.results.record(accumulated)
                if Task.isCancelled { throw CancellationError() }
                throw Failure(actionReport: accumulated)
            }
        }
        try await invocation.results.record(ActionReport(entries: entries))
        try Task.checkCancellation()
    }
}

/// One activation-scoped waiter; native admission, failure or cancellation always retires it.
@MainActor
public final class ListeningFeedbackStart {
    private var outcome: Result<Void, any Error>?
    private var waiter: CheckedContinuation<Void, any Error>?
    public init() {}
    public func resolve(_ result: Result<Void, any Error>) {
        guard outcome == nil else { return }
        outcome = result
        let pending = waiter
        waiter = nil
        pending?.resume(with: result)
    }
    public func wait() async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            if let outcome {
                try outcome.get()
                return
            }
            guard waiter == nil else { throw UIActions.FeedbackError.unavailable }
            try await withCheckedThrowingContinuation { waiter = $0 }
            try Task.checkCancellation()
        } onCancel: {
            Task { @MainActor [self] in resolve(.failure(CancellationError())) }
        }
    }
}
