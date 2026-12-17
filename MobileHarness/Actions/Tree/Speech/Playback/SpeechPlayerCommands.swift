import Foundation
import FunctionContracts
import PlatformKit
import Synchronization

/// Speech.Playback instance Action ownership and injected business effects.
public final class SpeechPlayer: Sendable {
    private let playback: any SpeechPlaybackCapability
    public init(playback: any SpeechPlaybackCapability) { self.playback = playback }
    static let playbackResource = ActionResource(rawValue: "speech.playback")
    public static var resourceDefinition: ResourceDefinition {
        // Temporary uses join playback cancellation and native drain in the executing handler.
        ResourceDefinition(
            id: ResourceID(rawValue: playbackResource.rawValue), allowedOwners: [], waitsForScheduledUse: true,
            stop: {})
    }

    public func speak(_ input: any FunctionInput) async throws {
        _ = try await SpeechPlaybackExecution(playback: playback).execute(input)
    }

    public func setVolume(_ volume: Double) async throws {
        try Task.checkCancellation()
        guard volume.isFinite, (0...1).contains(volume) else {
            throw ActionArguments.ValidationError.invalidValue("volume")
        }
        await playback.setVolume(volume)
    }
}

enum SpeechPlaybackOperation {
    /// Play an existing single-use audio handle; never synthesize text here.

    static func play(
        invocation: any FunctionInput,
        using play: @escaping @Sendable (SpeechPlaybackSource, any FunctionInput) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let source: SpeechPlaybackSource
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["audioID", "fileID"])
            guard invocation.call.parameters.count == 1, let key = invocation.call.parameters.keys.first else {
                throw SpeechActionError.missingAudio
            }
            let value = try arguments.requiredString(key, maximumUTF8Bytes: 36, allowBlank: false)
            guard let parsed = UUID(uuidString: value) else { throw SpeechActionError.missingAudio }
            source = key == "fileID" ? .file(parsed) : .cached(parsed.uuidString)
        } catch { throw SpeechActionError.missingAudio }
        try await play(source, invocation)
        try Task.checkCancellation()
    }

}

struct SpeechPlaybackExecution: ActionExecutable {
    let playback: any SpeechPlaybackCapability

    func execute(_ invocation: any FunctionInput) async throws -> ActionCompletion {
        try await SpeechPlaybackOperation.play(invocation: invocation) {
            try await playback.play(source: $0, invocation: $1)
        }
        return .completed
    }
}

/// Keeps gain and transport state for one speak execution.
@MainActor final class SpeechPlaybackControl: ActionPauseControl {
    let audioControl = AudioPlaybackControl()
    private var gain: Float = 1
    private var paused = false
    var didPause: (Bool) -> Void = { _ in }

    func pause() async throws {
        paused = true
        audioControl.set(.paused)
        try await audioControl.waitUntilPlaying(false)
        didPause(true)
    }

    func resume() async throws {
        paused = false
        audioControl.set(.playing(volume: gain))
        try await audioControl.waitUntilPlaying(true)
        didPause(false)
    }

    func setVolume(_ value: Double) {
        gain = Float(value)
        if !paused { audioControl.set(.playing(volume: gain)) }
    }
}

public struct PlaybackIdentity: Sendable, Equatable {
    public let executionID: String
    public let audioID: String?
}
public struct PlaybackFailure: Sendable {
    public let identity: PlaybackIdentity
    public let message: String
}
@State(fields: .reflected)
public struct PlaybackStatus: ActionStateReflecting {
    public let phase: String
    public let position: Double
    public let bufferedDuration: Double
}

