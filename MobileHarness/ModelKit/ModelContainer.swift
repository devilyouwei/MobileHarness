import Foundation
@_spi(InferenceAdapter) import ModelKit
import ModelKitD3
import ModelKitHub
import ModelKitOpenAI
@_spi(ModelAssembly) import ModelKitRuntime
import OSLog

public protocol ModelResourceControlling: Sendable {
    func load() async throws
    func warmup() async throws
    func warmup(reportLoading: @escaping @Sendable (Bool) async -> Void) async throws
    func unload() async throws
    func status() async throws -> ModelState
}
public struct LocalModelDescriptor: Sendable {
    public let identity: InferenceModelIdentity
    public let artifactID: String?
    public let supportsChat: Bool
    public let supportsToolCalls: Bool
    public let supportsNativeDecision: Bool
    public let supportsChatDecision: Bool
    public let availability: CapabilityAvailability
    public let artifactInstalled: Bool?
}

public protocol ModelLanguageProviding: ChatCapability, ModelResourceControlling {
    var decision: any ModelDecisionProviding { get }
    func localModels() async throws -> [LocalModelDescriptor]
    func localChatDecisionModel(_ id: String) async throws -> ChatModel
    func localDecisionModel(_ id: String) async throws -> (any ModelDecisionProviding)?
    func decisionModel(_ id: String) -> (any ModelDecisionProviding)?
    func configure(_ configuration: OpenAIChatConfiguration?) async throws
    func configure(_ configuration: OpenAIChatConfiguration?, localModelID: String) async throws
    func localChatModel(_ id: String) async throws -> ChatModel
    func chatModel(configuration: OpenAIChatConfiguration?) async throws -> ChatModel
}
extension ModelLanguageProviding {
    public func localModels() async throws -> [LocalModelDescriptor] { [] }

    public func localChatDecisionModel(_ id: String) async throws -> ChatModel { try await localChatModel(id) }

    public func localDecisionModel(_ id: String) async throws -> (any ModelDecisionProviding)? {
        decisionModel(id)
    }

    public func configure(_ configuration: OpenAIChatConfiguration?, localModelID: String) async throws {
        guard localModelID == "gemma4-e2b" else {
            throw CapabilityError.unavailable("Local Chat model is not supported")
        }
        try await configure(configuration)
    }

    public func localChatModel(_ id: String) async throws -> ChatModel {
        guard id == "gemma4-e2b" else { throw CapabilityError.unavailable("Local Chat model is not supported") }
        return try await chatModel(configuration: nil)
    }

    public func decisionModel(_ id: String) -> (any ModelDecisionProviding)? {
        id == "d3-edge" ? decision : nil
    }

    public func chatModel(configuration: OpenAIChatConfiguration?) async throws -> ChatModel {
        throw CapabilityError.unavailable("Configured chat is not supported by this host")
    }
}
public protocol ModelSpeechProviding: Sendable {
    var recognition: any SpeechRecognitionCapability { get }
    var synthesis: any SpeechSynthesisCapability { get }
    var voiceActivity: any VoiceActivityCapability { get }
    var enhancement: any SpeechEnhancementCapability { get }
    var keywordSpotting: (any KeywordSpottingCapability)? { get }
    var endpointConfirmation: (any SpeechEndpointCapability)? { get }
    func configure(recognition: Bool, synthesis: Bool) async throws
    func configureSpeechModels(_ models: [String: String]) async throws
    func configureSpeechModels(_ models: [String: String], synthesisVoice: String?) async throws
    func load(_ capability: ProvidedCapability) async throws
    func warmup(_ capability: ProvidedCapability) async throws
    func warmup(_ capability: ProvidedCapability, reportLoading: @escaping @Sendable (Bool) async -> Void) async throws
    func unload(_ capability: ProvidedCapability) async throws
    func status(_ capability: ProvidedCapability) async throws -> ModelState
}
extension ModelSpeechProviding {
    public var keywordSpotting: (any KeywordSpottingCapability)? { nil }
    public var endpointConfirmation: (any SpeechEndpointCapability)? { nil }
    public func configureSpeechModels(_ models: [String: String], synthesisVoice: String?) async throws {
        guard synthesisVoice == nil else { throw CapabilityError.invalidRequest("Synthesis voices are unavailable") }
        try await configureSpeechModels(models)
    }
    public func configureSpeechModels(_ models: [String: String]) async throws {
        try await configure(
            recognition: models[ProvidedCapability.recognition.rawValue] == "nemotron-local",
            synthesis: models[ProvidedCapability.synthesis.rawValue] == "moss-tts-nano")
    }
}

public protocol ModelDecisionProviding: DecisionCapability, ModelResourceControlling {}
public protocol ModelVisionProviding: PoseCapability, ModelResourceControlling {
    var face: (any FaceCapability)? { get }
    var hand: (any HandCapability)? { get }
}
extension ModelVisionProviding {
    public var face: (any FaceCapability)? { nil }
    public var hand: (any HandCapability)? { nil }
}
public protocol ModelArtifactsManaging: Sendable {
    func upsertArtifact(_ artifact: ModelArtifact) async throws
    func prepare() async throws
    func observeArtifactChanges() async throws -> ModelKit.StateSignalListener<UInt64>
    func artifactSnapshots() async throws -> [ModelArtifactSnapshot]
    func downloadArtifact(_ id: String, source: ModelDownloadSource) async throws
    func cancelArtifact(_ id: String) async throws
    func removeArtifact(_ id: String, quiesce: @escaping @Sendable () async -> Void) async throws
}
extension ModelArtifactsManaging {
    public func upsertArtifact(_ artifact: ModelArtifact) async throws { throw ModelArtifactError.invalidCatalog }
}
public struct ModelArtifactConfiguration: Sendable {
    public let catalog: ModelArtifactCatalog
    public let storage: any ModelArtifactStorage
    public let downloader: (any ModelArtifactDownloader)?
    public init(
        catalog: ModelArtifactCatalog, storage: any ModelArtifactStorage,
        downloader: (any ModelArtifactDownloader)? = nil
    ) {
        self.catalog = catalog
        self.storage = storage
        self.downloader = downloader
    }
}

