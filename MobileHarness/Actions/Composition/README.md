# Actions composition

[Development guide](../AGENTS.md) · [Actions interfaces](../README.md)

Composition connects the compiled Apps to one ActionsContainer. The host supplies services through [ActionsBusinessBindings.swift](ActionsBusinessBindings.swift). Shell registration supplies each caller’s optional [injected services](../Support/Injection/README.md) separately.

## Installation

1. [ActionsBusinessAssembly](ActionsBusinessAssembly.swift) constructs shared adapters and returns the host’s controls from makeBusiness. The container retains the preparation callback until configureBusiness consumes it. Control creation also supplies the matching shutdown operation.
2. [CapabilityModules](CapabilityModules.swift) matches each binding to its compiled App type, in index order. Self-contained Apps provide their own instances. Missing, duplicate and unused bindings fail installation.
3. [BehaviorAssembly](BehaviorAssembly.swift) builds one function registry. Each installed function has a scheduled Action route and a direct Tool route. Its App controls which Tool receipts return output. State readers, Event sources and optional App lifetimes come from the installed instances.
4. CapabilityModules.tree validates ownership and projects installed declarations, States and Events into the System directory. It includes context commands once, with the generated functions used for direct dispatch and the System adapter for ordered admission. Each directory binds a fresh shared State domain. The generated handlers for set and unset resolve GlobalState there on both routes. Reusing an assembly keeps installations independent. The container joins workers and cleanup and discards managed State on shutdown.
5. [AppSurfaceInstallation](AppSurfaceInstallation.swift) registers iOS pages and windows from bindings, then from self-contained contributors. A duplicate contributor or failed registration rolls back prior scopes in reverse order. Retirement checks for visible pages and live windows before removing registrations. Rollback failures retain the primary error.

AgentTask binds the task repository, the two registered role types and the Island presenter. History receives a read-only boundary reader. ActionAppLifetime startup runs before execution opens and shutdown runs after execution drains. The startup hook receives the installation registry so AgentTask can seed the Assistant private list before the first read. The container creates one OwnerRegistry when it installs the tree. Both execution paths use the same credential for private fields. Workspace binds the same ArtifactService, VimService and Web renderer used by the underlying nodes.

## Live connections

[ActionEndpoints](ActionEndpoints.swift) creates Speech, Camera and presentation endpoints per installation. Assembly takes no caller session. App supplies shared services and resolves optional cognitive work on demand. Protected endpoint operations validate the live invocation. Voice binding rolls back Speech if presentation binding fails. [RuntimePresentation](RuntimePresentation.swift) forwards ongoing updates through weak voice and camera connections. The expression connection handles eye transitions, restoration and persistent expressions. App-specific processing stays with the [Apps](../Tree/README.md).
