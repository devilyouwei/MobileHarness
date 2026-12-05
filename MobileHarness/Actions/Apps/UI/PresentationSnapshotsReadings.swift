import Foundation
import FunctionContracts
import UI

enum UIObservation {
    @MainActor static func describe(_ state: BoundAppState) async throws -> String {
        let value = try await state.read()
        let result: [String: Any] = [
            "declaration": try JSONSerialization.jsonObject(with: JSONEncoder().encode(state.declaration)),
            "value": try JSONSerialization.jsonObject(with: value.facts, options: [.fragmentsAllowed]),
        ]
        return String(
            decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self)
    }

    @MainActor static func windowList(_ source: PresentationInteraction) async throws
        -> MultimodalContextSnapshot
    {
        let windows = source.windows
        let list = try windows.windows.map { window in
            guard let id = windows.reference(for: window.id) else { throw WindowError.missing }
            let frame = windows.frame(window)
            return WindowInfo(
                id: id, title: window.title, content: window.content, mode: window.mode.rawValue,
                phase: window.phase.rawValue, focused: window.id == windows.focusedID,
                frame: .init(x: frame.x, y: frame.y, width: frame.width, height: frame.height))
        }
        return .init(facts: try JSONEncoder().encode(list))
    }

    @MainActor static func windowComponents(_ source: PresentationInteraction) async throws
        -> MultimodalContextSnapshot
    {
        #if os(iOS)
            if let id = source.windows.focusedID, let surface = source.windows.captureSurface(id: id),
                let reference = source.windows.reference(for: id)
            {
                return try componentFacts(reference, surface.visibleComponents)
            }
        #endif
        return .init(facts: Data("null".utf8))
    }

    private static func componentFacts(_ id: String, _ components: [PresentationComponent]) throws
        -> MultimodalContextSnapshot
    {
        let controls = components.map { component in
            SurfaceInfo.Control(
                id: component.id, role: component.role.rawValue, label: component.label, value: component.value,
                choices: component.choices, operations: component.operations.map(\.rawValue), enabled: component.enabled
            )
        }
        return .init(facts: try JSONEncoder().encode(SurfaceInfo(target: id, controls: controls)))
    }

    @MainActor static func toast(_ source: PresentationInteraction) async throws
        -> MultimodalContextSnapshot
    {
        guard let notices = source.notices else { throw PresentationInteractionFailure(cause: .unavailable) }
        let value = notices.visibleNotice.map { ToastInfo(id: $0.id, tone: $0.tone == .info ? "info" : "error") }
        return .init(facts: try JSONEncoder().encode(value))
    }

}

public final class PresentationSnapshots: Sendable {
    private let source: PresentationInteraction
    private let ui: UIContainer?
    public init(source: PresentationInteraction, ui: UIContainer? = nil) {
        self.source = source
        self.ui = ui
    }

    func navigation() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            guard let ui else { return try ActionStateProjection.snapshot(Optional<NavigationFacts>.none) }
            let s = ui.navigation.state
            let value = s.contextSnapshot()
            return try ActionStateProjection.snapshot(
                NavigationFacts(
                    depth: s.path.count, path: value.path.map(\.rawValue), phase: value.phase.rawValue,
                    currentPage: value.current?.page.rawValue, itemID: value.current?.itemID,
                    overlay: value.overlay?.rawValue, content: value.content.rawValue,
                    available: s.isPresentationAvailable))
        }
    }

    func screenshots() async throws -> MultimodalContextSnapshot { try await source.snapshots() }
}

@State(
    fields: .reflected,
    limits: [
        "mode": .init(values: ["normal", "minimized", "maximized"]),
        "phase": .init(values: ["opening", "settled", "changing", "closing"]),
    ])
struct WindowInfo: ActionStateReflecting {
    let id: String
    let title: String
    let content: String
    let mode: String
    let phase: String
    let focused: Bool
    let frame: Frame

    @State(
        fields: .reflected, limits: ["width": .init(unit: "pt", minimum: 0), "height": .init(unit: "pt", minimum: 0)])
    struct Frame: ActionStateReflecting {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }
}

@State(fields: .reflected)
struct SurfaceInfo: ActionStateReflecting {
    let target: String
    let controls: [Control]

    @State(fields: .reflected)
    struct Control: ActionStateReflecting {
        let id: String
        let role: String
        let label: String
        let value: String?
        let choices: [String]
        let operations: [String]
        let enabled: Bool
    }
}

@State(fields: .reflected)
struct ToastInfo: ActionStateReflecting {
    let id: String
    let tone: String
}

@State(fields: .reflected)
struct NavigationFacts: ActionStateReflecting {
    let depth: Int
    let path: [String]
    let phase: String
    let currentPage: String?
    let itemID: String?
    let overlay: String?
    let content: String
    let available: Bool
}
