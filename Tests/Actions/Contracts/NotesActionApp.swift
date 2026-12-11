import FunctionContracts
import Synchronization

#if canImport(Actions)
    @testable import Actions
#endif

/// This fixture can also be placed directly in Tree/Notes for discovery and packaging checks.
@Node(path: "Notes", doc: .init(name: "Notes", strings: [:]))
final class NotesActionApp: SelfContainedActionApp, CapabilityModule {
    static func modules() -> [NotesActionApp] { [NotesActionApp()] }

    @Node(path: "Notes.Document", doc: .init(name: "Notes", strings: [:]))
    final class Document: Sendable {
        private let count = Mutex(0)

        @Action(name: "append")
        func append() -> Int {
            count.withLock {
                $0 += 1
                return $0
            }
        }

        @State(name: "length", type: .integer)
        func length() async throws -> MultimodalContextSnapshot {
            try ActionStateProjection.snapshot(count.withLock { $0 })
        }
    }

    let document = Document()
    var definitions: [ActionFunction] { document.nodeFunctions }
    var appStates: [BoundAppState] { document.nodeStates }
}

#if os(iOS)
    import SwiftUI
    import UI

    extension NotesActionApp: AppSurfaceProviding {
        func installSurfaces(in installation: AppSurfaceInstallation) throws {
            guard let route = AppDestination(rawValue: "appPage:Notes.Editor") else {
                throw PresentationCaptureError.unsupportedTarget
            }
            try installation.page(route, menu: .init(icon: "note", accessibilityID: "settings.notes") { _ in "Notes" })
            {
                Text("Notes")
            }
            try installation.window(WindowContent(rawValue: "notes")) { _ in
                AnyView(Button("Append") { _ = self.document.append() })
            }
        }
    }
#endif
