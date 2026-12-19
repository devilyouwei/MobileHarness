import AgentCore
import CoreVideo
import Foundation
import FunctionContracts
import Gateway
import ModelKit
import OSLog
import Testing
import UI

@testable import Actions
@testable import Agents
@testable import PlatformKit

/// Test-only local input. Production UI and native capabilities supply their own typed receipts.
extension AgentManager {
    func receiveLocally(_ input: AgentInput, to target: AgentID) async throws -> DeliveryReport {
        let receiver = try agent(target)
        do {
            try await receiver.receive(input)
            return DeliveryReport(delivered: [target])
        } catch { return DeliveryReport(rejected: [target: String(describing: error)]) }
    }
    func publishLocally(_ input: AgentInput, to target: AgentID) async throws {
        try await agent(target).receive(input)
    }
}

/// Fixture convenience only: submissions use the real UI request source and role-owned receipts.
@MainActor struct ResourceTestRuntime {
    nonisolated let host: ApplicationControlExecutionSession
    let ui: UIContainer
    let resources: UIModelResourcesContainer
    let settings: UISettingsContainer
    let inventoryProbe: ResourceInventoryProbe
    nonisolated var agent: ApplicationControlAgent { host.agent }
    func prepareForInteraction() async throws { try await host.prepareForInteraction() }
    func shutdown() async {
        await host.shutdown()
        await ui.stop()
    }
    func perform(_ value: ModelResourceIntent) async throws {
        try await prepareForInteraction()
        let input: ResourcesInput
        switch value {
        case .download(let id, let endpoint, let cellular):
            input = .download(id, .init(endpoint: endpoint, allowsCellular: cellular))
        case .cancel(let id): input = .cancel(id)
        case .remove(let id): input = .remove(id)
        case .configureSpeech(let recognition, let synthesis):
            input = .save(.init(useCustomRecognition: recognition, useCustomSynthesis: synthesis))
        default: throw CommunicationError.unsupportedContract
        }
        if case .cancel = input {
            _ = try await resources.requests.submitControl(input)
        } else {
            _ = try await resources.requests.submit(input)
        }
    }
    func discover(_ draft: CloudSettingsDraft) async throws -> [String] {
        try await prepareForInteraction()
        guard case .models(let models) = try await settings.requests.submit(.discover(draft)) else {
            throw CommunicationError.invalidPayload
        }
        return models
    }
    func restoreSettings() async throws -> CloudSettingsDraft {
        try await prepareForInteraction()
        guard case .draft(let value) = try await settings.requests.submit(.restore) else {
            throw CommunicationError.invalidPayload
        }
        return value
    }
    func saveSettings(_ draft: CloudSettingsDraft) async throws {
        try await prepareForInteraction()
        _ = try await settings.requests.submit(.save(draft))
    }
    func controlDevice(_ parameters: [String: String]) async throws {
        try await prepareForInteraction()
        _ = try await ui.devices.requests.submit(DeviceInput(parameters))
    }
    func inventory() async throws -> String {
        try await prepareForInteraction()
        _ = try await resources.requests.submit(.refresh)
        return try await inventoryProbe.latest().encoded()
    }
    func preferences(_ intent: ModelResourceIntent) async throws -> String {
        try await prepareForInteraction()
        let value: ResourcesInput
        switch intent {
        case .restoreSource: value = .restore
        case .saveSource(
            let endpoint, let cellular, let recognition, let synthesis, let decision, let windows, let threshold,
            let enhancement, let keywordInterrupt, let models, let voice, let keywordThreshold):
            value = .save(
                .init(
                    endpoint: endpoint, allowsCellular: cellular,
                    useCustomRecognition: recognition, useCustomSynthesis: synthesis, useLocalDecision: decision,
                    vadOnsetWindows: windows, vadThreshold: threshold, useSpeechEnhancement: enhancement,
                    useKeywordInterrupt: keywordInterrupt, speechModels: models, synthesisVoice: voice,
                    keywordThreshold: keywordThreshold ?? 0.25))
        default: throw CommunicationError.unauthorized
        }
        guard case .source(let result) = try await resources.requests.submit(value) else {
            throw CommunicationError.invalidPayload
        }
        return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
    }
}
actor ResourceInventoryProbe: ModelResourceInventoryCapability {
    let capability: any ModelResourceInventoryCapability
    private var value: ModelResourceInventory?
    init(_ capability: any ModelResourceInventoryCapability) { self.capability = capability }
    func snapshotResources() async throws -> [ModelResourceFact] {
        let items = try await capability.snapshotResources()
        value = ModelResourceInventory(items: items)
        return items
    }
    func latest() throws -> ModelResourceInventory {
        guard let value else { throw CommunicationError.invalidPayload }
        return value
    }
}
actor ResourceTestPreferences: ModelResourcePreferencesCapability {
    private var value = ModelResourcePreferences()
    func restoreSource() -> ModelResourcePreferences { value }
    func saveSource(_ value: ModelResourcePreferences) -> ModelResourcePreferences {
        self.value = value
        return value
    }
}
@MainActor struct HistoryTestRuntime {
    let actions: ActionsContainer
    let assistant: AssistantAgent
    nonisolated let host: MemoryExecutionSession
    nonisolated let controls: ApplicationControlExecutionSession
    let ui: UIContainer
    let history: UIHistoryContainer
    nonisolated var agent: MemoryAgent { host.agent }
    func prepareForInteraction() async throws {
        try await host.prepareForInteraction()
        try await controls.prepareForInteraction()
    }
    func shutdown() async {
        await controls.shutdown()
        await host.shutdown()
        await assistant.stop()
        do { try await actions.stop() } catch { Issue.record(error) }
        await ui.stop()
    }
    func refresh() async throws {
        try await prepareForInteraction()
        let reply = try await history.readSnapshot()
        history.state.present(reply.snapshot, status: reply.checkpointError)
    }
    func startNew() async throws { _ = try await submit(.startNew) }
    func summarize(_ id: String) async throws { _ = try await submit(.summarize(id)) }
    func deleteArchived(_ id: String) async throws { _ = try await submit(.delete(id)) }
    func query(_ query: HistoryReadQuery) async throws -> HistoryReply {
        let value: HistoryInput
        switch query {
        case .snapshot: value = .refresh
        case .conversation(let id): value = .conversation(id)
        case .message(let id): value = .message(id)
        case .page(let id, let after): value = .page(id, after)
        case .archives(let before): value = .archives(before)
        }
        return try await submit(value)
    }
    private func submit(_ value: HistoryInput) async throws -> HistoryReply {
        try await prepareForInteraction()
        return try await history.requests.submit(value)
    }
}
@MainActor struct CameraTestRuntime {
    nonisolated let host: VisionPerceptionExecutionSession
    let ui: UIContainer
    let camera: UICameraContainer
    nonisolated var agent: VisionPerceptionAgent { host.agent }
    func prepareForInteraction() async throws { try await host.prepareForInteraction() }
    func shutdown() async {
        await host.shutdown()
        await ui.stop()
    }
    @discardableResult func perform(
        _ operation: CameraCaptureIntent.Operation,
        facing: CameraCaptureIntent.Facing? = nil, previewID: String? = nil
    ) async throws -> String? {
        try await prepareForInteraction()
        guard let kind = CameraInput.Operation(rawValue: operation.rawValue) else {
            throw CommunicationError.unauthorized
        }
        return try await camera.requests.submit(
            .init(kind, facing: facing.map { $0 == .front ? .front : .back }, previewID: previewID))
    }
}

