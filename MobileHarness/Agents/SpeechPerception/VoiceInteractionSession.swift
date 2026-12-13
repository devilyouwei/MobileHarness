#if os(iOS)

    import Actions
    import FunctionContracts
    import Foundation
    import UI

    /// Resolves default capabilities once; consumers receive shared, managed capability instances.
    @MainActor
    @available(iOS 27, *)
    final class VoiceInteractionSession {
        private var starting: Task<Void, any Error>?
        private var started = false
        private let voiceBindings: VoiceInteractionBindings
        private let stopDiagnostic: @MainActor () async throws -> Void
        private let resources: SpeechInputResources
        private let reportSpeechFailure: @Sendable (String, String, any Error) -> Void
        public let listeningRequests: UIRequests<ListeningInput, Void>
        func startInteraction() async throws {
            if started { return }
            if let starting { return try await starting.value }
            let task = Task { [self] in
                do {
                    let replies = lifecycle.makeReplies(report: reportSpeechFailure)
                    let perception = try await voiceBindings.start(
                        resources, replies: replies)
                    try Task.checkCancellation()
                    try await lifecycle.start(perception: perception, replies: replies)
                    try await voiceBindings.startInteraction()
                    started = true
                } catch {
                    let primary = error
                    await lifecycle.shutdown()
                    do { try await voiceBindings.stop() } catch {
                        throw AgentFailure(
                            component: "speech", operation: "start", underlying: primary,
                            cleanupErrors: [error])
                    }
                    throw primary
                }
            }
            starting = task
            defer { starting = nil }
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        }
        func invalidateStartup() { starting?.cancel() }
        func suspend() async {
            _ = await starting?.result
            await detectionInvalidation?.value
            await audioDetection.stopAndWait()
            await lifecycle.stopVoiceAndWait()
        }
        func shutdown() async throws {
            starting?.cancel()
            _ = await starting?.result
            var cleanupErrors: [any Error] = []
            await detectionInvalidation?.value
            await audioDetection.stopAndWait()
            await lifecycle.stopVoiceAndWait()
            do { try await voiceBindings.stop() } catch { cleanupErrors.append(error) }
            started = false
            do { try await stopDiagnostic() } catch { cleanupErrors.append(error) }
            if !cleanupErrors.isEmpty { throw NativeCleanupFailure(errors: cleanupErrors) }
        }
        let lifecycle: any AgentVoiceLifecycle
        public let conversation: ConversationState
        public let diagnostic: any SpeechDiagnosticControlling
        public let diagnosticState: SpeechDiagnosticState
        public let audioDetectionState: AudioDetectionState
        let audioDetection: any AgentDetectionControl
        public let detectionRequests: UIRequests<AudioDetectionInput, Void>

        private var detectionInvalidation: Task<Void, Never>?
        func invalidateDetection() {
            guard detectionInvalidation == nil else { return }
            detectionInvalidation = Task { [self] in
                await audioDetection.stopAndWait()
                detectionInvalidation = nil
            }
        }
        #if DEBUG
            public let validateVoiceModels: @Sendable () async throws -> String
        #endif

        init(
            home: UIHomeContainer, diagnostics: UIDiagnosticsContainer,
            resources: SpeechInputResources, warmVAD: @escaping @Sendable () async throws -> Void,
            warmWake: @escaping @Sendable () async throws -> Void,
            reportSpeechFailure: @escaping @Sendable (String, String, any Error) -> Void,
            runtime: AgentRuntime,
            perceptionContainer: SpeechPerceptionContainer,
            progress: @MainActor (String) -> Void
        ) async throws {
            audioDetectionState = diagnostics.audioDetection
            self.resources = resources
            self.reportSpeechFailure = reportSpeechFailure
            listeningRequests = home.listeningRequests
            let diagnosticState = diagnostics.speech
            self.diagnosticState = diagnosticState
            // Preparation is deferred to explicit voice admission; missing downloads do not block Settings/history.
            progress("Download local models in Settings")
            try Task.checkCancellation()
            let state = home.conversation
            let native = try runtime.business.makeVoice(
                AgentVoiceHost(
                    sessionID: runtime.interactionSessionID,
                    cancelReply: runtime.voiceDependencies.cancelReply,
                    detection: AudioDetectionAgentSession.connections(
                        resources: resources,
                        keywordThreshold: { [settings = runtime.business.keywordDetection] in
                            try await settings().threshold
                        },
                        enhancementEnabled: runtime.business.speechEnhancementEnabled,
                        interruptionWords: runtime.interruptionWords, enrollment: runtime.wakeNames,
                        enrollmentVAD: { [settings = runtime.business.speechDetection] in
                            try await warmVAD()
                            return try await settings()
                        },
                        warmWakeModel: warmWake,
                        gateway: runtime.observations)))
            let spectrum = native.spectrum
            diagnostic = native.diagnostic
            stopDiagnostic = native.stopDiagnostic
            #if DEBUG
                validateVoiceModels = native.validate
            #endif
            let voiceBindings = VoiceInteractionBindings(
                runtime: runtime.voiceDependencies, spectrum: spectrum,
                perception: perceptionContainer)
            self.voiceBindings = voiceBindings
            self.lifecycle = native.lifecycle
            self.audioDetection = native.detection
            detectionRequests = diagnostics.detectionRequests
            conversation = state
        }
    }

#endif
