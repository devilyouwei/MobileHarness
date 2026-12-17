import FunctionContracts

extension RootChannel {
    @MainActor public func snapshot(_ prompt: PromptTree, language: String = "en") async throws
        -> ActionCapabilitySnapshot
    {
        let validate = try stateValidator()
        guard try bindings.snapshot().prompt?.identity == ObjectIdentifier(prompt) else {
            throw NodeError.staleReference
        }
        let result = try await prompt.snapshot(of: prompt.prepare(language: language), credential: bindings.credential)
        try validate()
        return result
    }
}
