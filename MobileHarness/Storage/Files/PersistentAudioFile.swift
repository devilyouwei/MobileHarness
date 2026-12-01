import Foundation

/// Mono IEEE Float32 little-endian WAV files created by the app.
public struct PersistentAudioFile: Sendable {
    public static let maximumPCMBytes = 4 * 1024 * 1024
    public let samples: Data
    public let sampleRate: Int

    public init(samples: Data, sampleRate: Int) throws {
        guard !samples.isEmpty, samples.count <= Self.maximumPCMBytes, samples.count.isMultiple(of: 4),
            (8000...192000).contains(sampleRate)
        else { throw FileStorageError.invalidFile }
        self.samples = samples
        self.sampleRate = sampleRate
    }

    private func header() -> Data {
        var data = Data()
        func tag(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        tag("RIFF")
        number(UInt32(samples.count + 36))
        tag("WAVEfmt ")
        number(UInt32(16))
        number(UInt16(3))
        number(UInt16(1))
        number(UInt32(sampleRate))
        number(UInt32(sampleRate * 4))
        number(UInt16(4))
        number(UInt16(32))
        tag("data")
        number(UInt32(samples.count))
        return data
    }

    public func write(_ id: UUID, to files: any FileStore) async throws {
        try await files.putIfAbsent(header() + samples, key: id.uuidString + ".wav")
    }

    public static func read(_ id: UUID, from files: any FileStore) async throws -> Self {
        guard let data = try await files.read(id.uuidString + ".wav", maximumBytes: maximumPCMBytes + 44),
            data.count > 44
        else { throw FileStorageError.invalidFile }
        let rate = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 24, as: UInt32.self)) }
        let file = try Self(samples: Data(data.dropFirst(44)), sampleRate: Int(rate))
        guard file.header() == data.prefix(44) else { throw FileStorageError.invalidFile }
        return file
    }
}
