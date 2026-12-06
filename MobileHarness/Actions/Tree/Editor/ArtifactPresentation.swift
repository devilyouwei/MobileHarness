import Foundation
import FunctionContracts
import OSLog
import StorageCore
import StorageFiles
import UI

#if os(iOS)
    import SwiftUI
#endif

#if canImport(WebKit)
    /// Per-project windows and bounded disposable render directories; no model or task lifetime ownership.
    @MainActor public final class ArtifactPresentation: WindowContentLifecycle {
        #if os(iOS)
            static let windowContent = WindowContent(rawValue: "editor")
            let requests = UIRequests<EditorWindowRequest, String>(producer: "editor.window")
            private var documents: [WorkspaceID: EditorDocument] = [:]
            func registerEditor() throws {
                try windows.register(Self.windowContent) { [weak self] item in
                    guard let self, let id = bindings.first(where: { $0.value == item.id })?.key,
                        let document = documents[id]
                    else { return AnyView(ProgressView()) }
                    return AnyView(
                        EditorWindow(document: document, requests: requests, preview: pages.sessions[item.id]))
                }
                requests.setAvailable(true)
            }
        #else
            static let windowContent = WindowContent.artifact
        #endif
        private let indexedPaths: @Sendable (WorkspaceID) async throws -> [String]
        private let pages: WebPageContainer
        private let windows: WindowState
        private let disk: DiskFileStore
        private let language: @Sendable () -> AppLanguage
        private var bindings: [WorkspaceID: UUID] = [:]
        private var dismissed: Set<WorkspaceID> = []
        private var pendingOpen: Set<WorkspaceID> = []
        private var slots: [WorkspaceID: Int] = [:]
        private struct Latest {
            var title: String
            var subtitle: String? = nil
            let entry: String
            let files: [String: String]
            let preview: Bool
        }
        private var latest: [WorkspaceID: Latest] = [:]
        private var sceneActive = true
        private var sceneRestore: Task<Void, Never>?
        private var restoreFailures: Set<WorkspaceID> = []
        private let log = Logger(subsystem: "dev.mobileharness", category: "ArtifactPresentation")
        private var serials: [WorkspaceID: Int] = [:]
        private var serial = 0
        func sourceSaved(id: WorkspaceID, title: String, entry: String, files: [String: String]) async {
            guard latest[id] != nil, !dismissed.contains(id) else { return }
            do { _ = try await present(id: id, title: title, entry: entry, files: files, preview: true) } catch {
                if let window = bindings[id] { windows.report(window, message: String(describing: error)) }
            }
        }
        public func describe(id: WorkspaceID, title: String?, subtitle: String?) {
            guard latest[id] != nil else { return }
            if let title { latest[id]?.title = title }
            if let subtitle { latest[id]?.subtitle = subtitle }
            refreshLabels()
        }
        private func refreshLabels() {
            let live = bindings.filter { pair in windows.windows.contains { $0.id == pair.value } }
            for (project, window) in live {
                guard let value = latest[project] else { continue }
                let peers = live.keys.filter { latest[$0]?.title == value.title }
                    .sorted { (serials[$0] ?? 0) < (serials[$1] ?? 0) }
                let suffix = peers.count > 1 ? " · " + String((peers.firstIndex(of: project) ?? 0) + 1) : ""
                windows.setPresentation(window, title: value.title + suffix, subtitle: value.subtitle)
            }
        }
        public func setSceneActive(_ active: Bool) async {
            if !active {
                sceneActive = false
                let previous = sceneRestore
                previous?.cancel()
                await previous?.value
                return
            }
            guard !sceneActive else { return }
            sceneActive = true
            let previous = sceneRestore
            sceneRestore = Task { [weak self] in
                await previous?.value
                await self?.restoreVisibleWindows()
            }
        }
        func waitForSceneRestoration() async { await sceneRestore?.value }

        private func restoreVisibleWindows() async {
            for (id, value) in Array(latest) where !dismissed.contains(id) {
                guard sceneActive, !Task.isCancelled else { return }
                do {
                    if pendingOpen.contains(id) { try await prepare(id: id, deleting: false) }
                    if let window = bindings[id], try windows.find(window).mode == .minimized { continue }
                    _ = try await present(
                        id: id, title: value.title, entry: value.entry, files: value.files, preview: value.preview,
                        restoring: true)
                } catch {
                    guard sceneActive, !Task.isCancelled else { return }
                    guard !dismissed.contains(id) else { continue }
                    let reason = String(describing: error)
                    log.error("Workspace preview restoration failed: \(reason, privacy: .private)")
                    if let window = bindings[id] {
                        restoreFailures.insert(id)
                        windows.report(
                            window, message: ArtifactText.previewRestoreFailure(reason, language: language()))
                    }
                }
            }
        }
        private var canRender: Bool { sceneActive && windows.available && pages.isAvailable }

        private var rendering: Set<WorkspaceID> = []
        private var waiters: [WorkspaceID: [(UUID, CheckedContinuation<Void, any Error>)]] = [:]
        private func acquire(_ id: WorkspaceID) async throws {
            try Task.checkCancellation()
            if rendering.insert(id).inserted { return }
            guard (waiters[id]?.count ?? 0) < 2 else { throw WebPageError.busy }
            let token = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiters[id, default: []].append((token, continuation))
                }
            } onCancel: {
                Task { @MainActor in
                    if let index = self.waiters[id]?.firstIndex(where: { $0.0 == token }) {
                        self.waiters[id]?.remove(at: index).1.resume(throwing: CancellationError())
                    }
                }
            }
            do { try Task.checkCancellation() } catch {
                release(id)
                throw error
            }
        }
        private func release(_ id: WorkspaceID) {
            if waiters[id]?.isEmpty == false {
                waiters[id]?.removeFirst().1.resume()
            } else {
                waiters.removeValue(forKey: id)
                rendering.remove(id)
            }
        }
        public init(
            pages: WebPageContainer, windows: WindowState, disk: DiskFileStore,
            indexedPaths: @escaping @Sendable (WorkspaceID) async throws -> [String] = { _ in [] },
            language: @escaping @Sendable () -> AppLanguage = { .english }
        ) {
            self.indexedPaths = indexedPaths
            self.pages = pages
            self.windows = windows
            self.disk = disk
            self.language = language
        }
        public func present(
            id: WorkspaceID, title: String, entry: String, files: [String: String], preview: Bool,
            restoring: Bool = false
        ) async throws
            -> String
        {
            try await acquire(id)
            defer { release(id) }
            guard !restoring || latest[id] != nil else {
                return try report(status: "unavailable", detail: "Window presentation retired.")
            }
            let current = restoring ? latest[id] : nil
            let title = current?.title ?? title
            let entry = current?.entry ?? entry
            let files = current?.files ?? files
            let preview = current?.preview ?? preview
            guard !dismissed.contains(id) else {
                return try report(
                    status: "unavailable", detail: "Window closed; draft retained. Visual verification unavailable.")
            }
            guard latest[id] != nil || latest.count < WindowState.maximumWindows else { throw WindowError.capacity }
            let hasWindow = bindings[id].map { bound in windows.windows.contains { $0.id == bound } } ?? false
            if canRender, !hasWindow, windows.windows.count >= WindowState.maximumWindows { throw WindowError.capacity }
            let subtitle = latest[id]?.subtitle
            latest[id] = Latest(title: title, subtitle: subtitle, entry: entry, files: files, preview: preview)
            #if os(iOS)
                if let document = documents[id] {
                    document.synchronize(files)
                } else {
                    let document = EditorDocument(workspace: id, entry: entry, files: files)
                    document.recover(try await EditorRecovery.load(id: id, disk: disk))
                    documents[id] = document
                }
                documents[id]?.binaryPaths = try await indexedPaths(id).filter { files[$0] == nil }.sorted()
            #endif
            guard canRender else {
                return try report(
                    status: "deferred", detail: "Scene hidden; files continue. Rendering deferred until foreground.")
            }
            let window: UUID
            var interrupted = false
            if let existing = bindings[id], windows.windows.contains(where: { $0.id == existing }) {
                window = existing
            } else {
                let reserved = UUID()
                bindings[id] = reserved
                serial += 1
                serials[id] = serial
                do {
                    window = try await windows.present(
                        content: Self.windowContent, title: title, icon: .emoji("📝"), windowID: reserved)
                } catch {
                    let retained = windows.windows.contains { $0.id == reserved }
                    if !retained {
                        bindings.removeValue(forKey: id)
                        serials.removeValue(forKey: id)
                    }
                    try Task.checkCancellation()
                    if !canRender {
                        refreshLabels()
                        return try report(
                            status: "deferred", detail: "Scene hidden during window presentation; files retained.")
                    }
                    if dismissed.contains(id) {
                        return try report(status: "unavailable", detail: "Window closed; draft retained.")
                    }
                    guard error as? WindowError == .interrupted else {
                        latest.removeValue(forKey: id)
                        throw error
                    }
                    guard retained else {
                        return try report(status: "deferred", detail: "Window transition interrupted; draft retained.")
                    }
                    window = reserved
                    interrupted = true
                }
            }
            refreshLabels()
            #if os(iOS)
                guard ArtifactFilePath.isEntry(entry) else {
                    return try report(
                        status: "source", detail: "Opened source workspace.",
                        window: windows.reference(for: window) ?? "")
                }
            #endif
            let page = try pages.createSession(windowID: window, reference: windows.reference(for: window))
            guard try windows.find(window).mode != .minimized else {
                return try report(
                    status: "unavailable", detail: "Window minimized; draft retained. Visual verification unavailable.",
                    reason: "minimized")
            }
            let slot = ((slots[id] ?? 0) + 1) % 2
            let ext = (entry as NSString).pathExtension.lowercased()
            let target = ext == "html" ? entry : "index.html"
            var markupDiagnostics = ""
            let observation: WebPageObservation
            do {
                var rendered = files
                if preview, rendered[entry]?.isEmpty == true {
                    let placeholder = ArtifactText.preparing.localized(in: language())
                    rendered[entry] =
                        ext == "html" ? "<!doctype html><meta charset=utf-8><p>" + placeholder + "</p>" : placeholder
                }
                if ext != "html" {
                    let document = try await ArtifactTextRendering.document(
                        rendered[entry] ?? "", markdown: ext == "md", language: language(), path: entry, files: files)
                    rendered[target] = document.html
                    markupDiagnostics = document.diagnostics
                } else if rendered[entry] == nil {
                    rendered[entry] = "<!doctype html><meta charset=utf-8>"
                }
                guard canRender, !dismissed.contains(id) else { throw WebPageError.unavailable }
                let slotRoot = "previews/" + id.storagePath + "/" + String(slot)
                try await disk.remove(slotRoot)
                let prefix = slotRoot + "/" + UUID().uuidString
                for (path, content) in rendered {
                    try ArtifactDraft.validatePath(path)
                    try await disk.putIfAbsent(Data(("\u{feff}" + content).utf8), key: prefix + "/" + path)
                }
                let url = try await disk.fileURL(prefix + "/" + target, maximumBytes: Int.max)
                var readRoot = url
                for _ in target.split(separator: "/") { readRoot.deleteLastPathComponent() }
                // Stable project confinement, fresh resource URLs, and a retained native surface.
                readRoot.deleteLastPathComponent()
                readRoot.deleteLastPathComponent()
                if preview {
                    // Keep the document's file origin alive while rotating its resource snapshots.
                    let hostKey = "previews/" + id.storagePath + "/preview.html"
                    if try await disk.info(hostKey) == nil {
                        try await disk.putIfAbsent(
                            Data(
                                "<!doctype html><meta name=viewport content='width=device-width,initial-scale=1'><body></body>"
                                    .utf8),
                            key: hostKey)
                    }
                    let host = try await disk.fileURL(hostKey, maximumBytes: Int.max)
                    observation = try await page.updateLocalPreview(
                        rendered[target] ?? "", entry: url, readAccessRoot: readRoot, documentEntry: host)
                } else {
                    observation = try await page.loadLocal(
                        url, executesScripts: ext == "html", readAccessRoot: readRoot,
                        preservingViewport: true)
                }
            } catch {
                try Task.checkCancellation()
                if !canRender {
                    return try report(
                        status: "deferred", detail: "Scene hidden during render; files retained.",
                        window: windows.reference(for: window) ?? "")
                }
                if dismissed.contains(id) {
                    try await disk.remove("previews/" + id.storagePath)
                    return try report(
                        status: "unavailable", detail: "Window closed; draft retained. Visual verification unavailable."
                    )
                }
                throw error
            }
            slots[id] = slot
            if restoreFailures.remove(id) != nil { windows.report(window, message: nil) }
            if interrupted {
                return try report(
                    status: "deferred", detail: "Window transition interrupted; entry content retained.",
                    window: windows.reference(for: window) ?? "")
            }
            let diagnostics = [markupDiagnostics, observation.diagnostics].filter { !$0.isEmpty }.joined(
                separator: "\n")
            return try report(
                status: preview ? "preview" : (diagnostics.isEmpty ? "observed" : "errors"),
                detail: "", window: windows.reference(for: window) ?? "", text: observation.text,
                diagnostics: diagnostics)
        }
        private func report(
            status: String, detail: String, window: String = "", text: String = "", diagnostics: String = "",
            reason: String = ""
        ) throws -> String {
            String(
                decoding: try JSONEncoder().encode([
                    "status": status, "detail": detail, "windowID": window, "reason": reason,
                    "text": String(text.prefix(1200)), "diagnostics": String(diagnostics.prefix(512)),
                ]), as: UTF8.self)
        }
        public func prepare(id: WorkspaceID, deleting: Bool) async throws {
            dismissed.remove(id)
            pendingOpen.remove(id)
            if deleting {
                #if os(iOS)
                    if documents[id]?.dirty == true { throw ArtifactWorkspaceError.conflict }
                    documents.removeValue(forKey: id)
                #endif
                try await EditorRecovery.store([], id: id, disk: disk)
                latest.removeValue(forKey: id)
                restoreFailures.remove(id)
                try await disk.remove("previews/" + id.storagePath)
                if let window = bindings[id], windows.windows.contains(where: { $0.id == window }) {
                    try await windows.change(window, command: .close)
                    pages.removeSession(windowID: window)
                }
                bindings.removeValue(forKey: id)
                slots.removeValue(forKey: id)
                serials.removeValue(forKey: id)
                refreshLabels()
            } else if let window = bindings[id], !windows.windows.contains(where: { $0.id == window }) {
                bindings.removeValue(forKey: id)
            } else if let window = bindings[id] {
                if canRender {
                    if try windows.find(window).mode == .minimized {
                        try await windows.change(window, command: .restore)
                    }
                    try windows.focus(window)
                } else {
                    pendingOpen.insert(id)
                }
            }
        }
        public func snapshot(id: WorkspaceID) async throws -> Data? {
            try Task.checkCancellation()
            guard canRender else { return nil }
            guard let window = bindings[id], !dismissed.contains(id), let item = try? windows.find(window),
                item.mode != .minimized,
                let page = pages.sessions[window]
            else { return nil }
            do { return try await page.snapshot() } catch {
                if !canRender || dismissed.contains(id) || error as? WebPageError == .notVisible
                    || error as? WebPageError == .unavailable
                {
                    return nil
                }
                throw error
            }
        }
        public func pauseWindow(invocation: any FunctionInput) async throws {}
        public func resumeWindow(invocation: any FunctionInput) async throws {
            guard let text = invocation.call.parameters["windowID"], let window = try? windows.resolve(reference: text),
                let project = bindings.first(where: { $0.value == window })?.key, let value = latest[project]
            else { return }
            _ = try await present(
                id: project, title: value.title, entry: value.entry, files: value.files, preview: value.preview,
                restoring: true)
        }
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
                dismissed.insert(project)
                pendingOpen.remove(project)
            }
            pages.removeSession(windowID: window)
            for project in projects {
                try await acquire(project)
                defer { release(project) }
                latest.removeValue(forKey: project)
                restoreFailures.remove(project)
                bindings.removeValue(forKey: project)
                slots.removeValue(forKey: project)
                serials.removeValue(forKey: project)
                refreshLabels()
                try await disk.remove("previews/" + project.storagePath)
            }
        }
    }
