#if os(iOS)
    import Foundation
    import FunctionContracts
    import UI

    @available(iOS 27, *)
    extension ActionsBusinessAssembly {
        func makeUIFacades() -> ActionsUIFacades {
            let camera = self.camera.controls(for: ui.camera)
            let history = historyChanges.controls(for: ui.history)
            let controls = SettingsControls(
                resourcesUI: ui.modelResources, settingsUI: ui.settings, devicesUI: ui.devices,
                initialFence: device.fence, stopFence: device.stopFence)
            stopInteractions = { [historyChanges] in
                historyChanges.finish()
                await camera.shutdown()
                await history.shutdown()
                await controls.shutdown()
            }
            return ActionsUIFacades(
                camera: camera, history: history, resources: controls.resources, bluetooth: controls.bluetooth,
                settings: controls.settings, resourceOperations: controls.resourceOperations,
                settingsOperations: controls.settingsOperations,
                resourcesPresented: { controls.resources.acceptPresentedSnapshot() })
        }
    }
#endif
