#if os(iOS)
    import UI

    @available(iOS 27, *)
    @MainActor struct SettingsControls {
        let resources: ModelResourceInteractionWorkflow
        let resourceOperations: ModelResourcesClient
        let settings: SettingsFormController
        private let settingsOperations: ProviderSettingsClient
        let bluetooth: BluetoothInteractionWorkflow
        private let resourcesUI: UIModelResourcesContainer

        init(
            resourcesUI: UIModelResourcesContainer, settingsUI: UISettingsContainer,
            devicesUI: UIDeviceSettingsContainer, initialFence: String, stopFence: @escaping () -> String
        ) {
            let resourceOperations = ModelResourcesClient(container: resourcesUI)
            let resources = ModelResourceInteractionWorkflow(
                state: resourcesUI.presentation, operations: resourceOperations)
            let settingsOperations = ProviderSettingsClient(
                container: settingsUI, initial: SettingsProviderAdapter.initial)
            let settings = SettingsFormController(
                state: settingsUI.presentation, operations: settingsOperations,
                defaultModel: SettingsProviderAdapter.initial.model)
            let bluetoothControls = BluetoothInteractionWorkflow(
                state: devicesUI.presentation, initialFence: initialFence,
                fenceStop: stopFence,
                perform: { parameters in
                    if ["stopScan", "disconnect", "forget"].contains(parameters["operation"] ?? "") {
                        try await devicesUI.requests.submitControl(DeviceInput(parameters))
                    } else {
                        try await devicesUI.requests.submit(DeviceInput(parameters))
                    }
                })
            self.resourcesUI = resourcesUI
            self.resources = resources
            self.resourceOperations = resourceOperations
            self.settings = settings
            self.settingsOperations = settingsOperations
            self.bluetooth = bluetoothControls
        }

        func shutdown() async {
            resourcesUI.state.didApplySnapshot = nil
            await settings.shutdown()
            await resources.stopAndWait()
            await resourceOperations.shutdown()
            await settingsOperations.shutdown()
            await bluetooth.shutdown()
        }
    }
#endif
