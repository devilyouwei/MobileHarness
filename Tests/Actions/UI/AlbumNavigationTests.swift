import CallRuntime
import CoreGraphics
import Foundation
import FunctionContracts
import StorageCore
import StorageFiles
import StorageMedia
import StorageSQLite
import Testing

@testable import Actions
@testable import UI

@Test func albumUsesAHomeWindowAndNativePagesPublishNoModelActions() {
    let paths = Set(CapabilityModules.declarations.map { $0.path.description })
    #expect(paths.contains("Album.open"))
    #expect(paths.contains("UI.snapshot"))
    #expect(!paths.contains { $0.hasPrefix("UI.Navigation.") || $0.hasPrefix("UI.AppPage.") })
}

@Test(.actionCatalog) @MainActor func albumQueryOpensThirdPhotoAndZoomsTheSameSelection() async throws {
    struct Page: Decodable {
        struct Item: Decodable { let mediaID: String }
        let items: [Item]
        let nextCursor: String?
    }

    let database = try SQLiteRepositories.temporary()
    let store = MediaStore(repository: database.media, files: try MemoryFileStore())
    let png = try #require(
        Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
    let owner = StorageOwner(namespace: "photos", source: "assistant", session: "album", input: "test")
    var ids: [String] = []
    for offset in 0..<4 {
        ids.append(
            try await store.importPhoto(
                png, owner: owner,
                metadata: .init(
                    mime: "image/png", width: 1, height: 1,
                    capturedAt: Date(timeIntervalSince1970: Double(offset + 1)), origin: "import")))
    }
    let windows = WindowState()
    windows.layout(width: 390, height: 750)
    windows.setAvailable(true)
    let browser = AlbumBrowser()
    let album = AlbumWindowService(windows: windows, browser: browser, store: store)
    let app = AlbumActionApp(library: AlbumLibrary(album: album), window: AlbumWindow(service: album))
    let assembly = try BehaviorAssembly(capabilityModules: [app])
    let executor = ToolExecutor(registry: assembly.tools)
    let context = ActionExecutionContext(source: "assistant", sessionID: "album", inputID: "test")
    func call(_ name: String, _ arguments: [String: String]) async throws -> ToolResponse? {
        try await executor.execute(
            .init(id: UUID().uuidString, toolPath: "Album." + name, arguments: arguments),
            context: context)
    }

    let first = try #require(try await call("list", ["kind": "photo", "limit": "3"]))
    let page = try JSONDecoder().decode(Page.self, from: Data(first.value.utf8))
    #expect(page.items.map(\.mediaID) == Array(ids.reversed().prefix(3)))
    let cursor = try #require(page.nextCursor)
    let next = try #require(try await call("list", ["kind": "photo", "cursor": cursor]))
    #expect(try JSONDecoder().decode(Page.self, from: Data(next.value.utf8)).items.map(\.mediaID) == [ids[0]])
    let selected = try #require(page.items.last).mediaID
    let opening = Task { try await call("openPhoto", ["mediaID": selected]) }
    defer { opening.cancel() }
    let deadline = ContinuousClock.now + .seconds(3)
    while browser.selection != selected {
        guard ContinuousClock.now < deadline else { throw WindowError.unavailable }
        if let window = windows.windows.first {
            windows.complete(window.id, revision: window.revision, generation: windows.generation, success: true)
        }
        await Task.yield()
    }
    browser.acknowledge(browser.revision)
    #expect(try await opening.value?.isError != true)
    #expect(try await call("zoomPhoto", ["scale": "2"])?.isError != true)
    let selection = try #require(app.appStates.first { $0.declaration.path.function == "selection" })
    let value = try #require(try JSONSerialization.jsonObject(with: await selection.read().facts) as? [String: Any])
    #expect(value["mediaID"] as? String == selected && value["zoom"] as? Double == 2)
    #expect(try await call("zoomPhoto", ["scale": "5"])?.isError == true)
    #expect(browser.photoScale == 2)
    browser.grid()
    #expect(browser.photoScale == 1)
    #expect(try await call("zoomPhoto", ["scale": "2"])?.isError == true)
    let staleID = try #require(value["selectionID"] as? String)
    let replacement = ids[0]
    let replacing = Task { try await browser.show(id: replacement) { try AlbumBrowser.photo(png) } }
    defer { replacing.cancel() }
    let replacementDeadline = ContinuousClock.now + .seconds(3)
    while browser.selection != replacement {
        guard ContinuousClock.now < replacementDeadline else { throw WindowError.unavailable }
        await Task.yield()
    }
    browser.acknowledge(browser.revision)
    try await replacing.value
    #expect(try await call("zoomPhoto", ["scale": "3", "selectionID": staleID])?.isError == true)
    #expect(browser.photoScale == 1)
    #expect(try await call("zoomPhoto", ["scale": "3", "selectionID": browser.selectionID])?.isError != true)
    #expect(browser.photoScale == 3)
    windows.isHostVisible = false
    #expect(try await call("back", ["selectionID": browser.selectionID])?.isError == true)
    #expect(browser.selection == replacement && browser.photoScale == 3)
    await windows.stop()
    try await database.shutdown()
}

@Test @MainActor func albumPhotoWaitsForMountedSelectionAndBackInvalidatesLateRead() async throws {
    let browser = AlbumBrowser()
    let space = CGColorSpaceCreateDeviceRGB()
    let context = try #require(
        CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(context.makeImage())
    let open = Task { try await browser.show(id: "media_1") { .photo(image) } }
    let deadline = ContinuousClock.now + .seconds(2)
    while browser.selection != "media_1" {
        guard ContinuousClock.now < deadline else { throw WindowError.unavailable }
        await Task.yield()
    }
    browser.acknowledge(browser.revision)
    try await open.value
    #expect(browser.image != nil && browser.player == nil)
    let stale = Task {
        try await browser.show(id: "media_2") {
            browser.grid()
            return .photo(image)
        }
    }
    await #expect(throws: CancellationError.self) { try await stale.value }
    #expect(browser.selection == nil && browser.image == nil)
    #expect(throws: WindowError.missing) { try browser.pause() }
}
