import FunctionContracts
import UI

@Node(path: "UI.Navigation", doc: "UI.Navigation")
public final class UINavigationObservation: CapabilityModule {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }
    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(name: "current", type: .optional(NavigationFacts.stateSchema))
    public func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let s = ui.navigation.state
            let value = s.contextSnapshot()
            return try ActionStateProjection.snapshot(
                NavigationFacts(
                    depth: s.path.count, path: value.path.map(\.rawValue), phase: value.phase.rawValue,
                    currentPage: value.current?.page.rawValue,
                    overlay: value.overlay?.rawValue, content: value.content.rawValue,
                    available: s.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct NavigationFacts: ActionStateReflecting {
    let depth: Int
    let path: [String]
    let phase: String
    let currentPage: String?
    let overlay: String?
    let content: String
    let available: Bool
}
