import Foundation
import FunctionContracts
import ModelKit
import StorageFiles
import Synchronization

/// One admitted utterance within a live microphone generation.
@State(fields: .reflected)
public struct RecognitionIdentity: ActionStateReflecting, Sendable, Equatable {
    public let recognitionID: String
    public let utteranceID: String
}

@State(fields: .reflected)
public struct RecognitionText: ActionStateReflecting, Sendable, Equatable {
    public let identity: RecognitionIdentity
    public let revision: UInt64
    public let text: String
}

public struct RecognitionFailure: Sendable {
    public let identity: RecognitionIdentity
    public let message: String
}

@State(fields: .reflected)
public struct RecognitionStatus: ActionStateReflecting, Sendable {
    public internal(set) var phase: String = "idle"
    public internal(set) var bufferedDuration: Double = 0
    public internal(set) var modelReady: Bool = false
    public internal(set) var active: Bool = false
}

@Node(path: "Speech.Recognition", doc: "Speech.Recognition")
public final class SpeechRecognitionNode: Sendable {
    private let runtime: SpeechRuntime
    private let facts = Mutex((generation: String?.none, latest: RecognitionText?.none))
    init(runtime: SpeechRuntime = .init()) { self.runtime = runtime }
    @Event("started") private var started: Event<String>
    @Event("utteranceStarted") private var utteranceStarted: Event<RecognitionIdentity>
    @Event("partial", delivery: .latest) private var partial: Event<RecognitionText>
    @Event("final") private var finalResult: Event<RecognitionText>
    @Event("failed") private var failed: Event<RecognitionFailure>
    @Event("stopped") private var stopped: Event<String>
    @State(name: "status", type: RecognitionStatus.stateSchema)
    public func status() async throws -> RecognitionStatus {
        let input = runtime.bindings.withLock { $0.input }
        let value = await input?.recognitionStatus() ?? .init()
        return value
    }
    /// Native snapshot only. The public model projection excludes text and identities.
    @State(name: "transcript")
    public var transcript: RecognitionText? { facts.withLock { $0.latest } }

    @Action(name: "start", native: true, timeout: .seconds(30))
    func start(_ input: any FunctionInput, detectionID: String, locale: String?) async throws -> String {
        try await runtime.input(input).startRecognition(detectionID, locale: locale)
    }
    @Action(name: "stop", native: true, timeout: .seconds(90))
    func stop(_ input: any FunctionInput, recognitionID: String, mode: String) async throws {
        try await runtime.input(input).stopRecognition(recognitionID, mode: mode)
    }
    @Action(name: "transcribe", native: true, timeout: .seconds(300))
    func transcribe(_ input: any FunctionInput, fileID: String, locale: String?) async throws -> String {
        guard let id = UUID(uuidString: fileID), let files = input.attachment as? SpeechRecordingAccess,
            files.fileID == id
        else { throw ActionHostError.unauthorized }
        return try await runtime.recordingInput(input, fileID: id).transcribe(id, files: files.store, locale: locale)
    }

    func open(_ generation: String) {
        facts.withLock { $0 = (generation, nil) }
        runtime.update { $0.recognizing = true }
        started.emit(generation)
    }
    func close(_ generation: String) {
        guard
            facts.withLock({ value in
                guard value.generation == generation else { return false }
                value = (nil, nil)
                return true
            })
        else { return }
        runtime.update { $0.recognizing = false }
        stopped.emit(generation)
    }

    struct Turn: Sendable {
        fileprivate let node: SpeechRecognitionNode
        fileprivate let identity: RecognitionIdentity
        fileprivate var revision: UInt64 = 0
        fileprivate var ended = false

        mutating func publish(_ text: String, final: Bool) {
            guard !ended else { return }
            revision += 1
            let event = final ? node.finalResult : node.partial
            let update = RecognitionText(identity: identity, revision: revision, text: text)
            guard
                node.facts.withLock({ value in
                    guard value.generation == identity.recognitionID else { return false }
                    value.latest = update
                    return true
                })
            else { return }
            event.emit(update)
            if final { stop() }
        }

        mutating func fail(_ message: String) {
            guard !ended else { return }
            node.failed.emit(.init(identity: identity, message: message))
            stop()
        }

        mutating func stop() {
            guard !ended else { return }
            ended = true

        }
    }

    func begin(generation: String, utterance: String) -> Turn {
        let identity = RecognitionIdentity(recognitionID: generation, utteranceID: utterance)
        facts.withLock { $0.latest = nil }
        utteranceStarted.emit(identity)
        return Turn(node: self, identity: identity)
    }
}

/// Only the host holding the selected file can authorize a finite transcription.
public struct SpeechRecordingAccess: Sendable {
    let fileID: UUID
    let store: any FileStore
    public init(fileID: UUID, store: any FileStore) {
        self.fileID = fileID
        self.store = store
    }
}
