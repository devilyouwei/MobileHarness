import Foundation
import FunctionContracts
import JavaScriptCore
import OSLog
import StorageCore
import StorageFiles
import UI
import libxml2

/// Render-window facts for one workspace. `renderedFingerprint` identifies the content of the last full render.
@State(fields: .reflected)
public struct WebWorkspaceFacts: ActionStateReflecting, Codable, Equatable, Sendable {
    public let workspaceID: String
    public let windowID: String?
    public let title: String
    public let renderStatus: String
    public let renderedFingerprint: String?
    public let diagnostics: String?
    public init(
        workspaceID: String, windowID: String?, title: String, renderStatus: String, renderedFingerprint: String?,
        diagnostics: String?
    ) {
        self.workspaceID = workspaceID
        self.windowID = windowID
        self.title = title
        self.renderStatus = renderStatus
        self.renderedFingerprint = renderedFingerprint
        self.diagnostics = diagnostics
    }
}

/// Workspace render windows served by the Web App. Receipts are JSON with `status`, `windowID`, `diagnostics`
/// and, for a full render, the rendered `fingerprint`.
@MainActor public protocol WorkspaceRendering: AnyObject, Sendable {
    func open(_ id: WorkspaceID) async throws -> String
    func render(_ id: WorkspaceID) async throws -> String
    func preview(_ id: WorkspaceID) async throws -> String
    func close(_ id: WorkspaceID) async throws
    func workspaceFacts() -> [WebWorkspaceFacts]
}

/// The current source of a workspace, read by Web without reaching into an editing App.
public struct WorkspaceRenderSource: Sendable {
    public let title: String
    public let entry: String
    public let files: [String: String]
    public init(title: String, entry: String, files: [String: String]) {
        self.title = title
        self.entry = entry
        self.files = files
    }
}

/// One render window per workspace and bounded disposable render directories. No task lifetime ownership.
@MainActor public final class WebWorkspaceRenderer: WindowContentLifecycle, WorkspaceRendering {
    public typealias Source = @Sendable (WorkspaceID) async throws -> WorkspaceRenderSource?
    public static let windowContent = WindowContent.artifact
    private let pages: WebPageContainer
    private let windows: WindowState
    private let disk: DiskFileStore
    private let source: Source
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
    private struct Evidence {
        let fingerprint: String
        let status: String
        let diagnostics: String
    }
    private var latest: [WorkspaceID: Latest] = [:]
    private var evidence: [WorkspaceID: Evidence] = [:]
    private var shown: [WorkspaceID: String] = [:]
    private var sceneActive = true
    private var sceneRestore: Task<Void, Never>?
    private var restoreFailures: Set<WorkspaceID> = []
    private let log = Logger(subsystem: "dev.mobileharness", category: "WebWorkspaceRenderer")
    private var serials: [WorkspaceID: Int] = [:]
    private var serial = 0
    private var rendering: Set<WorkspaceID> = []
    private var waiters: [WorkspaceID: [(UUID, CheckedContinuation<Void, any Error>)]] = [:]

    public init(
        pages: WebPageContainer, windows: WindowState, disk: DiskFileStore, source: @escaping Source,
        language: @escaping @Sendable () -> AppLanguage = { .english }
    ) {
        self.pages = pages
        self.windows = windows
        self.disk = disk
        self.source = source
        self.language = language
    }

    // MARK: Workspace commands

    /// Opens or focuses the render window with a script-free view of the current source.
    public func open(_ id: WorkspaceID) async throws -> String {
        guard let current = try await source(id) else { throw WebPageError.unavailable }
        dismissed.remove(id)
        try await focusExisting(id)
        return try await present(
            id: id, title: current.title, entry: current.entry, files: current.files, preview: true)
    }

    /// Executes the current source in its window and records render evidence for that content.
    public func render(_ id: WorkspaceID) async throws -> String {
        guard let current = try await source(id) else { throw WebPageError.unavailable }
        guard ArtifactFilePath.isEntry(current.entry) else { throw WebPageError.unavailable }
        dismissed.remove(id)
        return try await present(
            id: id, title: current.title, entry: current.entry, files: current.files, preview: false)
    }

    /// Refreshes an open render window when its source changed. A closed window stays closed.
    public func preview(_ id: WorkspaceID) async throws -> String {
        guard latest[id] != nil, !dismissed.contains(id), let current = try await source(id) else {
            return try report(status: "unavailable", detail: "No open render window.", reason: "closed")
        }
        guard shown[id] != ContentFingerprint.workspace(current.files) else {
            return try report(status: "unchanged", detail: "")
        }
        return try await present(
            id: id, title: current.title, entry: current.entry, files: current.files, preview: true)
    }

    public func close(_ id: WorkspaceID) async throws {
        try await acquire(id)
        defer { release(id) }
        dismissed.remove(id)
        pendingOpen.remove(id)
        latest.removeValue(forKey: id)
        evidence.removeValue(forKey: id)
        shown.removeValue(forKey: id)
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
    }

