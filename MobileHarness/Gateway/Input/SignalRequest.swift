import Foundation
import Synchronization

/// A typed in-process request/reply contract registered by its endpoint owner.
public struct SignalRequestProtocol<Request: Sendable, Reply: Sendable>: Sendable {
    public let id: String
    public let maximumRequestBytes: Int
    /// A nil budget returns an in-process value without a serialized reply reservation.
    public let maximumReplyBytes: Int?
    public let timeout: Duration
    let requestSize: @Sendable (Request) throws -> Int
    private let replySize: (@Sendable (Reply) throws -> Int)?

    public init(
        id: String, maximumRequestBytes: Int, maximumReplyBytes: Int?,
        timeout: Duration = GatewayLimits.defaultAddressedTimeout,
        requestSize: @escaping @Sendable (Request) throws -> Int,
        replySize: (@Sendable (Reply) throws -> Int)? = nil
    ) throws {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard id.utf8.count <= GatewayLimits.Addressed.protocolIDBytes,
            GatewayLimits.Addressed.protocolSegments.contains(parts.count),
            parts.dropLast().allSatisfy({ part in
                guard let first = part.utf8.first, (97...122).contains(first) else { return false }
                return part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
            }), let version = parts.last, version.first == "v", version.dropFirst().first != "0",
            !version.dropFirst().isEmpty, version.dropFirst().utf8.allSatisfy({ (48...57).contains($0) }),
            GatewayLimits.Addressed.descriptorBytes.contains(maximumRequestBytes),
            maximumReplyBytes.map({ GatewayLimits.Addressed.descriptorBytes.contains($0) }) ?? true,
            (maximumReplyBytes == nil) == (replySize == nil),
            timeout > .zero, timeout <= GatewayLimits.Addressed.maximumTimeout
        else { throw SignalTransportError.invalidEnvelope }
        self.id = id
        self.maximumRequestBytes = maximumRequestBytes
        self.maximumReplyBytes = maximumReplyBytes
        self.timeout = timeout
        self.requestSize = requestSize
        self.replySize = replySize
    }

    fileprivate func validateReply(_ reply: Reply) throws {
        guard let maximumReplyBytes, let replySize else { return }
        let size = try replySize(reply)
        guard (0...maximumReplyBytes).contains(size) else { throw SignalTransportError.invalidReply }
    }
}

public struct SignalRequestContext: Sendable {
    public let source: SignalEndpoint
    public let target: SignalEndpoint
    public let protocolID: String
    public let envelope: SignalEnvelope
}

struct SignalRequestHandler: Sendable {
    let channel: String
    let maximumRequestBytes: Int
    let maximumReplyBytes: Int?
    let timeout: Duration
    let measureRequest: @Sendable (any Sendable) throws -> Int
    let requestType: ObjectIdentifier
    let replyType: ObjectIdentifier
    let operation: @Sendable (any Sendable, SignalRequestContext) async throws -> any Sendable

    func validate<Request, Reply>(_ descriptor: SignalRequestProtocol<Request, Reply>) throws {
        guard requestType == ObjectIdentifier(Request.self), replyType == ObjectIdentifier(Reply.self),
            maximumRequestBytes == descriptor.maximumRequestBytes, maximumReplyBytes == descriptor.maximumReplyBytes,
            timeout == descriptor.timeout
        else { throw SignalTransportError.schemaMismatch }
    }
}

struct SignalRequestInvocation: Sendable {
    let operation: @Sendable () async throws -> Void
}

final class SignalReplyBox<Value: Sendable>: Sendable {
    private let storage = Mutex<Value?>(nil)
    func store(_ value: Value) { storage.withLock { $0 = value } }
    func result() throws -> Value {
        try storage.withLock {
            guard let result = $0 else { throw SignalTransportError.invalidReply }
            return result
        }
    }
}

struct ChannelProtocol: Hashable {
    let channel: String
    let contract: String
}

enum SignalRequestChain {
    @TaskLocal static var endpoints: [String] = []
}

