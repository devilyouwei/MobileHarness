import Foundation
import FunctionContracts
import StorageCore
import StorageFiles
import UI

#if os(iOS)
    import SwiftUI
#endif

/// Source windows of open workspaces. Rendering belongs to Web; window lifetime is independent of any task.
@MainActor public final class EditorPresentation: WindowContentLifecycle {
    #if os(iOS)
        static let windowContent = WindowContent(rawValue: "editor")
        let requests = UIRequests<EditorWindowRequest, String>(producer: "editor.window")
        private var documents: [WorkspaceID: EditorDocument] = [:]
        func registerEditor(in installation: AppSurfaceInstallation) throws {
            try installation.window(Self.windowContent, lifecycle: self) { [weak self] item in
                guard let self, let id = bindings.first(where: { $0.value == item.id })?.key,
                    let document = documents[id]
                else { return AnyView(ProgressView()) }
                return AnyView(EditorWindow(document: document, requests: requests))
            }
        }
    #endif
    private let indexedPaths: @Sendable (WorkspaceID) async throws -> [String]
    private let windows: WindowState
    private let disk: DiskFileStore
    private var bindings: [WorkspaceID: UUID] = [:]
    private var labels: [WorkspaceID: (title: String, subtitle: String?)] = [:]

    public init(
        windows: WindowState, disk: DiskFileStore,
        indexedPaths: @escaping @Sendable (WorkspaceID) async throws -> [String] = { _ in [] }
    ) {
        self.indexedPaths = indexedPaths
        self.windows = windows
        self.disk = disk
    }

    /// Shows or refreshes the source window. Platforms without a native source editor report `source` only.
    public func present(id: WorkspaceID, title: String, entry: String, files: [String: String]) async throws
        -> String
    {
        labels[id] = (title, labels[id]?.subtitle)
        #if os(iOS)
            if let document = documents[id] {
                document.synchronize(files)
            } else {
                let document = EditorDocument(workspace: id, entry: entry, files: files)
                document.recover(try await EditorRecovery.load(id: id, disk: disk))
                documents[id] = document
            }
            documents[id]?.binaryPaths = try await indexedPaths(id).filter { files[$0] == nil }.sorted()
            let window: UUID
            if let existing = bindings[id], windows.windows.contains(where: { $0.id == existing }) {
                window = existing
                try? windows.focus(existing)
            } else {
                let reserved = UUID()
                bindings[id] = reserved
                do {
                    window = try await windows.present(
                        content: Self.windowContent, title: title, icon: .emoji("📝"), windowID: reserved)
                } catch {
                    if !windows.windows.contains(where: { $0.id == reserved }) { bindings.removeValue(forKey: id) }
                    throw error
                }
            }
            refreshLabels()
            return Self.report(status: "source", window: windows.reference(for: window) ?? "")
        #else
            return Self.report(status: "source", window: "")
        #endif
    }

    /// The reference of the workspace's live source window, if any.
    public func windowReference(_ id: WorkspaceID) -> String? {
        guard let window = bindings[id], windows.windows.contains(where: { $0.id == window }) else { return nil }
        return windows.reference(for: window)
    }

    func sourceSaved(id: WorkspaceID, title: String, entry: String, files: [String: String]) async {
        #if os(iOS)
            guard documents[id] != nil else { return }
            documents[id]?.synchronize(files)
        #endif
    }

    public func describe(id: WorkspaceID, title: String?, subtitle: String?) {
        guard let current = labels[id] else { return }
        labels[id] = (title ?? current.title, subtitle ?? current.subtitle)
        refreshLabels()
    }

    private func refreshLabels() {
        for (project, window) in bindings where windows.windows.contains(where: { $0.id == window }) {
            guard let value = labels[project] else { continue }
            windows.setPresentation(window, title: value.title, subtitle: value.subtitle)
        }
    }

    /// Focuses an open source window, or clears all presentation state before deletion.
    public func prepare(id: WorkspaceID, deleting: Bool) async throws {
        if deleting {
            #if os(iOS)
                if documents[id]?.dirty == true { throw ArtifactWorkspaceError.conflict }
                documents.removeValue(forKey: id)
            #endif
            try await EditorRecovery.store([], id: id, disk: disk)
            try await close(id)
        } else if let window = bindings[id], !windows.windows.contains(where: { $0.id == window }) {
            bindings.removeValue(forKey: id)
        } else if let window = bindings[id], windows.available {
            if try windows.find(window).mode == .minimized { try await windows.change(window, command: .restore) }
            try windows.focus(window)
        }
    }

    /// Closes the source window. Unsaved native edits keep it open.
    public func close(_ id: WorkspaceID) async throws {
        #if os(iOS)
            if documents[id]?.dirty == true { throw ArtifactWorkspaceError.conflict }
            documents.removeValue(forKey: id)
        #endif
        labels.removeValue(forKey: id)
        if let window = bindings.removeValue(forKey: id), windows.windows.contains(where: { $0.id == window }) {
            try await windows.change(window, command: .close)
        }
    }

    public func pauseWindow(invocation: any FunctionInput) async throws {}
    public func resumeWindow(invocation: any FunctionInput) async throws {}
    public func closeWindow(invocation: any FunctionInput) async throws {
        guard let text = invocation.call.parameters["windowID"], let window = try? windows.resolve(reference: text)
        else { return }
        let projects = bindings.filter { $0.value == window }.map(\.key)
        #if os(iOS)
            guard !projects.contains(where: { documents[$0]?.dirty == true }) else {
                throw ArtifactWorkspaceError.conflict
            }
            for project in projects { documents.removeValue(forKey: project) }
        #endif
        for project in projects {
            bindings.removeValue(forKey: project)
            labels.removeValue(forKey: project)
        }
    }

    private static func report(status: String, window: String) -> String {
        String(decoding: (try? JSONEncoder().encode(["status": status, "windowID": window])) ?? Data(), as: UTF8.self)
    }
}