@Node(path: "Speech.Playback", doc: "Speech.Playback")
public final class SpeechPlaybackNode: CapabilityModule {
    private struct Facts: Sendable {
        var source: SpeechPlayer?
        var current: PlaybackIdentity?
        var started: ContinuousClock.Instant?
        var elapsed: Duration = .zero
        var volume = 1.0
        var stream: AudioStream?
    }
    private let facts = Mutex(Facts())
    private let runtime: SpeechRuntime
    private var source: SpeechPlayer? { facts.withLock { $0.source } }
    init(source: SpeechPlayer?, runtime: SpeechRuntime = .init()) {
        self.runtime = runtime
        bind(source)
    }
    func bind(_ player: SpeechPlayer?) { facts.withLock { $0.source = player } }
    @Event("started") private var started: Event<PlaybackIdentity>
    @Event("paused") private var paused: Event<PlaybackIdentity>
    @Event("resumed") private var resumed: Event<PlaybackIdentity>
    @Event("completed") private var completed: Event<PlaybackIdentity>
    @Event("cancelled") private var cancelled: Event<PlaybackIdentity>
    @Event("failed") private var failed: Event<PlaybackFailure>
    @State(name: "volume") var volume: Double { facts.withLock { $0.volume } }
    @State(name: "status", type: PlaybackStatus.stateSchema)
    public func status() async throws -> PlaybackStatus {
        let value = facts.withLock { $0 }
        let elapsed = value.elapsed + (value.started?.duration(to: .now) ?? .zero)
        return PlaybackStatus(
            phase: value.current == nil ? "idle" : value.started == nil ? "paused" : "playing",
            position: elapsed / .seconds(1), bufferedDuration: await value.stream?.bufferedDuration ?? 0)
    }
    func began(_ id: PlaybackIdentity, stream: AudioStream, time: ContinuousClock.Instant) {
        facts.withLock {
            $0.current = id
            $0.started = time
            $0.elapsed = .zero
            $0.stream = stream
        }
        runtime.update { $0.playing = true }
        started.emit(id)
    }
    func pauseChanged(_ id: PlaybackIdentity, isPaused: Bool) {
        guard
            facts.withLock({ state in
                guard state.current == id, isPaused == (state.started != nil) else { return false }
                if let time = state.started { state.elapsed += time.duration(to: .now) }
                state.started = isPaused ? nil : .now
                return true
            })
        else { return }
        runtime.update { $0.playing = !isPaused }
        (isPaused ? paused : resumed).emit(id)
    }
    func ended(_ id: PlaybackIdentity, error: (any Error)?) {
        let active = facts.withLock { state in
            guard state.current == id else { return false }
            state.current = nil
            state.started = nil
            state.elapsed = .zero
            state.stream = nil
            return true
        }
        if active { runtime.update { $0.playing = false } }
        if let error {
            if error is CancellationError {
                cancelled.emit(id)
            } else {
                failed.emit(.init(identity: id, message: String(String(describing: error).prefix(512))))
            }
        } else {
            completed.emit(id)
        }
    }

    public var definitions: [ActionFunction] {
        guard source != nil else { return [] }
        return nodeFunctions.map {
            $0.path == Self.speakDeclaration.path ? $0.supportingControls([.pause, .resume, .cancel]) : $0
        }
    }

    @Action(
        name: "speak",
        parameters: [
            .init("audioID", type: .string, required: false), .init("fileID", type: .string, required: false),
        ], kind: .finite, resources: [SpeechPlayer.playbackResource], timeout: .seconds(300))
    public func speak(invocation: any FunctionInput) async throws {
        guard let source else { throw ActionExecutionError.invalidInvocation }
        try await play(source, invocation)
    }

    @MainActor private func play(_ source: SpeechPlayer, _ invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let key = Speech.States.speaking
        guard let directory = (invocation as? FunctionInvocation)?.stateDirectory,
            let gate = try SpeechGate.installed(in: directory, key: key)
        else { throw NodeError.unavailable }
        try await gate.play { try await source.speak(invocation) }
    }

    @Action(name: "setVolume", kind: .finite, timeout: .seconds(3))
    public func setVolume(volume: Double) async throws {
        guard let source else { throw ActionExecutionError.invalidInvocation }
        try await source.setVolume(volume)
        facts.withLock { $0.volume = volume }
    }

}
