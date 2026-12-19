import Foundation
import FunctionContracts

#if os(iOS)

    /// Execution dependencies. Actual role registration remains in Agents.
    @MainActor public struct VoiceSessionConnections {
        public let endpoints: ActionEndpoints
        public let cancelReply: @MainActor () async throws -> Void
        public let playbackSpectrum: @MainActor ([Float], Bool) -> Void
        public let adaptFailure: @Sendable (any Error) -> any Error
        public init(
            endpoints: ActionEndpoints,
            cancelReply: @escaping @MainActor () async throws -> Void,
            adaptFailure: @escaping @Sendable (any Error) -> any Error,
            playbackSpectrum: @escaping @MainActor ([Float], Bool) -> Void = { _, _ in }
        ) {
            self.endpoints = endpoints
            self.cancelReply = cancelReply
            self.adaptFailure = adaptFailure
            self.playbackSpectrum = playbackSpectrum
        }
    }
#endif
