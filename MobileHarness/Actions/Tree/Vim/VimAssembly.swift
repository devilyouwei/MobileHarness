import FunctionContracts
import UI

@MainActor struct VimAssembly {
    let service: VimService
    let presentation: VimPresentation

    init(draft: any WorkspaceDraftAccess, windows: WindowState, directory: VimWindowDirectory) {
        service = VimService(workspace: draft)
        presentation = VimPresentation(windows: windows, service: service, directory: directory)
    }

    var binding: ActionAppBinding {
        let lifetime = ActionAppLifetime(worker: { await presentation.start() }, shutdown: stop)
        let binding = ActionAppBinding(VimActionApp.self, [VimActionApp(service: service, lifetime: lifetime)])
        #if os(iOS)
            return binding.installingSurfaces(presentation.register)
        #else
            return binding
        #endif
    }

    private func stop() async {
        await presentation.stop()
        await service.shutdown()
    }
}