/// App-owned root. Child ports are stable and never resolve a global or replacement root.
@MainActor public final class ModelContainer {
    public let language: ModelLanguageContainer
    public let speech: ModelSpeechContainer
    public let vision: ModelVisionContainer
    public let artifacts: ModelArtifactsContainer
    private let scope: ModelScope
    private let admission: InferenceAdmission
    private var rootFailure: ModelFailure?
    private var started = false
    private var stopped = false
    private var cleanupJoined = false
    private var suspension: Task<Void, Never>?
    private var speechPreparation: Task<Void, Never>?
    private let hasManagedArtifacts: Bool
    private var shutdown: Task<Void, Error>?
    public init(
        resources: URL? = nil,
        prepareArtifacts: (@Sendable () async throws -> ModelArtifactConfiguration)? = nil,
        onFailure: @escaping @Sendable (String, String, any Error) -> Void = { _, _, _ in },
        maximumPendingLocalChats: Int = 8,
        recognitionLocale: @escaping @Sendable () -> String = { "en-US" },
        preparesInstalledSpeechDetectors: Bool = true
    ) {
        let admission = InferenceAdmission(open: false)
        let artifactPreparation: (@Sendable () async throws -> ModelArtifactConfiguration)?
        if let prepareArtifacts {
            artifactPreparation = prepareArtifacts
        } else if resources == nil {
            artifactPreparation = {
                ModelArtifactConfiguration(
                    catalog: try .bundled(), storage: try ModelArtifactDiskStorage(),
                    downloader: HuggingFaceArtifactDownloader())
            }
        } else {
            artifactPreparation = nil
        }
        let scope = ModelScope(
            resources: resources
                ?? ModelArtifactDiskStorage.defaultRoot.appendingPathComponent("installed", isDirectory: true),
            admission: admission, prepareArtifacts: artifactPreparation, onFailure: onFailure,
            maximumPendingLocalChats: maximumPendingLocalChats, recognitionLocale: recognitionLocale)
        self.admission = admission
        self.scope = scope
        self.hasManagedArtifacts = preparesInstalledSpeechDetectors && artifactPreparation != nil
        language = ModelLanguageContainer(scope: scope)
        speech = ModelSpeechContainer(scope: scope)
        vision = ModelVisionContainer(scope: scope)
        artifacts = ModelArtifactsContainer(scope: scope)
    }
    public func stateSnapshot() async throws -> ModelStateSnapshot {
        try Task.checkCancellation()
        return ModelStateSnapshot(
            path: "model",
            runtime: ["started": .flag(started), "stopped": .flag(stopped), "cleanupJoined": .flag(cleanupJoined)],
            health: rootFailure == nil ? .unknown : .fault,
            issues: rootFailure.map { [.init(code: $0.code.rawValue, impact: "modelCapabilityUnavailable")] } ?? [],
            children: ["model.language", "model.speech", "model.vision", "model.artifacts"].map { .init(path: $0) })
    }
    public func stateReaders() async throws -> [String: ModelStateSnapshot.Reader] {
        var readers: [String: ModelStateSnapshot.Reader] = [
            "model": ModelStateSnapshot.reader(of: self) { try await $0.stateSnapshot() },
            "model.language": ModelStateSnapshot.reader(of: language) { try await $0.stateSnapshot() },
            "model.speech": ModelStateSnapshot.reader(of: speech) { try await $0.stateSnapshot() },
            "model.vision": ModelStateSnapshot.reader(of: vision) { try await $0.stateSnapshot() },
            "model.artifacts": ModelStateSnapshot.reader(of: artifacts) { try await $0.stateSnapshot() },
        ]
        for (component, capabilities) in [
            ("language", [ProvidedCapability.chat, .decision]),
            (
                "speech",
                [.recognition, .synthesis, .voiceActivity, .enhancement, .keywordSpotting, .endpointConfirmation]
            ),
            ("vision", [.pose]),
        ] {
            readers.merge(try await scope.resourceStateReaders(component, capabilities: capabilities)) { _, new in new }
        }
        return readers
    }
    public func start() async throws(ModelFailure) {
        do {
            guard !stopped else { throw InferenceAdmissionError.stopped }
            if started { return }
            _ = try await scope.prepare()
            guard !stopped else { throw InferenceAdmissionError.stopped }
            started = true
            // Foreground is granted by the lifecycle graph, after all required starts succeed.
        } catch {
            let failure = scope.report("root", "start", error)
            if failure.code == .cleanupFailed || failure.code == .executionFailed { rootFailure = failure }
            throw failure
        }
    }
    public func invalidate() {
        admission.close()
        speechPreparation?.cancel()
        guard suspension == nil else { return }
        suspension = Task { [scope, speechPreparation] in
            await speechPreparation?.value
            await scope.suspend()
        }
    }
    public func setForeground(_ active: Bool) async throws(ModelFailure) {
        do {
            if !active { invalidate() }
            await suspension?.value
            if active {
                guard started, !stopped else { throw InferenceAdmissionError.stopped }
                suspension = nil
                try admission.resume()
                prepareInstalledSpeechDetectors()
            }
        } catch {
            let failure = scope.report("root", "setForeground", error)
            if failure.code == .cleanupFailed || failure.code == .executionFailed { rootFailure = failure }
            throw failure
        }
    }
    private func prepareInstalledSpeechDetectors() {
        guard hasManagedArtifacts, speechPreparation == nil else { return }
        speechPreparation = Task { [weak self, artifacts, scope] in
            defer { self?.speechPreparation = nil }
            var listener: ModelKit.StateSignalListener<UInt64>?
            do {
                try await artifacts.prepare()
                let changes = try await artifacts.observeArtifactChanges()
                listener = changes
                let detectors = SpeechModelOption.catalog.filter {
                    ($0.capability == .keywordSpotting || $0.capability == .endpointConfirmation)
                        && $0.artifactID != nil
                }
                var previouslyInstalled: Set<String> = []
                for try await _ in changes {
                    try Task.checkCancellation()
                    let installed = Set(
                        try await artifacts.artifactSnapshots().compactMap {
                            $0.phase == .installed ? $0.artifact.id : nil
                        })
                    let added = installed.subtracting(previouslyInstalled)
                    previouslyInstalled = installed
                    for option in detectors {
                        guard let artifact = option.artifactID, added.contains(artifact) else { continue }
                        do {
                            try await scope.perform("speech", "\(option.capability.rawValue).warmup") { manager in
                                let id = ModelID(option.id)
                                if try await manager.status(id) != .ready { try await manager.warmup(id) }
                            }
                            if option.capability == .keywordSpotting {
                                Logger(subsystem: "dev.mobileharness", category: "SpeechKeyword")
                                    .notice("Installed Zipformer is ready for streaming keyword detection")
                            }
                        } catch {
                            _ = scope.report("speech", "\(option.capability.rawValue).prepare", error)
                        }
                    }
                }
            } catch is CancellationError {
            } catch {
                _ = scope.report("speech", "detectors.observe", error)
            }
            await listener?.cancel()
            await listener?.join()
        }
    }

    public func handleMemoryPressure() async { await scope.memoryPressure() }
    public func stop() async throws(ModelFailure) {
        do {
            if let shutdown { return try await shutdown.value }
            stopped = true
            admission.close(terminal: true)
            speechPreparation?.cancel()
            let suspension = suspension
            let task = Task { [scope, speechPreparation] in
                await speechPreparation?.value
                await suspension?.value
                try await scope.stop()
            }
            shutdown = task
            try await task.value
            cleanupJoined = true
        } catch {
            let failure = scope.report("root", "stop", error)
            if failure.code == .cleanupFailed || failure.code == .executionFailed { rootFailure = failure }
            throw failure
        }
    }
}

