import Foundation
import FunctionContracts
import PlatformKit
import StorageCore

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

    public func setVolume(_ input: any FunctionInput) async throws {
        try await SpeechPlaybackOperation.setVolume(invocation: input) { [playback] in
            await playback.setVolume($0)
        }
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

    static func setVolume(
        invocation: any FunctionInput,
        using apply: @escaping @Sendable (Double) async -> Void
    ) async throws {
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["volume"])
        let volume = try arguments.requiredFiniteDouble("volume", range: 0...1)
        await apply(volume)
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

    func pause() async throws {
        paused = true
        audioControl.set(.paused)
        try await audioControl.waitUntilPlaying(false)
    }

    func resume() async throws {
        paused = false
        audioControl.set(.playing(volume: gain))
        try await audioControl.waitUntilPlaying(true)
    }

    func setVolume(_ value: Double) {
        gain = Float(value)
        if !paused { audioControl.set(.playing(volume: gain)) }
    }
}

@Node(path: "Speech.Playback", doc: "Speech.Playback")
public final class SpeechPlaybackNode: CapabilityModule {
    private let source: SpeechPlayer?

    init(source: SpeechPlayer?) { self.source = source }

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
        try await source.speak(invocation)
    }

    @Action(
        name: "setVolume", parameters: [.init("volume", type: .number)],
        kind: .finite,
        timeout: .seconds(3))
    public func setVolume(invocation: any FunctionInput) async throws {
        guard let source else { throw ActionExecutionError.invalidInvocation }
        try await source.setVolume(invocation)
    }

}
