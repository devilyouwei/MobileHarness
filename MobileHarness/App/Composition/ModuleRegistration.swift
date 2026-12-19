import Actions
import Agents
import AppLifecycle
import AppStorage
import Foundation
import Gateway

@MainActor enum ModuleRegistration {
    static func actionServices(
        _ services: ServiceFactories.Services, releaseCallers: @escaping @MainActor () async -> Void = {}
    ) -> [ManagedService] {
        [
            ManagedService(
                id: "diagnostics", start: { services.containerFailures.start() },
                stop: { await services.containerFailures.stop() }),
            ManagedService(
                id: "storage", dependencies: ["diagnostics"],
                start: { try await services.storage.start() },
                stop: { try await services.storage.stop() }),
            ManagedService(
                id: "model", dependencies: ["diagnostics"], continuesInBackground: true,
                start: { try await services.model.start() }, invalidate: services.model.invalidate,
                foreground: { if $0 { try await services.model.setForeground(true) } },
                stop: { try await services.model.stop() }),
            ManagedService(
                id: "platform", dependencies: ["diagnostics"], continuesInBackground: true,
                start: { try services.platform.start() },
                invalidate: services.platform.invalidate,
                foreground: { if $0 { try await services.platform.setForeground(true) } },
                stop: { try await services.platform.stop() }),
            ManagedService(
                id: "memoryPressure", dependencies: ["model", "platform"], continuesInBackground: true,
                start: { try services.memoryPressure.start() }, stop: { await services.memoryPressure.stop() }),
            ManagedService(
                id: "ui", dependencies: ["diagnostics"], continuesInBackground: true,
                start: { try services.uiContainer.start() },
                invalidate: services.uiContainer.invalidate,
                foreground: { try services.uiContainer.setSceneActive($0) },
                stop: { await services.uiContainer.stop() }),
            ManagedService(
                id: "executionBindings", dependencies: ["storage", "platform", "ui", "model"],
                start: {
                    let business = try services.actionAssembly.prepare(
                        storage: services.storage, ui: services.uiContainer, actions: services.actions)
                    let log = services.actionAssembly.connectActionLog(to: services.uiContainer.runtimeLog)
                    try services.actions.configureExecution(
                        resources: business.resources, onExecutionSnapshot: log)
                    services.ui.bindWriterArtifacts(business.writerArtifacts)
                },
                stop: {
                    var failure: (any Error)?
                    if !services.actions.isShutdownRequested {
                        do { try await services.actions.stop() } catch { failure = error }
                    }
                    await releaseCallers()
                    services.ui.bindWriterArtifacts(nil)
                    await services.actionAssembly.stopActionLog()
                    if let failure { throw failure }
                }),
            ManagedService(
                id: "actions", dependencies: ["executionBindings"], continuesInBackground: true,
                start: { try services.actions.start() },
                invalidate: services.actions.invalidate, foreground: services.actions.setSceneActive,
                stop: services.actions.stop),
        ]
    }

    static func lifecycle(_ services: ServiceFactories.Services) throws -> ApplicationLifecycle {
        let descriptions =
            actionServices(services, releaseCallers: services.agents.releaseExecutionBindings) + [
                ManagedService(
                    id: "gateway", dependencies: ["actions"], continuesInBackground: true,
                    start: {
                        try services.gateway.configure()
                        try await services.gateway.start()
                    },
                    invalidate: services.gateway.invalidate,
                    foreground: { if $0 { try await services.gateway.setForeground(true) } },
                    stop: services.gateway.stop),
                ManagedService(
                    id: "agents", dependencies: ["gateway"], continuesInBackground: true,
                    start: {
                        let binding = try services.actionAssembly.prepareAgents(services.agents)
                        try services.agents.configureExecution(
                            binding, ports: services.gateway.capabilities,
                            observations: services.gateway.observations, actions: services.actions)
                        try await services.agents.start()
                    },
                    invalidate: services.agents.invalidate,
                    foreground: services.agents.setSceneActive,
                    stop: services.agents.stop),
                ManagedService(
                    id: "homePreparation", dependencies: ["agents"], start: {},
                    invalidate: { services.homePreparation.setActive(false) },
                    foreground: { active in
                        services.homePreparation.setActive(
                            active && services.ui.preparesHomeModels && services.ui.navigation.path.isEmpty)
                    }, stop: { await services.homePreparation.stop() }),
            ]
        return try ApplicationLifecycle(
            services: descriptions.map { service in
                ManagedService(
                    id: service.id, dependencies: service.dependencies,
                    continuesInBackground: service.continuesInBackground,
                    start: {
                        do { try await service.start() } catch {
                            services.containerFailures.report(
                                module: service.id, component: "lifecycle", operation: "start", phase: .startup,
                                error: error, includeCancellation: !Task.isCancelled,
                                details: ApplicationContainer.failureDetails(error))
                            if ApplicationContainer.failureDetails(error)?.isCancellation == true {
                                throw CancellationError()
                            }
                            throw error
                        }
                    }, invalidate: service.invalidate,
                    foreground: { active in
                        do { try await service.foreground(active) } catch {
                            services.containerFailures.report(
                                module: service.id, component: "lifecycle", operation: active ? "resume" : "suspend",
                                phase: .foreground, error: error, includeCancellation: !Task.isCancelled,
                                details: ApplicationContainer.failureDetails(error))
                            if ApplicationContainer.failureDetails(error)?.isCancellation == true {
                                throw CancellationError()
                            }
                            throw error
                        }
                    },
                    stop: {
                        do { try await service.stop() } catch {
                            services.containerFailures.report(
                                module: service.id, component: "lifecycle", operation: "stop", phase: .shutdown,
                                error: error, includeCancellation: !Task.isCancelled,
                                details: ApplicationContainer.failureDetails(error))
                            if ApplicationContainer.failureDetails(error)?.isCancellation == true {
                                throw CancellationError()
                            }
                            throw error
                        }
                    })
            })
    }
}
