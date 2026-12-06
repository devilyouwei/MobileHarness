/// A State source's meaningful value. An absent value encodes as null and is omitted from the model context.
public struct ContainerContextValue<Value: Encodable & Sendable>: Encodable, Sendable {
    public let value: Value?
    public init(_ value: Value? = nil) { self.value = value }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
