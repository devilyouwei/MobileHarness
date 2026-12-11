import Foundation
import OSLog
import Synchronization
import UI

#if os(iOS)
    import SwiftUI
#endif

/// Window references of open Vim surfaces, readable from any isolation for workspace State.
public final class VimWindowDirectory: Sendable {
    private let references = Mutex<[VimSurfaceKey: String]>([:])

    public init() {}

    public func reference(editorID: String, workspaceID: String) -> String? {
        references.withLock { $0[.init(editorID: editorID, workspaceID: workspaceID)] }
    }

    func set(_ key: VimSurfaceKey, _ reference: String?) {
        references.withLock { $0[key] = reference }
    }
}

/// Shows each open workspace's Vim session in its own Home window and keeps it at the latest committed sequence.
/// Selecting a workspace restores and raises its window; content changes never raise it.
@MainActor public final class VimPresentation {
    static let windowContent = WindowContent(rawValue: "vim")
    private let windows: WindowState
    private let service: VimService
    private let directory: VimWindowDirectory
    private(set) var models: [VimSurfaceKey: VimSurfaceModel] = [:]
    private var bindings: [VimSurfaceKey: UUID] = [:]
    /// Surfaces whose window the user closed; they reopen only when their workspace is selected again.
    private var dismissed: Set<VimSurfaceKey> = []
    private var observer: UUID?
    private var stopped = false
    private let log = Logger(subsystem: "dev.mobileharness", category: "VimPresentation")

    public init(windows: WindowState, service: VimService, directory: VimWindowDirectory = .init()) {
        self.windows = windows
        self.service = service
        self.directory = directory
    }

    #if os(iOS)
        /// Install the Vim renderer with the generic window host.
        public func register() throws {
            try windows.register(Self.windowContent, renderer: renderer)
        }

        func register(in installation: AppSurfaceInstallation) throws {
            try installation.window(Self.windowContent, renderer: renderer)
        }

        private var renderer: WindowState.Renderer {
            { [weak self] item in
                guard let self, let key = bindings.first(where: { $0.value == item.id })?.key,
                    let model = models[key]
                else { return AnyView(ProgressView()) }
                return AnyView(VimWindow(model: model))
            }
        }
    #endif

    /// Subscribe before the first read so no committed change is missed.
    public func start() async {
        guard observer == nil, !stopped else { return }
        let id = await service.observe { [weak self] key, change in
            Task { @MainActor in await self?.changed(key, change) }
        }
        // stop() may have run while subscribing.
        guard !stopped, observer == nil else {
            await service.stopObserving(id)
            return
        }
        observer = id
        for key in await service.surfaceKeys { await changed(key, .changed) }
    }

    public func stop() async {
        stopped = true
        if let observer { await service.stopObserving(observer) }
        observer = nil
    }

    func changed(_ key: VimSurfaceKey, _ change: VimSurfaceChange) async {
        guard !stopped else { return }
        let model = models[key] ?? VimSurfaceModel(key: key, service: service)
        models[key] = model
        await model.wake()
        guard change != .closed, let snapshot = model.snapshot, model.phase != .detached else {
            await close(key)
            return
        }
        if let window = bindings[key] {
            if windows.windows.contains(where: { $0.id == window }) {
                windows.setPresentation(window, title: "Vim · " + snapshot.title, subtitle: snapshot.status)
                if change == .selected { await raise(window) }
                model.setVisible((try? windows.find(window).mode) != .minimized)
                return
            }
            // The user closed the window; the session stays open.
            bindings[key] = nil
            directory.set(key, nil)
            dismissed.insert(key)
        }
        if change == .selected { dismissed.remove(key) }
        guard !dismissed.contains(key) else { return }
        #if os(iOS)
            let reserved = UUID()
            bindings[key] = reserved
            do {
                _ = try await windows.present(
                    content: Self.windowContent, title: "Vim · " + snapshot.title, icon: .emoji("⌨️"), windowID: reserved
                )
                directory.set(key, windows.reference(for: reserved))
            } catch {
                if !windows.windows.contains(where: { $0.id == reserved }) { bindings[key] = nil }
                log.error("Vim window presentation failed: \(String(describing: error), privacy: .public)")
            }
        #endif
    }

    private func raise(_ window: UUID) async {
        do {
            if try windows.find(window).mode == .minimized { try await windows.change(window, command: .restore) }
            try windows.focus(window)
        } catch {
            log.error("Vim window raise failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func close(_ key: VimSurfaceKey) async {
        models[key] = nil
        dismissed.remove(key)
        directory.set(key, nil)
        guard let window = bindings.removeValue(forKey: key), windows.windows.contains(where: { $0.id == window })
        else { return }
        do { try await windows.change(window, command: .close) } catch {
            log.error("Vim window close failed: \(String(describing: error), privacy: .public)")
        }
    }
}
