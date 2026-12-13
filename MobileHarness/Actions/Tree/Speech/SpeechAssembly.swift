#if os(iOS)
    import FunctionContracts
    import ModelKitDefaults
    import PlatformKit
    import StorageFiles
    import UI

    @MainActor public struct ActionsVoiceHost {
        public let sessionID: String
        public let cancelReply: @MainActor () async throws -> Void
        public let adaptFailure: @Sendable (any Error) -> any Error
        public let detection: AudioDetectionConnections
        public let preparePlayback: @Sendable (String, String?, String, String) async throws -> Void
        public let playbackChanged: @Sendable (String, Bool, ContinuousClock.Instant) async -> Void
        public init(
            sessionID: String, cancelReply: @escaping @MainActor () async throws -> Void,
            detection: AudioDetectionConnections, adaptFailure: @escaping @Sendable (any Error) -> any Error,
            preparePlayback: @escaping @Sendable (String, String?, String, String) async throws -> Void = {
                _, _, _, _ in
            },
            playbackChanged: @escaping @Sendable (String, Bool, ContinuousClock.Instant) async -> Void = { _, _, _ in }
        ) {
            self.sessionID = sessionID
            self.cancelReply = cancelReply
            self.detection = detection
            self.preparePlayback = preparePlayback
            self.playbackChanged = playbackChanged
            self.adaptFailure = adaptFailure
        }
    }
    @MainActor public struct ActionsVoiceExecution {
        public let lifecycle: VoiceSessionCoordinator
        public let spectrum: any SpectrumPresenting
        public let diagnostic: any SpeechDiagnosticControlling
        public let stopDiagnostic: @MainActor () async throws -> Void
        public let detection: AudioDetectionPresentation
        public let validate: @Sendable () async throws -> String
        public init(
            lifecycle: VoiceSessionCoordinator, spectrum: any SpectrumPresenting,
            diagnostic: any SpeechDiagnosticControlling, stopDiagnostic: @escaping @MainActor () async throws -> Void,
            detection: AudioDetectionPresentation, validate: @escaping @Sendable () async throws -> String
        ) {
            self.lifecycle = lifecycle
            self.spectrum = spectrum
            self.diagnostic = diagnostic
            self.stopDiagnostic = stopDiagnostic
            self.detection = detection
            self.validate = validate
        }
    }

    @available(iOS 27, *)
    @MainActor enum SpeechAssembly {
        static func makeVoice(
            _ host: ActionsVoiceHost, endpoints: ActionEndpoints, model: ModelContainer, audio: AudioContainer,
            audioFiles: DiskFileStore, conversation: ConversationState, island: IslandState,
            diagnostics: UIDiagnosticsContainer, camera: CameraCoordinator,
            registerCleanup: (@escaping @MainActor @Sendable () async throws -> Void) throws -> Void
        ) throws -> ActionsVoiceExecution {
            let speech = model.speech
            let lifecycle = VoiceSessionCoordinator(
                runtime: VoiceSessionConnections(
                    endpoints: endpoints,
                    interactionSessionID: host.sessionID, cancelReply: host.cancelReply,
                    adaptFailure: host.adaptFailure,
                    preparePlayback: host.preparePlayback,
                    playbackChanged: host.playbackChanged,
                    playbackSpectrum: { [island = island] values, active in
                        do { try island.spectrum(values, active: active, generation: island.generation) } catch {
                            island.report(error)
                        }
                    }
                ),
                state: conversation, audio: audio.io(.voice), cue: audio.cue(.voice),
                haptic: audio.haptic(.voice), synthesis: speech.synthesis, recognition: speech.recognition,
                voiceActivity: speech.voiceActivity, audioFiles: audioFiles)
            if camera.recordingAudioHeld { lifecycle.holdVideoAudioOnBinding() }
            camera.acquireRecordingAudio = { [weak lifecycle] in
                guard let lifecycle else { throw ActionsContainerError.unavailable }
                try await lifecycle.beginVideoAudio()
            }
            camera.releaseRecordingAudio = { [weak lifecycle] resume in
                try await lifecycle?.endVideoAudio(resume: resume)
            }
            let detectionExecution = AudioDetectionExecution(
                audio: audio.io(.detection),
                beforeStart: { [weak lifecycle] in await lifecycle?.stopVoiceAndWait() })
            let detection = AudioDetectionPresentation(
                state: diagnostics.audioDetection,
                endpoint: Actions.AudioDetectionSession(connections: host.detection, execution: detectionExecution),
                keywordEndpoint: Actions.AudioDetectionSession(
                    connections: host.detection, execution: detectionExecution, keywordTest: true),
                wakeEndpoint: Actions.AudioDetectionSession(
                    connections: host.detection, execution: detectionExecution, wakeName: true))
            let diagnostic = SpeechDiagnosticWorkflow(
                state: diagnostics.speech, player: audio.io(.diagnostic),
                provider: speech.synthesis, load: { try await speech.warmup(.synthesis) },
                unload: { try await speech.unload(.synthesis) })
            endpoints.speech.audioDetection = detection
            lifecycle.beforeVoiceStart = { [weak detection] in await detection?.stopAndWait() }
            try registerCleanup {
                await lifecycle.shutdown()
                await detection.stopAndWait()
                try await diagnostic.stopAndWait()
            }
            return ActionsVoiceExecution(
                lifecycle: lifecycle,
                spectrum: MicrophoneSpectrumPresentation(state: conversation), diagnostic: diagnostic,
                stopDiagnostic: { try await diagnostic.stopAndWait() }, detection: detection,
                validate: { [model] in
                    try await ChatDiagnosticWorkflow.validate(chat: model.language) {
                        try await model.speech.warmup(.recognition)
                        try await model.language.warmup()
                    }
                })
        }
    }
#endif
