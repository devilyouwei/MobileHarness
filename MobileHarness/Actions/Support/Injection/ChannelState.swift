import FunctionContracts

/// Used only while sampling. Publications retain values, never these ports.
package struct PrivateStateReaders: Sendable {
    let tasks: (any AgentTaskAccess)?
    let speaking: (any SpeakingPolicyAccess)?

    package init(tasks: (any AgentTaskAccess)?, speaking: (any SpeakingPolicyAccess)?) {
        self.tasks = tasks
        self.speaking = speaking
    }

    @MainActor package func sample(_ state: BoundAppState) async throws -> MultimodalContextSnapshot {
        switch state.declaration.path {
        case TaskActionApp.Requests.States.list.path:
            if let tasks { return try await ActionStateProjection.snapshot(tasks.activeTasks()) }
        case Speech.States.speaking.path:
            if let speaking { return try await ActionStateProjection.snapshot(speaking.speakingPolicy()) }
        default: break
        }
        return try await state.read()
    }
}

extension RootChannel {
    public func read(_ key: StateKey<Speech, SpeakingPolicySnapshot>) async throws -> SpeakingPolicySnapshot {
        guard key.path == Speech.States.speaking.path else { throw NodeError.unsupported }
        let validate = try stateValidator()
        try bindings.requireState(key.path)
        guard let source = try bindings.snapshot().speaking else { throw DependencySlot.speaking.missing }
        let value = try await source.speakingPolicy()
        try validate()
        return value
    }

    public func read(_ key: StateKey<TaskActionApp.Requests, MultimodalContextSnapshot>) async throws
        -> MultimodalContextSnapshot
    {
        guard key.path == TaskActionApp.Requests.States.list.path else { throw NodeError.unsupported }
        let validate = try stateValidator()
        try bindings.requireState(key.path)
        guard let source = try bindings.snapshot().tasks else { throw DependencySlot.tasks.missing }
        let value = try await ActionStateProjection.snapshot(source.activeTasks())
        try validate()
        return value
    }

    public func listen(_ key: NodeEventKey<Speech, SpeakingPolicySnapshot>) throws -> EventStream<
        SpeakingPolicySnapshot
    > {
        guard key.path == Speech.Events.speakingChanged.path else { throw NodeError.unsupported }
        let validate = try stateValidator()
        try bindings.requireState(Speech.States.speaking.path)
        guard let source = bindings.speakingEvents else { throw DependencySlot.speaking.missing }
        var stream = try source.subscribe { $0 }
        do { try validate() } catch {
            stream.cancel()
            throw error
        }
        stream.validate = validate
        return stream
    }

    @MainActor public func observeState(paths: Set<ActionIdentifier>) throws -> ActionStateObservation {
        _ = try stateValidator()
        let ports = try bindings.snapshot()
        var sources: [ObjectIdentifier: ActionStateChanges] = [:]
        for path in paths {
            try bindings.requireState(path)
            let source: ActionStateChanges?
            switch path {
            case TaskActionApp.Requests.States.list.path: source = ports.tasks?.taskChanges
            case Speech.States.speaking.path: source = ports.speaking?.speakingPolicyChanges
            default: throw ActionStateObservationError.unknownState(path)
            }
            guard let source else { throw ActionStateObservationError.stateNotObservable(path) }
            sources[ObjectIdentifier(source)] = source
        }
        return try bindings.observations.observe(sources: sources)
    }
}
