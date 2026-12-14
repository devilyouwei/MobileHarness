# Actions directory cleanup

## Objective

The original cleanup grouped domain-specific implementations with their owners and separated Actions-wide composition and shared mechanisms. The [Action App ownership design](../../completed/Action-App-Cohesion.md#tree-directory-convention) defines the current Tree convention and migration criteria.

## Placement

Keep the annotated App entry, module-wide interfaces and the App README at the App root. Group related services, workflows, native presentation and resources by responsibility as an App grows. Keep cross-App wiring in Composition and neutral execution contracts in Support. Merge small declarations when a single neighbor owns them.

## Support layout and target boundaries

Keep the current [typed Node and Shell interfaces](Typed-Node-Client.md) intact. Directory changes must preserve every Swift declaration, visibility, generated path, language bundle and compilation owner. The planned injection API remains a separate requirement.

| Location under MobileHarness/Actions/Support | Placement and rationale |
| --- | --- |
| Localization | Lift ActionLocalization.swift into Support. Its bundle belongs to Actions. Exclude that file explicitly from the three lower targets in Package.swift. |
| Shell/Resources | Group ResourceCoordinator.swift with the execution coordinator, direct dispatcher, admission and shared limits in [Execution](Typed-Node-Client.md#direct-calls-and-scheduled-actions). Keep the complete arbiter in ExecutionRuntime. Preserve the resource policy checks in scripts/checks/check-modelkit-boundaries.py. |
| Contracts | Put ActionResource with ResourceDefinition, ActionReportStore with ActionReport, and ActionExecutionError and NativeCleanupFailure with ActionExecutionFailure. Group ContainerContextValue with ActionStateSnapshot and ExecutionRuntimeFacts with ActionExecutionState. Preserve all public names in FunctionContracts. |
| Call and Function | Keep ActionBinding isolated in CallRuntime. Function owns the executor, registry, composition and deadline handling in ExecutionRuntime. |
| Contracts/CapabilityTree, Shell/Scheduling and Shell/Results | Retain separate capability projection, scheduling and result delivery responsibilities. Keep public Shell handles in FunctionContracts and executable services in ExecutionRuntime. |

Move Xcode references with their existing identifiers and remove retired file entries and empty groups. Reconcile the Actions, Support, Contracts, Shell, project and check-script guides, and preserve historical measurements in the source audit. Check that each source has one compilation owner, that the moved services are unchanged, and that all six merged declarations remain available. No Agent, Gateway or capability implementation changes belong to this cleanup.

## Earlier scope

The original proposal grouped Camera capture, video, perception, album, preview and runtime work, workspace storage and editing, conversation history and presentation, and Web page execution. It also covered speech detection types, runtime presentation, and English and Simplified Chinese documentation for 40 internal Actions. The current owners and public paths are listed in the [Tree inventory](../../../MobileHarness/Actions/Tree/README.md).

## Verification

Check project membership, SwiftPM resources and exclusions, boundary rules and the affected READMEs when moving files. Verify generated addresses and localization, run the engineering and simulator builds, and track device-only acceptance separately. The [current delivery record](../../validation/Action-App-Cohesion.md) records these results.