private actor ModelScope {
    let resources: URL
    let admission: InferenceAdmission
    let selection: SpeechSelection
    let failure: @Sendable (String, String, any Error) -> Void
    private let prepareArtifacts: (@Sendable () async throws -> ModelArtifactConfiguration)?
    private var preparedManager: ModelManager?
    private var assembly: Task<ModelManager, Error>?
    private var closed = false
    private var waiters = 0
    private var updating = false
    private var cloudChat: OpenAIChatConfiguration?
    private var assistantLocalModelID = "gemma4-e2b"
    private struct CloudBinding {
        let configuration: OpenAIChatConfiguration
        let id: ModelID
        let capability: Task<any ChatCapability, Error>
    }
    private var cloudBindings: [CloudBinding] = []
    private var modelNames: [String: String] = [:]
    private var localChats: [String: SerialChat] = [:]
    private let maximumPendingLocalChats: Int
    init(
        resources: URL, admission: InferenceAdmission,
        prepareArtifacts: (@Sendable () async throws -> ModelArtifactConfiguration)?,
        onFailure: @escaping @Sendable (String, String, any Error) -> Void, maximumPendingLocalChats: Int,
        recognitionLocale: @escaping @Sendable () -> String
    ) {
        self.resources = resources
        self.admission = admission
        selection = SpeechSelection(recognitionLocale: recognitionLocale)
        self.prepareArtifacts = prepareArtifacts
        failure = onFailure
        self.maximumPendingLocalChats = maximumPendingLocalChats
    }
    func stateSnapshot(_ component: String, capabilities: [ProvidedCapability]) async throws -> ModelStateSnapshot {
        try Task.checkCancellation()
        var runtime: [String: ModelStateSnapshot.Value] = [:]
        let ids = await preparedManager?.resourceIDs(capabilities: Set(capabilities)) ?? []
        let children = ids.map { ModelStateSnapshot.Reference(path: "model." + component + "." + $0) }
        if component == "speech" {
            let preferences = await selection.stateSnapshot()
            runtime["preferCustomRecognition"] = .flag(preferences.recognition)
            runtime["preferCustomSynthesis"] = .flag(preferences.synthesis)
        }
        if component == "artifacts", let value = await preparedManager?.artifactStateSnapshot() {
            runtime.merge([
                "restored": .flag(value.restored), "queued": .count(value.queued), "transfers": .count(value.transfers),
                "deleting": .count(value.deleting), "failures": .count(value.failures), "closed": .flag(value.closed),
            ]) { _, new in new }
        }
        try Task.checkCancellation()
        return ModelStateSnapshot(
            path: "model." + component,
            runtime: runtime.merging([
                "assembled": .flag(preparedManager != nil), "closed": .flag(closed),
                "preparationWaiters": .count(waiters), "updating": .flag(updating),
            ]) { _, new in new },
            children: children)
    }
    func resourceStateReaders(_ component: String, capabilities: [ProvidedCapability]) async throws -> [String:
        ModelStateSnapshot.Reader]
    {
        guard let manager = preparedManager else { return [:] }
        let ids = await manager.resourceIDs(capabilities: Set(capabilities))
        return Dictionary(
            uniqueKeysWithValues: ids.map { id in
                let path = "model." + component + "." + id
                return (
                    path,
                    ModelStateSnapshot.reader(of: manager) { owner in
                        let value = try await owner.resourceStateSnapshot(id)
                        return .init(
                            path: path,
                            runtime: ["phase": .text(value.phase), "inferenceActive": .flag(value.inferenceActive)],
                            stateValues: ["runtime.phase": ModelState.allCases.map(\.rawValue)])
                    }
                )
            })
    }
    func prepare() async throws -> ModelManager {
        try admission.checkAlive()
        guard !closed else { throw InferenceAdmissionError.stopped }
        guard waiters < 32 else { throw CapabilityError.inputBusy }
        waiters += 1
        defer { waiters -= 1 }
        if assembly == nil {
            assembly = Task { [resources, selection, admission, prepareArtifacts, failure] in
                guard #available(iOS 27, macOS 27, *) else {
                    throw CapabilityError.unavailable("Model assembly requires OS 27")
                }
                let manager = try await DefaultModelAssembly.assemble(
                    resources: resources, selection: selection, admission: admission)
                do {
                    if let prepareArtifacts {
                        let configuration = try await prepareArtifacts()
                        try await manager.configureArtifacts(
                            catalog: try configuration.catalog.resolvingArchitecture(D3Decision.deviceArchitectureName),
                            storage: configuration.storage,
                            downloader: configuration.downloader,
                            onFailure: { id, error in
                                failure(
                                    "artifacts", "restore." + id,
                                    ModelFailure(component: "artifacts", operation: "restore." + id, underlying: error))
                            })
                        _ = try await manager.artifactSnapshots()
                    }
                    return manager
                } catch {
                    let primary = error
                    do { try await manager.releaseArtifacts() } catch {
                        await manager.shutdown()
                        throw ModelFailure(
                            component: "root", operation: "prepare", underlying: primary, cleanupErrors: [error])
                    }
                    await manager.shutdown()
                    throw primary
                }
            }
        }
        guard let assembly else { throw InferenceAdmissionError.stopped }
        let manager = try await assembly.value
        try Task.checkCancellation()
        guard !closed else { throw InferenceAdmissionError.stopped }
        preparedManager = manager
        return manager
    }
    @discardableResult nonisolated func report(
        _ component: String, _ operation: String, _ error: any Error,
        fileID: String = #fileID, function: String = #function, line: UInt = #line
    ) -> ModelFailure {
        let value = ModelFailure(
            component: component, operation: operation, underlying: error,
            fileID: fileID, function: function, line: line)
        failure(value.component, value.operation, value)
        return value
    }
    func perform<T: Sendable>(
        _ component: String, _ operation: String, inference: Bool = true,
        _ work: @Sendable (ModelManager) async throws -> T
    ) async throws -> T {
        do {
            let generation = inference ? try admission.check() : nil
            let result = try await work(prepare())
            if let generation { try admission.validate(generation) }
            guard !closed else { throw InferenceAdmissionError.stopped }
            return result
        } catch {
            report(component, operation, error)
            throw error
        }
    }
    func localModels() async throws -> [LocalModelDescriptor] {
        let manager = try await prepare()
        let registrations = await manager.selectableModels()
        let artifacts: [ModelArtifactSnapshot]
        do { artifacts = try await manager.artifactSnapshots() } catch ModelArtifactError.missingArtifact {
            artifacts = []
        }
        let snapshots = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.artifact.id, $0) })
        var models: [LocalModelDescriptor] = []
        for registration in registrations {
            try Task.checkCancellation()
            guard let identity = try modelIdentity(registration) else { continue }
            let native = registration.capabilities.contains(.decision)
            let snapshot = registration.artifactID.flatMap { snapshots[$0] }
            let availability: CapabilityAvailability
            if let snapshot, snapshot.phase != .installed {
                availability = .unavailable(reason: "Model artifacts are not installed")
            } else {
                availability = try await manager.availability(registration.id, for: native ? .decision : .chat)
            }
            models.append(
                .init(
                    identity: identity, artifactID: registration.artifactID,
                    supportsChat: registration.capabilities.contains(.chat),
                    supportsToolCalls: registration.supportsToolCalls, supportsNativeDecision: native,
                    supportsChatDecision: registration.supportsChatDecision, availability: availability,
                    artifactInstalled: snapshot.map { $0.phase == .installed }))
        }
        return models
    }

    func registration(for modelID: String) async throws -> ModelRegistration? {
        let manager = try await prepare()
        return await manager.selectableModel(modelID)
    }

    func modelIdentity(_ registration: ModelRegistration) throws -> InferenceModelIdentity? {
        guard let model = registration.selectableModel else { return nil }
        if let name = model.displayName { return .init(modelID: model.modelID, displayName: name) }
        if modelNames.isEmpty {
            modelNames = Dictionary(
                uniqueKeysWithValues: try ModelArtifactCatalog.bundled().packages.map { ($0.id, $0.name) })
        }
        return .init(modelID: model.modelID, displayName: registration.artifactID.flatMap { modelNames[$0] })
    }

    func chatModel(configuration: OpenAIChatConfiguration?, localModelID: String = "gemma4-e2b") async throws
        -> ChatModel
    {
        try admission.checkAlive()
        guard !closed else { throw InferenceAdmissionError.stopped }
        let identity: InferenceModelIdentity
        if let configuration {
            identity = .init(modelID: configuration.model, displayName: configuration.model)
        } else {
            identity =
                try modelIdentity(localChatRegistration(try await registration(for: localModelID)))
                ?? .init(modelID: localModelID)
        }
        return ChatModel(
            capability: ConfiguredChat(scope: self, configuration: configuration, localModelID: localModelID),
            modelName: identity.displayName ?? identity.modelID)
    }
    private func cloud(_ configuration: OpenAIChatConfiguration) async throws -> any ChatCapability {
        if let binding = cloudBindings.first(where: { $0.configuration == configuration }) {
            return try await binding.capability.value
        }
        let id = ModelID("cloud-chat-" + UUID().uuidString)
        let task = Task<any ChatCapability, Error> { [resources] in
            try await self.perform("language", "configureCloud", inference: false) { manager in
                guard #available(iOS 27, macOS 27, *) else {
                    throw CapabilityError.unavailable("Cloud chat requires OS 27")
                }
                try await manager.register(
                    DefaultModelAssembly.chatRegistration(resources: resources, configuration: configuration, id: id))
                return try await manager.get(id, as: .chat, load: false)
            }
        }
        cloudBindings.append(CloudBinding(configuration: configuration, id: id, capability: task))
        do { return try await task.value } catch {
            cloudBindings.removeAll { $0.id == id }
            throw error
        }
    }
    func selectedChatID() async throws -> ModelID {
        guard let configuration = cloudChat else {
            return try localChatRegistration(try await registration(for: assistantLocalModelID)).id
        }
        return try await cloudChatID(configuration)
    }
    func cloudChatID(_ configuration: OpenAIChatConfiguration) async throws -> ModelID {
        _ = try await cloud(configuration)
        guard let id = cloudBindings.first(where: { $0.configuration == configuration })?.id else {
            throw CapabilityError.sessionClosed
        }
        return id
    }
    func cloudModelName(_ id: ModelID) -> String? {
        cloudBindings.first(where: { $0.id == id })?.configuration.model
    }
    func cancelQueuedChat(_ id: String) async {
        await localChats[id]?.cancelAll()
    }
    private func localChatRegistration(_ registration: ModelRegistration?) throws -> ModelRegistration {
        guard let registration, registration.capabilities.contains(.chat) else {
            throw CapabilityError.invalidRequest("Unknown local Chat model")
        }
        return registration
    }
    func selectedChat() async throws -> any ChatCapability {
        try await chatCapability(configuration: cloudChat, localModelID: assistantLocalModelID)
    }
    func chatCapability(configuration: OpenAIChatConfiguration?, localModelID: String) async throws
        -> any ChatCapability
    {
        if let configuration { return try await cloud(configuration) }
        let id = try localChatRegistration(try await registration(for: localModelID)).id
        return try await perform("language", "localChat", inference: false) {
            try await $0.get(id, as: .chat, load: false)
        }
    }
    func chat(
        _ request: ChatRequest, configuration: OpenAIChatConfiguration?, localModelID: String = "gemma4-e2b"
    ) async throws -> InferenceSession<ChatEvent> {
        let generation = try admission.check()
        if let configuration {
            let capability = try await cloud(configuration)
            try admission.validate(generation)
            let measured = request.measuringInference(
                model: .init(modelID: configuration.model, displayName: configuration.model))
            return try await capability.chat(measured)
        }
        let registration = try localChatRegistration(try await registration(for: localModelID))
        let id = registration.id
        let request = request.measuringInference(model: try modelIdentity(registration))
        try admission.validate(generation)
        if localChats[localModelID] == nil {
            localChats[localModelID] = try SerialChat(maximumPending: maximumPendingLocalChats) { [weak self] in
                guard let self else { throw CapabilityError.sessionClosed }
                return try await self.perform("language", "localChat") { try await $0.get(id, as: .chat, load: false) }
            }
        }
        guard let queue = localChats[localModelID] else { throw CapabilityError.sessionClosed }
        let prepared = localModelID == "apple-system" ? try Self.textOnlyRequest(request) : request
        return try await queue.chat(prepared)
    }
    // Text-only Chat receives trusted system facts first and text evidence for prior tool exchanges.
    static func textOnlyRequest(_ request: ChatRequest) throws -> ChatRequest {
        var messages = request.messages.filter { $0.role == .system }
        let names = Dictionary(uniqueKeysWithValues: request.messages.flatMap(\.toolCalls).map { ($0.id, $0.name) })
        for message in request.messages where message.role != .system {
            let calls = message.toolCalls.map { "Tool call \($0.name): \($0.argumentsJSON)" }
            if message.role == .tool {
                let name = message.toolCallID.flatMap { names[$0] } ?? "tool"
                messages.append(.init(role: .user, content: "Tool result \(name): \(message.content)"))
            } else {
                let text = ([message.content] + calls).filter { !$0.isEmpty }.joined(separator: "\n")
                if !text.isEmpty { messages.append(.init(role: message.role, content: text)) }
            }
        }
        let firstConversation = messages.firstIndex { $0.role != .system }
        if let firstConversation, messages[firstConversation].role == .assistant {
            messages.insert(.init(role: .user, content: "Earlier conversation:"), at: firstConversation)
        }
        var prepared = try ChatRequest(
            messages: messages, context: request.context, maximumOutputTokens: request.maximumOutputTokens,
            temperature: request.temperature)
        prepared.onDispatch = request.onDispatch
        prepared.onModelDispatch = request.onModelDispatch
        prepared.inferenceMetadata = request.inferenceMetadata
        prepared.transportCapture = request.transportCapture
        prepared.timing = request.timing
        return prepared
    }
    func defaultChat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        try await chat(request, configuration: cloudChat, localModelID: assistantLocalModelID)
    }
    func configureChat(_ configuration: OpenAIChatConfiguration?, localModelID: String = "gemma4-e2b") async throws {
        guard !updating else { throw CapabilityError.inputBusy }
        updating = true
        defer { updating = false }
        try admission.checkAlive()
        guard !closed else { throw InferenceAdmissionError.stopped }
        if let configuration {
            _ = try await cloud(configuration)
        } else {
            _ = try localChatRegistration(try await registration(for: localModelID))
        }
        assistantLocalModelID = localModelID
        cloudChat = configuration
    }
    func configureSpeech(recognition: Bool, synthesis: Bool) async throws {
        do {
            try admission.checkAlive()
            guard !closed else { throw InferenceAdmissionError.stopped }
            await selection.configure(recognition: recognition, synthesis: synthesis)
        } catch {
            report("speech", "configure", error)
            throw error
        }
    }
    func configureSpeechModels(_ models: [String: String], synthesisVoice: String?) async throws {
        try admission.checkAlive()
        guard !closed else { throw InferenceAdmissionError.stopped }
        try await selection.configure(models: models, synthesisVoice: synthesisVoice)
    }
    func selectedSpeech(_ capability: ProvidedCapability, manager: ModelManager) async throws -> ModelID {
        if capability == .recognition { return try await selection.resolveRecognition(manager: manager) }
        return try await selection.requiredChoice(manager: manager, capability: capability)
    }

    func suspend() async {
        for queue in localChats.values { await queue.cancelAll() }
        if let assembly, let manager = try? await assembly.value { await manager.suspend() }
    }
    func memoryPressure() async {
        if !closed, let assembly, let manager = try? await assembly.value { _ = await manager.handleMemoryPressure() }
    }
    func stop() async throws {
        closed = true
        for queue in localChats.values { await queue.cancelAll() }
        for binding in cloudBindings { binding.capability.cancel() }
        for binding in cloudBindings { _ = await binding.capability.result }
        cloudBindings.removeAll()
        assembly?.cancel()
        guard let assembly else { return }
        let manager: ModelManager
        do { manager = try await assembly.value } catch let error as CancellationError {
            report("root", "stop.assembly", error)
            return
        } catch {
            throw error
        }
        await manager.suspend()
        var failure: (any Error)?
        do { try await manager.releaseArtifacts() } catch {
            failure = error
            report("artifacts", "stop", error)
        }
        await manager.shutdown()
        self.assembly = nil
        cloudChat = nil
        await selection.configure(recognition: false, synthesis: false)
        if let failure { throw failure }
    }
}

