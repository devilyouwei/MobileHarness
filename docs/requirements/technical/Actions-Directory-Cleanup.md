# Actions directory cleanup

## Objective

The original cleanup grouped domain-specific implementations with their owners and separated Actions-wide composition and shared mechanisms. The [Action App ownership design](../../completed/Action-App-Cohesion.md#tree-directory-convention) defines the current Tree convention and migration criteria.

## Placement

Keep the annotated App entry, module-wide interfaces and the App README at the App root. Group related services, workflows, native presentation and resources by responsibility as an App grows. Keep cross-App wiring in Composition and neutral execution contracts in Support. Merge small declarations when a single neighbor owns them.

## Support layout and target boundaries

Keep the current [typed Node and Shell interfaces](Typed-Node-Client.md) intact. Preserve public interfaces, generated paths, language bundles and compilation owners. The [injection contract](Typed-Node-Client.md#external-dependency-injection) defines how callers supply optional services.

| Location under MobileHarness/Actions/Support | Placement and rationale |
| --- | --- |
| Localization | Lift ActionLocalization.swift into Support. Its bundle belongs to Actions. Exclude that file explicitly from the three lower targets in Package.swift. |
| Shell/Resources | Group ResourceCoordinator.swift with the execution coordinator, direct dispatcher, admission and shared limits in [Execution](Typed-Node-Client.md#direct-calls-and-scheduled-actions). Keep the complete arbiter in ExecutionRuntime. Preserve the resource policy checks in scripts/checks/check-modelkit-boundaries.py. |
| Contracts | Put ActionResource with ResourceDefinition, ActionReportStore with ActionReport, and ActionExecutionError and NativeCleanupFailure with ActionExecutionFailure. Group ContainerContextValue with ActionStateSnapshot and ExecutionRuntimeFacts with ActionExecutionState. Preserve all public names in FunctionContracts. |
| Call and Function | Keep ActionBinding isolated in CallRuntime. Function owns the executor, registry, composition and deadline handling in ExecutionRuntime. |
| Contracts/CapabilityTree, Shell/Scheduling and Shell/Results | Retain separate capability projection, scheduling and result delivery responsibilities. Keep public Shell handles in FunctionContracts and executable services in ExecutionRuntime. |

Move Xcode references with their existing identifiers and remove retired file entries and empty groups. Reconcile the Actions, Support, Contracts, Shell, project and check-script guides, and preserve historical measurements in the source audit. Check that each source has one compilation owner, that the moved services are unchanged, and that all six merged declarations remain available. No Agent, Gateway or capability implementation changes belong to this cleanup.

## Actions root and Channel cleanup

Keep the six root sources. ActionsContainer owns installation and joined lifecycle, ActionsFailure and Config own the module errors and limits, ActionMacros declares authoring APIs, CapabilityTree owns shared Node identity, and PromptTree owns sparse caller selections. Keep the three top-level source directories. Do not move business code into shared execution targets or change Agents, Gateway, generated Node paths, the public registration signature or the Action and Tool routes.

- **Container and composition.** Replace the untyped business owner and runtime cast with a typed iOS preparation closure. Keep setup and rollback in ActionsBusinessAssembly. Discard the write-only post-installation surface map once native owners have registered their pages and windows. Keep failed-install rollback in reverse order. Restrict mutation of the cleanup list to the container. Release setup callbacks after use and the installed definitions, workers, native callbacks and service references after joined shutdown on both success and failure. Repeated stop must preserve the original result. Factor the shared cancellation fence for suspension and shutdown without changing paired close behavior.
- **Channel contracts.** Rename Support/Contracts/ChannelPrompt.swift to ChannelBindings.swift with the same Xcode identity. Keep the prompt transaction, slot identifiers, reference snapshot and revocable lease together. Unify the two registration paths in ActionShell.install with an optional manager-issued root ID. Check ownership and capacity before acquiring a root. Reusing the same lease must preserve its speaking event source. Cancelling current rounds must leave the live Channel’s State observers attached. Retirement revokes the binding and detaches observers. Explicit close and shutdown join this cleanup. Check the installed route for direct context commands. Keep validation before side effects.
- **Injection.** Keep the module providers, public registration and conversion in Dependencies.swift. Move private sampling, reads and subscriptions to ChannelState.swift in the existing Support/Injection directory. Validate live access consistently at attachment and after suspension. Create the speaking event source once per lease. The runtime binding must never retain the provider. Keep adapters and macro paths in DependencyResolver.swift.
- **Verification.** Use public registration in the Actions contract and execution fixtures. Check cleanup with weak references on successful and failed stop, repeated stop, mixed direct and scheduled calls, private State and Event isolation, and registration reuse. Update the [Actions architecture](../../../MobileHarness/Actions/README.md), [authoring guide](../../../MobileHarness/Actions/AGENTS.md), Support, Contracts, Shell, Injection and test READMEs, [typed Node requirement](Typed-Node-Client.md), Xcode navigation and [source audit](../../validation/Typed-Node-File-Audit.md). Check SwiftPM ownership, links and stale references. Preserve independent pending decisions in the Actions backlog.

## Composition cleanup

Review all ten original Composition sources against the [Actions interface](../../../MobileHarness/Actions/README.md). Preserve public names, App-owned handlers, installed Node identity, routing order and target dependencies.

- Keep ActionsBusinessBindings as the host contract. Let ActionsBusinessAssembly consume ActionsDependencies directly. Fold ActionsUIFacades construction into that owner and create controls and their shutdown operation together. Prevent escaped voice factories and camera callbacks from dereferencing an expired container.
- Keep ActionEndpoints responsible for joint Speech and presentation binding. Keep RuntimePresentation separate for ongoing presentation delivery. Give AppSurfaceInstallation both individual registration and ordered multi-App installation. Reject duplicate contributors and roll back in reverse order, retaining primary and cleanup errors.
- Keep compiled App matching and installed metadata in CapabilityModules. Project each App from a single set of Node definitions. Merge BehaviorProtocolBindings into BehaviorAssembly, retaining the public binder, distinct scheduled and direct projections and App-owned receipt policy.
- Move the Shell guide renderer from ActionPrompts to Support/ActionShellPrompt.swift in Actions. Keep exact language selection, English fallback, execution limits and explicit template failures. Update Package.swift, Xcode groups and boundary checks.

Document the flow in Composition, Actions and Support READMEs and record each file decision in the [audit](../../validation/Typed-Node-File-Audit.md). Check route isolation and language fallback with Actions tests. Exercise duplicate surface rejection, rollback and retry in Tests/App/Composition/ProductionCompositionAcceptance.swift and document the fixture in its README. Use the generated call’s public FunctionRequest and scope for manifest verification in that fixture. Avoid reconstructing a request with a package-only initializer. Run the simulator acceptance separately after engineering checks. Verify source ownership, links, engineering checks and simulator builds. Leave Agents, Gateway and App implementations untouched.

## Support source and lifetime review

Review the 70 Swift sources, six guides and two localized Shell prompts under Support. Preserve the four compilation owners, public contracts, typed injection paths and the separate scheduled and direct routes. No new directories or external dependencies are needed.

- Group ActionUIFacades with ActionAssemblyRequest in Contracts/ActionAssemblyPorts.swift, scheduling errors with ScheduledAction, and ActionsAdmission with its Execution coordinator. Keep CallRuntime isolated. Separate Round, its gate and native execution handles into Contracts/Round.swift. Keep ActionShell and RootChannel together. Name the existing limits in Contracts/Config.swift. Update Xcode navigation in place.
- Release installation references from the Shell at shutdown and from ChannelBindings when its lease is revoked, even if a caller retains the Channel or a settled round. Retain replayable outcomes. In RoundResult use indexed reservations for duplicate rejection, rollback, event bounds and ordered settlement. Preserve the admitted request and its round correlation when attaching preparation tickets.
- Use the installed directory State index for observation. Adjust the package-internal registry inputs in ActionsContainer, Speech Detection’s private client and fixtures. Validate and deduplicate before attaching, without sampling. Reuse footprint expansion across overlapping paths, validate unload by index and avoid rebuilding an unchanged dynamic selection. Resolve typed event keys directly. Keep selection, eviction, delivery and error semantics.
- Apply direct owner validation at the dispatcher so callers of the exposed dispatcher cannot bypass it. Keep the ownerless Node path and the shared resource gate. Avoid duplicate deadline drains and preserve cleanup results. Keep scheduling, policy and results with their existing owners.
- Verify overlapping projections, observable State, round replay and release, request correlation and direct rejection with focused tests. Run the engineering and iOS builds. Update the Actions, Support, Contracts, CapabilityTree, Execution, Shell, Speech Detection, test and project guides as applicable. Record the file review and validation in the [audit](../../validation/Typed-Node-File-Audit.md).

## Earlier scope

The original proposal grouped Camera capture, video, perception, album, preview and runtime work, workspace storage and editing, conversation history and presentation, and Web page execution. It also covered speech detection types, runtime presentation, and English and Simplified Chinese documentation for 40 internal Actions. The current owners and public paths are listed in the [Tree inventory](../../../MobileHarness/Actions/Tree/README.md).

## Verification

Check project membership, SwiftPM resources and exclusions, boundary rules and the affected READMEs when moving files. Verify generated addresses and localization, run the engineering and simulator builds, and track device-only acceptance separately. The [current delivery record](../../validation/Action-App-Cohesion.md) records these results.
