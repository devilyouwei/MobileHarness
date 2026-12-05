import Foundation
import FunctionContracts
import StorageCore

public final class ProviderConfiguration: Sendable {
    private let provider: any ProviderDiscoveryCapability
    private let settings: any ProviderSettingsCapability
    public init(provider: any ProviderDiscoveryCapability, settings: any ProviderSettingsCapability) {
        self.provider = provider
        self.settings = settings
    }

    @MainActor func confirmed() -> ConfirmedProvider? { settings.confirmed }

    public func discoverModels(invocation: any FunctionInput)
        async throws -> String
    {
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["requestID"])
        guard let id = UUID(uuidString: try arguments.requiredString("requestID", maximumUTF8Bytes: 36)) else {
            throw ProviderDiscoveryError.invalidRequest
        }
        try Task.checkCancellation()
        let models = try await provider.discoverModels(
            requestID: id.uuidString, sessionID: invocation.context.sessionID)
        try Task.checkCancellation()
        return try ProviderModelList.encoded(models)
    }

    public func restoreSettings(invocation: any FunctionInput)
        async throws
    {
        let id = try providerSettingsRequest(invocation)
        try Task.checkCancellation()
        try await settings.restoreSettings(requestID: id, sessionID: invocation.context.sessionID)
    }

    public func saveSettings(invocation: any FunctionInput)
        async throws
    {
        let id = try providerSettingsRequest(invocation)
        try Task.checkCancellation()
        try await settings.saveSettings(requestID: id, sessionID: invocation.context.sessionID)
    }
    private func providerSettingsRequest(_ invocation: any FunctionInput) throws -> String {
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["requestID"])
        guard let id = UUID(uuidString: try arguments.requiredString("requestID", maximumUTF8Bytes: 36)) else {
            throw ProviderSettingsError.invalidConfiguration
        }
        return id.uuidString
    }

}
