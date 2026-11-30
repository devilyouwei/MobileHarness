@usableFromInline
enum GatewayLimits {
    enum Envelope {
        // Identity limits count UTF-8 bytes. Oversized fields fail registration or envelope validation.
        static let channelBytes = 256
        static let endpointAddressBytes = 64
        static let endpointIncarnationBytes = 128
        static let messageIDBytes = 128
        static let sessionIDBytes = 128
        static let contractBytes = 128
        // Reject envelopes above the routing hop budget.
        static let maximumHops = 8

        // Declared bytes in one envelope across all transport kinds.
        static let maximumPayloadBytes = 8 * 1024 * 1024
    }

    enum Addressed {
        // Counts are per transport, except for bindings, which are per endpoint.
        static let channels = 256
        static let endpoints = 128
        static let senderBindings = 128
        static let receiverBindings = 128
        static let requestBindings = 32

        // Queued and running Send/Request deliveries share these budgets. Measured replies reserve bytes at admission.
        // Control and cleanup can use the reserve. Ordinary traffic receives capacityExceeded when its allowance is full.
        static let deliverySlots = 256
        static let deliveryBytes = 8 * 1024 * 1024
        static let reservedSlots = 16
        static let reservedBytes = 256 * 1024
        static let ordinarySlots = deliverySlots - reservedSlots
        static let ordinaryBytes = deliveryBytes - reservedBytes

        // Descriptor limits apply separately to the request and any measured reply.
        static let descriptorBytes = 1...(4 * 1024 * 1024)
        // Addressed protocol ID grammar, including its version segment.
        static let protocolIDBytes = 64
        static let protocolSegments = 3...6
        // Caps nested requests before a handler is dispatched.
        static let maximumRequestChainDepth = 8
        // Maximum timeout a Send caller or Request descriptor can supply.
        static let maximumTimeout: Duration = .seconds(120)
    }

    // Default delivery timeout. An earlier envelope expiry takes precedence, and cleanup joins after cancellation.
    @usableFromInline static let defaultAddressedTimeout: Duration = .seconds(30)

    enum Events {
        // Event bindings apply identity and payload limits before reserving subscriber queues.
        static let channelBytes = 64
        static let channelSegments = 2...5
        static let protocolIDBytes = 64
        static let payloadBytes = 1...(4 * 1024 * 1024)
        static let variants = 32
        static let variantBytes = 64
        // Caps registered event channels and bindings per transport.
        static let channels = 64
        static let producers = 256
        static let subscribers = 512
        static let subscribersPerChannelScope = 16
        // Bounds each subscription source filter and the UTF-8 length of an event scope ID.
        static let sourcesPerSubscription = 16
        static let scopeIDBytes = 128

        // Defaults apply per event transport. A full channel/target queue rejects only its branch.
        static let defaultPublications = 128
        static let defaultBranches = 256
        static let defaultBytes = 8 * 1024 * 1024
        static let defaultBranchCapacity = 16
        static let defaultControlSlots = 16
        static let defaultControlBytes = 256 * 1024
        static let defaultObservers = 8
        // Accepted per-transport overrides for queue, byte and observer bounds.
        static let publicationRange = 1...1024
        static let branchRange = 1...4096
        static let byteRange = 1024...(64 * 1024 * 1024)
        static let branchCapacityRange = 1...256
        static let observerRange = 0...16
        // Keeps recent settlement results available to the publication owner.
        static let settledPublications = 128
    }

    enum Dispatch {
        // Per-channel capacity is clamped at construction. The work pool independently rejects overflow.
        static let defaultOrderedCapacity = 16
        static let orderedCapacity = 1...256
        static let runningWork = 128
    }
}
