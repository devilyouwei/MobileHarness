import AgentCore
import Foundation
import FunctionContracts
import Gateway
import UI

extension ApplicationControlAgent {
    public func bindUIExecution(_ consumer: AgentExecutionPort) async {
        uiExecution.consumer = consumer
        await island.bind(consumer: consumer, source: descriptor.id)
        await island.start()
        await preparationIsland.bind(consumer: consumer, source: descriptor.id)
        await preparationIsland.start()
    }
    func startUIInputs() async throws {
        do {
            if let editorRequests {
                uiInputs.append(
                    try await consumeUI(editorRequests, sessionID: sessionID) { agent, request, context in
                        guard let port = agent.uiExecution.consumer else { throw UIRequestError.unavailable }
                        let call: ToolCall
                        let attachment: EditorSaveRequest?
                        switch request {
                        case .save(let changes):
                            call = .init(id: context.requestID, toolPath: "Editor.saveWorkspace")
                            attachment = changes
                        case .create(let title, let entry):
                            call = .init(
                                id: context.requestID, toolPath: "Editor.createWorkspace",
                                arguments: ["title": title, "entry": entry])
                            attachment = nil
                        case .open(let id):
                            call = .init(
                                id: context.requestID, toolPath: "Editor.openWorkspace", arguments: ["workspaceID": id])
                            attachment = nil
                        case .search(let query):
                            call = .init(
                                id: context.requestID, toolPath: "Editor.searchWorkspaceCatalog",
                                arguments: ["query": query])
                            attachment = nil
                        }
                        let envelope = OutputEnvelope(
                            source: agent.descriptor.id, context: context,
                            output: .toolCall(call), executionAttachment: attachment)
                        let result = try await port.callTool(envelope)
                        guard !result.isError, let tool = result.tool else {
                            throw ApplicationControlIntentFailure.execution(
                                result.failure ?? result.tool?.value ?? "Missing editor receipt")
                        }
                        return tool.value
                    })
            }
            if let uiHome {
                let source = await uiHome.requests
                uiInputs.append(
                    try await consumeUI(source, sessionID: sessionID) { agent, request, context in
                        switch request {
                        case .text(let text):
                            try await agent.publishUserText(text, parent: context.input(.text(text)))
                        }
                    })
            }
            if let uiHistory {
                let source = await uiHistory.requests
                uiInputs.append(
                    try await consumeUI(source, sessionID: sessionID) { agent, request, context in
                        try await agent.handleHistory(request, context: context)
                    })
            }
            if let uiWindows {
                let source = await uiWindows.requests
                uiInputs.append(
                    try await consumeUI(source, sessionID: sessionID, maximumConcurrent: 4) { agent, value, context in
                        try await agent.handleWindow(value, context: context)
                    })
            }
            if let connectionFacts {
                let stream = try await connectionFacts()
                let task = Task { [self] in
                    do {
                        for try await fact in stream {
                            try Task.checkCancellation()
                            try await observeConnection(fact)
                        }
                    } catch { if !Task.isCancelled { observationFailure(error) } }
                }
                uiInputs.append(
                    AgentUISubscription(
                        task: task,
                        close: {
                            await stream.cancel()
                            await stream.join()
                        }))
            }
            if let uiDiagnostics {
                let words = await uiDiagnostics.audioDetection.interruptionKeywordRequests
                uiInputs.append(
                    try await consumeUI(words, sessionID: sessionID) { agent, command, _ in
                        guard let handle = agent.keywordSettings else { throw UIRequestError.unavailable }
                        return try await handle(command)
                    })
                let names = await uiDiagnostics.audioDetection.wakeNameRequests
                uiInputs.append(
                    try await consumeUI(names, sessionID: sessionID) { agent, request, _ in
                        guard let handle = agent.wakeNameSettings else { throw UIRequestError.unavailable }
                        return try await handle(request)
                    })
                let source = await uiDiagnostics.detectionRequests
                uiInputs.append(
                    try await consumeUI(source, sessionID: sessionID) { agent, value, context in
                        switch value {
                        case .start: try await agent.startDetection(context: context)
                        case .startKeywordTest: try await agent.startDetection(context: context, keywordTest: true)
                        case .startWakeName(let run): try await agent.startDetection(context: context, wakeRun: run)
                        case .stopWakeName(let run): await agent.stopDetection(wakeRun: run)
                        case .stop: await agent.stopDetection()
                        }
                    })
            }
            if let uiSettings {
                let source = await uiSettings.requests
                let task = try await consumeUI(source, sessionID: sessionID) { agent, value, context in
                    try await agent.handleSettings(value, context: context)
                }
                uiInputs.append(task)
            }
            if let uiResources {
                let source = await uiResources.requests
                let task = try await consumeUI(source, sessionID: sessionID) { agent, value, context in
                    try await agent.handleResources(value, context: context)
                }
                uiInputs.append(task)
            }
            await setResourceObservationForeground(true)
            if let uiDevices {
                let source = await uiDevices.requests
                let task = try await consumeUI(source, sessionID: sessionID) { agent, value, context in
                    let raw = try await agent.executeUI(
                        AppInteractionIntent(kind: .device, parameters: value.parameters).input(
                            sessionID: context.sessionID),
                        context: context)
                    guard value.parameters["operation"] == "scan" else { return DeviceReply.completed }
                    guard let raw, raw.utf8.count <= 16_384 else { throw CommunicationError.invalidPayload }
                    let reply = try JSONDecoder().decode(DeviceScanResult.self, from: Data(raw.utf8))
                    guard reply.status == "completed", reply.operation == "scan", reply.nearby.count <= 32 else {
                        throw CommunicationError.invalidPayload
                    }
                    return .nearby(reply.nearby)
                }
                uiInputs.append(task)
            }
        } catch {
            await stopUIInputs()
            throw error
        }
    }
    private func publishUserText(_ text: String, parent: AgentInput) async throws {
        guard let messaging else { throw CommunicationError.unavailableTarget }
        try await messaging.publish(UserTextInput(text: text).message(), parent: parent)
    }

