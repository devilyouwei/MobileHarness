import Foundation
import ModelKit

/// Live, VAD-committed PCM -> capability events. Preview never submits an Agent input.
package actor SpeechRecognitionTurn {
    private static let noTextSampleLimit = 64 * 512
    private let recognition: any SpeechRecognitionCapability
    private let sessionID: String
    private let locale: String
    private let preview: @Sendable (String) async throws -> Void
    private var queue: [VoiceStreamEvent] = []
    private var queuedSamples = 0
    private var worker: Task<Void, Error>?
    private var reader: Task<String, Error>?
    private var finalization: Task<String, Error>?
    private var session: SpeechRecognitionSession?
    private var completed = ""
    private var failure: (any Error)?
    private var sealed = false
    private var cancelled = false
    private var sentSamplesWithoutText = 0
    private var hasRecognizedText = false
    private var inspectedEventCount: UInt64 = 0
    private var finalizedText = ""
    private var deadlineTranscript: String?

    var readiness: (ready: Bool, buffered: Double) { (session != nil, Double(queuedSamples) / 16000) }
    package var reachedNoTextEndpoint: Bool {
        guard !hasRecognizedText, sentSamplesWithoutText >= Self.noTextSampleLimit, let session else { return false }
        // A provider may have already emitted text while its reader is still waiting for this actor.
        return inspectedEventCount == session.output.acceptedEventCount
    }

    package init(
        recognition: any SpeechRecognitionCapability, sessionID: String, locale: String = "auto",
        preview: @escaping @Sendable (String) async throws -> Void
    ) {
        self.recognition = recognition
        self.sessionID = sessionID
        self.locale = locale
        self.preview = preview
    }

    /// At most 2048 work items / thirty seconds of queued PCM; no total utterance time limit.
    package func enqueue(_ events: [VoiceStreamEvent]) throws {
        guard !sealed, !cancelled else { throw CapabilityError.sessionClosed }
        if let failure { throw failure }
        var count = 0
        for event in events {
            if case .audio(let frames) = event {
                guard frames.count <= 64,
                    frames.allSatisfy({
                        $0.sampleCount <= 16000 && $0.format.sampleRate == 16000
                            && $0.format.channels == 1 && $0.format.encoding == .float32
                    })
                else { throw CapabilityError.invalidRequest("Invalid live PCM") }
                count += frames.reduce(0) { $0 + $1.sampleCount }
            }
        }
        guard queue.count + events.count <= 2048, queuedSamples + count <= 480_000
        else { throw CapabilityError.bufferOverflow }
        queuedSamples += count
        queue += events
        if worker == nil { worker = Task { try await self.drain() } }
    }

    private func open() async throws {
        guard session == nil else { return }
        let stream = try await recognition.transcribe(
            SpeechRecognitionRequest(
                locale: locale, format: AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32),
                context: InferenceContext(scopeID: sessionID)))
        if cancelled || Task.isCancelled {
            await stream.cancel()
            throw CancellationError()
        }
        session = stream
        inspectedEventCount = 0
        let prefix = completed
        let preview = preview
        reader = Task { [weak self] in
            var transcript = TranscriptAccumulator(prefix: prefix)
            for try await event in stream.output.events {
                try Task.checkCancellation()
                let visible = try transcript.accept(event)
                let final = event.isFinal && visible != nil ? Self.join(prefix, transcript.finalText) : nil
                await self?.recordEvent(visible, final: final)
                if let visible { try await preview(visible) }
            }
            return transcript.finalText
        }
    }

    private func recordEvent(_ text: String?, final: String?) {
        guard !cancelled else { return }
        inspectedEventCount += 1
        if !hasRecognizedText, let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasRecognizedText = true
        }
        if let final { finalizedText = final }
    }

    private func endSegment() async throws {
        guard let session else { return }
        try await session.finishInput()
        let text = try await reader?.value ?? ""
        try Task.checkCancellation()
        completed = Self.join(completed, text)
        guard completed.utf8.count <= 65536 else { throw CapabilityError.eventTooLarge }
        await session.cancel()
        self.session = nil
        reader = nil
    }

    private func drain() async throws {
        do {
            while !queue.isEmpty {
                try Task.checkCancellation()
                let event = queue.removeFirst()
                switch event {
                case .audio(let frames):
                    queuedSamples -= frames.reduce(0) { $0 + $1.sampleCount }
                    if !frames.isEmpty {
                        try await open()
                        guard let session else { throw CapabilityError.sessionClosed }
                        for frame in frames {
                            try await session.send(frame)
                            if !hasRecognizedText, sentSamplesWithoutText < Self.noTextSampleLimit {
                                sentSamplesWithoutText += frame.sampleCount
                            }
                        }
                    }
                case .end: try await endSegment()
                }
            }
            worker = nil
        } catch {
            failure = error
            queue.removeAll()
            queuedSamples = 0
            reader?.cancel()
            await session?.cancel()
            throw error
        }
    }

    package func finish(noTextGrace: Duration? = nil) async throws -> String {
        guard !sealed, !cancelled else { throw CapabilityError.sessionClosed }
        sealed = true
        let finalization = Task { try await finishAccepted() }
        self.finalization = finalization
        let deadline = noTextGrace.map { grace in
            Task { [weak self] in
                do { try await Task.sleep(for: grace) } catch { return }
                await self?.expireFinish()
            }
        }
        let result = await withTaskCancellationHandler {
            await finalization.result
        } onCancel: {
            Task { await self.cancel() }
        }
        if deadlineTranscript == nil { deadline?.cancel() }
        await deadline?.value
        self.finalization = nil
        try Task.checkCancellation()
        if let deadlineTranscript { return deadlineTranscript }
        return try result.get()
    }

    private func expireFinish() async {
        guard !Task.isCancelled, !cancelled else { return }
        deadlineTranscript = finalizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        await cancel()
    }

    private func finishAccepted() async throws -> String {
        if let worker { try await worker.value }
        try Task.checkCancellation()
        if let failure { throw failure }
        guard !cancelled else { throw CancellationError() }
        try await endSegment()
        guard !cancelled else { throw CancellationError() }
        return completed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    package func cancel() async {
        cancelled = true
        sealed = true
        queue.removeAll()
        queuedSamples = 0
        worker?.cancel()
        reader?.cancel()
        finalization?.cancel()
        await session?.cancel()
        if let worker { _ = await worker.result }
        if let reader { _ = await reader.result }
        if let finalization { _ = await finalization.result }
        worker = nil
        reader = nil
        session = nil
        completed = ""
    }
    private static func join(_ a: String, _ b: String) -> String {
        a.isEmpty ? b : b.isEmpty ? a : a + " " + b
    }
}

