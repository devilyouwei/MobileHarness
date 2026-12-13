import Actions
import FunctionContracts
import UI

public typealias AudioDetectionObservation = Actions.AudioDetectionObservation
public typealias AudioDetectionConnections = Actions.AudioDetectionConnections
#if os(iOS)
    import AgentCore
    import Foundation
    import Gateway

    /// Owns the isolated diagnostic role and its bound result pump; never opens native hardware.
    @MainActor final class AudioDetectionAgentSession {
        private let id: String
        private let gateway: AgentObservationAccess
        private var session: AgentObservationSession?
        private let policy: CommunicationPolicy
        private let speech: SpeechPerceptionAgent
        private let keywordTest: SpeechKeywordTest?
        private let wakeCapture: WakeNameCapture?
        private let observe: @MainActor (AudioDetectionObservation) -> Void
        private var outputTask: Task<Void, Never>?
        private var closing = false
        init(
            gateway: AgentObservationAccess, id: String, resources: SpeechInputResources, input: SpeechCaptureSource,
            keywordTest: SpeechKeywordTest? = nil, wakeCapture: WakeNameCapture? = nil,

            enhancementEnabled: @escaping @Sendable () async throws -> Bool = { false },
            observe: @escaping @MainActor (AudioDetectionObservation) -> Void
        ) throws {
            self.gateway = gateway
            self.id = id
            self.observe = observe
            self.keywordTest = keywordTest
            self.wakeCapture = wakeCapture
            let configuration = try AgentConfigurations.load(named: "SpeechPerception").restrictingCommunication(
                to: ["perception.audio.source.v1"], contracts: AgentContracts.communication)
            policy = try CommunicationPolicy(contracts: AgentContracts.communication, configurations: [configuration])
            let actions = try resources.diagnostic(
                id: id, input: input, keywordTest: keywordTest, wakeCapture: wakeCapture,
                enhancementEnabled: enhancementEnabled, observe: observe)
            speech = try SpeechPerceptionAgent(
                actions: actions, sessionID: id, configuration: configuration,
                mode: keywordTest == nil && wakeCapture == nil ? .soundSourceOnly : .keywordTest,
                context: AgentContextRepository(
                    agent: .speechPerception, scope: "00000000-0000-0000-0000-000000000002",
                    state: SpeechPerceptionContextState()))
        }
        static func connections(
            resources: SpeechInputResources,
            keywordThreshold: @escaping @Sendable () async throws -> Double = { 0.25 },

            enhancementEnabled: @escaping @Sendable () async throws -> Bool = { false },
            interruptionWords: InterruptionKeywordSettings, enrollment: WakeNameEnrollment,
            enrollmentVAD: @escaping @Sendable () async throws -> (windows: Int, threshold: Double),
            warmWakeModel: @escaping @Sendable () async throws -> Void,
            gateway: AgentObservationAccess
        ) -> AudioDetectionConnections {
            let makeKeywordPerception: AudioDetectionConnections.MakePerception = { id, input, observe, fail in
                let lexicon = try await interruptionWords.lexicon()
                try await warmWakeModel()
                let test = try await resources.keywordTest(
                    lexicon.vocabulary, threshold: Float(try await keywordThreshold()))
                do {
                    let owner = try AudioDetectionAgentSession(
                        gateway: gateway, id: id, resources: resources, input: input,
                        keywordTest: test, enhancementEnabled: enhancementEnabled,
                        observe: observe)
                    return try await owner.connect(fail: fail)
                } catch {
                    await test.stop()
                    throw error
                }
            }
            let makeWakePerception: AudioDetectionConnections.MakePerception = { id, input, observe, fail in
                let run = try await enrollment.activeRun()
                try await warmWakeModel()
                let capture = try await resources.wakeCapture(owner: enrollment, run: run, settings: enrollmentVAD())
                do {
                    let owner = try AudioDetectionAgentSession(
                        gateway: gateway, id: id, resources: resources, input: input,
                        wakeCapture: capture, enhancementEnabled: enhancementEnabled,
                        observe: observe)
                    return try await owner.connect(fail: fail)
                } catch {
                    await capture.stop()
                    throw error
                }
            }
            return AudioDetectionConnections(
                makeKeywordPerception: makeKeywordPerception, makeWakePerception: makeWakePerception
            ) { id, input, observe, fail in
                let owner = try AudioDetectionAgentSession(
                    gateway: gateway, id: id, resources: resources, input: input, observe: observe)
                return try await owner.connect(fail: fail)
            }
        }
        private func connect(fail: @escaping @MainActor (any Error) async -> Void) async throws
            -> AudioDetectionPerception
        {
            do {
                try await start(fail: fail)
                return AudioDetectionPerception(
                    perception: speech,
                    stop: { [self] in do { try await stop() } catch { await fail(error) } })
            } catch {
                let primary = error
                do { try await stop() } catch {
                    throw AgentFailure(
                        component: "detection", operation: "start", underlying: primary, cleanupErrors: [error])
                }
                throw primary
            }
        }
        private func start(fail: @escaping @MainActor (any Error) async -> Void) async throws {
            let session = try gateway.open(
                policy: policy, observedContracts: ["perception.audio.source.v1"],
                observeEvent: { [weak self] in await self?.observe($0) })
            self.session = session
            let manager = session.capabilities.manager
            let output = session.capabilities.output
            try await manager.register(speech, sessionID: id)
            try await speech.start()
            let binding = try await output.bindOutput(for: speech)
            outputTask = Task {
                do {
                    try await IndependentOutputWorkflow.consumeOutputs(
                        speech.outputs, publicationChannels: speech.descriptor.publicationChannels
                    ) { envelope in
                        try Task.checkCancellation()
                        try await binding.route(envelope)
                    }
                    if !closing, await speech.status().lifecycle == .failed {
                        await fail(AudioDetectionError.perceptionFailed)
                    }
                } catch is CancellationError {} catch { await fail(error) }
            }
        }
        private func observe(_ input: AgentInput) {
            guard !closing, input.sessionID == id, !input.metadata.expired,
                let observation = input.payload.perception, case .soundSource(let value) = observation
            else { return }
            let state: AudioDetectionSnapshot.Direction
            switch value.state {
            case .active: state = .active
            case .inactive: state = .inactive
            case .uncertain: state = .uncertain
            case .unavailable: state = .unavailable
            }
            observe(.direction(state, value.direction?.azimuth, value.direction?.elevation, input.metadata.deadline))
        }
        private func stop() async throws {
            closing = true
            outputTask?.cancel()
            await speech.stop()
            await keywordTest?.stop()
            await wakeCapture?.stop()
            await outputTask?.value
            outputTask = nil
            if let session { try await gateway.close(session) }
            session = nil
        }
    }
#endif