    func handleHistory(_ request: HistoryInput, context: ProcessingContext) async throws -> HistoryReply {
        let intent: MemoryHistoryIntent
        switch request {
        case .refresh, .conversation, .message, .page, .archives:
            return try await readHistory(request, context: context)
        case .startNew: intent = .startNew
        case .delete(let id): intent = .delete(id)
        case .summarize(let id): intent = .summarize(id)
        case .clearLogs(let id): intent = .clearLogs(id)
        }
        let message = AgentMessage(
            contract: MemoryHistoryIntent.requestContract, content: intent, operation: .submit,
            validate: { try $0.validate() })
        let parent = context.input(.observation(message))
        guard let messaging else { throw CommunicationError.unavailableTarget }
        if intent == .startNew {
            _ = try await messaging.send(NewConversationRequest().message(), parent: parent, to: .assistant)
        }
        let reply = try await messaging.send(message, parent: parent, to: .memory)
        try Task.checkCancellation()
        if let reason = reply.observationFailure { throw HistoryIntentFailure.execution(reason) }
        return .completed
    }

    func stopUIInputs() async {
        let reads = historyReadWorkers
        for worker in reads.values { worker.cancel() }
        for (id, worker) in reads where id != HistoryReadWork.requestID { _ = await worker.result }
        await stopDetection()
        await resourceObservation?.shutdown()
        resourceObservation = nil
        await uiInputs.retire(for: descriptor.id)()
    }
    public func setResourceObservationForeground(_ active: Bool) async {
        guard let resourceChanges, lifecycleIsActive else { return }
        if resourceObservation == nil {
            resourceObservation = await ResourceObservationSession(
                source: resourceChanges,
                changed: { [weak self] in try await self?.resourceDidChange() },
                failed: observationFailure)
        }
        await resourceObservation?.setForeground(active)
    }
    private func resourceDidChange() async throws {
        try await uiResources?.refreshInventory()
    }
}

extension ApplicationControlAgent {
    public func readHistory(_ query: HistoryInput, context: ProcessingContext) async throws -> HistoryReply {
        guard context.sessionID == sessionID, status().lifecycle == .running else {
            throw CommunicationError.scopeClosed
        }
        guard historyReadWorkers.count < 4, historyReadWorkers[context.requestID] == nil else {
            throw CommunicationError.capacityExceeded
        }
        let consumer = try uiExecution.begin(context.requestID)
        defer { uiExecution.finish(context.requestID) }
        let invocation = ActionRequestSlot<HistoryInput, HistoryReply>(
            input: query, requestID: context.requestID, sessionID: sessionID)
        let call = try InternalTool(path: "History.readFull").call([:])
        let envelope = OutputEnvelope(
            source: descriptor.id, context: context, output: .toolCall(call), executionAttachment: invocation)
        let worker = Task {
            try await HistoryReadWork.$requestID.withValue(context.requestID) {
                do {
                    let result = try await consumer.callTool(envelope)
                    if result.isCancellationOnly { throw CancellationError() }
                    if result.isError {
                        try await invocation.throwFailure()
                        throw HistoryIntentFailure.execution(
                            result.failure ?? result.tool?.value ?? "History read failed")
                    }
                    return try await invocation.take()
                } catch {
                    await invocation.close()
                    throw error
                }
            }
        }
        historyReadWorkers[context.requestID] = worker
        defer { historyReadWorkers[context.requestID] = nil }
        let value = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        guard status().lifecycle == .running else { throw CommunicationError.scopeClosed }
        processed += 1
        return value
    }
}

enum HistoryReadWork { @TaskLocal static var requestID: String? }

private struct DeviceScanResult: Decodable {
    let status: String
    let operation: String
    let nearby: [BluetoothDeviceRow]
}