@MainActor final class ResourceProviderPersistence: ProviderSettingsPersistence {
    private var value: ProviderSettings?
    func load() async throws -> ProviderSettings? { value }
    func save(_ value: ProviderSettings?) async throws { self.value = value }
    func service() -> ProviderSettingsService {
        ProviderSettingsService(
            store: self,
            runtime: .init(
                initial: .init(enabled: false, url: "https://example.invalid", key: "", model: "fixture"),
                prepare: { _ in {} }, beginChange: {}, endChange: {}))
    }
}

/// Synthetic media fixtures drive the Actions capture session; no routing or buffering.
func processMicrophoneFixture(_ input: AgentInput, using agent: SpeechPerceptionAgent) async throws {
    guard case .audio(let audio) = input.payload else { throw HarnessError.unsupportedInput }
    guard !input.metadata.expired else { throw CommunicationError.expired }
    let samples = audio.samples
    try await agent.processMicrophone(
        MicrophoneFrame(
            samples: samples, sampleRate: audio.sampleRate, sequence: audio.sequence,
            layout: audio.layout == .mono ? .mono : .firstOrderAmbisonicsACNSN3D,
            timestamp: audio.timestamp, capturedAt: audio.capturedAt),
        sessionID: input.sessionID, captureGeneration: input.metadata.generation ?? input.sessionID)
}

