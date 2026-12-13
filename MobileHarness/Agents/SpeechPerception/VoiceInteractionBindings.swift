import struct Actions.SpeechReplySession

#if os(iOS)
    import FunctionContracts
    import AgentCore
    import Foundation
    import ModelKit
    import PlatformKit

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
        let preparePlayback: @Sendable (String, String?, String, String) async throws -> Void
        let playbackChanged: @Sendable (String, Bool, ContinuousClock.Instant) async -> Void
        let makePerception:
            (
                any SpeechRecognitionCapability, any VoiceActivityCapability, String, any AudioCaptureObserving,
                any SpectrumPresenting, any SpeechEnhancementCapability, (any KeywordSpottingCapability)?,
                (any SpeechEndpointCapability)?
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
            _ recognition: any SpeechRecognitionCapability, vad: any VoiceActivityCapability,
            enhancement: any SpeechEnhancementCapability, keywordSpotting: (any KeywordSpottingCapability)?,
            endpointConfirmation: (any SpeechEndpointCapability)?, replies: SpeechReplySession,
            input: any AudioCaptureObserving
        ) async throws -> any VoicePerceptionHandling {
            try await runtime.startSpeech(replies)
            return try await perception.start(
                recognition: recognition, vad: vad, enhancement: enhancement, keywordSpotting: keywordSpotting,
                endpointConfirmation: endpointConfirmation, input: input,
                spectrum: spectrum, runtime: runtime)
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
