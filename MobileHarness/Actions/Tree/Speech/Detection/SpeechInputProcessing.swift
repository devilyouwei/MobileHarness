import Foundation
import FunctionContracts
import ModelKit
import OSLog
import PlatformKit

extension SpeechInputSession {
    func prepareRecognitionTurn() {
        recognitionTurn?.stop()
        recognitionTurn = nil
        currentTurn = nil
        publishedRecognitionFinal = false
        pipeline.beginTurn(sessionID: sessionID, locale: locale) { [weak self] text in
            guard let self else { throw CancellationError() }
            try await self.preview(text)
        }
    }

    func transition(to next: SpeechPhase, input: SpeechInputContext, present: Bool = true) async throws {
        phase = next == .empty ? .listening : next
        try await self.input.emit(.phase(next, input, present: present))
    }
    func resetListening(
        after input: SpeechInputContext, discardEarlierPCM: Bool = false, requireFreshOnset: Bool = false,
        acceptedTranscript: Bool = false
    ) async throws {
        await closeWakeStream()
        resetKeywordProbe()
        let captureSession = sessionID
        let captureGeneration = nativeCaptureGeneration
        let admission = playbackAdmission
        if discardEarlierPCM {
            soundEstimator.reset()
            soundLayout = nil
            soundRate = nil
            await pipeline.resetAudio()
        }
        try await pipeline.reset(requireFreshOnset: requireFreshOnset, acceptedTranscript: acceptedTranscript)
        try Task.checkCancellation()
        guard lifecycle == .running, sessionID == captureSession, nativeCaptureGeneration == captureGeneration else {
            throw CancellationError()
        }
        prepareRecognitionTurn()
        if discardEarlierPCM { microphoneAdmissionOpenedAt = .now }
        recognitionSuspended =
            admission != playbackAdmission || (residentListening && (!captureOpen || !listeningEnabled))
        activeInput = input
    }
    // MARK: - Inline native packet processing

