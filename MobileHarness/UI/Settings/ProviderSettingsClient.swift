import Foundation

/// Bounded form facade; provider transactions execute through injected Agent transport.
@available(iOS 27, macOS 27, *)
@MainActor
public final class ProviderSettingsClient: SettingsOperating {
    private let provider: SettingsProviderOperations
    private var restoration: Task<CloudSettingsDraft, any Error>?
    private var restoreWaiters = 0
    private var stopped = false
    private var saved: CloudSettingsDraft?
    private var changing = false
    private var needsRestore = true
    public init(provider: SettingsProviderOperations) {
        self.provider = provider
    }
    public convenience init(container settingsUI: UISettingsContainer, initial: CloudSettingsDraft) {
        self.init(
            provider: SettingsProviderOperations(
                initial: initial,
                restore: {
                    guard case .draft(let value) = try await settingsUI.requests.submit(.restore) else {
                        throw UIRequestError.stale
                    }
                    return value
                },
                discover: { draft in
                    guard case .models(let value) = try await settingsUI.requests.submit(.discover(draft)) else {
                        throw UIRequestError.stale
                    }
                    return value
                },
                save: { draft in
                    guard case .completed = try await settingsUI.requests.submit(.save(draft)) else {
                        throw UIRequestError.stale
                    }
                },
                errorMessage: Self.errorMessage))
    }

    private static func errorMessage(_ error: any Error) -> String? {
        if let query = error as? any ProviderRequestFailure {
            switch query.failureCode {
            case "provider.configuration": return "Invalid configuration. Check the URL, API key, and selected model."
            case "provider.models": return "The service returned an invalid or oversized model list."
            case "provider.persistence": return "Could not read or save settings. Restart the app and try again."
            case "provider.rollback": return "Could not apply or restore settings. Restart the app and check them."
            case "provider.busy": return "Settings are busy. Try again."
            case "provider.selection", "provider.keychain":
                return "Could not save settings. Check the model and keychain access."
            case "provider.application": return "Could not apply model settings. Check settings and try again."
            case "provider.cancelled": return "Operation cancelled"
            case "provider.decisionRequired": return "The selected local Decision model must be downloaded first."
            case "provider.appleUnavailable": return "Apple System LLM is unavailable."
            case "provider.languageRequired":
                return "Download this model in Agent Models first."
            case "provider.capacity": return "Too many model requests. Try again."
            case "provider.request", "provider.expired": return "The model lookup expired. Try again."
            default: break
            }
        }
        guard let code = (error as? any ProviderRequestFailure)?.failureCode, code.hasPrefix("provider.http."),
            let status = Int(code.dropFirst("provider.http.".count)), (100...599).contains(status)
        else { return nil }
        return status == 401 || status == 403
            ? "The API key is invalid or lacks access."
            : "Check the service URL and try again."
    }
    public func shutdown() async {
        stopped = true
        restoration?.cancel()
        _ = await restoration?.result
    }
    public func restore() async throws -> CloudSettingsDraft {
        guard !stopped else { throw CancellationError() }
        guard !stopped, !changing, restoreWaiters < 32 else { throw WorkflowMessage("Settings are busy. Try again.") }
        if !needsRestore, let saved { return saved }
        restoreWaiters += 1
        defer { restoreWaiters -= 1 }
        if let restoration { return try await restoration.value }
        let task = Task {
            do {
                let value = try await self.provider.restore()
                self.saved = value
                self.needsRestore = false
                return value
            } catch {
                throw WorkflowMessage(self.message(error))
            }
        }
        restoration = task
        defer { restoration = nil }
        return try await task.value
    }
    public func discover(_ draft: CloudSettingsDraft) async throws -> [String] {
        do { return try await provider.discover(draft) } catch {
            throw WorkflowMessage(message(error))
        }
    }
    public func save(_ draft: CloudSettingsDraft) async throws {
        guard !stopped, !changing, restoration == nil else { throw WorkflowMessage("Settings are busy. Try again.") }
        changing = true
        defer { changing = false }
        do {
            try await provider.save(draft)
            saved = draft
            needsRestore = false
        } catch {
            needsRestore = true
            throw WorkflowMessage(message(error))
        }
    }
    private func message(_ error: any Error) -> String {
        if let message = provider.errorMessage(error) { return message }
        if error is CancellationError { return "Operation cancelled" }
        return "Could not reach the service. Check the URL, API key, and network."
    }
}
private struct WorkflowMessage: LocalizedError {
    let message: String
    init(_ message: String) {
        self.message = message
    }
    var errorDescription: String? { message }
}
