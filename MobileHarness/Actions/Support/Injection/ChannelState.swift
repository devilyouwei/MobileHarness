import FunctionContracts

extension RootChannel {
    @MainActor public func snapshot(_ prompt: PromptTree, language: String = "en") async throws
        -> ActionCapabilitySnapshot
    {
        let validate = try stateValidator()
        guard prompt.credential === bindings.credential, try prompt.belongs(to: bindings.directory()) else {
            throw NodeError.staleReference
        }
        if let bound = try bindings.snapshot().prompt, bound.handleID != prompt.handleID {
            throw NodeError.staleReference
        }
        let result = try await prompt.snapshot(language: language)
        try validate()
        return result
    }
}
