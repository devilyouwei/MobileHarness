import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import OSLog
import PlatformKit
import UI

import struct Actions.SpeechAcousticSession
import struct Actions.SpeechKeywordProbe
import struct Actions.VoiceSegmentation

extension SpeechPerceptionAgent {
    // MARK: - Streaming keyword probe

    private func retireKeywordProbe() {
        guard let probe = keywordProbe else { return }
        keywordProbe = nil
        probe.cancel()
        keywordRetirement = Task { [weak self] in
            await probe.finished()
            await self?.finishKeywordRetirement()
        }
    }

    private func finishKeywordRetirement() { keywordRetirement = nil }

    func resetKeywordProbe() {
        interruptionHit = nil
        retireKeywordProbe()
        keywordPreRoll.removeAll(keepingCapacity: true)
        keywordSawSpeech = false
    }

    func updateKeywordProbe(
        _ windows: [VoiceSegmentation.Window], capturedAt: ContinuousClock.Instant
    ) async {
        guard lifecycle == .running, captureOpen, keywordDetectionEnabled, listeningPolicy.fullDuplex,
            let keywordSpotting, let keywordLexicon, !keywordLexicon.phrases.isEmpty, let generation = vadGeneration,
            interactionSessionID != nil
        else { return }
        for window in windows {
            let time = SpeechSignalClock.offset(at: capturedAt + .nanoseconds(window.offset * 62_500))
            let voiced = window.onsetCandidate || window.speaking
            if !voiced {
                if keywordSawSpeech {
                    retireKeywordProbe()
                    keywordPreRoll.removeAll(keepingCapacity: true)
                }
                keywordSawSpeech = false
                keywordPreRoll = Array((keywordPreRoll + window.pcm).suffix(1600))
                continue
            }
            if !keywordSawSpeech {
                keywordSawSpeech = true
                if keywordRetirement == nil {
                    keywordProbe = SpeechKeywordProbe(
                        capability: keywordSpotting, generation: generation, onset: time,
                        keywords: keywordLexicon.keywords(threshold: keywordThreshold)
                    ) { [weak self] id, hit in
                        await self?.receiveKeywordMatch(id, hit: hit)
                    }
                    if !keywordPreRoll.isEmpty,
                        keywordProbe?.submit(
                            keywordPreRoll, capturedAt: time - .nanoseconds(keywordPreRoll.count * 62_500)) == false
                    {
                        retireKeywordProbe()
                    }
                }
                keywordPreRoll.removeAll(keepingCapacity: true)
            }
            if keywordProbe?.submit(window.pcm, capturedAt: time) == false { retireKeywordProbe() }
        }
        await publishKeywordIfReady()
    }

    private func receiveKeywordMatch(_ id: UUID, hit: SpeechKeywordProbe.Hit) async {
        guard keywordProbe?.id == id else { return }
        keywordProbe?.match = hit
        await publishKeywordIfReady()
    }

    private func publishKeywordIfReady() async {
        guard lifecycle == .running, captureOpen, var probe = keywordProbe, let match = probe.match, !probe.delivered,
            probe.generation == vadGeneration, let turn = currentTurn, let interactionSessionID,
            let phrase = keywordLexicon?.phrase(for: match.result.label)
        else { return }
        probe.delivered = true
        keywordProbe = probe
        let metadata = match.result.metadata
        let observation = SpeechKeywordMatch(
            generation: probe.generation, utterance: turn.id, label: match.result.label,
            keyword: phrase, onset: probe.onset, matchedAt: match.audioEnd,
            detection: .init(
                modelID: metadata.model.modelID, modelName: metadata.model.displayName,
                inferenceDuration: metadata.inferenceDuration, completedAt: SpeechSignalClock.offset(at: .now)))
        interruptionHit = observation
        let parent = AgentInput(
            id: UUID().uuidString, sessionID: interactionSessionID, payload: .event("speech.keyword"), turn: turn)
        do { try await communicate(observation.message(), parent: parent) } catch {
            Logger(subsystem: "dev.mobileharness", category: "SpeechKeyword").error(
                "Keyword match not published: \(String(describing: error), privacy: .public)")
        }
    }
}

