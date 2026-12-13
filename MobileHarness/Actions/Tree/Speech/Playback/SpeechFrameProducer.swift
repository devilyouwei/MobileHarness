import Foundation
import ModelKit
import StorageFiles
import Synchronization

/// Validates the selected provider stream before handing PCM to its consumer.
package enum SpeechFrameProducer {
    package static func synthesize(
        _ request: SpeechSynthesisRequest, using synthesis: any SpeechSynthesisCapability,
        append: @Sendable (ModelKit.AudioFrame) async throws -> Void
    ) async throws {
        let session = try await synthesis.synthesize(request)
        try await session.withCleanup {
            guard session.context == request.context else { throw SpeechSynthesisError.invalidOutput }
            var finished = false
            var bytes = 0
            var format: ModelKit.AudioFormat?
            var sequence: UInt64?
            try await withTaskCancellationHandler {
                for try await event in session.events {
                    try Task.checkCancellation()
                    guard !finished else { throw SpeechSynthesisError.invalidOutput }
                    switch event {
                    case .audio(let frame):
                        guard frame.format.channels == 1, frame.format.encoding == .float32,
                            format == nil || format == frame.format,
                            sequence.map({ frame.sequence > $0 }) ?? true,
                            frame.data.count <= 8_388_608 - bytes
                        else { throw SpeechSynthesisError.invalidOutput }
                        format = frame.format
                        sequence = frame.sequence
                        bytes += frame.data.count
                        try await append(frame)
                    case .finished: finished = true
                    }
                }
            } onCancel: {
                session.cancel()
            }
            try Task.checkCancellation()
            guard finished, bytes > 0 else { throw SpeechSynthesisError.invalidOutput }
        }
    }

    package static func save(text: String, using synthesis: any SpeechSynthesisCapability, files: any FileStore)
        async throws -> UUID
    {
        let id = UUID()
        let request = try SpeechSynthesisRequest(
            text: text, locale: "auto", context: .init(requestID: id.uuidString, scopeID: "wake-settings"))
        let buffer = Mutex((samples: Data(), rate: 0))
        try Task.checkCancellation()
        try await SpeechFrameProducer.synthesize(request, using: synthesis) { frame in
            try buffer.withLock { value in
                guard frame.data.count <= PersistentAudioFile.maximumPCMBytes - value.samples.count else {
                    throw SpeechSynthesisError.invalidOutput
                }
                value.samples.append(frame.data)
                value.rate = frame.format.sampleRate
            }
        }
        let (samples, rate) = buffer.withLock { $0 }
        try await PersistentAudioFile(samples: samples, sampleRate: rate).write(id, to: files)
        return id
    }
}
