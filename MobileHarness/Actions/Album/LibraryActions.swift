import FunctionContracts

extension AlbumActions {
    @Action(
        domain: "Album", module: "Library", title: "list",
        doc: "List collected media newest first. Returns mediaID, kind, date and nextCursor.",
        parameters: [
            .init("kind", type: .string, required: false, description: "all, photo or video."),
            .init("cursor", type: .string, required: false, description: "Copy nextCursor from the previous result."),
            .init("limit", type: .string, required: false, description: "Page size from 1 to 20. Defaults to 10."),
        ], timeout: .seconds(30))
    public static func list(invocation: any FunctionInput, using album: AlbumWindowService) async throws -> String {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["kind", "cursor", "limit"])
        try Task.checkCancellation()
        let values = invocation.call.parameters
        let kind: AlbumQuery.Kind =
            try values["kind"] == nil ? .all : args.requiredEnum("kind", as: AlbumQuery.Kind.self)
        let cursor = try values["cursor"] == nil ? nil : args.requiredString("cursor", maximumUTF8Bytes: 512)
        let limit = try values["limit"] == nil ? 10 : args.requiredInt("limit", range: 1...20)
        return try await album.list(.init(kind: kind), cursor: cursor, limit: limit)
    }
}
