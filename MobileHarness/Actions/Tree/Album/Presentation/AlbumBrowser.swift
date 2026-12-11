import AVFoundation
import Foundation
import ImageIO
import Observation
import UI

@MainActor @Observable public final class AlbumBrowser {
    public enum Media {
        case photo(CGImage)
        case video(URL)
    }
    public private(set) var selection: String?
    public internal(set) var photoScale = 1.0
    public private(set) var image: CGImage?
    public private(set) var player: AVPlayer?
    public private(set) var revision = UUID()
    private var selectionSequence: UInt64 = 0
    public var selectionID: String { "selection_" + String(selectionSequence) }
    private var presented: UUID?
    var scrollID: String?
    private(set) var items: [AlbumPhoto] = []
    private(set) var cursor: AlbumPageToken?
    private(set) var loaded = false
    private(set) var loading = false
    private var libraryGeneration = UUID()

    public init() {}

    public static func photo(_ data: Data) throws -> Media {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return .photo(image)
    }

    func load(_ album: UIAlbumContainer, reset: Bool = false) async throws {
        guard !loading, reset || !loaded || cursor != nil else { return }
        let generation = libraryGeneration
        loading = true
        defer { if generation == libraryGeneration { loading = false } }
        guard case .page(let page, let next) = try await album.requests.submit(.page(reset ? nil : cursor))
        else { throw UIRequestError.stale }
        try Task.checkCancellation()
        guard generation == libraryGeneration else { throw CancellationError() }
        let existing = reset ? Set<String>() : Set(items.map(\.id))
        if reset { items = [] }
        items += page.filter { !existing.contains($0.id) }
        cursor = next
        loaded = true
    }

    func setPhotoScale(_ scale: Double) {
        guard image != nil, scale.isFinite else { return }
        photoScale = min(4, max(1, scale))
    }

    public func zoomPhoto(to scale: Double) throws {
        guard image != nil else { throw WindowError.missing }
        guard scale.isFinite, (1...4).contains(scale) else { throw PresentationCaptureError.invalidValue }
        photoScale = scale
    }

    public func grid() {
        selectionSequence += 1
        revision = UUID()
        player?.pause()
        player = nil
        image = nil
        photoScale = 1
        selection = nil
        presented = nil
    }

    public func close() {
        grid()
        libraryGeneration = UUID()
        items = []
        cursor = nil
        loaded = false
        loading = false
        scrollID = nil
    }

    public func suspend() {
        revision = UUID()
        presented = nil
        player?.pause()
    }

    func acknowledge(_ ticket: UUID) {
        if revision == ticket { presented = ticket }
    }

    public func show(id: String, read: () async throws -> Media) async throws {
        grid()
        let ticket = revision
        let media = try await read()
        try Task.checkCancellation()
        guard revision == ticket else { throw CancellationError() }
        switch media {
        case .photo(let value): image = value
        case .video(let url):
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            player = AVPlayer(url: url)
        }
        selection = id
        do {
            try await wait(ticket) { presented == ticket }
            if player != nil { try await resume() }
        } catch {
            if revision == ticket { grid() }
            throw error
        }
    }

    public func pause() throws {
        guard let player else { throw WindowError.missing }
        player.pause()
        revision = UUID()
    }

    public func resume() async throws {
        guard let player else { throw WindowError.missing }
        let ticket = revision
        if let item = player.currentItem, item.duration.isNumeric, item.currentTime() >= item.duration {
            guard await player.seek(to: .zero), revision == ticket else { throw CancellationError() }
        }
        player.play()
        do {
            try await wait(ticket) {
                if let error = player.currentItem?.error ?? player.error { throw error }
                return player.timeControlStatus == .playing
            }
        } catch {
            if revision == ticket { player.pause() }
            throw error
        }
    }

    private func wait(_ ticket: UUID, until ready: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while true {
            try Task.checkCancellation()
            guard revision == ticket else { throw CancellationError() }
            if try ready() { return }
            guard ContinuousClock.now < deadline else { throw WindowError.unavailable }
            try await Task.sleep(for: .milliseconds(30))
        }
    }
}