    func processAudio(_ audio: MicrophoneFrame, input: SpeechInputContext) async throws {
        if mode == .speechAndSoundSource, features.voiceActivity, !pipeline.isOpen {
            detectionSettings = try await speechDetection()
            let session = try await pipeline.open()
            guard lifecycle == .running, !Task.isCancelled else {
                await session.cancel()
                throw CancellationError()
            }
            pipeline.install(session)
        }
        if mode == .speechAndSoundSource, !recognitionSuspended, vadGeneration == nil { await beginVADCapture() }
        let playback = await microphoneInput?.playbackSnapshot() ?? .init()
        let samples = audio.samples
        try Task.checkCancellation()
        if mode == .soundSourceOnly || (mode != .keywordTest && !features.voiceActivity) { activeInput = input }
        if pipeline.isOpen, calibrationFormat?.layout != audio.layout || calibrationFormat?.rate != audio.sampleRate {
            let captureGeneration = nativeCaptureGeneration
            await pipeline.resetLevelCalibration()
            guard nativeCaptureGeneration == captureGeneration else { return }
            calibrationFormat = (audio.layout, audio.sampleRate)
        }
        if soundLayout != audio.layout || soundRate != audio.sampleRate {
            soundEstimator.reset()
            await pipeline.resetAudio()
            soundLayout = audio.layout
            soundRate = audio.sampleRate
            if features.soundDirection, audio.layout == .mono {
                await enqueueSound(
                    .init(state: .unavailable, timestamp: audio.timestamp, duration: 0), parent: input,
                    capturedAt: audio.capturedAt)
            }
        }
        // Spatial DSP is independent of the speech detector and uses native-rate channels.
        if features.soundDirection, mode != .keywordTest, audio.layout == .firstOrderAmbisonicsACNSN3D {
            for index in stride(from: 0, to: samples.count, by: 4) {
                if let value = try soundEstimator.consume(
                    w: samples[index], y: samples[index + 1], z: samples[index + 2], x: samples[index + 3],
                    sampleRate: audio.sampleRate,
                    timestamp: audio.timestamp + Double(index / 4) / Double(audio.sampleRate)
                ) {
                    let captureOffset = value.timestamp + value.duration - audio.timestamp
                    await enqueueSound(
                        value, parent: input, capturedAt: audio.capturedAt.advanced(by: .seconds(captureOffset)))
                }
            }
        }
        if mode == .soundSourceOnly || (mode != .keywordTest && !features.voiceActivity) {
            processed += 1
            return
        }
        let mono = audio.layout == .mono ? samples : stride(from: 0, to: samples.count, by: 4).map { samples[$0] }
        let step = max(1, min(8192, audio.sampleRate * 32 / 1000))
        for offset in stride(from: 0, to: mono.count, by: step) {
            let end = min(offset + step, mono.count)
            let packets = try await pipeline.process(
                MicrophoneFrame(
                    samples: Array(mono[offset..<end]),
                    sampleRate: audio.sampleRate, sequence: audio.sequence),
                timestamp: audio.timestamp + Double(offset) / Double(audio.sampleRate))
            for packet in packets {
                // Preserve bounded slices and capture-time playback facts for onset thresholds.
                for sample in stride(from: 0, to: packet.sampleCount, by: 512) {
                    guard !recognitionSuspended else { break }
                    let count = min(512, packet.sampleCount - sample)
                    let frame = try AudioFrame(
                        data: packet.data.subdata(in: sample * 4..<(sample + count) * 4), format: packet.format,
                        sequence: speechFrameSequence, timestamp: packet.timestamp + Double(sample) / 16000)
                    speechFrameSequence += 1
                    if mode == .keywordTest {
                        guard let keywordTestAudio else { throw CapabilityError.sessionClosed }
                        try await keywordTestAudio(frame.floatSamples)
                        continue
                    }
                    let start = audio.capturedAt.advanced(by: .seconds(frame.timestamp - audio.timestamp))
                    try await processFrame(
                        frame, input: input,
                        playing: playback.isPlaying(at: start, tail: .milliseconds(200)),
                        useShortEndpoint: playback.isPlaying(at: start), capturedAt: start)
                }
            }
        }
    }