#endif

/// Shared document output for a work window, history preview and PDF export.
public enum ArtifactTextRendering {
    @MainActor public static func document(
        _ text: String, markdown: Bool, language: AppLanguage = .english, path: String = "",
        files: [String: String] = [:]
    ) async throws
        -> (html: String, diagnostics: String)
    {
        let fragment: (html: String, diagnostics: String)
        if markdown {
            fragment = try await WebPageContainer.renderMarkdown(text, language: language, path: path, files: files)
        } else {
            let escaped = text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            fragment = ("<pre>" + escaped + "</pre>", "")
        }
        let document = """
            <!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
            <style>
              body { font: 17px system-ui; padding: 20px; color: #182034; background: #fff; line-height: 1.6;
                overflow-wrap: anywhere; }
              pre { white-space: pre-wrap; background: #f3f4f7; padding: 12px; border-radius: 10px; }
              blockquote { border-left: 3px solid #6878ac; padding-left: 12px; margin-left: 0; }
              table { border-collapse: collapse; }
              th, td { border: 1px solid #c4c9d4; padding: 4px 8px; }
              .mermaid-diagram { margin: 1em 0; break-inside: avoid; }
              .mermaid-diagram img { display: block; max-width: 100%; height: auto; }
              .mermaid-failure > p { color: #9a342e; }
              @media print { .mermaid-diagram img { max-height: 700px; object-fit: contain; } }
            </style>
            """
        return (document + fragment.html, fragment.diagnostics)
    }
}
