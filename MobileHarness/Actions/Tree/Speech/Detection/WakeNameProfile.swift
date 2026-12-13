import Foundation
import ModelKit
import StorageFiles
import Synchronization
import UI

/// Each column is one incoming encoder frame. Two previous columns suffice
/// for the (1,1), (2,1) and (1,2) duration-constrained alignment steps.
package struct WakeNameAlignment {
    package static let detectionThreshold: Float = 0.59
    package let template: [[Float]]
    private var previous: [Float]
    private var older: [Float]
    private var previousCosts: [Float]

    package init(template: [[Float]]) {
        self.template = template
        previous = [0] + Array(repeating: .infinity, count: template.count)
        older = previous
        previousCosts = Array(repeating: .infinity, count: template.count)
    }

    package mutating func advance(_ frame: [Float]) -> Float {
        let costs = template.map { 1 - min(1, max(-1, Self.dot($0, frame))) }
        var next = previous
        for i in 1...template.count {
            let cost = costs[i - 1]
            next[i] = min(previous[i - 1] + cost, older[i - 1] + (cost + previousCosts[i - 1]) / 2)
            if i >= 2 { next[i] = min(next[i], previous[i - 2] + cost + costs[i - 2]) }
        }
        older = previous
        previous = next
        previousCosts = costs
        return 1 - next[template.count] / Float(template.count)
    }

    private static func dot(_ a: [Float], _ b: [Float]) -> Float {
        var sum = SIMD8<Float>(repeating: 0)
        a.withUnsafeBytes { lhs in
            b.withUnsafeBytes { rhs in
                for offset in stride(from: 0, to: lhs.count, by: MemoryLayout<SIMD8<Float>>.stride) {
                    sum +=
                        lhs.loadUnaligned(fromByteOffset: offset, as: SIMD8<Float>.self)
                        * rhs.loadUnaligned(fromByteOffset: offset, as: SIMD8<Float>.self)
                }
            }
        }
        return sum.sum()
    }

    package static func normalize(_ frame: [Float]) throws -> [Float] {
        guard frame.count == 320 else { throw WakeNameFailure.invalidFeatures }
        let norm = sqrt(dot(frame, frame))
        guard norm.isFinite, norm > 0 else { throw WakeNameFailure.invalidFeatures }
        return frame.map { $0 / norm }
    }
}

package enum WakeNameFailure: LocalizedError {
    case captureEnded, invalidFeatures, recordAgain, noisy, tooLong, inconsistent, unavailable, draftChanged,
        invalidName
    package var errorDescription: String? {
        switch self {
        case .captureEnded: "Recording ended. Tap to start again."
        case .invalidFeatures: "The wake-name audio features could not be read."
        case .noisy: "Too much background noise. Pause, then try this name again."
        case .recordAgain: "Record this sample again in a quiet place, speaking clearly."
        case .tooLong: "Keep each recording within four seconds and try again."
        case .inconsistent: "This recording differs from the others. Say the same name again."
        case .unavailable: "Select and prepare Zipformer in Speech settings first."
        case .draftChanged: "The wake-name recording session has ended."
        case .invalidName: "Enter a name of up to 40 characters."
        }
    }
}

package struct WakeNameProfile: Codable, Sendable {
    package static let featureVersion = "zipformer-kws/46d5bc5b/encoder-320-v1"
    package var version = Self.featureVersion
    package var revision = UUID()
    package struct Reply: Codable, Sendable {
        package let text: String
        package let fileID: UUID
        package init(text: String, fileID: UUID) {
            self.text = text
            self.fileID = fileID
        }
    }
    package var reply: Reply?
    package var name: String
    package var wakeWhenCalled: Bool
    package var interruptWhenCalled: Bool
    package var templates: [[[Float]]]
    package var matchesName: Bool { (wakeWhenCalled || interruptWhenCalled) && compatible }

    private enum CodingKeys: String, CodingKey {
        case reply, version, revision, name, templates, interruptWhenCalled
        case wakeWhenCalled = "enabled"
    }

    package init(name: String, wakeWhenCalled: Bool, interruptWhenCalled: Bool, templates: [[[Float]]]) {
        self.name = name
        self.wakeWhenCalled = wakeWhenCalled
        self.interruptWhenCalled = interruptWhenCalled
        self.templates = templates
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        reply = try fields.decodeIfPresent(Reply.self, forKey: .reply)
        version = try fields.decode(String.self, forKey: .version)
        revision = try fields.decode(UUID.self, forKey: .revision)
        name = try fields.decode(String.self, forKey: .name)
        wakeWhenCalled = try fields.decode(Bool.self, forKey: .wakeWhenCalled)
        interruptWhenCalled = try fields.decodeIfPresent(Bool.self, forKey: .interruptWhenCalled) ?? wakeWhenCalled
        templates = try fields.decode([[[Float]]].self, forKey: .templates)
    }

    package var compatible: Bool {
        version == Self.featureVersion && templates.count == 3
            && templates.allSatisfy {
                (5...80).contains($0.count) && $0.allSatisfy { $0.count == 320 && $0.allSatisfy(\.isFinite) }
            }
    }
}

