import Foundation

public enum SpeechActions {}

extension SpeechActions {

    public struct ListeningPolicy: Encodable, Sendable {
        public let enabled: Bool
        public let paused: Bool
        public let revision: UInt64
        package let committedAt = ContinuousClock.now
        private enum CodingKeys: String, CodingKey { case enabled, paused, revision }
        public init(enabled: Bool, paused: Bool, revision: UInt64) {
            self.enabled = enabled
            self.paused = paused
            self.revision = revision
        }
    }

    public struct ListeningFeedback: Sendable, Equatable {
        public let cue: UIActions.CueRequest
        public let haptic: UIActions.HapticRequest
        public init(cue: UIActions.CueRequest, haptic: UIActions.HapticRequest) {
            self.cue = cue
            self.haptic = haptic
        }
    }
}

public enum SpeechActionError: Error { case missingAudio, listeningUnavailable, speakingDisabled }

public struct SpeakingPolicySnapshot: Codable, Sendable, Equatable {
    public let enabled: Bool
    public let wakeCondition: String?

    public init(enabled: Bool, wakeCondition: String?) {
        self.enabled = enabled
        self.wakeCondition = wakeCondition
    }
}

/// The shared field owns exactly one playback slot. It never retains the directory or the Assistant.
@MainActor package final class SpeechGate {
    package typealias Effect = @Sendable (SpeakingPolicySnapshot, any FunctionInput) async throws -> Void
    private weak var receiver: (any Actor)?
    private var callback: Effect?
    private weak var cell: StateCell<SpeakingPolicySnapshot>?
    private var transitioning = false
    private var active: Task<Void, any Error>?
    package private(set) var hasCommitted = false

    private init(cell: StateCell<SpeakingPolicySnapshot>) { self.cell = cell }

    package func bind(_ receiver: any Actor, effect: @escaping Effect) throws {
        guard self.receiver == nil || self.receiver === receiver else { throw ActionHostError.scopeClosed }
        self.receiver = receiver
        callback = effect
    }

    package func unbind(_ receiver: any Actor) {
        guard self.receiver === receiver else { return }
        self.receiver = nil
        callback = nil
    }

    package func play(_ operation: @escaping @Sendable () async throws -> Void) async throws {
        try Task.checkCancellation()
        guard let cell else { throw NodeError.staleReference }
        guard !transitioning, cell.value.enabled else { throw SpeechActionError.speakingDisabled }
        guard active == nil else { throw ActionExecutionError.invalidInvocation }
        let task = Task { try await operation() }
        active = task
        defer { active = nil }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    package func change<N>(
        _ state: ActionStateContext, key: StateKey<N, SpeakingPolicySnapshot>,
        project: (SpeakingPolicySnapshot) -> SpeakingPolicySnapshot
    ) async throws -> SpeakingPolicySnapshot? {
        let input = try state.input()
        guard let cell, let directory = input.stateDirectory,
            try Self.installed(in: directory, key: key) === self
        else { throw NodeError.staleReference }
        guard !transitioning else { throw ActionExecutionError.invalidInvocation }
        let next = project(cell.value)
        guard next != cell.value else {
            hasCommitted = true
            return nil
        }
        transitioning = true
        defer { transitioning = false }
        if !next.enabled, let active {
            active.cancel()
            _ = await active.result
        }
        if receiver != nil { try await callback?(next, input) }
        try state.update(key) { $0 = next }
        hasCommitted = true
        return next
    }

    package static func installed<N>(in directory: ActionCapabilityDirectory, key: StateKey<N, SpeakingPolicySnapshot>)
        throws -> SpeechGate?
    {
        let field: BoundAppState
        do { field = try directory.state(key.path) } catch ActionStateObservationError.unknownState { return nil }
        guard field.scope == .shared, field.field != nil else { return nil }
        let cell: StateCell<SpeakingPolicySnapshot> = try directory.sharedDomain.cell(key.path) {
            throw NodeError.unavailable
        }
        if let gate = cell.runtime as? SpeechGate { return gate }
        let gate = SpeechGate(cell: cell)
        cell.runtime = gate
        return gate
    }
}
