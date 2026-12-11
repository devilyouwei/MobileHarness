import AVFoundation
import Foundation
import FunctionContracts
import StorageMedia
import UI

public struct AlbumQuery: Sendable {
    public enum Kind: String, Codable, Sendable { case all, photo, video }
    public enum Order: Sendable { case newestFirst, oldestFirst }
    public var kind: Kind
    public var semanticText: String?
    public var keywords: [String] = []
    public var timeRange: DateInterval?
    public var order: Order = .newestFirst

    public init(kind: Kind = .all) { self.kind = kind }
    func validate() throws {
        guard semanticText == nil, keywords.isEmpty, timeRange == nil, order == .newestFirst else {
            throw ActionArguments.ValidationError.invalidValue("unsupportedQuery")
        }
    }
}

@MainActor public final class AlbumWindowService: WindowContentLifecycle {
    private let windows: WindowState
    let browser: AlbumBrowser
    private let store: MediaStore
    public init(windows: WindowState, browser: AlbumBrowser = AlbumBrowser(), store: MediaStore) {
        self.windows = windows
        self.browser = browser
        self.store = store
    }

    private struct Cursor: Codable {
        let kind: AlbumQuery.Kind
        let position: AlbumCursor
    }
    private struct Item: Encodable {
        let mediaID: String
        let kind: AlbumQuery.Kind
        let date: Date
    }
    private struct ResultPage: Encodable {
        let items: [Item]
        let nextCursor: String?
    }

    func list(_ query: AlbumQuery, cursor: String?, limit: Int) async throws -> String {
        try query.validate()
        var position: AlbumCursor?
        if let cursor {
            guard let data = Data(base64Encoded: cursor),
                let token = try? JSONDecoder().decode(Cursor.self, from: data),
                token.kind == query.kind
            else { throw ActionArguments.ValidationError.invalidValue("cursor") }
            position = token.position
        }
        var items: [Item] = []
        var last: AlbumCursor?
        var nextCursor: String?
        scan: while true {
            try Task.checkCancellation()
            let page = try await store.albumPage(before: position)
            for record in page.items {
                let kind: AlbumQuery.Kind = record.metadata.mime.hasPrefix("video/") ? .video : .photo
                guard query.kind == .all || query.kind == kind else { continue }
                if items.count == limit, let last {
                    nextCursor = try JSONEncoder().encode(Cursor(kind: query.kind, position: last))
                        .base64EncodedString()
                    break scan
                }
                items.append(.init(mediaID: record.id, kind: kind, date: record.sortDate))
                last = .init(date: record.sortDate, id: record.id)
            }
            guard let next = page.next else { break }
            position = next
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(ResultPage(items: items, nextCursor: nextCursor)), as: UTF8.self)
    }

    func currentSelection() throws -> AlbumSelection? {
        guard let window = windows.windows.first(where: { $0.content == WindowContent.album.rawValue }) else {
            return nil
        }
        guard let id = windows.reference(for: window.id) else { throw WindowError.missing }
        let status: String?
        if let player = browser.player {
            switch player.timeControlStatus {
            case .playing: status = "playing"
            case .waitingToPlayAtSpecifiedRate: status = "waiting"
            case .paused: status = "paused"
            @unknown default: status = nil
            }
        } else {
            status = nil
        }
        return AlbumSelection(
            windowID: id, selectionID: browser.selectionID, mediaID: browser.selection,
            kind: browser.player != nil ? "video" : (browser.image != nil ? "photo" : nil), playback: status,
            zoom: browser.image == nil ? nil : browser.photoScale)
    }

    private func focusWindow() async throws -> String {
        let id = try await windows.presentAlbum()
        guard let ref = windows.reference(for: id) else { throw WindowError.missing }
        return "{\"windowID\":\"" + ref + "\"}"
    }

    func open() async throws -> String {
        let receipt = try await focusWindow()
        try requireVisibleHost()
        browser.grid()
        return receipt
    }

    func show(_ id: String, video: Bool) async throws -> String {
        guard try await store.isAlbumVideo(id) == video else {
            throw ActionArguments.ValidationError.invalidValue("mediaID")
        }
        let receipt = try await focusWindow()
        try requireVisibleHost()
        try await browser.show(id: id) {
            if video { return .video(try await store.videoURL(id)) }
            return try AlbumBrowser.photo(await store.readAlbum(id))
        }
        return receipt
    }

    enum Control {
        case pause, resume, back
        case zoom(Double)
    }

    private func requireVisibleHost() throws {
        try Task.checkCancellation()
        guard windows.available, windows.isHostVisible,
            windows.windows.contains(where: { $0.content == WindowContent.album.rawValue })
        else {
            throw WindowError.unavailable
        }
    }

    func control(_ command: Control, selectionID: String? = nil) async throws {
        try requireVisibleHost()
        let target = browser.selectionID
        if let selectionID, selectionID != target { throw PresentationCaptureError.staleSnapshot }
        switch command {
        case .zoom(let scale): try browser.zoomPhoto(to: scale)
        case .pause: try browser.pause()
        case .resume:
            _ = try await focusWindow()
            try requireVisibleHost()
            guard browser.selectionID == target else { throw PresentationCaptureError.staleSnapshot }
            try await browser.resume()
        case .back:
            _ = try await focusWindow()
            try requireVisibleHost()
            guard browser.selectionID == target else { throw PresentationCaptureError.staleSnapshot }
            browser.grid()
        }
    }

    func setHostVisible(_ visible: Bool) {
        if !visible { browser.suspend() }
    }

    public func pauseWindow(invocation: any FunctionInput) async throws { browser.suspend() }
    public func resumeWindow(invocation: any FunctionInput) async throws {}
    public func closeWindow(invocation: any FunctionInput) async throws { browser.close() }
}