extension SpeechPerceptionAgent {
    func closeWakeStream() async {
        let stream = wakeStream
        wakeStream = nil
        wakeCandidate = false
        wakeAlignment = []
        wakeHit = nil
        wakeOnset = nil
        wakeLastVoice = nil
        wakeTail = []
        wakePending = nil
        await stream?.cancel()
    }

    func updateWakeName(
        _ profile: WakeNameProfile, windows: [VoiceSegmentation.Window],
        capturedAt: ContinuousClock.Instant
    ) async throws {
        guard let generation = vadGeneration, let interactionSessionID, let keywordSpotting else { return }
        for window in windows {
            let start = SpeechSignalClock.offset(at: capturedAt + .nanoseconds(window.offset * 62_500))
            let end = start + .nanoseconds(window.pcm.count * 62_500)
            let voiced = window.onsetCandidate || window.speaking
            if window.voiced { wakeLastVoice = end }
            if !voiced, currentTurn == nil, let onset = wakeOnset, end - (wakeLastVoice ?? onset) > .milliseconds(500) {
                await closeWakeStream()
            }
            if wakeStream == nil {
                guard voiced else {
                    keywordPreRoll = Array((keywordPreRoll + window.pcm).suffix(1600))
                    continue
                }
                let keywords =
                    keywordDetectionEnabled && listeningPolicy.fullDuplex
                    ? keywordLexicon?.keywords(threshold: keywordThreshold) ?? [] : []
                guard let stream = try await SpeechAcousticSession.open(using: keywordSpotting, keywords: keywords)
                else {
                    throw WakeNameFailure.unavailable
                }
                guard generation == vadGeneration else {
                    await stream.cancel()
                    return
                }
                wakeStream = stream
                wakeAlignment = profile.templates.map { WakeNameAlignment(template: $0) }
                wakeOnset = start
                if !keywordPreRoll.isEmpty {
                    _ = try await stream.encode(keywordPreRoll)
                    keywordPreRoll = []
                }
            }
            guard let stream = wakeStream else { continue }
            let packet = try await stream.encode(window.pcm)
            guard generation == vadGeneration else { return }
            wakeTail = Array((wakeTail + window.pcm).suffix(2560))
            if wakeHit == nil, wakePending == nil {
                for frame in packet.frames {
                    let unit = try WakeNameAlignment.normalize(frame)
                    let score = wakeAlignment.indices.map { wakeAlignment[$0].advance(unit) }.max() ?? 0
                    if score >= WakeNameAlignment.detectionThreshold {
                        wakePending = ("wake-name", end, nil)
                        break
                    }
                }
            }
            if wakePending == nil, let token = packet.keyword, SpeechKeywordProbe.hasSilentTail(wakeTail) {
                wakePending = (
                    token.label, end,
                    .init(
                        modelID: token.metadata.model.modelID, modelName: token.metadata.model.displayName,
                        inferenceDuration: token.metadata.inferenceDuration,
                        completedAt: SpeechSignalClock.offset(at: .now))
                )
            }
            if let pending = wakePending, let turn = currentTurn {
                let name = pending.label == "wake-name"
                let match = SpeechKeywordMatch(
                    generation: generation, utterance: turn.id, label: pending.label,
                    keyword: name ? profile.name : (keywordLexicon?.phrase(for: pending.label) ?? pending.label),
                    onset: wakeOnset ?? start, matchedAt: pending.time, detection: pending.detection,
                    wakeProfileRevision: name ? profile.revision : nil)
                if name { wakeHit = match } else if interruptionHit == nil { interruptionHit = match }
                wakePending = nil
                try await communicate(
                    match.message(),
                    parent: AgentInput(
                        id: UUID().uuidString,
                        sessionID: interactionSessionID, payload: .event("speech.keyword"), turn: turn))
            }
        }
    }
}
