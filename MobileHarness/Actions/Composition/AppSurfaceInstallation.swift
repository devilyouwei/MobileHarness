#if os(iOS)
    import FunctionContracts
    import SwiftUI
    import UI

    /// Select the SwiftUI property wrapper in files that also see the Action State macro.
    typealias FeatureViewState<Value> = SwiftUI.State<Value>

    /// Implemented by an installed capability that contributes native pages or collaborative windows.
    @MainActor protocol AppSurfaceProviding: CompiledActionApp {
        func installSurfaces(in installation: AppSurfaceInstallation) throws
    }

    /// Registers an App's native surfaces synchronously before the scene can use them.
    @MainActor final class AppSurfaceInstallation {
        private let navigation: NavigationState
        private let windows: WindowState
        private let execution: WindowExecutionService
        private var pages: [AppDestination] = []
        private var kinds: [WindowContent] = []

        init(navigation: NavigationState, windows: WindowState, execution: WindowExecutionService) {
            self.navigation = navigation
            self.windows = windows
            self.execution = execution
        }

        /// Binding contributions precede the surfaces provided by installed modules.
        static func installAll(
            bindings: [ActionAppBinding], modules: [any CapabilityModule],
            navigation: NavigationState, windows: WindowState, execution: WindowExecutionService
        ) throws {
            var contributions = bindings.compactMap { binding in
                binding.surfaceInstaller.map { (binding.app.id, $0) }
            }
            for case let owner as any AppSurfaceProviding in modules {
                contributions.append((type(of: owner).id, owner.installSurfaces))
            }
            var installed: [AppSurfaceInstallation] = []
            var owners = Set<String>()
            do {
                for (id, contribute) in contributions {
                    guard owners.insert(id).inserted else {
                        throw ActionCapabilityError.invalidNode(id)
                    }
                    let scope = AppSurfaceInstallation(
                        navigation: navigation, windows: windows, execution: execution)
                    try scope.install(contribute)
                    installed.append(scope)
                }
            } catch {
                var failures: [any Error] = []
                for scope in installed.reversed() {
                    do { try scope.retire() } catch { failures.append(error) }
                }
                if !failures.isEmpty {
                    throw ActionsFailure(
                        operation: "installSurfaces", underlying: error, cleanupErrors: failures, code: .cleanupFailed)
                }
                throw error
            }
        }

        func page<Content: View>(
            _ route: AppDestination, menu: SettingsPageEntry.Label? = nil,
            @ViewBuilder content: @escaping @MainActor () -> Content
        ) throws {
            try navigation.registerPage(route, menu: menu, content: content)
            pages.append(route)
        }

        func window(
            _ kind: WindowContent, lifecycle: any WindowContentLifecycle,
            hostVisibility: (@MainActor (Bool) -> Void)? = nil,
            renderer: @escaping WindowState.Renderer
        ) throws {
            try window(kind, lifecycle: { _ in lifecycle }, hostVisibility: hostVisibility, renderer: renderer)
        }

        func window(
            _ kind: WindowContent,
            lifecycle: @escaping @MainActor (UUID) -> (any WindowContentLifecycle)? = { _ in nil },
            hostVisibility: (@MainActor (Bool) -> Void)? = nil,
            renderer: @escaping WindowState.Renderer
        ) throws {
            try execution.register(kind, lifecycle: lifecycle)
            do {
                try windows.register(kind, hostVisibility: hostVisibility, renderer: renderer)
            } catch let primary {
                do { try execution.unregister(kind) } catch {
                    throw ActionsFailure(
                        operation: "installSurfaces", underlying: primary, cleanupErrors: [error],
                        code: .cleanupFailed)
                }
                throw primary
            }
            kinds.append(kind)
        }

        /// Preflight the whole installation so a live page cannot leave its window half retired.
        func retire() throws {
            guard pages.allSatisfy({ !navigation.path.contains($0) }),
                kinds.allSatisfy({ kind in !windows.windows.contains(where: { $0.content == kind.rawValue }) })
            else { throw WindowError.busy }
            for kind in kinds.reversed() {
                try windows.unregister(kind)
                try execution.unregister(kind)
            }
            for route in pages.reversed() { try navigation.unregisterPage(route) }
            kinds.removeAll()
            pages.removeAll()
        }

        func install(_ body: (AppSurfaceInstallation) throws -> Void) throws {
            do { try body(self) } catch {
                let primary = error
                do { try retire() } catch {
                    throw ActionsFailure(
                        operation: "installSurfaces", underlying: primary, cleanupErrors: [error],
                        code: .cleanupFailed)
                }
                throw primary
            }
        }
    }
#endif
