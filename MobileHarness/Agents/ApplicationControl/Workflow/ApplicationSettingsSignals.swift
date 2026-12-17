import Actions
import AgentCore
import Foundation

extension ApplicationControlAgent {
    func receiveSettingsSignal(_ message: AgentMessage, input: AgentInput) throws {
        if let settings = message.providerSettings {
            guard
                input.metadata.origin == .local, input.metadata.incarnation == nil, input.metadata.source == "user",
                input.metadata.contract == ProviderSettingsIntent.contract,
                input.metadata.version == 1, message.contract == ProviderSettingsIntent.contract
            else { throw CommunicationError.invalidPayload }
            try input.validate(message)
            guard pending.count < ApplicationControlSignalPreprocessor.inputCapacity, !inputs.contains(input.id),
                providerSettingsRequest == nil,
                preferenceRequest == nil, configurationCall == nil
            else { throw CommunicationError.capacityExceeded }
            let call =
                settings.operation == .restore
                ? System.Settings.Provider.restoreSettings(requestID: settings.requestID).identified()
                : System.Settings.Provider.saveSettings(requestID: settings.requestID).identified()
            providerSettingsRequest = input.id
            pending[call.id] = input
            inputs.insert(input.id)
            try emit(.nodeRequest(call), for: input)
            processed += 1
            return
        }
        if let discovery = message.providerDiscovery {
            guard
                input.metadata.origin == .local, input.metadata.incarnation == nil, input.metadata.source == "user",
                input.metadata.contract == ProviderDiscoveryIntent.contract,
                input.metadata.version == 1, message.contract == ProviderDiscoveryIntent.contract
            else { throw CommunicationError.invalidPayload }
            try input.validate(message)
            guard pending.count < ApplicationControlSignalPreprocessor.inputCapacity, !inputs.contains(input.id)
            else { throw CommunicationError.capacityExceeded }
            let call = System.Settings.Provider.discoverModels(requestID: discovery.requestID).identified()
            pending[call.id] = input
            inputs.insert(input.id)
            try emit(.nodeRequest(call), for: input)
            processed += 1
            return
        }
        guard
            input.metadata.origin == .local, input.metadata.incarnation == nil,
            input.metadata.contract == ModelResourceIntent.contract,
            input.metadata.version == 1, message.contract == ModelResourceIntent.contract,
            let intent = message.resourceIntent
        else { throw CommunicationError.invalidPayload }
        try input.validate(message)
        if case .retire(let requestID) = intent {
            guard input.metadata.source == "runtime", requestID == input.id else {
                throw CommunicationError.invalidPayload
            }
            if let configurationCall, pending[configurationCall]?.id == requestID { self.configurationCall = nil }
            if providerSettingsRequest == requestID { providerSettingsRequest = nil }
            if preferenceRequest == requestID { preferenceRequest = nil }
            preferenceCalls.subtract(pending.filter { $0.value.id == requestID }.keys)
            pending = pending.filter { $0.value.id != requestID }
            inputs.remove(requestID)
            processed += 1
            return
        }
        guard input.metadata.source == "user" else {
            throw CommunicationError.invalidPayload
        }
        try intent.validate()
        try input.validate(message)
        guard pending.count < ApplicationControlSignalPreprocessor.inputCapacity, !inputs.contains(input.id) else {
            throw CommunicationError.capacityExceeded
        }
        let call: NodeInvocation
        switch intent {
        case .refreshResources: call = System.Settings.Models.snapshotResources().identified()
        case .restoreSource, .saveSource:
            guard configurationCall == nil, preferenceRequest == nil, providerSettingsRequest == nil else {
                throw CommunicationError.capacityExceeded
            }
            switch intent {
            case .restoreSource: call = System.Settings.Models.restoreSource().identified()
            case .saveSource(
                let endpoint, let cellular, let recognition, let synthesis, let decision, let windows,
                let threshold, let enhancement, let keywordInterrupt, let models, let voice, let keywordThreshold
            ):
                call = System.Settings.Models.saveSource(
                    endpoint: endpoint, allowsCellular: cellular, recognition: recognition, synthesis: synthesis,
                    decision: decision, vadOnsetWindows: windows, vadThreshold: threshold, enhancement: enhancement,
                    keywordInterrupt: keywordInterrupt, speechModels: try models.map(Self.encodeSpeechModels),
                    synthesisVoice: voice, keywordThreshold: keywordThreshold
                ).identified()
            default: throw CommunicationError.invalidPayload
            }
            preferenceRequest = input.id
            preferenceCalls.insert(call.id)
        case .configureSpeech(let recognition, let synthesis):
            guard configurationCall == nil, preferenceRequest == nil, providerSettingsRequest == nil else {
                throw CommunicationError.capacityExceeded
            }
            call = System.Settings.Models.configureSpeech(recognition: recognition, synthesis: synthesis).identified()
            configurationCall = call.id
        case .retire: throw CommunicationError.invalidPayload
        case .download(let id, let endpoint, let cellular):
            call = System.Settings.Models.download(id: id, endpoint: endpoint, allowsCellular: String(cellular))
                .identified()
        case .cancel(let id): call = System.Settings.Models.cancel(id: id).identified()
        case .remove(let id): call = System.Settings.Models.remove(id: id).identified()
        }
        pending[call.id] = input
        inputs.insert(input.id)
        try emit(.nodeRequest(call), for: input)
        processed += 1
    }
}
