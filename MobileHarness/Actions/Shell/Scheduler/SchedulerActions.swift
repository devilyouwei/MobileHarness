import FunctionContracts

extension ShellActions {
    @Action(
        domain: "Shell", module: "Scheduler", title: "Wait",
        doc: "Delay this source or join a group of actions. An opening delay begins after earlier work settles.",
        parameters: [
            .init(
                "time", type: .number, required: false,
                description: "Decimal seconds from 0.001 to 60. Required for a single call, optional on start.")
        ],
        tagForm: .both, completion: "The requested interval has elapsed.", timeout: .seconds(65)
    )
    public static func wait(
        invocation: any FunctionInput,
        sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws {
        guard let duration = try waitDuration(invocation.call.parameters, phase: ActionTagRuntime.current.boundary)
        else { return }
        try await sleep(duration)
    }

    private static func waitDuration(_ parameters: [String: String], phase: CallScope?) throws -> Duration? {
        if phase == .end || (phase == .start && parameters.isEmpty) { return nil }
        let arguments = ActionArguments(parameters)
        try arguments.validateAllowedKeys(["time"])
        let text = try arguments.requiredString("time", maximumUTF8Bytes: 16)
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
            let seconds = Double(text), (0.001...60).contains(seconds)
        else { throw ActionArguments.ValidationError.invalidValue("time") }
        return .milliseconds(Int((seconds * 1000).rounded()))
    }
}
