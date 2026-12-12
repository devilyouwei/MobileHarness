#if os(iOS)
    import StorageFiles
    import SwiftUI
    import UI

    @MainActor struct WebAssembly {
        let browser: WebExecutionService
        let workspace: WebWorkspaceRenderer
        let binding: ActionAppBinding

        init(
            ui: UIContainer, disk: DiskFileStore, language: @escaping @Sendable () -> AppLanguage,
            source: @escaping WebWorkspaceRenderer.Source
        ) {
            let browser = WebExecutionService.make(windows: ui.windows, pages: ui.web)
            let workspace = WebWorkspaceRenderer(
                pages: ui.web, windows: ui.windows, disk: disk, source: source, language: language)
            self.browser = browser
            self.workspace = workspace
            binding = WebActionApp.bind(web: browser, ui: ui, workspaceRenderer: workspace).installingSurfaces {
                try Self.install(in: $0, pages: ui.web, browser: browser, workspace: workspace)
            }
        }

        private static func install(
            in installation: AppSurfaceInstallation, pages: WebPageContainer,
            browser: WebExecutionService, workspace: WebWorkspaceRenderer
        ) throws {
            let renderer: WindowState.Renderer = { item in
                if let page = pages.sessions[item.id] {
                    return AnyView(WebPageView(page: page, subtitle: item.subtitle))
                }
                return AnyView(ProgressView())
            }
            try installation.window(.web, lifecycle: { _ in browser }, renderer: renderer)
            try installation.window(
                WebWorkspaceRenderer.windowContent, lifecycle: { _ in workspace }, renderer: renderer)
        }
    }

    extension WebExecutionService {
        @MainActor static func make(windows: WindowState, pages: WebPageContainer) -> WebExecutionService {
            WebExecutionService(
                windows: windows,
                pageForWindow: { [pages] id in pages.sessions[id] },
                createPage: { [pages] id, reference in
                    try pages.createSession(windowID: id, reference: reference)
                },
                removePage: { [pages] id in pages.removeSession(windowID: id) },
                prepareImage: WebScreenshotImage.prepare)
        }
    }
#endif
