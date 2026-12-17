# Actions composition

[Development guide](../AGENTS.md) · [Actions interfaces](../README.md)

Composition connects the compiled Apps to one ActionsContainer. The host supplies services through [ActionsBusinessBindings.swift](ActionsBusinessBindings.swift). Shell registration supplies each caller’s optional [injected services](../Support/Injection/README.md) separately.

## Installation

1. [ActionsBusinessAssembly](ActionsBusinessAssembly.swift) constructs shared adapters and returns the host’s controls from makeBusiness. The container retains the preparation callback until configureBusiness consumes it. Control creation also supplies the matching shutdown operation.
2. [CapabilityModules](CapabilityModules.swift) matches each binding to its compiled App type, in index order. Self-contained Apps provide their own instances. Missing, duplicate and unused bindings fail installation.
3. [BehaviorAssembly](BehaviorAssembly.swift) builds one function registry. Each installed function has a scheduled Action route and a direct Tool route. Its App controls which Tool receipts return output. State readers, Event sources and optional App lifetimes come from the installed instances.
4. CapabilityModules.tree validates ownership and projects installed declarations, States and Events into the System directory. Each [container](../ActionsContainer.swift) supplies a fresh System instance. BehaviorAssembly binds the set and unset handlers for both routes to that instance. CapabilityModules binds its observable GlobalState reader. Reusing an assembly leaves each installation independent. The container joins workers and cleanup and releases the shared values on shutdown.
5. [AppSurfaceInstallation](AppSurfaceInstallation.swift) registers iOS pages and windows from bindings, then from self-contained contributors. A duplicate contributor or failed registration rolls back prior scopes in reverse order. Retirement checks for visible pages and live windows before removing registrations. Rollback failures retain the primary error.

Task binds the shared declarations. Agent-specific services arrive through the invocation. Workspace binds the same ArtifactService, VimService and Web renderer used by the underlying nodes.

## Live connections

[ActionEndpoints](ActionEndpoints.swift) creates Speech, Camera and presentation endpoints for the root session. Voice binding rolls back Speech if presentation binding fails. [RuntimePresentation](RuntimePresentation.swift) forwards ongoing updates through weak voice and camera connections. The expression connection handles eye transitions, restoration and persistent expressions. App-specific processing stays with the [Apps](../Tree/README.md).
