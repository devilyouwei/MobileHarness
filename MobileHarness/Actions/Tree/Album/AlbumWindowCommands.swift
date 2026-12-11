import Foundation
import FunctionContracts

final class AlbumWindow: Sendable {
    let album: AlbumWindowService

    init(service: AlbumWindowService) { self.album = service }

    @MainActor var selection: AlbumSelection? {
        get throws { try album.currentSelection() }
    }

    func open(invocation: any FunctionInput) async throws -> String {
        try Task.checkCancellation()
        return try await album.open()
    }

    func openPhoto(invocation: any FunctionInput) async throws -> String {
        try Task.checkCancellation()
        let args = ActionArguments(invocation.call.parameters)
        let id = try args.requiredString("mediaID", maximumUTF8Bytes: 128)
        return try await album.show(id, video: false)
    }

    func playVideo(invocation: any FunctionInput) async throws -> String {
        try Task.checkCancellation()
        let args = ActionArguments(invocation.call.parameters)
        let id = try args.requiredString("mediaID", maximumUTF8Bytes: 128)
        return try await album.show(id, video: true)
    }

    func zoomPhoto(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let scale = try ActionArguments(invocation.call.parameters).requiredFiniteDouble("scale", range: 1...4)
        try await album.control(.zoom(scale), selectionID: invocation.call.parameters["selectionID"])
    }

    func pause(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try await album.control(.pause, selectionID: invocation.call.parameters["selectionID"])
    }

    func resume(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try await album.control(.resume, selectionID: invocation.call.parameters["selectionID"])
    }

    func back(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try await album.control(.back, selectionID: invocation.call.parameters["selectionID"])
    }
}

@State(fields: .reflected)
struct AlbumSelection: ActionStateReflecting {
    let windowID: String
    let selectionID: String
    let mediaID: String?
    let kind: String?
    let playback: String?
    let zoom: Double?
}