/// One diagnostic capture has its own VAD history and can only feed the run that opened it.
package actor WakeNameCapture {
    private let segmenter: VoiceActivitySegmenter
    private let format: AudioFormat
    private let owner: WakeNameEnrollment
    private let run: UUID
    private let windows: Int
    private let threshold: Float
    private var position = 0
    private var stopped = false

    package init(
        owner: WakeNameEnrollment, run: UUID, vad: any VoiceActivityCapability, windows: Int, threshold: Double
    )
        async throws
    {
        self.owner = owner
        self.run = run
        self.windows = windows
        self.threshold = Float(threshold)
        let format = try AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
        self.format = format
        segmenter = try await VoiceActivitySegmenter.open(using: vad, endpointConfirmation: nil)
    }

    package func accept(_ samples: [Float]) async throws {
        let frame = try AudioFrame(
            floatSamples: samples, format: format, sequence: UInt64(position),
            timestamp: Double(position) / 16000)
        position += samples.count
        let result = try await segmenter.process(
            frame, threshold: threshold, onsetWindows: windows, useShortEndpoint: true)
        await owner.receive(result, run: run)
    }

    package func stop() async {
        guard !stopped else { return }
        stopped = true
        await segmenter.cancel()
        await owner.captureEnded(run: run)
    }
}

