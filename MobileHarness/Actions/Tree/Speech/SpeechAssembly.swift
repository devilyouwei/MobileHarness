#if os(iOS)
    import FunctionContracts
    import ModelKitDefaults
    import PlatformKit
    import StorageCore
    import StorageFiles
    import UI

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
                haptic: audio.haptic(.voice), recognition: speech.recognition,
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
