import Foundation
import FunctionContracts
import ModelKit
import ModelKitDefaults
import ModelKitOpenAI
import StorageCore
import UI

@MainActor
public enum SettingsProviderAdapter {
    nonisolated public static func discoverModels(_ configuration: ProviderDiscoveryConfiguration) async throws
        -> [String]
    {
        do {
            return try await OpenAIChatConfiguration.models(
                baseURL: OpenAIChatConfiguration.endpoint(configuration.url), apiKey: configuration.key)
        } catch is CancellationError { throw CancellationError() } catch OpenAIChatError.httpStatus(let status) {
            throw ProviderDiscoveryError.httpStatus(status)
        } catch is CapabilityError { throw ProviderDiscoveryError.invalidConfiguration } catch {
            throw ProviderDiscoveryError.unavailable
        }
    }
    public static var initial: CloudSettingsDraft {
        .init(
            enabled: false, url: OpenAIChatConfiguration.defaultBaseURL, key: "",
            model: OpenAIChatConfiguration.defaultModel)
    }
    public static func runtime(
        language: any ModelLanguageProviding,
        beginChange: @escaping @MainActor () async -> Void, endChange: @escaping @MainActor () -> Void
    ) -> ProviderSettingsRuntime {
        let value = initial
        return ProviderSettingsRuntime(
            initial: .init(enabled: value.enabled, url: value.url, key: value.key, model: value.model),
            prepare: { value in
                let configuration: OpenAIChatConfiguration?
                do {
                    if let value, value.enabled {
                        configuration = try OpenAIChatConfiguration(
                            baseURL: OpenAIChatConfiguration.endpoint(value.url),
                            apiKey: value.key,
                            model: value.model.isEmpty ? OpenAIChatConfiguration.defaultModel : value.model,
                            thinking: .minimum)
                    } else {
                        configuration = nil
                    }
                } catch { throw ProviderSettingsError.invalidConfiguration }
                return {
                    do {
                        if #available(iOS 27, macOS 27, *) {
                            try await language.configure(
                                configuration, localModelID: value?.assistantLocalModelID ?? "gemma4-e2b")
                        } else {
                            throw ProviderSettingsError.application
                        }
                    } catch is CancellationError { throw CancellationError() } catch {
                        throw ProviderSettingsError.application
                    }
                }
            }, beginChange: beginChange, endChange: endChange)
    }
}
