#if os(iOS)
    import Foundation
    import FunctionContracts
    import UI

    /// The current history list subscribes while visible. A newer invalidation covers older ones.
    @MainActor
    final class HistoryArchiveChanges {
        private var closed = false
        private var latest: HistoryArchiveChange?
        private var subscriber: AsyncStream<HistoryArchiveChange>.Continuation?

        func subscribe() -> AsyncStream<HistoryArchiveChange> {
            guard !closed else { return AsyncStream { $0.finish() } }
            subscriber?.finish()
            let stream = AsyncStream<HistoryArchiveChange>.makeStream(bufferingPolicy: .bufferingNewest(1))
            if let latest { stream.continuation.yield(latest) }
            subscriber = stream.continuation
            return stream.stream
        }

        func publish(_ message: String?) {
            guard !closed else { return }
            let change = HistoryArchiveChange(failure: message)
            latest = change
            subscriber?.yield(change)
        }
        func finish() {
            closed = true
            subscriber?.finish()
            subscriber = nil
            latest = nil
        }
    }

    @available(iOS 27, *)
    extension ActionsBusinessAssembly {
        func makeUIFacades() -> ActionsUIFacades {
            let cameraUI = ui.camera
            let historyUI = ui.history
            let resourcesUI = ui.modelResources
            let settingsUI = ui.settings
            let devicesUI = ui.devices
            let camera = CameraInteractionWorkflow(
                presentation: cameraUI, activityState: self.camera.activityState,
                readPreview: { [previews = self.camera.previews] id in
                    return try previews.original(id)
                },
                perform: { input in
                    _ = try await cameraUI.requests.submit(input)
                })
            let history = ConversationHistoryWorkflow(
                state: historyUI.presentation, clearLogs: { _ = try await historyUI.requests.submit(.clearLogs($0)) },
                prepare: {},
                readSnapshot: { try await historyUI.readSnapshot() }, archiveChanges: historyChanges.subscribe,
                deleteArchive: { _ = try await historyUI.requests.submit(.delete($0)) },
                startNew: { _ = try await historyUI.requests.submit(.startNew) },
                summarize: { _ = try await historyUI.requests.submit(.summarize($0)) },
                readConversation: { id in
                    guard case .conversation(let value) = try await historyUI.requests.submit(.conversation(id)) else {
                        throw UIRequestError.stale
                    }
                    return value
                },
                readMessage: { id in
                    guard case .conversation(let value) = try await historyUI.requests.submit(.message(id)) else {
                        throw UIRequestError.stale
                    }
                    return value
                },
                readPage: { id, after, task in
                    guard case .conversation(let value) = try await historyUI.requests.submit(.page(id, after, task))
                    else { throw UIRequestError.stale }
                    return value
                },
                readArchives: { cursor in
                    guard case .archives(let value) = try await historyUI.requests.submit(.archives(cursor)) else {
                        throw UIRequestError.stale
                    }
                    return value
                })
            let resourceOperations = ModelResourcesClient(container: resourcesUI)
            let resources = ModelResourceInteractionWorkflow(
                state: resourcesUI.presentation, operations: resourceOperations)
            let settingsOperations = ProviderSettingsClient(
                container: settingsUI, initial: SettingsProviderAdapter.initial)
            let settings = SettingsFormController(
                state: settingsUI.presentation, operations: settingsOperations,
                defaultModel: SettingsProviderAdapter.initial.model)
            let bluetoothControls = BluetoothInteractionWorkflow(
                state: devicesUI.presentation, initialFence: device.fence,
                fenceStop: { [device] in device.stopFence() },
                perform: { parameters in
                    if ["stopScan", "disconnect", "forget"].contains(parameters["operation"] ?? "") {
                        try await devicesUI.requests.submitControl(DeviceInput(parameters))
                    } else {
                        try await devicesUI.requests.submit(DeviceInput(parameters))
                    }
                })
            stopInteractions = { [historyChanges] in
                historyChanges.finish()
                resourcesUI.state.didApplySnapshot = nil
                await camera.shutdown()
                await history.shutdown()
                await settings.shutdown()
                await resources.stopAndWait()
                await resourceOperations.shutdown()
                await settingsOperations.shutdown()
                await bluetoothControls.shutdown()
            }
            return ActionsUIFacades(
                camera: camera, history: history, resources: resources, bluetooth: bluetoothControls,
                settings: settings, resourceOperations: resourceOperations, settingsOperations: settingsOperations,
                resourcesPresented: { resources.acceptPresentedSnapshot() })
        }
    }
#endif
