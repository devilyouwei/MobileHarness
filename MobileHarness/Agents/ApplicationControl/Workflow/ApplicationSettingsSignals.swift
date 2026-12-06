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
            let tool =
                settings.operation == .restore
                ? ApplicationControlFunctions.providerRestoration : ApplicationControlFunctions.providerSaving
            let call = try tool.call(["requestID": settings.requestID])
            providerSettingsRequest = input.id
            pending[call.id] = input
            inputs.insert(input.id)
            try emit(.toolCall(call), for: input)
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
            let call = try ApplicationControlFunctions.providerDiscovery.call([
                "requestID": discovery.requestID
            ])
            pending[call.id] = input
            inputs.insert(input.id)
            try emit(.toolCall(call), for: input)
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
        let call: ToolCall
        switch intent {
        case .refreshResources: call = try ApplicationControlFunctions.inventory.call([:])
        case .restoreSource, .saveSource:
            guard configurationCall == nil, preferenceRequest == nil, providerSettingsRequest == nil else {
                throw CommunicationError.capacityExceeded
            }
            switch intent {
            case .restoreSource: call = try ApplicationControlFunctions.restoration.call([:])
            case .saveSource(
                let endpoint, let cellular, let recognition, let synthesis, let decision, let windows,
                let threshold, let enhancement, let keywordInterrupt, let models, let voice, let keywordThreshold
            ):
                var arguments = [
                    "endpoint": endpoint, "allowsCellular": cellular ? "true" : "false",
                    "recognition": recognition ? "true" : "false", "synthesis": synthesis ? "true" : "false",
                    "decision": decision ? "true" : "false",
                    "vadOnsetWindows": String(windows), "vadThreshold": String(threshold),
                    "enhancement": enhancement ? "true" : "false",
                    "keywordInterrupt": keywordInterrupt ? "true" : "false",
                ]
                if let models { arguments["speechModels"] = try Self.encodeSpeechModels(models) }
                arguments["synthesisVoice"] = voice
                if let keywordThreshold { arguments["keywordThreshold"] = String(keywordThreshold) }
                call = try ApplicationControlFunctions.saving.call(arguments)
            default: throw CommunicationError.invalidPayload
            }
            preferenceRequest = input.id
            preferenceCalls.insert(call.id)
        case .configureSpeech(let recognition, let synthesis):
            guard configurationCall == nil, preferenceRequest == nil, providerSettingsRequest == nil else {
                throw CommunicationError.capacityExceeded
            }
            call = try ApplicationControlFunctions.speechBinding.call([
                "recognition": recognition ? "true" : "false", "synthesis": synthesis ? "true" : "false",
            ])
            configurationCall = call.id
        case .retire: throw CommunicationError.invalidPayload
        case .download(let id, let endpoint, let cellular):
            call = try ApplicationControlFunctions.download.call([
                "id": id, "endpoint": endpoint, "allowsCellular": cellular ? "true" : "false",
            ])
        case .cancel(let id): call = try ApplicationControlFunctions.cancellation.call(["id": id])
        case .remove(let id): call = try ApplicationControlFunctions.removal.call(["id": id])
        }
        pending[call.id] = input
        inputs.insert(input.id)
        try emit(.toolCall(call), for: input)
        processed += 1
    }
    func settleSettingsOrDeviceCall(_ result: ToolResult, receipt: ExecutionReceipt) throws {
        guard let original = pending[result.callID], original.id == receipt.causality.inputID,
            original.sessionID == receipt.sessionID
        else { throw CommunicationError.invalidPayload }
        pending[result.callID] = nil
        let preferenceFunction = preferenceCalls.remove(result.callID) != nil
        if preferenceFunction, !result.isError {
            let value = try ApplicationControlResourcePolicy.preferenceValue(result.value)
            var arguments = [
                "recognition": value.useCustomRecognition ? "true" : "false",
                "synthesis": value.useCustomSynthesis ? "true" : "false",
            ]
            if let models = value.speechModels { arguments["speechModels"] = try Self.encodeSpeechModels(models) }
            arguments["synthesisVoice"] = value.synthesisVoice
            let call = try ApplicationControlFunctions.speechBinding.call(arguments)
            configurationCall = call.id
            pending[call.id] = original
            try emit(.toolCall(call), for: original)
            processed += 1
            return
        }
        if providerSettingsRequest == original.id { providerSettingsRequest = nil }
        if preferenceRequest == original.id { preferenceRequest = nil }
        if configurationCall == result.callID { configurationCall = nil }
        inputs.remove(original.id)
        try emit(
            .control(result.isError ? "application.control.failed" : "application.control.finished"), for: original)
        processed += 1
    }
    private static func encodeSpeechModels(_ models: [String: String]) throws -> String {
        String(decoding: try JSONEncoder().encode(models), as: UTF8.self)
    }
}
