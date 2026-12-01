import Foundation
import Synchronization

/// Request-scoped capture readiness. Contains no media and has no global registration.
public final class AudioDetectionReadiness: Sendable {
    private struct State {
        var active = true
        var stop: (@Sendable () async -> Void)?
    }
    private let state = Mutex(State())
    public var isActive: Bool { state.withLock { $0.active } }
    public func cancel() { state.withLock { $0.active = false } }
    public func bindStop(_ stop: @escaping @Sendable () async -> Void) {
        state.withLock { $0.stop = stop }
    }
    public func stopAndWait() async {
        let operation = state.withLock { value in
            value.active = false
            return value.stop
        }
        await operation?()
    }
    public let events: AsyncStream<Void>
    public let wakeName: Bool
    public let keywordTest: Bool
    private let continuation: AsyncStream<Void>.Continuation
    public init(keywordTest: Bool = false, wakeName: Bool = false) {
        self.wakeName = wakeName
        self.keywordTest = keywordTest
        let stream = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        events = stream.stream
        continuation = stream.continuation
    }
    public func ready() {
        continuation.yield(())
        continuation.finish()
    }
    public func finish() {
        state.withLock {
            $0.active = false
            $0.stop = nil
        }
        continuation.finish()
    }
}
