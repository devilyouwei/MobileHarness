import FunctionContracts

extension AlbumActions {
    @Action(
        domain: "Album", module: "Window", title: "open", doc: "Open or focus the Album window.", parameters: [],
        timeout: .seconds(30))
    public static func open(invocation: any FunctionInput, using album: AlbumWindowService) async throws -> String {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys([])
        try Task.checkCancellation()
        return try await album.open()
    }

    @Action(
        domain: "Album", module: "Window", title: "openPhoto", doc: "Present the saved photo by its mediaID.",
        parameters: [.init("mediaID", type: .string, required: true, description: "Exact collected media ID.")],
        timeout: .seconds(30))
    public static func openPhoto(invocation: any FunctionInput, using album: AlbumWindowService) async throws -> String
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["mediaID"])
        try Task.checkCancellation()
        let id = try args.requiredString("mediaID", maximumUTF8Bytes: 128)
        return try await album.show(id, video: false)
    }

    @Action(
        domain: "Album", module: "Window", title: "playVideo",
        doc: "Play the saved video and wait for playback to start.",
        parameters: [.init("mediaID", type: .string, required: true, description: "Exact collected media ID.")],
        timeout: .seconds(30))
    public static func playVideo(invocation: any FunctionInput, using album: AlbumWindowService) async throws -> String
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["mediaID"])
        try Task.checkCancellation()
        let id = try args.requiredString("mediaID", maximumUTF8Bytes: 128)
        return try await album.show(id, video: true)
    }

    @Action(
        domain: "Album", module: "Window", title: "pause", doc: "Pause the selected album video.", parameters: [],
        timeout: .seconds(30))
    public static func pause(invocation: any FunctionInput, using album: AlbumWindowService) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys([])
        try Task.checkCancellation()
        try await album.control(.pause)
    }

    @Action(
        domain: "Album", module: "Window", title: "resume", doc: "Resume the selected album video.", parameters: [],
        timeout: .seconds(30))
    public static func resume(invocation: any FunctionInput, using album: AlbumWindowService) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys([])
        try Task.checkCancellation()
        try await album.control(.resume)
    }

    @Action(
        domain: "Album", module: "Window", title: "back", doc: "Return to the album grid.", parameters: [],
        timeout: .seconds(30))
    public static func back(invocation: any FunctionInput, using album: AlbumWindowService) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys([])
        try Task.checkCancellation()
        try await album.control(.back)
    }
}
