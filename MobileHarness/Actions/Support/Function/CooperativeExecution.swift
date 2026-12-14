import Foundation
import FunctionContracts

/// Shared execution lifetime. Deadline and caller cancellation retain ownership until cleanup joins.
public enum CooperativeExecution {
    public enum ConfigurationError: Error { case invalidTimeout }
    public enum Outcome<Value: Sendable>: Sendable {
        case completed(Result<Value, any Error>)
        case timedOut(Result<Value, any Error>?)
    }

    private enum Event<Value: Sendable>: Sendable {
        case completed(Result<Value, any Error>)
        case deadline
    }

    private static func preservesFailure<Value: Sendable>(_ result: Result<Value, any Error>) -> Bool {
        switch result {
        case .success(let value): (value as? any ExecutionFailurePreserving)?.hasExecutionFailure == true
        case .failure(let error): !(error is CancellationError)
        }
    }
    public static func run<Value: Sendable>(
        timeout: Duration,
        body: @escaping @Sendable () async throws -> Value
    ) async throws -> Outcome<Value> {
        try Task.checkCancellation()
        guard timeout > .zero && timeout <= FunctionContractLimits.maximumExecutionTimeout else {
            throw ConfigurationError.invalidTimeout
        }
        return try await withThrowingTaskGroup(of: Event<Value>.self) { group in
            group.addTask {
                do { return .completed(.success(try await body())) } catch { return .completed(.failure(error)) }
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                return .deadline
            }
            // Only the timer can throw. If it wins, the single remaining child is the handler.
            let first = await group.nextResult()
            group.cancelAll()
            guard let first else { throw CancellationError() }
            if case .success(.completed(let result)) = first {
                if !preservesFailure(result) { try Task.checkCancellation() }
                return .completed(result)
            }
            guard case .completed(let returned) = try await group.next() else { throw CancellationError() }
            if case .failure(let error) = first {
                if preservesFailure(returned) { return .completed(returned) }
                throw error
            }
            try Task.checkCancellation()
            return .timedOut(returned)
        }
    }
}