    public func describe(id: WorkspaceID, title: String?, subtitle: String?) {
        guard latest[id] != nil else { return }
        if let title { latest[id]?.title = title }
        if let subtitle { latest[id]?.subtitle = subtitle }
        refreshLabels()
    }

    /// Facts for every workspace with a live render window, ordered by workspace ID.
    public func workspaceFacts() -> [WebWorkspaceFacts] {
        latest.keys.filter { !dismissed.contains($0) }.sorted { $0.rawValue < $1.rawValue }.map { id in
            let window = bindings[id].flatMap { windows.reference(for: $0) }
            let rendered = evidence[id]
            return .init(
                workspaceID: id.rawValue, windowID: window, title: latest[id]?.title ?? "",
                renderStatus: rendered?.status ?? "notRendered", renderedFingerprint: rendered?.fingerprint,
                diagnostics: rendered.flatMap { $0.diagnostics.isEmpty ? nil : String($0.diagnostics.prefix(512)) })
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

    // MARK: Scene lifecycle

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
                if pendingOpen.contains(id) { try await focusExisting(id) }
                if let window = bindings[id], try windows.find(window).mode == .minimized { continue }
                _ = try await present(
                    id: id, title: value.title, entry: value.entry, files: value.files, preview: value.preview,
                    restoring: true)
            } catch {
                guard sceneActive, !Task.isCancelled else { return }
                guard !dismissed.contains(id) else { continue }
                let reason = String(describing: error)
                log.error("Workspace render restoration failed: \(reason, privacy: .private)")
                if let window = bindings[id] {
                    restoreFailures.insert(id)
                    windows.report(
                        window, message: WebWorkspaceText.previewRestoreFailure(reason, language: language()))
                }
            }
        }
    }
    private var canRender: Bool { sceneActive && windows.available && pages.isAvailable }

    // MARK: Window lifecycle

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
        for project in projects {
            dismissed.insert(project)
            pendingOpen.remove(project)
        }
        pages.removeSession(windowID: window)
        for project in projects {
            try await acquire(project)
            defer { release(project) }
            latest.removeValue(forKey: project)
            evidence.removeValue(forKey: project)
            shown.removeValue(forKey: project)
            restoreFailures.remove(project)
            bindings.removeValue(forKey: project)
            slots.removeValue(forKey: project)
            serials.removeValue(forKey: project)
            refreshLabels()
            try await disk.remove("previews/" + project.storagePath)
        }
    }

    // MARK: Rendering

    private func focusExisting(_ id: WorkspaceID) async throws {
        pendingOpen.remove(id)
        if let window = bindings[id], !windows.windows.contains(where: { $0.id == window }) {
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

    private func present(
        id: WorkspaceID, title: String, entry: String, files: [String: String], preview: Bool,
        restoring: Bool = false
    ) async throws -> String {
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
        let fingerprint = ContentFingerprint.workspace(files)
        guard !dismissed.contains(id) else {
            return try report(
                status: "unavailable", detail: "Window closed; draft retained. Visual verification unavailable.")
        }
        guard latest[id] != nil || latest.count < WindowState.maximumWindows else { throw WindowError.capacity }
        let hasWindow = bindings[id].map { bound in windows.windows.contains { $0.id == bound } } ?? false
        if canRender, !hasWindow, windows.windows.count >= WindowState.maximumWindows { throw WindowError.capacity }
        let subtitle = latest[id]?.subtitle
        latest[id] = Latest(title: title, subtitle: subtitle, entry: entry, files: files, preview: preview)
        if !preview, (entry as NSString).pathExtension.lowercased() == "html",
            let diagnostic = WorkspaceScriptDiagnostic.check(entry: entry, files: files)
        {
            evidence[id] = Evidence(fingerprint: fingerprint, status: "errors", diagnostics: diagnostic.description)
            return try report(
                status: "errors", detail: "JavaScript parse failed before page execution.",
                diagnostics: diagnostic.description, fingerprint: fingerprint, syntax: diagnostic)
        }
        guard canRender else {
            if !preview { evidence[id] = Evidence(fingerprint: fingerprint, status: "deferred", diagnostics: "") }
            return try report(
                status: "deferred", detail: "Scene hidden; files continue. Rendering deferred until foreground.",
                fingerprint: preview ? "" : fingerprint)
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
                    content: Self.windowContent, title: title, icon: .emoji("🖼️"), windowID: reserved)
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
                let placeholder = WebWorkspaceText.preparing.localized(in: language())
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
                guard ArtifactFilePath.isFile(path) else { throw WebPageError.unavailable }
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
                if !preview {
                    evidence[id] = Evidence(fingerprint: fingerprint, status: "deferred", diagnostics: "")
                }
                return try report(
                    status: "deferred", detail: "Scene hidden during render; files retained.",
                    window: windows.reference(for: window) ?? "", fingerprint: preview ? "" : fingerprint)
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
        shown[id] = fingerprint
        if restoreFailures.remove(id) != nil { windows.report(window, message: nil) }
        if interrupted {
            return try report(
                status: "deferred", detail: "Window transition interrupted; entry content retained.",
                window: windows.reference(for: window) ?? "")
        }
        let diagnostics = [markupDiagnostics, observation.diagnostics].filter { !$0.isEmpty }
            .joined(
                separator: "\n")
        let status = preview ? "preview" : (diagnostics.isEmpty ? "observed" : "errors")
        if !preview { evidence[id] = Evidence(fingerprint: fingerprint, status: status, diagnostics: diagnostics) }
        return try report(
            status: status, detail: "", window: windows.reference(for: window) ?? "", text: observation.text,
            diagnostics: diagnostics, fingerprint: preview ? "" : fingerprint)
    }

    private func report(
        status: String, detail: String, window: String = "", text: String = "", diagnostics: String = "",
        reason: String = "", fingerprint: String = "", syntax: WorkspaceScriptDiagnostic? = nil
    ) throws -> String {
        var fields = [
            "status": status, "detail": detail, "windowID": window, "reason": reason,
            "text": String(text.prefix(1200)), "diagnostics": String(diagnostics.prefix(512)),
        ]
        if let syntax {
            fields["errorType"] = "SyntaxError"
            fields["errorPath"] = syntax.path
            fields["errorMessage"] = syntax.message
            if let line = syntax.line { fields["errorLine"] = String(line) }
        }
        if !fingerprint.isEmpty { fields["fingerprint"] = fingerprint }
        return String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
    }
}

enum WebWorkspaceText: String {
    case preparing = "Preparing the draft…"
    case previewRestoreFailure = "Could not restore the project preview (%@)"

    func localized(in language: AppLanguage) -> String {
        let table: ActionDocTable = "Web"
        return table.text(rawValue, language: language.rawValue) ?? rawValue
    }

    static func previewRestoreFailure(_ reason: String, language: AppLanguage) -> String {
        String(format: Self.previewRestoreFailure.localized(in: language), locale: language.locale, reason)
    }
}

/// Parse the frozen source without evaluating it or reading any URL supplied by the page.
struct WorkspaceScriptDiagnostic {
    let path: String
    let line: Int?
    let message: String
    var description: String { path + (line.map { ":\($0)" } ?? "") + ": " + message }

    /// Use the HTML parser so comments, quoted attributes and non-executable tags do not become source paths.
    static func check(entry: String, files: [String: String]) -> Self? {
        guard let html = files[entry], let size = Int32(exactly: html.utf8.count),
            let document = htmlReadMemory(
                html, size, nil, "UTF-8",
                Int32(HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue))
        else { return nil }
        defer { xmlFreeDoc(document) }
        guard let query = xmlXPathNewContext(document) else { return nil }
        defer { xmlXPathFreeContext(query) }
        func attributes(_ expression: String) -> [String] {
            guard let result = xmlXPathEvalExpression(expression, query) else { return [] }
            defer { xmlXPathFreeObject(result) }
            guard let nodes = result.pointee.nodesetval, let table = nodes.pointee.nodeTab else { return [] }
            return (0..<Int(nodes.pointee.nodeNr)).compactMap { i in
                guard let buffer = xmlBufferCreate() else { return nil }
                defer { xmlBufferFree(buffer) }
                guard xmlNodeBufGetContent(buffer, table[i]) == 0, let value = xmlBufferContent(buffer) else {
                    return nil
                }
                return String(cString: value)
            }
        }
        let root = URL(fileURLWithPath: "/workspace", isDirectory: true)
        let page = root.appendingPathComponent(entry)
        let base = attributes("(//base[@href])[1]/@href").first.flatMap { URL(string: $0, relativeTo: page) } ?? page
        let mime = "translate(normalize-space(@type),'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz')"
        let classic =
            "not(@type) or \(mime)='' or \(mime)='text/javascript' or \(mime)='application/javascript' or \(mime)='text/ecmascript' or \(mime)='application/ecmascript'"
        let urls = attributes(
            "//script[@src and not(@nomodule) and not(ancestor::template or ancestor::noscript or ancestor::textarea) and (\(classic))]/@src"
        )
        var seen: Set<String> = []
        guard !urls.isEmpty, let context = JSContext() else { return nil }
        for raw in urls {
            guard let url = URL(string: raw, relativeTo: base)?.absoluteURL, url.isFileURL else { continue }
            let absolute = url.standardizedFileURL.path
            guard absolute.hasPrefix("/workspace/") else { continue }
            let path = String(absolute.dropFirst("/workspace/".count))
            guard seen.insert(path).inserted, let source = files[path] else { continue }
            let units = Array(source.utf16)
            guard let script = units.withUnsafeBufferPointer({ JSStringCreateWithCharacters($0.baseAddress, $0.count) })
            else { continue }
            defer { JSStringRelease(script) }
            var exception: JSValueRef?
            if !JSCheckScriptSyntax(context.jsGlobalContextRef, script, nil, 1, &exception),
                let exception, let error = JSValue(jsValueRef: exception, in: context)
            {
                let line = Int(error.forProperty("line")?.toInt32() ?? 0)
                return Self(
                    path: path, line: line > 0 ? line : nil,
                    message: String((error.toString() ?? "SyntaxError").prefix(256)))
            }
        }
        return nil
    }
}
