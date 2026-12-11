#if os(iOS)
    import SwiftUI
    import UI

    @MainActor enum WebAssembly {
        static func install(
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
