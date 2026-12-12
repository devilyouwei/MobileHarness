import Foundation
import FunctionContracts
import UI

@Node(path: "Album", doc: "Album")
public final class AlbumActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .only(["list"])

    static func bind(
        ui: UIContainer?,
        albumWindow: AlbumWindowService?
    ) -> ActionAppBinding {
        .init(
            AlbumActionApp.self,
            [
                AlbumActionApp(
                    surfaceSource: { ui?.album }, catalog: ui.map { AlbumCatalog(ui: $0) },
                    library: albumWindow.map { AlbumLibrary(album: $0) },
                    window: albumWindow.map { AlbumWindow(service: $0) })
            ])
    }

    let surfaceSource: @MainActor @Sendable () -> UIAlbumContainer?
    private let catalogSource: AlbumCatalog?
    private let librarySource: AlbumLibrary?
    let windowSource: AlbumWindow?
    init(
        surfaceSource: @escaping @MainActor @Sendable () -> UIAlbumContainer? = { nil },
        catalog: AlbumCatalog? = nil,
        library: AlbumLibrary? = nil,
        window: AlbumWindow? = nil
    ) {
        self.surfaceSource = surfaceSource
        self.catalogSource = catalog
        self.librarySource = library
        self.windowSource = window
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            function.path.function == "list" ? librarySource != nil : windowSource != nil
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            state.declaration.path.function == "catalog" ? catalogSource != nil : windowSource != nil
        }
    }

    @State(name: "catalog", type: AlbumCatalogFacts.stateSchema)
    public func catalog() async throws -> MultimodalContextSnapshot {
        guard let source = catalogSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(
        name: "list",
        parameters: [
            .init("kind", type: .string, required: false), .init("cursor", type: .string, required: false),
            .init("limit", type: .string, required: false),
        ], timeout: .seconds(30))
    public func list(invocation: any FunctionInput) async throws -> String {
        guard let source = librarySource else { throw ActionExecutionError.invalidInvocation }
        return try await source.list(invocation: invocation)
    }

    @State(name: "selection", type: Optional<AlbumSelection>.stateSchema)
    public func selection() async throws -> MultimodalContextSnapshot {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        return try await ActionStateProjection.snapshot(source.selection)
    }

    @Action(name: "open", parameters: [], timeout: .seconds(30))
    public func open(invocation: any FunctionInput) async throws -> String {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.open(invocation: invocation)
    }

    @Action(name: "openPhoto", parameters: [.init("mediaID", type: .string, required: true)], timeout: .seconds(30))
    public func openPhoto(invocation: any FunctionInput) async throws -> String {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.openPhoto(invocation: invocation)
    }

    @Action(name: "playVideo", parameters: [.init("mediaID", type: .string, required: true)], timeout: .seconds(30))
    public func playVideo(invocation: any FunctionInput) async throws -> String {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.playVideo(invocation: invocation)
    }

    @Action(
        name: "zoomPhoto",
        parameters: [.init("scale", type: .number), .init("selectionID", type: .string, required: false)])
    public func zoomPhoto(invocation: any FunctionInput) async throws {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        try await source.zoomPhoto(invocation: invocation)
    }

    @Action(name: "pause", parameters: [.init("selectionID", type: .string, required: false)], timeout: .seconds(30))
    public func pause(invocation: any FunctionInput) async throws {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        try await source.pause(invocation: invocation)
    }

    @Action(name: "resume", parameters: [.init("selectionID", type: .string, required: false)], timeout: .seconds(30))
    public func resume(invocation: any FunctionInput) async throws {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        try await source.resume(invocation: invocation)
    }

    @Action(name: "back", parameters: [.init("selectionID", type: .string, required: false)], timeout: .seconds(30))
    public func back(invocation: any FunctionInput) async throws {
        guard let source = windowSource else { throw ActionExecutionError.invalidInvocation }
        try await source.back(invocation: invocation)
    }

}
