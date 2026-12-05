import FunctionContracts

public enum WebActions {}

public protocol WebCapability: Sendable {
    func screenshotSnapshot() async throws -> MultimodalContextSnapshot
    func perform(_ operation: String, invocation: any FunctionInput) async throws -> String
}
