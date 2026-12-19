import ExecutionRuntime
import Foundation
import FunctionContracts

/// One admitted capture: reuse the canonical open action, then return only the actual capture result.
enum CameraCaptureWorkflow {
    static func run<Value: Sendable>(
        invocation: any FunctionInput, camera: any CameraControlCapability,
        capture: String, timeout: Duration,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let node = CameraActionApp(capture: CameraCapture(camera: camera))
        guard let open = node.nodeFunctions.first(where: { $0.path == CameraActionApp.openDeclaration.path }) else {
            throw ActionExecutionError.missingHandler(CameraActionApp.openDeclaration.path)
        }
        var child = FunctionInvocation(
            call: CameraActionApp.Requests.open().call, context: invocation.context,
            executionID: UUID().uuidString, results: ActionReportStore())
        // The nested open gets its own lifetime. It can only run while the parent remains admitted.
        if let parent = (invocation as? FunctionInvocation)?.stateContext {
            try invocation.requireActiveCall()
            child.stateContext = ActionStateContext(child, parent: parent)
        }
        defer { child.stateContext?.close() }
        let preparation = try ActionComposition(.action(function: open, invocation: child))
        return try await preparation.run(
            returning: capture, budget: .init(expected: .zero, timeout: timeout),
            results: invocation.results, operation: operation)
    }
}

/// Feedback after a committed disposition cannot undo the saved result.
public enum PhotoDispositionWorkflow {
    @MainActor public static func feedback(_ operation: @MainActor () async throws -> Void) async -> [String] {
        do {
            try await operation()
            return []
        } catch { return ["feedback: " + String(String(describing: error).prefix(256))] }
    }
}
