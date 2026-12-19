import FunctionContracts

/// Swift checks the service type. The generated adapter resolves the path.
@propertyWrapper public struct Inject<Value: Sendable>: Sendable {
    public let wrappedValue: Value
    public init(wrappedValue: Value, _ path: DependencyPath<Value>) {
        self.wrappedValue = wrappedValue
    }
}

public protocol GatewayAccess: Sendable {
    func send(to target: String, text: String) async throws
}