// MARK: - Transcript accumulation

/// Pure revision/order policy for one ASR segment; no runtime or presentation effects.
package struct TranscriptAccumulator {
    package let prefix: String
    private var segments: [String: TranscriptionEvent] = [:]
    private var order: [String] = []

    package init(prefix: String = "") { self.prefix = prefix }

    mutating func accept(_ event: TranscriptionEvent) throws -> String? {
        guard event.text.utf8.count <= 16384 else { throw CapabilityError.eventTooLarge }
        if let old = segments[event.segmentID], old.isFinal || old.revision >= event.revision { return nil }
        var candidateOrder = order
        if segments[event.segmentID] == nil {
            guard order.count < 64 else { throw CapabilityError.eventTooLarge }
            candidateOrder.append(event.segmentID)
        }
        var candidate = segments
        candidate[event.segmentID] = event
        let current = candidateOrder.compactMap { candidate[$0]?.text }.joined(separator: " ")
        let visible = prefix.isEmpty ? current : current.isEmpty ? prefix : prefix + " " + current
        guard visible.utf8.count <= 65536 else { throw CapabilityError.eventTooLarge }
        order = candidateOrder
        segments = candidate
        return visible
    }

    package var finalText: String {
        order.compactMap { segments[$0].flatMap { $0.isFinal ? $0.text : nil } }.joined(separator: " ")
    }
}