private struct ConfiguredChat: ChatCapability {
    let scope: ModelScope
    let configuration: OpenAIChatConfiguration?
    let localModelID: String
    var availability: CapabilityAvailability {
        get async {
            do {
                return try await scope.chatCapability(configuration: configuration, localModelID: localModelID)
                    .availability
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }
    var supportsToolCalls: Bool {
        get async {
            (try? await scope.chatCapability(configuration: configuration, localModelID: localModelID).supportsToolCalls)
                ?? false
        }
    }
    var supportsImages: Bool {
        get async {
            (try? await scope.chatCapability(configuration: configuration, localModelID: localModelID).supportsImages)
                ?? false
        }
    }
    func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        try await scope.chat(request, configuration: configuration, localModelID: localModelID)
    }
}

public final class ModelLanguageContainer: ModelLanguageProviding, Sendable {
    public func stateSnapshot() async throws -> ModelStateSnapshot {
        try Task.checkCancellation()
        return try await scope.stateSnapshot("language", capabilities: [.chat, .decision])
    }

    private let scope: ModelScope
    fileprivate init(scope: ModelScope) {
        self.scope = scope
        self.decision = ModelDecisionContainer(scope: scope)
    }
    public let decision: any ModelDecisionProviding
    public func localModels() async throws -> [LocalModelDescriptor] {
        try await scope.localModels()
    }
    public func localChatDecisionModel(_ id: String) async throws -> ChatModel {
        guard let registration = try await scope.registration(for: id), registration.supportsChatDecision else {
            throw CapabilityError.unavailable("Model does not support Chat Decision")
        }
        return try await localChatModel(id)
    }
    public func localDecisionModel(_ id: String) async throws -> (any ModelDecisionProviding)? {
        guard let registration = try await scope.registration(for: id), registration.capabilities.contains(.decision)
        else { return nil }
        return ModelDecisionContainer(
            scope: scope, id: registration.id, identity: try await scope.modelIdentity(registration))
    }
    public func decisionModel(_ id: String) -> (any ModelDecisionProviding)? {
        switch id {
        case "d3-edge": decision
        case "vela3-fast", "vela3.1-fast", "laya-multilingual": ModelDecisionContainer(scope: scope, id: ModelID(id))
        default: nil
        }
    }
    public var availability: CapabilityAvailability {
        get async {
            do { return await (try await scope.selectedChat()).availability } catch {
                return .unavailable(reason: String(describing: error))
            }
        }
    }
    public var supportsToolCalls: Bool { get async { (try? await scope.selectedChat().supportsToolCalls) ?? false } }
    public var supportsImages: Bool { get async { (try? await scope.selectedChat().supportsImages) ?? false } }
    public func chatModel(configuration: OpenAIChatConfiguration?) async throws -> ChatModel {
        try await scope.chatModel(configuration: configuration)
    }
    public func chat(_ request: ChatRequest, using configuration: OpenAIChatConfiguration?) async throws
        -> InferenceSession<ChatEvent>
    {
        try await scope.chat(request, configuration: configuration)
    }
    public func configure(_ configuration: OpenAIChatConfiguration?) async throws {
        try await scope.configureChat(configuration)
    }
    public func configure(_ configuration: OpenAIChatConfiguration?, localModelID: String) async throws {
        try await scope.configureChat(configuration, localModelID: localModelID)
    }
    public func localChatModel(_ id: String) async throws -> ChatModel {
        try await scope.chatModel(configuration: nil, localModelID: id)
    }
    public func warmup() async throws { try await warmup(reportLoading: { _ in }) }
    public func warmup(reportLoading: @escaping @Sendable (Bool) async -> Void) async throws {
        let id = try await scope.selectedChatID()
        try await scope.perform("language", "warmup") { try await $0.warmup(id, reportLoading: reportLoading) }
    }
    public func load() async throws {
        let id = try await scope.selectedChatID()
        try await scope.perform("language", "load") { try await $0.load(id) }
    }
    public func unload() async throws {
        let id = try await scope.selectedChatID()
        try await scope.perform("language", "unload", inference: false) { try await $0.unload(id) }
    }
    public func status() async throws -> ModelState {
        let id = try await scope.selectedChatID()
        return try await scope.perform("language", "status", inference: false) { try await $0.status(id) }
    }
    public func chat(_ request: ChatRequest) async throws -> InferenceSession<ChatEvent> {
        let session = try await scope.defaultChat(request)
        session.observeFailure { [scope] in scope.report("language", "chat.stream", $0) }
        return session
    }
}

public final class ModelSpeechContainer: ModelSpeechProviding, Sendable {
    public func stateSnapshot() async throws -> ModelStateSnapshot {
        try Task.checkCancellation()
        return try await scope.stateSnapshot(
            "speech",
            capabilities: [
                .recognition, .synthesis, .voiceActivity, .enhancement, .keywordSpotting, .endpointConfirmation,
            ])
    }