    private func processFrame(
        _ frame: AudioFrame, input acceptedInput: SpeechInputContext, playing: Bool, useShortEndpoint: Bool,
        capturedAt: ContinuousClock.Instant
    ) async throws {
        let captureGeneration = vadGeneration
        activeInput = acceptedInput.assigning(turn: currentTurn)
        try Task.checkCancellation()
        let observation = try await pipeline.observe(
            frame, windows: detectionSettings.windows, threshold: detectionSettings.threshold,
            playing: playing, useShortEndpoint: useShortEndpoint)
        let result = observation.result
        try Task.checkCancellation()
        guard acceptsRecognition(captureGeneration) else { return }
        let beganTurn =
            currentTurn == nil
            && (result.isSpeaking
                || result.streamEvents.contains {
                    if case .audio = $0 { return true }
                    return false
                })
        if beganTurn {
            turnOrdinal += 1
            let utterance = UUID().uuidString
            currentTurn = SpeechTurn(id: utterance, ordinal: turnOrdinal)
            nodes.runtime.bindings.withLock { if $0.input === self { $0.recognitionTurn = utterance } }
            if recognitionEnabled, let captureGeneration {
                recognitionTurn = recognitionEvents.begin(generation: captureGeneration, utterance: utterance)
            }
            traceOnset(
                observation.onset, playing: playing, probability: result.probability, level: frame.rmsDecibels,
                gates: result.levelGates)
        }
        await reportVAD(
            result.windows, capturedAt: capturedAt, confirmed: beganTurn ? currentTurn?.id : nil)
        guard acceptsRecognition(captureGeneration) else { return }
        let candidate = result.windows.contains(where: { $0.onsetCandidate || $0.speaking })
        let checkProfile = candidate && !wakeCandidate && wakeStream == nil
        if !result.windows.isEmpty { wakeCandidate = candidate }
        if checkProfile, let keywordSettings {
            keywordLexicon = try await keywordSettings()
            guard acceptsRecognition(captureGeneration) else { return }
        }
        if checkProfile, let wakeNames {
            let saved = try await wakeNames.enrollment.profile()
            if saved?.revision != wakeProfile?.revision {
                wakeProfile = saved?.matchesName == true ? saved : nil
            }
            guard acceptsRecognition(captureGeneration) else { return }
        }
        if let profile = wakeProfile, unavailableWakeRevision != profile.revision {
            do {
                try await updateWakeName(profile, windows: result.windows, capturedAt: capturedAt)
            } catch is CancellationError { throw CancellationError() } catch {
                unavailableWakeRevision = profile.revision
                await closeWakeStream()
                await deliver(.fault(error, acceptedInput))
                await updateKeywordProbe(result.windows, capturedAt: capturedAt)
            }
        } else {
            await updateKeywordProbe(result.windows, capturedAt: capturedAt)
        }
        guard acceptsRecognition(captureGeneration) else { return }
        let input = acceptedInput.assigning(turn: currentTurn)
        activeInput = input
        if beganTurn { try await self.input.emit(.preview("", input, nil)) }
        if beganTurn && !result.isSpeaking {
            try await transition(to: .speaking, input: input)
        }
        let newPhase: SpeechPhase = result.isSpeaking ? .speaking : .listening
        if phase != newPhase {
            try await transition(to: newPhase, input: input)
        }
        if let currentTurn, let captureGeneration {
            nodes.detection.voice(
                generation: captureGeneration, utterance: currentTurn.id,
                probability: result.probability, energy: frame.rmsDecibels, started: beganTurn)
        }
        guard recognitionEnabled else {
            if !result.isSpeaking, let currentTurn {
                nodes.detection.endVoice(currentTurn.id)
                prepareRecognitionTurn()
            }
            return
        }
        let endpoint = try await observation.commit()
        processed += 1
        if let endpoint {
            if let currentTurn { nodes.detection.endVoice(currentTurn.id) }
            try await finishUtterance(input: input, observation: observation, endpoint: endpoint)
        }
    }
    private var wakeNameAlone: Bool? {
        wakeHit.map { (wakeLastVoice ?? $0.matchedAt) <= $0.matchedAt + .milliseconds(220) }
    }

