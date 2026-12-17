import FunctionContracts

/// Swift checks the route and value type. The generated adapter resolves the path.
@propertyWrapper public struct Inject<Value: Sendable>: Sendable {
    public let wrappedValue: Value
    public init<Route>(wrappedValue: Value, _ path: DependencyPath<Route, Value>) {
        self.wrappedValue = wrappedValue
    }
}

public protocol GatewayAccess: Sendable {
    func send(to target: String, text: String) async throws
}
