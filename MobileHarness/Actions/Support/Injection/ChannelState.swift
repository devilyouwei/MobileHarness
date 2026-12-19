import FunctionContracts

extension RootChannel {
    @MainActor public func snapshot(_ prompt: PromptTree, language: String = "en") async throws
        -> ActionCapabilitySnapshot
    {
        let validate = try stateValidator()
        guard prompt.credential === bindings.credential, try prompt.belongs(to: bindings.directory()) else {
            throw NodeError.staleReference
        }
        try prompt.validate(owner: owner)
        let result = try await prompt.snapshot(language: language)
        try validate()
        return result
    }
}