    private func finishUtterance(
        input: SpeechInputContext, observation: SpeechRecognitionPipeline.Observation,
        endpoint: SpeechRecognitionPipeline.Observation.Endpoint
    ) async throws {
        let captureGeneration = vadGeneration
        let keywordMatch = interruptionHit?.utterance == currentTurn?.id ? interruptionHit : nil
        let nameMatch = wakeHit
        let nameOnly = wakeNameAlone
        resetKeywordProbe()
        recognitionSuspended = true
        phase = .processing
        soundEstimator.reset()
        if soundLayout == .firstOrderAmbisonicsACNSN3D {
            let audio = input
            await enqueueSound(
                .init(state: .inactive, timestamp: audio.timestamp, duration: 0), parent: input,
                capturedAt: audio.capturedAt)
        }
        // Keep the current turn closed while the recognizer seals its final text.
        try await transition(to: .processing, input: input)
        let noTextEndpoint = endpoint == .noText
        let text = try await observation.finish(endpoint)
        try Task.checkCancellation()
        // A completed utterance resets preprocessing history without a timed admission delay.
        if input.turn != nil {
            await pipeline.resetAudio()
        }
        guard acceptsRecognition(captureGeneration) else { return }
        recognitionTurn?.publish(text, final: true)
        if input.turn != nil {
            try await self.input.emit(
                .result(
                    .init(
                        generation: captureGeneration, precedingWindow: oldestWindowBeforeOnset,
                        name: nameMatch, nameOnly: nameOnly, interruption: keywordMatch, text: text, error: nil), input)
            )
            guard acceptsRecognition(captureGeneration) else { return }
            publishedRecognitionFinal = true
        }
        try await resetListening(
            after: input, requireFreshOnset: noTextEndpoint,
            acceptedTranscript: !noTextEndpoint && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        try await transition(to: text.isEmpty ? .empty : .listening, input: input, present: !recognitionSuspended)
    }
    /// A failed utterance does not close the resident Agent, microphone or output stream.
    func recoverRecognition(_ error: any Error) async {
        let captureGeneration = vadGeneration
        let keywordMatch = interruptionHit?.utterance == currentTurn?.id ? interruptionHit : nil
        let nameMatch = wakeHit
        let nameOnly = wakeNameAlone
        await closeWakeStream()
        resetKeywordProbe()
        let failedInput = activeInput?.assigning(turn: currentTurn)
        if acceptsRecognition(captureGeneration), let failedInput, failedInput.turn != nil, !publishedRecognitionFinal {
            let detail = String(decoding: String(describing: error).utf8.prefix(496), as: UTF8.self)
            recognitionTurn?.fail(detail)
            await deliver(
                .result(
                    .init(
                        generation: captureGeneration, precedingWindow: oldestWindowBeforeOnset,
                        name: nameMatch, nameOnly: nameOnly, interruption: keywordMatch, text: "", error: error),
                    failedInput))
        } else if let failedInput, acceptsRecognition(captureGeneration) {
            await deliver(.fault(error, failedInput))
        }
        guard acceptsRecognition(captureGeneration) else { return }
        let failedSession = sessionID
        let failedGeneration = nativeCaptureGeneration
        let failedPipeline = pipeline
        await endVADCapture()
        guard vadGeneration == nil, sessionID == failedSession, nativeCaptureGeneration == failedGeneration else {
            return
        }

        await failedPipeline.cancel()
        guard lifecycle == .running, sessionID == failedSession, nativeCaptureGeneration == failedGeneration else {
            return
        }
        pipeline.clear()
        await pipeline.resetAudio()
        guard lifecycle == .running, sessionID == failedSession, nativeCaptureGeneration == failedGeneration else {
            return
        }
        soundEstimator.reset()
        recognitionSuspended = residentListening && (!captureOpen || !listeningEnabled)
        phase = .listening

        prepareRecognitionTurn()
        // VAD is rebuilt lazily on the next frame, keeping repeated provider failures recoverable.
        guard let failedInput else { return }
        await deliver(.phase(.empty, failedInput, present: !recognitionSuspended))
    }
    func enqueueSound(_ value: SoundSourceObservation, parent: SpeechInputContext, capturedAt: ContinuousClock.Instant)
        async
    {
        nodes.detection.direction(value)
        await deliver(.direction(value, parent, capturedAt))
    }

    func preview(_ text: String) async throws {
        guard acceptsRecognition(vadGeneration), let parent = activeInput else { return }
        if parent.turn != nil, vadGeneration != nil {
            recognitionTurn?.publish(text, final: false)
            if text.contains(where: { $0.isLetter || $0.isNumber }) { lastRecognitionWindow = vadWindowSequence }
        }
        try await input.emit(.preview(text, parent, vadGeneration))
    }
    package func beginVADCapture() async {
        guard mode == .speechAndSoundSource, features.voiceActivity, vadGeneration == nil else { return }
        let generation = UUID().uuidString
        vadGeneration = generation
        if recognitionEnabled { nodes.recognition.open(generation) }
        lastRecognitionWindow = nil
        vadWindowSequence = 0
        publishedVADWindowSequence = 0
        recentVADWindows.removeAll(keepingCapacity: true)
        await deliverActivity(SpeechActivity(.captureStarted, generation: generation))
    }

    package func endVADCapture() async {
        guard let generation = vadGeneration else { return }
        vadGeneration = nil
        nodes.detection.endVoice()
        recognitionTurn?.stop()
        recognitionTurn = nil
        nodes.recognition.close(generation)
        await closeWakeStream()
        utteranceEnergy = nil
        onsetCandidatePublished = false
        resetKeywordProbe()
        await deliverActivity(SpeechActivity(.captureStopped, generation: generation))
        await keywordRetirement?.value
    }

    private func deliverActivity(_ value: SpeechActivity) async { await deliver(.activity(value)) }
    func reportVAD(
        _ windows: [VoiceSegmentation.Window], capturedAt: ContinuousClock.Instant, confirmed utterance: String?
    ) async {
        guard let generation = vadGeneration else { return }
        let confirmation = utterance == nil ? nil : windows.firstIndex(where: \.speaking) ?? windows.indices.last
        for (index, window) in windows.enumerated() {
            guard vadGeneration == generation else { return }
            await publishOnset(candidate: window.onsetCandidate, confirmed: index == confirmation ? utterance : nil)
            guard vadGeneration == generation else { return }
            if index == confirmation, let utterance, utteranceEnergy == nil {
                utteranceEnergy = (utterance, SpeechEnergyBands())
            }
            if let utterance = utteranceEnergy?.utterance {
                let energy = utteranceEnergy?.policy.observe(window.pcm)
                if !window.speaking, utteranceEnergy?.policy.isQuiet == true { utteranceEnergy = nil }
                if let energy {
                    await deliverActivity(
                        SpeechActivity(.energyChanged, generation: generation, utterance: utterance, energy: energy))
                    guard vadGeneration == generation else { return }
                }
            }
            guard window.sampleCount == 512 else { continue }
            let start = capturedAt + .nanoseconds(window.offset * 62_500)
            recentVADWindows.append(SpeechSignalClock.offset(at: start))
            if recentVADWindows.count > SpeechActivity.progressWindowCount { recentVADWindows.removeFirst() }
            vadWindowSequence += 1
            if vadWindowSequence - publishedVADWindowSequence >= 4 { await publishVADProgress() }
        }
    }

    private func publishVADProgress() async {
        guard let generation = vadGeneration, vadWindowSequence > publishedVADWindowSequence else { return }
        publishedVADWindowSequence = vadWindowSequence
        let oldest = recentVADWindows.count == SpeechActivity.progressWindowCount ? recentVADWindows.first : nil
        await deliverActivity(
            SpeechActivity(
                .vadProgress, generation: generation, sequence: vadWindowSequence,
                lastRecognitionWindow: lastRecognitionWindow, oldestWindow: oldest))
    }

    private func publishOnset(candidate: Bool, confirmed utterance: String?) async {
        guard let generation = vadGeneration else { return }
        if !onsetCandidatePublished, utterance != nil || candidate {
            let preceding = recentVADWindows.count == SpeechActivity.progressWindowCount ? recentVADWindows.first : nil
            oldestWindowBeforeOnset = preceding
            await publishVADProgress()
            guard vadGeneration == generation else { return }
            onsetCandidatePublished = true
            await deliverActivity(
                SpeechActivity(
                    .onsetStarted, generation: generation,
                    oldestWindowBeforeOnset: preceding))
            guard vadGeneration == generation else { return }
        }
        if let utterance {
            onsetCandidatePublished = false
            await deliverActivity(
                SpeechActivity(
                    .onsetConfirmed, generation: generation, utterance: utterance,
                    oldestWindowBeforeOnset: oldestWindowBeforeOnset))
        } else if onsetCandidatePublished, !candidate {
            onsetCandidatePublished = false
            await deliverActivity(SpeechActivity(.onsetCleared, generation: generation))
        }
    }

}
