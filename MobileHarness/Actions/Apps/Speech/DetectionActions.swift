import FunctionContracts

enum SpeechDetectionOperation {
    public static func detectionFunction(using capability: any AudioDetectionCapability) -> ActionFunction {
        let path = ActionIdentifier(domain: "Speech", module: "", function: "runDetection")
        let doc: ActionDocTable = "Speech"
        return ActionFunction(
            path: path, displayName: ActionLocalization.title(path: path, table: doc),
            kind: .finite, completion: ActionLocalization.completion(path: path, table: doc), timeout: .seconds(120),
            handler: { invocation in
                try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
                try await capability.runDetection(invocation: invocation)
            })
    }
}
