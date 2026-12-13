import struct Actions.SpeechReplySession

#if os(iOS)
    import Actions
    import FunctionContracts
    import AgentCore
    import Foundation

    /// Immutable service slices; session owners cannot reach unrelated application facilities.
    @MainActor
    struct VoiceRuntimeDependencies {
        let manager: AgentManager
        let output: AgentOutputRouter
        let reportFailure: @Sendable (String, String, any Error) -> Void
        let interactionSessionID: String
        let startInteraction: @MainActor () async throws -> Void
        let cancelReply: @MainActor () async throws -> Void
        let startSpeech: (SpeechReplySession) async throws -> Void
        let stopSpeech: () async -> Void
        let makePerception:
            (
                SpeechInputResources, any SpectrumPresenting, SpeechEventNodes
            ) async throws
                -> SpeechPerceptionAgent
    }

    /// Connection adapter only. Role containers independently own registration and output lifetime.
    @available(iOS 27, *)
    @MainActor final class VoiceInteractionBindings {
        private let runtime: VoiceRuntimeDependencies
        private let spectrum: any SpectrumPresenting
        private unowned let perception: SpeechPerceptionContainer
        init(
            runtime: VoiceRuntimeDependencies, spectrum: any SpectrumPresenting,
            perception: SpeechPerceptionContainer
        ) {
            self.runtime = runtime
            self.spectrum = spectrum
            self.perception = perception
        }
        func startInteraction() async throws { try await runtime.startInteraction() }
        func start(
            _ resources: SpeechInputResources, replies: SpeechReplySession
        ) async throws -> any VoicePerceptionHandling {
            try await runtime.startSpeech(replies)
            return try await perception.start(
                resources: resources, spectrum: spectrum, runtime: runtime, events: replies.eventNodes)
        }
        func stop() async throws {
            var errors: [any Error] = []
            do { try await perception.endSession() } catch { errors.append(error) }
            await runtime.stopSpeech()
            if let primary = errors.first {
                throw AgentFailure(
                    component: "speech", operation: "stop", underlying: primary,
                    cleanupErrors: Array(errors.dropFirst()), code: .cleanupFailed)
            }
        }
    }
#endif
