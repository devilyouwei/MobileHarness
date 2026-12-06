import Foundation
import FunctionContracts

public final class DiagnosticsGateway: Sendable {
    private let read: @MainActor @Sendable () async throws -> DiagnosticsGatewayFacts
    public init(read: @escaping @MainActor @Sendable () async throws -> DiagnosticsGatewayFacts) { self.read = read }

    func current() async throws -> MultimodalContextSnapshot { try await ActionStateProjection.snapshot(read()) }
}

@State(fields: .reflected)
public struct DiagnosticsGatewayFacts: ActionStateReflecting {
    public let phase: String
    public let available: Bool
    public let observationScopes: Int
    public let channels: Int
    public let endpoints: Int
    public let deliveries: Int
    public let active: Int
    public let bytes: Int
    public let closed: Bool
    public let eventFacility: Bool
    public let eventPublications: Int?
    public let eventProducers: Int?
    public let eventSubscriptions: Int?
    public let eventBranches: Int?
    public let eventBytes: Int?
    public let eventObservers: Int?
    public init(
        phase: String, available: Bool, observationScopes: Int, channels: Int, endpoints: Int, deliveries: Int,
        active: Int, bytes: Int, closed: Bool, eventFacility: Bool, eventPublications: Int?, eventProducers: Int?,
        eventSubscriptions: Int?, eventBranches: Int?, eventBytes: Int?, eventObservers: Int?
    ) {
        self.phase = phase
        self.available = available
        self.observationScopes = observationScopes
        self.channels = channels
        self.endpoints = endpoints
        self.deliveries = deliveries
        self.active = active
        self.bytes = bytes
        self.closed = closed
        self.eventFacility = eventFacility
        self.eventPublications = eventPublications
        self.eventProducers = eventProducers
        self.eventSubscriptions = eventSubscriptions
        self.eventBranches = eventBranches
        self.eventBytes = eventBytes
        self.eventObservers = eventObservers
    }
}
