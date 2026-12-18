import FunctionContracts

extension RootChannel {
    @MainActor public func snapshot(_ prompt: PromptTree, language: String = "en") async throws
        -> ActionCapabilitySnapshot
    {
        let validate = try stateValidator()
        guard try bindings.snapshot().prompt?.identity == ObjectIdentifier(prompt) else {
            throw NodeError.staleReference
        }
        let result = try await prompt.snapshot(language: language)
        try validate()
        return result
    }
}