extension SignalTransport {
    /// Binding a handler neither activates a receiver nor grants business permissions.
    public func registerRequest<Request, Reply>(
        _ descriptor: SignalRequestProtocol<Request, Reply>, endpoint: SignalEndpoint, channel: String? = nil,
        handler: @escaping @Sendable (Request) async throws -> Reply
    ) throws {
        try registerContextualRequest(descriptor, endpoint: endpoint, channel: channel) { value, _ in
            try await handler(value)
        }
    }
    public func registerContextualRequest<Request, Reply>(
        _ descriptor: SignalRequestProtocol<Request, Reply>, endpoint: SignalEndpoint, channel: String? = nil,
        handler: @escaping @Sendable (Request, SignalRequestContext) async throws -> Reply
    ) throws {
        try validateRequestEndpoint(endpoint)
        let channel = channel ?? descriptor.id
        let key = ChannelProtocol(channel: channel, contract: descriptor.id)
        if let existing = requestHandlers[endpoint]?[key] {
            try existing.validate(descriptor)
            return
        }
        guard (requestHandlers[endpoint]?.count ?? 0) < GatewayLimits.Addressed.requestBindings else {
            throw SignalTransportError.capacityExceeded
        }
        try declareChannel(channel, kind: .send, endpoint: endpoint)
        requestHandlers[endpoint, default: [:]][key] = SignalRequestHandler(
            channel: channel, maximumRequestBytes: descriptor.maximumRequestBytes,
            maximumReplyBytes: descriptor.maximumReplyBytes,
            timeout: descriptor.timeout,
            measureRequest: { value in
                guard let value = value as? Request else { throw SignalTransportError.schemaMismatch }
                return try descriptor.requestSize(value)
            }, requestType: ObjectIdentifier(Request.self), replyType: ObjectIdentifier(Reply.self),
            operation: { value, context in
                guard let request = value as? Request else { throw SignalTransportError.schemaMismatch }
                let size = try descriptor.requestSize(request)
                guard size >= 0, size <= descriptor.maximumRequestBytes else {
                    throw SignalTransportError.invalidEnvelope
                }
                let reply = try await handler(request, context)
                try descriptor.validateReply(reply)
                return reply
            })
    }

    public func request<Request, Reply>(
        source: SignalEndpoint, target: SignalEndpoint, using descriptor: SignalRequestProtocol<Request, Reply>,
        request: Request, envelope: SignalEnvelope? = nil
    ) async throws -> Reply {
        try Task.checkCancellation()
        try validateRequestEndpoint(source)
        try validateRequestEndpoint(target)
        if let name = envelope?.explicitChannel { try validateSendChannel(name, target: target) }
        let handler: SignalRequestHandler?
        if let channel = envelope?.explicitChannel {
            handler = requestHandlers[target]?[ChannelProtocol(channel: channel, contract: descriptor.id)]
        } else {
            let matches = requestHandlers[target]?.filter { $0.key.contract == descriptor.id }
            handler = matches?.count == 1 ? matches?.first?.value : nil
        }
        guard let handler else {
            throw SignalTransportError.unsupportedProtocol
        }
        try handler.validate(descriptor)
        let chain = SignalRequestChain.endpoints.isEmpty ? [source.address] : SignalRequestChain.endpoints
        guard chain.count < GatewayLimits.Addressed.maximumRequestChainDepth, !chain.contains(target.address) else {
            throw SignalTransportError.cyclicRequest
        }
        let size = try handler.measureRequest(request)
        guard size >= 0, size <= descriptor.maximumRequestBytes else { throw SignalTransportError.invalidEnvelope }
        let box = SignalReplyBox<Reply>()
        let metadata =
            envelope
            ?? SignalEnvelope(
                id: UUID().uuidString, sessionID: source.incarnation, contract: descriptor.id, channel: handler.channel,
                payloadBytes: size)
        guard metadata.contract == descriptor.id else { throw SignalTransportError.schemaMismatch }
        guard metadata.channel == handler.channel else {
            throw SignalTransportError.channelUnavailable(metadata.channel)
        }
        try validateEnvelope(metadata)
        let timeout = ContinuousClock.now.advanced(by: descriptor.timeout)
        let deadline = metadata.expiresAt.map { min($0, timeout) } ?? timeout
        let requestEnvelope = SignalEnvelope(
            id: metadata.id, sessionID: metadata.sessionID, contract: descriptor.id, channel: metadata.channel,
            version: metadata.version, hops: metadata.hops, payloadBytes: size + (descriptor.maximumReplyBytes ?? 0),
            expiresAt: deadline, cleanup: metadata.cleanup, control: metadata.control)
        let invocation = SignalRequestInvocation {
            let value = try await handler.operation(
                request, .init(source: source, target: target, protocolID: descriptor.id, envelope: requestEnvelope))
            guard let reply = value as? Reply else { throw SignalTransportError.invalidReply }
            try descriptor.validateReply(reply)
            box.store(reply)
        }
        try await SignalRequestChain.$endpoints.withValue(chain + [target.address]) {
            try await self.send(
                source: source, target: target, envelope: requestEnvelope, payload: invocation,
                timeout: descriptor.timeout)
        }
        try Task.checkCancellation()
        try validateRequestEndpoint(source)
        try validateRequestEndpoint(target)
        guard ContinuousClock.now < deadline else { throw SignalTransportError.expired }
        return try box.result()
    }
}