func syntheticCameraFrame(
    width: Int, height: Int, value: UInt8 = 0, gray64: Data? = nil,
    sequence: UInt64, timestamp: Double, rotation: Int = 0,
    capturedAt: ContinuousClock.Instant = .now
) throws -> CameraFrame {
    var buffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(
        kCFAllocatorDefault,
        rotation % 2 == 0 ? width : height, rotation % 2 == 0 ? height : width,
        kCVPixelFormatType_32BGRA, nil, &buffer)
    guard status == kCVReturnSuccess, let buffer else { throw ImageInputError.invalidFrame }
    CVPixelBufferLockBaseAddress(buffer, [])
    if let bytes = CVPixelBufferGetBaseAddress(buffer) {
        bytes.initializeMemory(
            as: UInt8.self, repeating: value,
            count: CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return CameraFrame(
        width: width, height: height, pixels: buffer,
        gray64: gray64 ?? Data(repeating: value, count: 4096), sequence: sequence,
        timestamp: timestamp, capturedAt: capturedAt, rotation: rotation)
}

func syntheticCameraImage(
    width: Int, height: Int, value: UInt8 = 0, gray64: Data? = nil,
    sequence: UInt64, timestamp: Double, rotation: Int = 0,
    capturedAt: ContinuousClock.Instant? = nil
) throws -> ImageInput {
    let frame = try syntheticCameraFrame(
        width: width, height: height, value: value, gray64: gray64,
        sequence: sequence, timestamp: timestamp, rotation: rotation, capturedAt: capturedAt ?? .now)
    return try ImageInput(
        width: width, height: height, attachment: frame,
        sequence: sequence, timestamp: timestamp, rotation: rotation, capturedAt: capturedAt)
}

func processCameraFixture(_ input: AgentInput, using agent: VisionFixture) async throws {
    guard case .image(let image) = input.payload,
        let native = image.attachment as? CameraFrame
    else { throw ImageInputError.invalidFrame }
    guard image.sequence == native.sequence, image.width == native.width, image.height == native.height,
        image.rotation == native.rotation, image.timestamp == native.timestamp
    else { throw ImageInputError.invalidFrame }
    try await agent.source.receive(native, generation: input.sessionID, id: input.id)
}

actor NativeMicrophoneFixture: AudioCaptureObserving {
    nonisolated let capture = MicrophoneCapture()
    private var playback = AudioPlaybackSnapshot()
    func listenCapture() throws -> MicrophoneCaptureInput { try capture.subscribe() }
    func playbackSnapshot() async -> AudioPlaybackSnapshot { playback }
    func setPlayback(_ value: AudioPlaybackSnapshot) { playback = value }
}

func syntheticAudioInput(
    samples: Data, sampleRate: Int, sequence: UInt64, timestamp: Double,
    layout: AudioChannelLayout = .mono, capturedAt: ContinuousClock.Instant = .now
) throws -> AudioInput {
    guard samples.count.isMultiple(of: MemoryLayout<Float>.size) else {
        throw AudioValidationError.invalidRequest("Invalid synthetic PCM bytes")
    }
    let pcm = samples.withUnsafeBytes { bytes in
        stride(from: 0, to: bytes.count, by: MemoryLayout<Float>.size).map {
            bytes.loadUnaligned(fromByteOffset: $0, as: Float.self)
        }
    }
    return try AudioInput(
        samples: pcm, sampleRate: sampleRate, sequence: sequence,
        timestamp: timestamp, layout: layout, capturedAt: capturedAt)
}

// Production roles never construct or receive native PCM.
extension SpeechPerceptionAgent {
    init(
        recognition: any SpeechRecognitionCapability, vad: any VoiceActivityCapability,
        enhancement: (any SpeechEnhancementCapability)? = nil,
        speechEnhancementEnabled: @escaping @Sendable () async throws -> Bool = { false },
        keywordSpotting: (any KeywordSpottingCapability)? = nil,
        endpointConfirmation: (any SpeechEndpointCapability)? = nil,
        keywordDetection: @escaping @Sendable () async throws -> (enabled: Bool, threshold: Double) = { (false, 0.25) },
        sessionID: String, interactionSessionID: String? = nil, configuration: AgentConfiguration? = nil,
        mode: Mode = .speechAndSoundSource, residentListening: Bool = false,
        uiHome: UIHomeContainer? = nil, microphoneInput: (any AudioCaptureObserving)? = nil,
        microphoneSpectrum: (any SpectrumPresenting)? = nil,
        microphoneObservation: (@MainActor @Sendable (MicrophoneObservation) -> Void)? = nil,
        keywordTestAudio: (@Sendable ([Float]) async throws -> Void)? = nil,
        policyPublicationFailure: @escaping @Sendable (any Error) -> Void = { error in
            Logger(subsystem: "dev.mobileharness", category: "SpeechListening").error(
                "Listening policy publication failed: \(String(describing: error), privacy: .public)")
        },
        speechDetection: @escaping @Sendable () async throws -> (windows: Int, threshold: Double) = { (8, 0.65) },
        eventNodes: SpeechEventNodes = .init(), context: AgentContextRepository<SpeechPerceptionContextState>
    ) throws {
        let actions = try SpeechInputSession(
            recognition: recognition, vad: vad, enhancement: enhancement,
            speechEnhancementEnabled: speechEnhancementEnabled, keywordSpotting: keywordSpotting,
            endpointConfirmation: endpointConfirmation, keywordDetection: keywordDetection,
            sessionID: sessionID, detectsKeywords: interactionSessionID != nil, mode: mode,
            residentListening: residentListening,
            microphoneInput: microphoneInput, microphoneSpectrum: microphoneSpectrum,
            microphoneObservation: microphoneObservation, keywordTestAudio: keywordTestAudio,
            speechDetection: speechDetection, events: eventNodes,
            vocabulary: keywordSpotting == nil ? nil : try SpeechKeywordLexicon.load().vocabulary)
        try self.init(
            actions: actions, sessionID: sessionID, interactionSessionID: interactionSessionID,
            configuration: configuration, mode: mode, residentListening: residentListening, uiHome: uiHome,
            policyPublicationFailure: policyPublicationFailure, context: context)
    }

    /// Drive the installed Speech policy without starting hardware in PCM fixtures.
    @discardableResult
    func commitTestListening(_ enabled: Bool?, ticket: UUID? = nil) async throws -> SpeechActions.ListeningPolicy {
        let runtime = await actions.nodes.runtime
        let policy = try await runtime.commit(enabled, ticket: ticket)
        await runtime.notify(policy, userInitiated: ticket != nil)
        return policy
    }
    func revokeTestListening() async {
        let runtime = await actions.nodes.runtime
        if let policy = await runtime.retireListening() { await runtime.notify(policy, userInitiated: true) }
    }
    func processMicrophone(_ frame: MicrophoneFrame, sessionID: String, captureGeneration: String) async throws {
        guard lifecycle == .running else { throw HarnessError.notRunning }
        do {
            try await actions.processMicrophone(frame, sessionID: sessionID, captureGeneration: captureGeneration)
        } catch SpeechAdmissionError.scopeClosed { throw CommunicationError.scopeClosed } catch SpeechAdmissionError
            .outOfOrder
        { throw CommunicationError.outOfOrder } catch SpeechAdmissionError.notRunning { throw HarnessError.notRunning }
    }
    func bindMicrophoneGeneration(_ id: String?, keywordDetection: (enabled: Bool, threshold: Float) = (false, 0.25))
        async
    {
        await actions.bindMicrophoneGeneration(id, keywordDetection: keywordDetection)
    }
    func setCaptureDuplex(_ full: Bool) async { await actions.setCaptureDuplex(full) }
    func configureEnhancement() async throws { try await actions.configureEnhancement() }
    func beginVADCapture() async { await actions.beginVADCapture() }
    func endVADCapture() async { await actions.endVADCapture() }
    func admitsMicrophone(sessionID: String, capturedAt: ContinuousClock.Instant? = nil) async throws -> Bool {
        try await actions.admitsMicrophone(sessionID: sessionID, capturedAt: capturedAt)
    }
}

/// Connect the production native source to the same semantic consumer without requiring iOS composition.
actor VisionFixture: Agent {
    nonisolated let source: PoseInferenceSession
    nonisolated let consumer: VisionEventInput
    nonisolated let outputs: AsyncStream<OutputEnvelope>
    nonisolated let descriptor: AgentDescriptor
    init(
        pose: any PoseCapability, sessionID: String, sampling: FrameSamplingConfiguration? = nil,
        context: AgentContextRepository<VisionPublicationContext>
    ) throws {
        source = try PoseInferenceSession(pose: pose, sessionID: sessionID, sampling: sampling)
        consumer = VisionEventInput(sessionID: sessionID, context: context)
        outputs = consumer.outputs
        descriptor = AgentDescriptor(
            category: .perception, id: .visionPerception, name: "Pose fixture",
            inputs: [], outputs: [.communication, .control, .nodeRequest],
            capabilities: try VisionEventInput.runtimeCapabilities())
    }
    func start() async throws { try await source.start { [consumer] in try await consumer.receive($0) } }
    func pause() async throws { try await source.pause() }
    func resume() async throws { try await source.resume() }
    func stop() async {
        await source.stop()
        await consumer.stop()
    }
    func receive(_ input: AgentInput) throws { throw HarnessError.unsupportedInput }
    func status() async -> AgentStatus {
        let snapshot = await source.status()
        let lifecycle: AgentLifecycle =
            switch snapshot.lifecycle {
            case .registered: .registered
            case .running: .running
            case .paused: .paused
            case .failed: .failed
            case .stopped: .stopped
            }
        return AgentStatus(
            lifecycle: lifecycle, queuedInputs: snapshot.queuedInputs, processedInputs: snapshot.processedInputs)
    }
}

extension FrameCadence {
    mutating func accepts(_ image: ImageInput, at now: ContinuousClock.Instant? = nil) throws -> Bool {
        guard let frame = image.attachment as? CameraFrame else { throw VisionInputError.invalidFrame }
        return try accepts(frame, at: now)
    }
}
