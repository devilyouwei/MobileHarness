import FunctionContracts
import UI

@Node(path: "UI.Navigation", doc: "UI.Navigation")
public final class UINavigationObservation: CapabilityModule {
    private let snapshot: @MainActor @Sendable () -> NavigationFacts
    init(snapshot: @escaping @MainActor @Sendable () -> NavigationFacts) { self.snapshot = snapshot }
    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(name: "current", type: .optional(NavigationFacts.stateSchema))
    public func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            return try ActionStateProjection.snapshot(snapshot())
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

extension NavigationFacts {
    @MainActor init(reading state: NavigationState) {
        let value = state.contextSnapshot()
        self.init(
            depth: state.path.count, path: value.path.map(\.rawValue), phase: value.phase.rawValue,
            currentPage: value.current?.page.rawValue, overlay: value.overlay?.rawValue,
            content: value.content.rawValue, available: state.isPresentationAvailable)
    }
}
