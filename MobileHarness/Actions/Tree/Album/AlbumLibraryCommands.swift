import FunctionContracts

final class AlbumLibrary: Sendable {
    private let album: AlbumWindowService

    init(album: AlbumWindowService) { self.album = album }

    func list(invocation: any FunctionInput) async throws -> String {
        let args = ActionArguments(invocation.call.parameters)
        try Task.checkCancellation()
        let values = invocation.call.parameters
        let kind: AlbumQuery.Kind =
            try values["kind"] == nil ? .all : args.requiredEnum("kind", as: AlbumQuery.Kind.self)
        let cursor = try values["cursor"] == nil ? nil : args.requiredString("cursor", maximumUTF8Bytes: 512)
        let limit = try values["limit"] == nil ? 10 : args.requiredInt("limit", range: 1...20)
        return try await album.list(.init(kind: kind), cursor: cursor, limit: limit)
    }
}