    private let scope: ModelScope
    public let recognition: any SpeechRecognitionCapability
    public let synthesis: any SpeechSynthesisCapability
    public let enhancement: any SpeechEnhancementCapability
    public let keywordSpotting: (any KeywordSpottingCapability)?
    public let endpointConfirmation: (any SpeechEndpointCapability)?
    public let voiceActivity: any VoiceActivityCapability
    fileprivate init(scope: ModelScope) {
        self.scope = scope
        recognition = RecognitionPort(scope: scope)
        synthesis = SynthesisPort(scope: scope)
        voiceActivity = VoiceActivityPort(scope: scope)
        enhancement = EnhancementPort(scope: scope)
        keywordSpotting = KeywordSpottingPort(scope: scope)
        endpointConfirmation = SpeechEndpointPort(scope: scope)
    }
    public func configure(recognition: Bool, synthesis: Bool) async throws {
        try await scope.configureSpeech(recognition: recognition, synthesis: synthesis)
    }
    public func configureSpeechModels(_ models: [String: String]) async throws {
        try await configureSpeechModels(models, synthesisVoice: nil)
    }
    public func configureSpeechModels(_ models: [String: String], synthesisVoice: String?) async throws {
        try await scope.configureSpeechModels(models, synthesisVoice: synthesisVoice)
    }
    public func warmup(_ capability: ProvidedCapability) async throws {
        try await warmup(capability, reportLoading: { _ in })
    }
    public func warmup(_ capability: ProvidedCapability, reportLoading: @escaping @Sendable (Bool) async -> Void)
        async throws
    {
        guard
            [.recognition, .synthesis, .voiceActivity, .enhancement, .keywordSpotting, .endpointConfirmation].contains(
                capability)
        else {
            throw CapabilityError.invalidRequest("Not a speech capability")
        }
        try await scope.perform("speech", "warmup") { [scope] manager in
            try await manager.warmup(scope.selectedSpeech(capability, manager: manager), reportLoading: reportLoading)
        }
    }
    public func load(_ capability: ProvidedCapability) async throws {
        try await scope.perform("speech", "load") { [scope] manager in
            try await manager.load(scope.selectedSpeech(capability, manager: manager))
        }
    }
    public func status(_ capability: ProvidedCapability) async throws -> ModelState {
        try await scope.perform("speech", "status", inference: false) { [scope] manager in
            if capability == .recognition {
                return try await manager.status(scope.selection.resolveRecognition(manager: manager))
            }
            if let id = try await scope.selection.resolvedChoice(manager: manager, capability: capability) {
                return try await manager.status(id)
            }
            guard
                let option = SpeechModelOption.catalog.first(where: {
                    $0.capability == capability && $0.artifactID != nil
                })
            else { return .unloaded }
            return try await manager.status(ModelID(option.id))
        }
    }
    public func unload(_ capability: ProvidedCapability) async throws {
        let ids: [String]
        switch capability {
        case .recognition: ids = ["nemotron-local"] + SpeechSelection.appleRecognitionModels.map { $0.id.rawValue }
        case .synthesis: ids = SpeechModelOption.catalog.filter { $0.capability == .synthesis }.map(\.id)
        case .voiceActivity: ids = ["silero", "energy-vad"]
        case .keywordSpotting: ids = ["zipformer-kws"]
        case .endpointConfirmation: ids = ["smart-turn"]
        case .enhancement: ids = ["deepfilternet3"]
        default: throw CapabilityError.invalidRequest("Not a speech capability")
        }
        try await scope.perform("speech", "unload", inference: false) { manager in
            for id in ids { try await manager.unload(ModelID(id)) }
        }
    }
}
private struct SpeechEndpointPort: SpeechEndpointCapability {
    let scope: ModelScope

