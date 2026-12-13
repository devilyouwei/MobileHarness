import Foundation

/// Interleaved PCM. Playback PCM is independent of model/device input contracts.
struct SpeechPCMFormat: Equatable, Sendable {
    enum Encoding: Sendable { case signedInt16, float32 }
    let sampleRate: Int
    let channels: Int
    let encoding: Encoding
    var bytesPerSample: Int { encoding == .signedInt16 ? 2 : 4 }

    init(sampleRate: Int, channels: Int, encoding: Encoding) throws {
        guard (8_000...192_000).contains(sampleRate), (1...8).contains(channels)
        else { throw AudioCacheError.invalidAudio }
        self.sampleRate = sampleRate
        self.channels = channels
        self.encoding = encoding
    }
}

struct SpeechPCMFrame: Equatable, Sendable {
    let data: Data
    let format: SpeechPCMFormat
    let sequence: UInt64
    let timestamp: TimeInterval
    var sampleCount: Int { data.count / (format.channels * format.bytesPerSample) }
    var duration: TimeInterval { Double(sampleCount) / Double(format.sampleRate) }

    init(data: Data, format: SpeechPCMFormat, sequence: UInt64, timestamp: TimeInterval) throws {
        guard !data.isEmpty, data.count <= 1_048_576,
            data.count % (format.channels * format.bytesPerSample) == 0,
            timestamp.isFinite, timestamp >= 0
        else { throw AudioCacheError.invalidAudio }
        self.data = data
        self.format = format
        self.sequence = sequence
        self.timestamp = timestamp
    }
}
