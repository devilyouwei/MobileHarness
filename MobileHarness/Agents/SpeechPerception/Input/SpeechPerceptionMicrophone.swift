import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import PlatformKit

/// Bounded, low-frequency measurement. Raw PCM stays in the perception role.
public struct MicrophoneObservation: Sendable {
    public let layout: MicrophoneChannelLayout
    public let sampleRate: Int
    public let rms: Float
    public let capturedAt: ContinuousClock.Instant
}

extension SpeechPerceptionAgent {
    /// Attach to already admitted hardware; this read-only operation cannot open the microphone.
    public func startInput(sessionID: String) async throws {
        guard nativeInput == nil, nativeInputEpoch == nil else { throw CapabilityError.inputBusy }
        guard let microphoneInput else { throw CapabilityError.unavailable("Microphone input was not injected") }
        _ = try admitsMicrophone(sessionID: sessionID)
        let epoch = UUID()
        nativeInputEpoch = epoch
        var opened: MicrophoneCaptureInput?
        do {
            let capture = try await microphoneInput.listenCapture()
            opened = capture
            await setCaptureDuplex(capture.supportsFullDuplex)
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            _ = try admitsMicrophone(sessionID: sessionID)
            try await configureEnhancement()
            let keywordDetection = await readKeywordDetection()
            unavailableWakeRevision = nil
            let savedName = try await readWakeProfile?()
            wakeProfile = savedName?.matchesName == true ? savedName : nil
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            bindMicrophoneGeneration(capture.generation, keywordDetection: keywordDetection)
            await beginVADCapture()
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            nativeInput = Task {
                do { try await self.consumeMicrophone(capture, sessionID: sessionID, epoch: epoch) } catch {
                    await capture.frames.cancel()
                    await capture.frames.join()
                    await self.endVADCapture()
                    throw error
                }
                await capture.frames.cancel()
                await capture.frames.join()
                await self.endVADCapture()
            }
        } catch {
            await endVADCapture()
            await opened?.frames.cancel()
            await opened?.frames.join()
            if nativeInputEpoch == epoch { nativeInputEpoch = nil }
            throw error
        }
    }
    public func waitForInput() async throws { try await nativeInput?.value }
    public func stopInput() async {
        nativeInputEpoch = nil
        let task = nativeInput
        // Half-duplex retirement joins accepted processing, including final transcription publication.
        if !nativeProcessing { task?.cancel() }
        _ = await task?.result
        await retireMicrophonePublications()
        if nativeInputEpoch == nil {
            nativeInput = nil
            bindMicrophoneGeneration(nil)
        }
    }
    private func consumeMicrophone(_ capture: MicrophoneCaptureInput, sessionID: String, epoch: UUID) async throws {
        guard let microphoneSpectrum else {
            try await consumeOrderedFrames(capture, sessionID: sessionID, epoch: epoch)
            return
        }
        let display = try await microphoneSpectrum.begin(sessionID: sessionID, captureGeneration: capture.generation)
        // Injected capture sources may only expose the ordered stream.
        let stream: AsyncStream<MicrophoneFrame>
        let relay: AsyncStream<MicrophoneFrame>.Continuation?
        if let native = capture.meterFrames {
            stream = native
            relay = nil
        } else {
            (stream, relay) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        }
        do {
            try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask {
                    try await self.consumeMeter(
                        stream, presenter: microphoneSpectrum, display: display,
                        sessionID: sessionID, epoch: epoch)
                    return false
                }
                group.addTask {
                    defer { relay?.finish() }
                    try await self.consumeOrderedFrames(capture, sessionID: sessionID, epoch: epoch, meter: relay)
                    return true
                }
                while let orderedFinished = try await group.next() {
                    if orderedFinished {
                        group.cancelAll()
                        return
                    }
                }
            }
        } catch {
            await microphoneSpectrum.finish(display)
            throw error
        }
        await microphoneSpectrum.finish(display)
    }

    private func consumeOrderedFrames(
        _ capture: MicrophoneCaptureInput, sessionID: String, epoch: UUID,
        meter: AsyncStream<MicrophoneFrame>.Continuation? = nil
    ) async throws {
        var lastObservation: ContinuousClock.Instant?
        for try await frame in capture.frames {
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            // Listening policy and playback admission are actor-owned; no per-packet MainActor callback.
            guard try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt) else {
                suppressedMicrophonePackets += 1
                continue
            }
            meter?.yield(frame)
            ContainerInputMetrics.record("PCM.Admit", since: frame.capturedAt)
            // Process inline in this lifetime task; the native FIFO supplies the only pending PCM queue.
            try await processMicrophone(frame, sessionID: sessionID, captureGeneration: capture.generation)
            guard nativeInputEpoch == epoch else { throw CancellationError() }
            if let microphoneObservation,
                lastObservation.map({ $0.duration(to: .now) >= .milliseconds(100) }) ?? true
            {
                let observation = MicrophoneObservation(
                    layout: frame.layout, sampleRate: frame.sampleRate, rms: frame.rms, capturedAt: frame.capturedAt)
                await microphoneObservation(observation)
                lastObservation = .now
            }
        }
        try Task.checkCancellation()
    }

    private func consumeMeter(
        _ frames: AsyncStream<MicrophoneFrame>, presenter: any SpectrumPresenting, display: UUID,
        sessionID: String, epoch: UUID
    ) async throws {
        var samples: [Float] = []
        var sampleRate = 0
        var lastSequence: UInt64?
        var nextUpdate = ContinuousClock.now
        for await frame in frames {
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch else { return }
            guard try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt) else {
                samples.removeAll(keepingCapacity: true)
                continue
            }
            if sampleRate != frame.sampleRate || lastSequence.map({ $0 &+ 1 != frame.sequence }) == true {
                samples.removeAll(keepingCapacity: true)
            }
            sampleRate = frame.sampleRate
            lastSequence = frame.sequence
            samples.append(contentsOf: frame.omnidirectionalSamples.suffix(AudioSpectrum.sampleCount))
            if samples.count > AudioSpectrum.sampleCount {
                samples.removeFirst(samples.count - AudioSpectrum.sampleCount)
            }
            let now = ContinuousClock.now
            guard now >= nextUpdate else { continue }
            nextUpdate = now + .milliseconds(33)
            let bands = try await AudioSpectrum.measureOffMain(samples, sampleRate: sampleRate)
            try Task.checkCancellation()
            guard nativeInputEpoch == epoch, try admitsMicrophone(sessionID: sessionID, capturedAt: frame.capturedAt)
            else { continue }
            try await presenter.present(bands, using: display)
        }
    }
}
