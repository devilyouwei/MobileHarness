#if os(iOS)
    import AgentCore
    import Foundation
    import Observation
    import UI
    import FunctionContracts

    @available(iOS 27, *)
    @MainActor @Observable
    public final class ApplicationControlContainer {
        public func activity() async -> AgentRoleActivity {
            let status = await session?.agent.status()
            return .init(
                id: "applicationcontrol", phase: status?.lifecycle.rawValue, queuedInputs: status?.queuedInputs,
                processedInputs: status?.processedInputs, installed: session != nil, closed: closed)
        }

        @ObservationIgnored private var session: ApplicationControlExecutionSession?
        @ObservationIgnored private var closed = false
        private let historyUI: UIHistoryContainer
        private let settingsUI: UISettingsContainer
        private let resourcesUI: UIModelResourcesContainer
        private let deviceAccess: any AgentDeviceAccess
        private let devicesUI: UIDeviceSettingsContainer
        private let diagnosticsUI: UIDiagnosticsContainer
        private let facades: AgentUIFacades
        private let failures: ContainerFailureChannel
        init(
            history: UIHistoryContainer, settings: UISettingsContainer, resources: UIModelResourcesContainer,
            diagnostics: UIDiagnosticsContainer,
            devices: UIDeviceSettingsContainer, deviceAccess: any AgentDeviceAccess, facades: AgentUIFacades,
            failures: ContainerFailureChannel
        ) {
            historyUI = history
            diagnosticsUI = diagnostics
            settingsUI = settings
            resourcesUI = resources
            self.deviceAccess = deviceAccess
            devicesUI = devices
            self.facades = facades
            self.failures = failures
        }
        public var devices: BluetoothSettingsState { devicesUI.state }

        func setInputAvailable(_ value: Bool) {
            historyUI.requests.setAvailable(value)
            settingsUI.requests.setAvailable(value)
            resourcesUI.requests.setAvailable(value)
            devicesUI.requests.setAvailable(value)
            diagnosticsUI.detectionRequests.setAvailable(value)
            diagnosticsUI.audioDetection.wakeNameRequests.setAvailable(value)
            diagnosticsUI.audioDetection.interruptionKeywordRequests.setAvailable(value)
        }
        func install(_ session: ApplicationControlExecutionSession) throws {
            guard !closed else { throw AgentContainerError.stopped }
            guard self.session == nil else { throw AgentContainerError.busy }
            self.session = session
            observeDeviceSnapshot()
        }
        private func observeDeviceSnapshot() {
            guard !closed else { return }
            // Track reads of device facts only. Applying a reply changes UI-owned presentation state.
            let snapshot = withObservationTracking {
                deviceAccess.snapshot
            } onChange: { [weak self] in
                Task { @MainActor in self?.observeDeviceSnapshot() }
            }
            devicesUI.state.apply(snapshot)
        }
        func start() async throws {
            guard !closed else { throw AgentContainerError.stopped }
            guard let session else { throw AgentContainerError.unavailable }
            try await session.prepareForInteraction()
        }
        func setForeground(_ value: Bool) async throws {
            guard !closed else { throw AgentContainerError.stopped }
            guard let session else { return }
            if !value { await session.agent.stopDetection() }
            await session.agent.setResourceObservationForeground(value)
            let state = await session.agent.status().lifecycle
            if value, state == .paused { try await session.agent.resume() }
            if !value, state == .running { try await session.agent.pause() }
        }
        func stop() async throws {
            closed = true
            await environmentInputs.shutdown()
            await session?.shutdown()
            if let failure = await session?.cleanupFailure { throw failure }
        }
        @ObservationIgnored private lazy var environmentInputs: ApplicationEnvironmentInputs = makeEnvironmentInputs()
        private func makeEnvironmentInputs() -> ApplicationEnvironmentInputs {
            ApplicationEnvironmentInputs(
                deliver: { [weak self] fact in
                    guard let self, !self.closed, let session = self.session else { throw CancellationError() }
                    try await session.agent.observeEnvironment(fact)
                },
                failed: { [failures] error in
                    failures.report(
                        module: "agents", component: "applicationControl.environment", operation: "observe",
                        error: error)
                })
        }
        func reportEnvironment(_ category: AppEnvironmentFact.Category, value: String, modelName: String? = nil) {
            guard !closed else { return }
            environmentInputs.report(category, value: value, modelName: modelName)
        }
        var modelResourcesWorkflow: any ModelResourcesOperating { facades.resourceOperations }
        var settingsWorkflow: any SettingsOperating { facades.settingsOperations }
        public var modelResources: ModelResourcesState { resourcesUI.state }
        public var modelResourceControls: any ModelResourcesControlling { facades.resources }
        public var settings: SettingsState { settingsUI.state }
        public var settingsControls: any SettingsControlling { facades.settings }
        public var bluetoothControls: any BluetoothControlling { facades.bluetooth }
        func acceptResourceSnapshot() { facades.resourcesPresented() }
    }
#endif
