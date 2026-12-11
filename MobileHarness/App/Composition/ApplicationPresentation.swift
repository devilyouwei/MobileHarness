#if os(iOS)

    import Actions
    import Agents
    import Foundation
    import Observation
    import SwiftUI
    import UI

    private enum ApplicationPresentationError: Error { case missingBootstrap }

    /// Adapts domain-owned feature controls to UI-owned request ports; App performs no conversions.
    @available(iOS 27, *)
    @MainActor @Observable public final class ApplicationPresentation: ApplicationRootProviding, SettingsPageProviding {
        private let features: AgentContainer
        private let home: UIHomeContainer
        private let nativeUI: UIContainer
        private var writerArtifacts: (any WriterArtifactsControlling)?
        private let language: @Sendable () -> AppLanguage
        private let speechDiagnostic: SpeechDiagnosticState?
        public let runtimeLog: RuntimeLogState
        private let settingsPages = SettingsPages()
        public var onHomeVisibilityChanged: (@MainActor (Bool) -> Void)?
        public var onPreparationRequested: (@MainActor () -> Void)?
        public var onInteractionActivityChanged: (@MainActor () -> Void)?
        public var preparesHomeModels: Bool { !features.isolatedPresentation }
        public var notices: HomeNoticeState { home.notices }
        public func retryHomePreparation() {
            guard home.conversation.modelPreparation.showsRetry else { return }
            onPreparationRequested?()
        }
        public func interactionActivityChanged() { onInteractionActivityChanged?() }
        public func modelRequirementsChanged() { onPreparationRequested?() }
        public var bootstrap: (@MainActor () async throws -> Void)?
        public var onRetry: (() -> Void)?
        private var startupFailure: (any Error)?
        public var startupIssue: String? { startupFailure.map { String(describing: $0) } }
        public init(
            features: AgentContainer, nativeUI: UIContainer,
            speechDiagnostic: SpeechDiagnosticState? = nil,
            language: @escaping @Sendable () -> AppLanguage = { .english }
        ) {
            self.features = features
            self.nativeUI = nativeUI
            home = nativeUI.home
            runtimeLog = nativeUI.runtimeLog
            self.language = language
            self.speechDiagnostic = speechDiagnostic
            do {
                try settingsPages.install(using: self)
                try HistoryPages.install(in: navigation) { [weak self] in self?.recordDestinations ?? [] }
            } catch { startupFailure = error }
            updateLanguage()
            features.onModelConfigurationChanged = { [weak self] in self?.onPreparationRequested?() }
        }
        public func updateLanguage() {
            let selected = language()
            island.updateLanguage(selected)
            speechDiagnostic?.updateLanguage(selected)
        }
        @ObservationIgnored private var sessionPresentation: SessionPresentation?
        public var session: (any ApplicationSessionProviding)? {
            guard let source = features.speechPerception.presentation else {
                sessionPresentation = nil
                return nil
            }
            if sessionPresentation?.source !== source {
                sessionPresentation = SessionPresentation(source: source)
            }
            return sessionPresentation
        }
        public var windows: WindowState { nativeUI.windows }
        public var island: IslandState { nativeUI.island }
        public var navigation: NavigationState { nativeUI.navigation.state }
        public var cameraState: CameraState { features.visionPerception.cameraState }
        public var cameraControls: any CameraControlling { features.visionPerception.cameraControls }
        public var bluetoothState: BluetoothSettingsState { features.applicationControl.devices }
        public var bluetoothControls: any BluetoothControlling { features.applicationControl.bluetoothControls }
        public var settings: SettingsState { features.applicationControl.settings }
        public var settingsControls: any SettingsControlling { features.applicationControl.settingsControls }
        public var modelResources: ModelResourcesState { features.applicationControl.modelResources }
        public var modelResourceControls: any ModelResourcesControlling {
            features.applicationControl.modelResourceControls
        }
        public func startupOverlay() -> AnyView { settingsPages.startupOverlay(using: self) }
        public func prepareStartupOverlay() async { await settingsPages.prepareWelcome(using: self) }
        public var recordDestinations: [AgentRecordDestination] {
            let state = features.memory.historyState
            let controls = features.memory.history
            var destinations = [
                AgentRecordDestination(
                    id: "assistant", name: language().text("My Assistant"),
                    summary: language().text("Conversations, task summaries, and full model requests")
                ) {
                    ConversationHistoryView(state: state, controls: controls)
                }
            ]
            if let records = features.writer.records, let artifacts = writerArtifacts {
                destinations.append(
                    AgentRecordDestination(
                        id: "writer", name: language().text("My Writer"),
                        summary: language().text("Delegated tasks, conversations, and project files")
                    ) {
                        WriterRecordsView(controls: records, artifacts: artifacts)
                    })
            }
            return destinations
        }
        func bindWriterArtifacts(_ controls: (any WriterArtifactsControlling)?) {
            writerArtifacts = controls
        }
        public var audioDetectionState: AudioDetectionState? { session?.audioDetectionState }
        public var audioDetectionRequests: UIRequests<AudioDetectionInput, Void>? { session?.audioDetectionRequests }
        public func settingsDidSave() { if session == nil { retry() } }
        public func navigationChanged() {
            settingsPages.navigationChanged(navigation.path)
            onHomeVisibilityChanged?(nativeUI.navigation.state.path.isEmpty)
        }
        public func prepare(progress: @MainActor (String) -> Void) async throws {
            if let startupFailure { throw startupFailure }
            guard let bootstrap else { throw ApplicationPresentationError.missingBootstrap }
            try await bootstrap()
        }
        public func reportStartupFailure(_ error: any Error) { startupFailure = error }
        public func retry() { onRetry?() }
    }

    @available(iOS 27, *)
    @MainActor private final class SessionPresentation: ApplicationSessionProviding {
        let source: SpeechSessionPresentation
        let conversation: ConversationState
        let audioDetectionState: AudioDetectionState
        let listeningRequests: UIRequests<ListeningInput, Void>
        let audioDetectionRequests: UIRequests<AudioDetectionInput, Void>
        private let diagnosticState: SpeechDiagnosticState
        private let diagnostic: any SpeechDiagnosticControlling
        init(source: SpeechSessionPresentation) {
            self.source = source
            conversation = source.conversation
            audioDetectionState = source.audioDetectionState
            listeningRequests = source.listeningRequests
            audioDetectionRequests = source.detectionRequests
            diagnosticState = source.diagnosticState
            diagnostic = source.diagnostic
        }
        public func speechValidationContent() -> AnyView {
            AnyView(
                MossValidationView(
                    state: diagnosticState, controls: diagnostic,
                    autorun: ProcessInfo.processInfo.arguments.contains("-moss-autorun")))
        }
        public func chatValidationContent() -> AnyView {
            #if DEBUG
                AnyView(
                    ChatValidationView(validate: { [source] in
                        try await source.validateVoiceModels()
                    }))
            #else
                AnyView(EmptyView())
            #endif
        }
    }
#endif