package actor WakeNameEnrollment {
    package let store: any DocumentStore<WakeNameProfile?>
    private let loadSynthesis: @Sendable () async throws -> Void
    private let synthesis: (any SpeechSynthesisCapability)?
    private let files: (any FileStore)?
    private let timeoutStore: (any DocumentStore<Int>)?
    package nonisolated let quietTimeoutSeconds = Mutex(60)
    private var saving = false
    package let recognition: any SpeechRecognitionCapability
    package let provider: (any KeywordSpottingCapability)?
    private var editor: UUID?
    private var run: UUID?
    private var updates: AsyncThrowingStream<WakeNameProgress, any Error>.Continuation?
    private var progress = WakeNameProgress()
    private var samples: [Float] = []
    private var overlong = false
    private var recorded: [[[Float]]] = []
    private var replacing = false
    private struct Take {
        let pcm: [Float]
        let overlong: Bool
    }
    private var pending: [Take] = []
    private var validation: Task<Void, Never>?

    package init(
        store: any DocumentStore<WakeNameProfile?>, recognition: any SpeechRecognitionCapability,
        provider: (any KeywordSpottingCapability)?, synthesis: (any SpeechSynthesisCapability)? = nil,
        files: (any FileStore)? = nil, timeoutStore: (any DocumentStore<Int>)? = nil,
        loadSynthesis: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.timeoutStore = timeoutStore
        self.loadSynthesis = loadSynthesis
        self.synthesis = synthesis
        self.files = files
        self.store = store
        self.recognition = recognition
        self.provider = provider
    }

    package func recoverReplyFiles() async throws {
        if let value = try await timeoutStore?.load()?.value {
            guard WakeNameViewValue.quietTimeoutOptions.contains(value) else { throw FileStorageError.invalidFile }
            quietTimeoutSeconds.withLock { $0 = value }
        }
        guard let files else { return }
        let current = try await profile()?.reply?.fileID
        var cursor: String?
        do {
            repeat {
                let page = try await files.listObjects(cursor: cursor, limit: 64)
                cursor = page.next
                for key in page.keys where key.hasSuffix(".wav") {
                    guard let id = UUID(uuidString: String(key.dropLast(4))), id != current else { continue }
                    try await files.remove(key)
                }
            } while cursor != nil
        } catch {
            if let cursor { await files.closeListing(cursor) }
            throw error
        }
    }

    package func profile() async throws -> WakeNameProfile? { try await store.load()?.value }

    package func activeRun() throws -> UUID {
        guard let run, updates != nil else { throw WakeNameFailure.draftChanged }
        return run
    }

    package func receive(_ segmentation: VoiceSegmentation, run id: UUID) {
        guard run == id, let updates, progress.accepted < 3 else { return }
        if let last = segmentation.windows.last {
            let speaking = last.voiced && (last.onsetCandidate || last.speaking)
            if speaking != progress.speaking {
                progress.speaking = speaking
                updates.yield(progress)
            }
        }
        for event in segmentation.streamEvents {
            switch event {
            case .audio(let frames):
                for frame in frames where !overlong {
                    if samples.count + frame.sampleCount > 64_000 {
                        samples.removeAll()
                        overlong = true
                    } else {
                        samples.append(contentsOf: frame.floatSamples)
                    }
                }
            case .end(.maximumDuration):
                overlong = true
            case .end:
                defer {
                    samples = []
                    overlong = false
                }
                guard progress.accepted + progress.pending < 3 else { continue }
                pending.append(Take(pcm: samples, overlong: overlong))
                progress.pending += 1
                progress.error = nil
                updates.yield(progress)
                if validation == nil { validation = Task { await self.validatePending(run: id) } }
            }
        }
    }

    package func captureEnded(run id: UUID) {
        guard id == run, let updates else { return }
        updates.finish(throwing: WakeNameFailure.captureEnded)
        self.updates = nil
    }

    private func validatePending(run id: UUID) async {
        defer { if run == id { validation = nil } }
        while run == id, !pending.isEmpty, !Task.isCancelled {
            let take = pending.removeFirst()
            do {
                guard !take.overlong else { throw WakeNameFailure.tooLong }
                let frames = try await extract(take.pcm)
                guard run == id else { return }
                for template in recorded {
                    // Check both complete pronunciations so a longer phrase containing the name does not pass.
                    for (reference, incoming) in [(template, frames), (frames, template)] {
                        var alignment = WakeNameAlignment(template: reference)
                        guard incoming.map({ alignment.advance($0) }).max() ?? 0 > 0.60 else {
                            throw WakeNameFailure.inconsistent
                        }
                    }
                }
                let text = await transcribe(take.pcm)
                guard run == id, !Task.isCancelled else { return }
                recorded.append(frames)
                progress.accepted = recorded.count
                progress.suggestion = text
                progress.error = nil
            } catch let error as WakeNameFailure where [.tooLong, .recordAgain, .noisy, .inconsistent].contains(error) {
                guard run == id else { return }
                progress.error = error.localizedDescription
            } catch {
                guard run == id else { return }
                updates?.finish(throwing: error)
                updates = nil
                return
            }
            progress.pending -= 1
            if progress.accepted == 3 { progress.speaking = false }
            updates?.yield(progress)
            if progress.accepted == 3 {
                updates?.finish()
                updates = nil
            }
        }
    }

    private func clearRun() async {
        run = nil
        updates?.finish()
        updates = nil
        let work = validation
        validation = nil
        work?.cancel()
        progress = WakeNameProgress()
        pending = []
        samples = []
        overlong = false
        recorded = []
        await work?.value
    }

    private func close(_ id: UUID) async {
        guard id == editor else { return }
        editor = nil
        replacing = false
        await clearRun()
    }

    package func handle(_ input: WakeNameInput) async throws -> WakeNameViewValue {
        var stream: AsyncThrowingStream<WakeNameProgress, any Error>?
        switch input {
        case .setQuietTimeout(let id, let seconds):
            guard editor == id, WakeNameViewValue.quietTimeoutOptions.contains(seconds), let timeoutStore else {
                throw WakeNameFailure.draftChanged
            }
            _ = try await timeoutStore.replace(seconds)
            quietTimeoutSeconds.withLock { $0 = seconds }
        case .read: break
        case .open(let id):
            editor = id
            replacing = false
            await clearRun()
            guard editor == id else { throw WakeNameFailure.draftChanged }
        case .close(let id): await close(id)
        case .begin(let id, let token):
            try Task.checkCancellation()
            guard editor == id, run == nil else { throw WakeNameFailure.draftChanged }
            let channel = AsyncThrowingStream<WakeNameProgress, any Error>.makeStream(
                bufferingPolicy: .bufferingNewest(32))
            replacing = true
            run = token
            updates = channel.continuation
            stream = channel.stream
        case .cancel(let id, let token):
            if editor == id, run == token { await clearRun() }
        case .save(let id, let rawName, let wake, let interrupt, let rawReply):
            guard !saving else { throw WakeNameFailure.draftChanged }
            guard let files else { throw FileStorageError.invalidFile }
            saving = true
            defer { saving = false }
            let snapshot = try await store.load()
            guard editor == id, !replacing || recorded.count == 3 else { throw WakeNameFailure.draftChanged }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...40).contains(name.count), name.utf8.count <= 128,
                !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw WakeNameFailure.invalidName }
            let old = snapshot?.value
            let templates = replacing ? recorded : old?.templates ?? []
            guard templates.count == 3 else { throw WakeNameFailure.recordAgain }
            var updated = WakeNameProfile(
                name: name, wakeWhenCalled: wake, interruptWhenCalled: interrupt, templates: templates)
            if !replacing, let old {
                updated.version = old.version
                if old.name == name, old.wakeWhenCalled == wake, old.interruptWhenCalled == interrupt {
                    updated.revision = old.revision
                }
            }
            let text = rawReply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.utf8.count <= 2000 else { throw SpeechValidationError.invalidRequest }
            let reply = try await prepareReply(text, previous: old?.reply, files: files)
            updated.reply = reply
            do {
                try Task.checkCancellation()
                guard editor == id else { throw WakeNameFailure.draftChanged }
                _ = try await store.save(updated, expecting: snapshot?.revision)
            } catch {
                if reply.fileID != old?.reply?.fileID { try await files.remove(reply.fileID.uuidString + ".wav") }
                throw error
            }
            if let previous = old?.reply, previous.fileID != reply.fileID {
                try await files.remove(previous.fileID.uuidString + ".wav")
            }
            await close(id)
        case .delete(let id):
            guard !saving else { throw WakeNameFailure.draftChanged }
            saving = true
            defer { saving = false }
            let snapshot = try await store.load()
            guard editor == id else { throw WakeNameFailure.draftChanged }
            _ = try await store.save(nil, expecting: snapshot?.revision)
            if let reply = snapshot?.value?.reply { try await files?.remove(reply.fileID.uuidString + ".wav") }
            await close(id)
        }
        let saved = try await profile()
        return .init(
            name: saved?.name, wakeWhenCalled: saved?.wakeWhenCalled ?? true,
            interruptWhenCalled: saved?.interruptWhenCalled ?? true,
            updates: stream, needsNewRecordings: saved?.compatible == false, replyText: saved?.reply?.text,
            quietTimeoutSeconds: quietTimeoutSeconds.withLock { $0 })
    }

    private func prepareReply(_ text: String, previous: WakeNameProfile.Reply?, files: any FileStore) async throws
        -> WakeNameProfile.Reply
    {
        if let previous, previous.text == text,
            (try? await PersistentAudioFile.read(previous.fileID, from: files)) != nil
        {
            return previous
        }
        guard let synthesis else { throw CapabilityError.unavailable("Speech synthesis") }
        try await loadSynthesis()
        let id = try await SpeechFrameProducer.save(text: text, using: synthesis, files: files)
        return .init(text: text, fileID: id)
    }

    private func extract(_ pcm: [Float]) async throws -> [[Float]] {
        guard (3200...64000).contains(pcm.count), pcm.allSatisfy(\.isFinite),
            pcm.filter({ abs($0) >= 0.99 }).count < pcm.count / 100
        else { throw WakeNameFailure.recordAgain }
        // Reject flat noise and recordings with no distinguishable speech dynamics.
        let blockPowers = stride(from: 0, through: pcm.count - 320, by: 320).map { offset in
            pcm[offset..<offset + 320].reduce(Float.zero) { $0 + $1 * $1 } / 320
        }
        let sorted = blockPowers.sorted()
        // The VAD includes endpoint silence. Compare the loudest part to both the quiet body and the ambient tail.
        let tail = blockPowers.suffix(8).sorted()
        guard let peak = sorted.last, peak > 0.00001 else { throw WakeNameFailure.recordAgain }
        guard peak > 8 * tail[tail.count / 2] else { throw WakeNameFailure.noisy }
        guard peak > 4 * sorted[sorted.count / 5] else { throw WakeNameFailure.recordAgain }
        let threshold = max(0.003, (pcm.map(abs).max() ?? 0) * 0.03)
        guard let first = pcm.firstIndex(where: { abs($0) > threshold }),
            let last = pcm.lastIndex(where: { abs($0) > threshold })
        else { throw WakeNameFailure.recordAgain }
        let start = first / 640
        let end = last / 640 + 1
        guard (5...80).contains(end - start) else { throw WakeNameFailure.recordAgain }
        guard let features = try await SpeechAcousticSession.features(pcm, using: provider) else {
            throw WakeNameFailure.unavailable
        }
        guard features.count >= end else { throw WakeNameFailure.invalidFeatures }
        return try features[start..<end].map(WakeNameAlignment.normalize)
    }

    private func transcribe(_ pcm: [Float]) async -> String? {
        do {
            let name = try await SpeechRecognitionPipeline.transcribeRecording(pcm, using: recognition)
            return String(name.prefix(40))
        } catch {
            return nil
        }
    }
}