    var availability: CapabilityAvailability {
        get async {
            do {
                let ready = try await scope.perform("speech", "endpointConfirmation.status", inference: false) {
                    try await readyModel(using: $0) != nil
                }
                return ready ? .available : .unavailable(reason: "Speech endpoint model is not ready")
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }

    private func readyModel(using manager: ModelManager) async throws -> ModelID? {
        guard let option = await scope.selection.selectedOption(for: .endpointConfirmation),
            option.artifactID != nil
        else { return nil }
        let id = ModelID(option.id)
        return try await manager.status(id) == .ready ? id : nil
    }

    func completionProbability(for samples: [Float]) async throws -> Float? {
        try await scope.perform("speech", "endpointConfirmation") { manager in
            guard let id = try await readyModel(using: manager) else { return nil }
            let provider = try await manager.get(id, as: .endpointConfirmation, load: false)
            return try await provider.completionProbability(for: samples)
        }
    }
}

private struct KeywordSpottingPort: KeywordSpottingCapability {
    let scope: ModelScope

    var availability: CapabilityAvailability {
        get async {
            do {
                let state = try await scope.perform("speech", "keywordSpotting.status", inference: false) {
                    [scope] manager in
                    guard
                        let id = try await scope.selection.resolvedChoice(
                            manager: manager, capability: .keywordSpotting)
                    else { return ModelState.unloaded }
                    return try await manager.status(id)
                }
                return state == .ready ? .available : .unavailable(reason: "Zipformer is not warmed")
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }

    func openKeywords(_ keywords: [SpeechKeyword]) async throws -> (any KeywordSpottingSession)? {
        try await scope.perform("speech", "keywordSpotting") { [scope] manager in
            guard let choice = await scope.selection.selectedOption(for: .keywordSpotting), choice.artifactID != nil
            else { return nil }
            let id = ModelID(choice.id)
            guard try await manager.status(id) == .ready else { return nil }
            let provider = try await manager.get(id, as: .keywordSpotting, load: false)
            return try await provider.openKeywords(keywords)
        }
    }

    func openAcousticStream(keywords: [SpeechKeyword]) async throws -> (any SpeechAcousticStream)? {
        try await scope.perform("speech", "keywordSpotting") { [scope] manager in
            guard let choice = await scope.selection.selectedOption(for: .keywordSpotting), choice.artifactID != nil
            else { return nil }
            let id = ModelID(choice.id)
            guard try await manager.status(id) == .ready else { return nil }
            let provider = try await manager.get(id, as: .keywordSpotting, load: false)
            return try await provider.openAcousticStream(keywords: keywords)
        }
    }
}

private struct RecognitionPort: SpeechRecognitionCapability {
    let scope: ModelScope
    var availability: CapabilityAvailability {
        get async {
            do {
                return try await scope.perform("speech", "recognition.availability") {
                    try await $0.availability(.recognition)
                }
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }
    func transcribe(_ request: SpeechRecognitionRequest) async throws -> SpeechRecognitionSession {
        let session = try await scope.perform("speech", "recognition") {
            try await (try await $0.get(.recognition, load: false)).transcribe(request)
        }
        session.output.observeFailure { [scope] in scope.report("speech", "recognition.stream", $0) }
        return session
    }
}
private struct SynthesisPort: SpeechSynthesisCapability {
    let scope: ModelScope
    var availability: CapabilityAvailability {
        get async {
            do {
                return try await scope.perform("speech", "synthesis.availability") {
                    try await $0.availability(.synthesis)
                }
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }
    func synthesize(_ request: SpeechSynthesisRequest) async throws -> InferenceSession<SynthesisEvent> {
        let session = try await scope.perform("speech", "synthesis") {
            try await (try await $0.get(.synthesis, load: false)).synthesize(request)
        }
        session.observeFailure { [scope] in scope.report("speech", "synthesis.stream", $0) }
        return session
    }
}
private struct VoiceActivityPort: VoiceActivityCapability {
    let scope: ModelScope
    var availability: CapabilityAvailability {
        get async {
            do {
                return try await scope.perform("speech", "vad.availability") {
                    try await $0.availability(.voiceActivity)
                }
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }
    func detectVoiceActivity(format: AudioFormat) async throws -> any VoiceActivitySession {
        let session = try await scope.perform("speech", "vad") {
            try await (try await $0.get(.voiceActivity, load: false)).detectVoiceActivity(format: format)
        }
        return ActivitySession(session: session, scope: scope, generation: try scope.admission.check())
    }
}
private struct ActivitySession: VoiceActivitySession {
    let session: any VoiceActivitySession
    let scope: ModelScope
    let generation: UInt64
    func process(_ frame: AudioFrame) async throws -> [VoiceActivityScore] {
        try scope.admission.validate(generation)
        let result = try await scope.perform("speech", "vad.process") { _ in try await session.process(frame) }
        try scope.admission.validate(generation)
        return result
    }
    func finish() async throws -> [VoiceActivityScore] {
        do {
            let result = try await session.finish()
            try scope.admission.validate(generation)
            return result
        } catch {
            scope.report("speech", "vad.finish", error)
            throw error
        }
    }
    func reset() async throws {
        try scope.admission.validate(generation)
        try await scope.perform("speech", "vad.reset") { _ in try await session.reset() }
    }
    func cancel() async { await session.cancel() }
}
public final class ModelVisionContainer: ModelVisionProviding, Sendable {
    public var face: (any FaceCapability)? { FaceDetectionPort(scope: scope) }
    public var hand: (any HandCapability)? { HandDetectionPort(scope: scope) }

    public func stateSnapshot() async throws -> ModelStateSnapshot {
        try Task.checkCancellation()
        return try await scope.stateSnapshot("vision", capabilities: [.pose])
    }

    private let scope: ModelScope
    fileprivate init(scope: ModelScope) { self.scope = scope }
    public var availability: CapabilityAvailability {
        get async {
            do { return try await scope.perform("vision", "availability") { try await $0.availability(.pose) } } catch {
                return .unavailable(reason: String(describing: error))
            }
        }
    }
    public func load() async throws { try await scope.perform("vision", "load") { try await $0.load(.pose) } }
    public func warmup() async throws { try await warmup(reportLoading: { _ in }) }
    public func warmup(reportLoading: @escaping @Sendable (Bool) async -> Void) async throws {
        try await scope.perform("vision", "warmup") { try await $0.warmup(.pose, reportLoading: reportLoading) }
    }
    public func unload() async throws {
        try await scope.perform("vision", "unload", inference: false) { try await $0.unload(.pose) }
    }
    public func status() async throws -> ModelState {
        try await scope.perform("vision", "status", inference: false) { try await $0.status(.pose) }
    }
    public func estimatePose(_ request: PoseRequest) async throws -> PoseResult {
        try await scope.perform("vision", "pose") {
            try await (try await $0.get(.pose, load: false)).estimatePose(request)
        }
    }
}
private struct FaceDetectionPort: FaceCapability {
    let scope: ModelScope
    var availability: CapabilityAvailability {
        get async { await detectionAvailability(.face, scope: scope) }
    }

    func detectFaces(_ request: VisionImageRequest) async throws -> FaceDetectionResult {
        try await scope.perform("vision", "detectFaces") {
            try await (try await $0.get(.face, load: false)).detectFaces(request)
        }
    }
}

private struct HandDetectionPort: HandCapability {
    let scope: ModelScope
    var availability: CapabilityAvailability {
        get async { await detectionAvailability(.hand, scope: scope) }
    }

    func detectHands(_ request: VisionImageRequest) async throws -> HandDetectionResult {
        try await scope.perform("vision", "detectHands") {
            try await (try await $0.get(.hand, load: false)).detectHands(request)
        }
    }
}

private func detectionAvailability(_ capability: ProvidedCapability, scope: ModelScope) async -> CapabilityAvailability
{
    do {
        return try await scope.perform("vision", "\(capability.rawValue).availability") {
            try await $0.availability(capability)
        }
    } catch { return .unavailable(reason: String(describing: error)) }
}

public final class ModelArtifactsContainer: ModelArtifactsManaging, Sendable {
    public func stateSnapshot() async throws -> ModelStateSnapshot {
        try Task.checkCancellation()
        return try await scope.stateSnapshot("artifacts", capabilities: [])
    }

    private let scope: ModelScope
    fileprivate init(scope: ModelScope) { self.scope = scope }
    public func prepare() async throws { try await scope.perform("artifacts", "prepare", inference: false) { _ in } }
    public func observeArtifactChanges() async throws -> ModelKit.StateSignalListener<UInt64> {
        try await scope.perform("artifacts", "observe", inference: false) { try await $0.observeArtifactChanges() }
    }
    public func artifactSnapshots() async throws -> [ModelArtifactSnapshot] {
        try await scope.perform("artifacts", "snapshot", inference: false) { try await $0.artifactSnapshots() }
    }
    public func upsertArtifact(_ artifact: ModelArtifact) async throws {
        try await scope.perform("artifacts", "upsert", inference: false) { try await $0.upsertArtifact(artifact) }
    }
    public func downloadArtifact(_ id: String, source: ModelDownloadSource) async throws {
        try await scope.perform("artifacts", "download", inference: false) {
            try await $0.downloadArtifact(id, source: source)
        }
    }
    public func cancelArtifact(_ id: String) async throws {
        try await scope.perform("artifacts", "cancel", inference: false) { try await $0.cancelArtifact(id) }
    }
    public func removeArtifact(_ id: String, quiesce: @escaping @Sendable () async -> Void) async throws {
        try await scope.perform("artifacts", "remove", inference: false) {
            try await $0.removeArtifact(id, quiesce: quiesce)
        }
    }
}

/// Default provider registration is instance-local; no process cache or mutable static selection.
enum DefaultModelAssembly {
    static let mossNano = ModelID("moss-tts-nano")
    @available(iOS 27, macOS 27, *)
    static func assemble(resources: URL, selection: SpeechSelection, admission: InferenceAdmission) async throws
        -> ModelManager
    {
        let manager = try ModelManager(admission: admission)
        do {
            try await registerSpeechModels(manager: manager, resources: resources)
            try await manager.register(chatRegistration(resources: resources, configuration: nil), defaults: [.chat])
            try await registerSpeechDefaults(manager: manager, selection: selection)
            try await registerVision(manager: manager, resources: resources)
            try await registerDecision(manager: manager, resources: resources)
            try await registerAppleChat(manager: manager)
            return manager
        } catch {
            await manager.shutdown()
            throw error
        }
    }
}

/// Module-local, explicitly projected facts. This type never inspects private storage.
public struct ModelStateSnapshot: Codable, Sendable {
    public struct Reference: Codable, Sendable, Hashable {
        public let path: String
        public init(path: String) { self.path = path }
    }
    public enum ReadError: Error, Sendable { case ownerReleased }
    public typealias Reader = @Sendable () async throws -> ModelStateSnapshot
    /// Runtime capability only. Serialization carries Reference indices, never owner objects.
    public static func reader<Owner: AnyObject & Sendable>(
        of owner: Owner, read: @escaping @Sendable (Owner) async throws -> ModelStateSnapshot
    ) -> Reader {
        { [weak owner] in
            try Task.checkCancellation()
            guard let owner else { throw ReadError.ownerReleased }
            return try await read(owner)
        }
    }
    public indirect enum Value: Codable, Sendable, Equatable {
        case text(String)
        case flag(Bool)
        case count(Int)
        case unsigned(UInt64)
        case number(Double)
        case integers([Int])
        case texts([String])
        case object([String: Value])
        case array([Value])
        case unknown
        public init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if value.decodeNil() {
                self = .unknown
            } else if let flag = try? value.decode(Bool.self) {
                self = .flag(flag)
            } else if let count = try? value.decode(Int.self) {
                self = .count(count)
            } else if let unsigned = try? value.decode(UInt64.self) {
                self = .unsigned(unsigned)
            } else if let number = try? value.decode(Double.self) {
                self = .number(number)
            } else if let integers = try? value.decode([Int].self) {
                self = .integers(integers)
            } else if let texts = try? value.decode([String].self) {
                self = .texts(texts)
            } else if let object = try? value.decode([String: Value].self) {
                self = .object(object)
            } else if let array = try? value.decode([Value].self) {
                self = .array(array)
            } else {
                self = .text(try value.decode(String.self))
            }
        }
        public func encode(to encoder: any Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .text(let item): try value.encode(item)
            case .flag(let item): try value.encode(item)
            case .count(let item): try value.encode(item)
            case .unsigned(let item): try value.encode(item)
            case .number(let item): try value.encode(item)
            case .integers(let item): try value.encode(item)
            case .texts(let item): try value.encode(item)
            case .object(let item): try value.encode(item)
            case .array(let item): try value.encode(item)
            case .unknown: try value.encodeNil()
            }
        }
    }
    public enum Health: String, Codable, Sendable { case healthy, limited, fault, unknown }
    public struct Issue: Codable, Sendable {
        public let code: String
        public let impact: String
        public init(code: String, impact: String) {
            self.code = code
            self.impact = impact
        }
    }
    public struct Descriptor: Codable, Sendable {
        public let path: String
        public let business: [String]
        public let runtime: [String]
        public let children: [Reference]
        public let meanings: [String: String]
        public let units: [String: String]
        public let stateValues: [String: [String]]
    }
    public let path: String
    public let business: [String: Value]
    public let runtime: [String: Value]
    public let health: Health
    public let issues: [Issue]
    public let children: [Reference]
    /// Collection time only; measurement age belongs to the owning business fact.
    public let collectedAt: Date
    public let meanings: [String: String]
    public let units: [String: String]
    public let stateValues: [String: [String]]
    public var stateDescriptor: Descriptor {
        Descriptor(
            path: path, business: business.keys.sorted(), runtime: runtime.keys.sorted(),
            children: children, meanings: meanings, units: units,
            stateValues: stateValues.merging(["health": ["healthy", "limited", "fault", "unknown"]]) { current, _ in
                current
            })
    }
    public init(
        path: String, business: [String: Value] = [:], runtime: [String: Value] = [:],
        health: Health = .unknown, issues: [Issue] = [], children: [Reference] = [],
        meanings: [String: String] = [:], units: [String: String] = [:], stateValues: [String: [String]] = [:]
    ) {
        self.path = path
        self.meanings = meanings
        self.units = units
        self.stateValues = stateValues
        self.business = business
        self.runtime = runtime
        self.health = health
        self.issues = issues
        self.children = children
        collectedAt = Date()
    }
}

public enum ModelPreparationRequirement: String, Sendable {
    case language, recognition, synthesis, voiceActivity, vision
}

/// Stable management handle for one resolved resource, independent of the selected facade.
public struct ManagedModelResource: Sendable {
    public let isLocal: Bool
    public let identity: InferenceModelIdentity
    private let modelID: ModelID
    private let scope: ModelScope

    fileprivate init(_ id: ModelID, name: String, scope: ModelScope, isLocal: Bool = true) {
        self.isLocal = isLocal
        modelID = id
        identity = .init(modelID: id.rawValue, displayName: name)
        self.scope = scope
    }

    public func status() async throws -> ModelState {
        try await scope.perform("preparation", "status", inference: false) { manager in
            try await manager.requireInstalledArtifact(for: modelID)
            return try await manager.status(modelID)
        }
    }

    public func load() async throws {
        try await scope.perform("preparation", "load") { manager in
            try await manager.requireInstalledArtifact(for: modelID)
            try await manager.warmup(modelID)
        }
    }

    public func unload(cancelActive: Bool = false) async throws {
        if cancelActive { await scope.cancelQueuedChat(modelID.rawValue) }
        try await scope.perform("preparation", "unload", inference: false) {
            try await $0.unload(modelID, cancelActive: cancelActive)
        }
    }
}

extension ModelContainer {
    public func appleRecognitionResource() async throws -> ManagedModelResource {
        let (id, name) = try await scope.selection.appleRecognitionResource()
        return ManagedModelResource(id, name: name, scope: scope)
    }

    public func configuredSpeechResource(_ capability: ProvidedCapability) async throws -> ManagedModelResource? {
        guard let (id, name) = try await scope.selection.configuredResource(capability) else { return nil }
        return ManagedModelResource(id, name: name, scope: scope)
    }

    public func configuredAssistantResource() async throws -> ManagedModelResource {
        let id = try await scope.selectedChatID()
        if let name = await scope.cloudModelName(id) {
            return ManagedModelResource(id, name: name, scope: scope, isLocal: false)
        }
        return try await resource(id.rawValue)
    }

    public func cloudResource(_ configuration: OpenAIChatConfiguration) async throws -> ManagedModelResource {
        let id = try await scope.cloudChatID(configuration)
        return ManagedModelResource(id, name: configuration.model, scope: scope, isLocal: false)
    }

    public func resource(_ id: String) async throws -> ManagedModelResource {
        let registration = try await scope.registration(for: id)
        let name: String
        if let registration, let identity = try await scope.modelIdentity(registration) {
            name = identity.displayName ?? identity.modelID
        } else if let option = SpeechModelOption.catalog.first(where: { $0.id == id }) {
            name = option.title
        } else {
            name = try ModelArtifactCatalog.bundled().packages.first(where: { $0.id == id })?.name ?? id
        }
        return ManagedModelResource(registration?.id ?? ModelID(id), name: name, scope: scope)
    }
}
@MainActor public struct ModelPreparationStep {
    public let id: String
    public let isReady: @MainActor () async throws -> Bool
    public let prepare: @MainActor (@escaping @Sendable (Bool) async -> Void) async throws -> Void
}
extension ModelContainer {
    /// The caller owns selection; nil means no local resource is required.
    @MainActor public func localModelPreparationStep(
        id: String, selection: @escaping @MainActor () async throws -> String?
    ) -> ModelPreparationStep {
        func resource() async throws -> ModelID? {
            guard let selected = try await selection() else { return nil }
            if let registration = try await scope.registration(for: selected) { return registration.id }
            if selected == "deepfilternet3" { return ModelID(selected) }
            throw CapabilityError.invalidRequest("Unknown local preparation model: \(selected)")
        }
        return ModelPreparationStep(
            id: id,
            isReady: {
                guard let model = try await resource() else { return true }
                let state = try await self.scope.perform("preparation", "status", inference: false) {
                    try await $0.status(model)
                }
                return state == .ready || state == .unmanaged
            },
            prepare: { report in
                guard let model = try await resource() else { return }
                try await self.scope.perform("preparation", "warmup") {
                    try await $0.warmup(model, reportLoading: report)
                }
            })
    }

    @MainActor public func preparationSteps(for requirements: [ModelPreparationRequirement]) -> [ModelPreparationStep] {
        var seen: Set<String> = []
        return requirements.filter { seen.insert($0.rawValue).inserted }.map { requirement in
            let status: @MainActor () async throws -> ModelState
            let warmup: @MainActor (@escaping @Sendable (Bool) async -> Void) async throws -> Void
            switch requirement {
            case .language:
                status = { try await self.language.status() }
                warmup = { try await self.language.warmup(reportLoading: $0) }
            case .vision:
                status = { try await self.vision.status() }
                warmup = { try await self.vision.warmup(reportLoading: $0) }
            case .recognition, .synthesis, .voiceActivity:
                let capability: ProvidedCapability =
                    requirement == .recognition
                    ? .recognition
                    : requirement == .synthesis ? .synthesis : .voiceActivity
                status = { try await self.speech.status(capability) }
                warmup = { try await self.speech.warmup(capability, reportLoading: $0) }
            }
            return ModelPreparationStep(
                id: requirement.rawValue,
                isReady: {
                    let value = try await status()
                    return value == .ready || value == .unmanaged
                }, prepare: warmup)
        }
    }
}

public final class ModelDecisionContainer: ModelDecisionProviding, Sendable {
    public func stateSnapshot() async throws -> ModelStateSnapshot {
        try await scope.stateSnapshot("decision", capabilities: [.decision])
    }
    private let scope: ModelScope
    private let id: ModelID
    private let identity: InferenceModelIdentity?
    fileprivate init(scope: ModelScope, id: ModelID = ModelID("d3-edge"), identity: InferenceModelIdentity? = nil) {
        self.scope = scope
        self.id = id
        self.identity = identity
    }
    public var availability: CapabilityAvailability {
        get async {
            do {
                return try await scope.perform("decision", "availability", inference: false) {
                    try await $0.availability(self.id, for: .decision)
                }
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }
    public func decide(_ request: MultiDecisionRequest) async throws -> InferenceSession<MultiDecisionResult> {
        let session = try await scope.perform("decision", "decide") {
            try await $0.get(self.id, as: .decision).decide(request)
        }
        session.metadataRecorder.bind(identity ?? .init(modelID: id.rawValue))
        return session
    }
    public func noul(_ request: NoulRequest) async throws -> InferenceSession<NoulResult> {
        let session = try await scope.perform("decision", "noul") {
            try await $0.get(self.id, as: .decision).noul(request)
        }
        session.metadataRecorder.bind(identity ?? .init(modelID: id.rawValue))
        return session
    }
    public func choice(_ request: DecisionRequest) async throws -> InferenceSession<DecisionResult> {
        let session = try await scope.perform("decision", "decide") {
            try await $0.get(self.id, as: .decision).choice(request)
        }
        session.metadataRecorder.bind(identity ?? .init(modelID: id.rawValue))
        return session
    }
    public func warmup() async throws { try await warmup(reportLoading: { _ in }) }
    public func warmup(reportLoading: @escaping @Sendable (Bool) async -> Void) async throws {
        try await scope.perform("decision", "warmup") { try await $0.warmup(self.id, reportLoading: reportLoading) }
    }
    public func load() async throws { try await scope.perform("decision", "load") { try await $0.load(self.id) } }
    public func unload() async throws {
        try await scope.perform("decision", "unload", inference: false) { try await $0.unload(self.id) }
    }
    public func status() async throws -> ModelState {
        try await scope.perform("decision", "status", inference: false) { try await $0.status(self.id) }
    }
}

private struct EnhancementPort: SpeechEnhancementCapability {
    let scope: ModelScope
    var availability: CapabilityAvailability {
        get async {
            do {
                return try await scope.perform("speech", "enhancement.availability") { [scope] manager in
                    guard let id = try await scope.selection.resolvedChoice(manager: manager, capability: .enhancement)
                    else { return .unavailable(reason: "Speech enhancement is turned off") }
                    return try await manager.availability(id, for: .enhancement)
                }
            } catch { return .unavailable(reason: String(describing: error)) }
        }
    }
    func enhance(_ audio: AudioFrame) async throws -> AudioFrame {
        try await scope.perform("speech", "enhancement") { [scope] manager in
            let id = try await scope.selectedSpeech(.enhancement, manager: manager)
            return try await (try await manager.get(id, as: .enhancement, load: false)).enhance(audio)
        }
    }
}
