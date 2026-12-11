import Foundation
import FunctionContracts
import PlatformKit
import Synchronization
import UI

@MainActor public final class AudioDetectionPresentation {
    private let state: any AudioDetectionPresenting
    private let endpoint: any AudioDetectionRunning
    private let wakeEndpoint: (any AudioDetectionRunning)?
    private let keywordEndpoint: (any AudioDetectionRunning)?
    private var task: Task<Void, any Error>?
    private var readiness: AudioDetectionReadiness?
    public init(
        state: any AudioDetectionPresenting, endpoint: any AudioDetectionRunning,
        keywordEndpoint: (any AudioDetectionRunning)? = nil, wakeEndpoint: (any AudioDetectionRunning)? = nil
    ) {
        self.state = state
        self.endpoint = endpoint
        self.wakeEndpoint = wakeEndpoint
        self.keywordEndpoint = keywordEndpoint
    }
    /// The tool acknowledges the first microphone frame. The capture remains owned here until stopped.
    public func start(readiness: AudioDetectionReadiness) async throws {
        try Task.checkCancellation()
        let scope = Task {
            defer { readiness.finish() }
            try Task.checkCancellation()
            guard readiness.isActive else { throw CancellationError() }
            try await run(readiness: readiness)
        }
        readiness.bindStop {
            scope.cancel()
            _ = await scope.result
        }
        try await withTaskCancellationHandler {
            for await _ in readiness.events {
                try Task.checkCancellation()
                return
            }
            try await scope.value
            throw AudioDetectionError.captureEnded
        } onCancel: {
            scope.cancel()
        }
    }

    public func run(readiness: AudioDetectionReadiness) async throws {
        guard task == nil else { throw AudioDetectionError.busy }
        let endpoint = readiness.wakeName ? wakeEndpoint : readiness.keywordTest ? keywordEndpoint : self.endpoint
        guard let endpoint else { throw AudioDetectionError.keywordModelNotReady }
        try state.requirePresentation()
        var initial = AudioDetectionSnapshot()
        initial.wakeNameRecording = readiness.wakeName
        initial.keywordTest = readiness.keywordTest
        state.present(.snapshot(initial))
        state.present(.error(nil))
        state.present(.phase(.preparing))
        self.readiness = readiness
        let operation = Task { [state, endpoint] in
            let refresh = Task {
                do {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .milliseconds(100))
                        try Task.checkCancellation()
                        state.refresh()
                    }
                } catch {}
            }
            var failure: (any Error)?
            do {
                try await endpoint.run { snapshot in
                    guard readiness.isActive, state.isPresentationAvailable, !Task.isCancelled else { return }
                    var snapshot = snapshot
                    snapshot.wakeNameRecording = readiness.wakeName
                    snapshot.keywordTest = readiness.keywordTest
                    state.present(.snapshot(snapshot))
                    state.refresh()
                    if snapshot.capturedAt != nil {
                        state.present(.phase(.running))
                        readiness.ready()
                    }
                }
                try Task.checkCancellation()
                state.present(.phase(.finished))
            } catch {
                failure = error
                if error is CancellationError {
                    state.present(.phase(.stopped))
                } else {
                    state.present(
                        .error(
                            state.snapshot.permissionGranted == false
                                ? "Allow microphone access in Settings."
                                : (readiness.keywordTest ? error.localizedDescription : "Detection failed")))
                    state.present(.phase(.failed))
                }
            }
            refresh.cancel()
            await refresh.value
            state.present(.level(0))
            state.clearDirection()
            readiness.finish()
            if let failure { throw failure }
        }
        task = operation
        defer {
            task = nil
            self.readiness = nil
        }
        try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            readiness.cancel()
            operation.cancel()
        }
    }
    public func stopAndWait() async {
        guard let task else { return }
        readiness?.cancel()
        state.present(.phase(.stopping))
        state.present(.level(0))
        state.clearDirection()
        task.cancel()
        _ = await task.result
    }
}
