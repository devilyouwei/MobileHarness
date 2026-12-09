import Foundation
import OSLog
import UI

#if os(iOS)
    import SwiftUI
#endif

/// Shows each caller's Vim session in its own Home window and keeps it at the latest committed sequence.
@MainActor public final class VimPresentation {
    static let windowContent = WindowContent(rawValue: "vim")
    private let windows: WindowState
    private let service: VimService
    private(set) var models: [String: VimSurfaceModel] = [:]
    private var bindings: [String: UUID] = [:]
    private var dismissedSessions: Set<String> = []
    private var observer: UUID?
    private var stopped = false
    private let log = Logger(subsystem: "dev.mobileharness", category: "VimPresentation")

    public init(windows: WindowState, service: VimService) {
        self.windows = windows
        self.service = service
    }

    #if os(iOS)
        /// Install the Vim renderer with the generic window host.
        public func register() throws {
            try windows.register(Self.windowContent) { [weak self] item in
                guard let self, let editorID = bindings.first(where: { $0.value == item.id })?.key,
                    let model = models[editorID]
                else { return AnyView(ProgressView()) }
                return AnyView(VimWindow(model: model))
            }
        }
    #endif

    /// Subscribe before the first read so no committed change is missed.
    public func start() async {
        guard observer == nil, !stopped else { return }
        let id = await service.observe { [weak self] editorID in
            Task { @MainActor in await self?.changed(editorID) }
        }
        // stop() may have run while subscribing.
        guard !stopped, observer == nil else {
            await service.stopObserving(id)
            return
        }
        observer = id
        for editorID in await service.editorIDs { await changed(editorID) }
    }

    public func stop() async {
        stopped = true
        if let observer { await service.stopObserving(observer) }
        observer = nil
    }

    func changed(_ editorID: String) async {
        guard !stopped else { return }
        let model = models[editorID] ?? VimSurfaceModel(editorID: editorID, service: service)
        models[editorID] = model
        await model.wake()
        guard let snapshot = model.snapshot, model.phase != .detached else { return }
        if let window = bindings[editorID] {
            if windows.windows.contains(where: { $0.id == window }) {
                windows.setPresentation(window, title: "Vim · " + snapshot.title, subtitle: model.snapshot?.status)
                model.setVisible((try? windows.find(window).mode) != .minimized)
                return
            }
            // The user closed the window; keep it closed for this session.
            bindings[editorID] = nil
            dismissedSessions.insert(snapshot.sessionID)
        }
        guard !dismissedSessions.contains(snapshot.sessionID) else { return }
        #if os(iOS)
            let reserved = UUID()
            bindings[editorID] = reserved
            do {
                _ = try await windows.present(
                    content: Self.windowContent, title: "Vim · " + snapshot.title, icon: .emoji("⌨️"), windowID: reserved
                )
            } catch {
                if !windows.windows.contains(where: { $0.id == reserved }) { bindings[editorID] = nil }
                log.error("Vim window presentation failed: \(String(describing: error), privacy: .public)")
            }
        #endif
    }
}
