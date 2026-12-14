# Module-owned limit configuration

## Intended behavior

Consolidate existing static limit values at the framework or root-module boundary that owns them. A static value can be an inline literal or a named constant. Use one definition for sites that enforce the same rule. Preserve values, public construction, admission order, rejection errors, cancellation, cleanup and result retention. Instance overrides keep their existing validation and lifetimes.

A limit belongs in this migration only if the code already enforces it as a static framework or root-module rule. Keep existing validation points and use their current values. Reuse established definitions and instance configuration where available. Business argument limits stay with their business capability. Native safety limits stay with the native capability that enforces them.

## First migration

| Owner | Files and responsibilities |
| --- | --- |
| Gateway | Add `MobileHarness/Gateway/Config.swift`. SignalTransport and SignalRequest use the configuration for registration, envelope validation, addressed capacity and deadlines. Ordinary delivery derives its allowance from total capacity less the control and cleanup reserve. SignalEvents uses separate event schema, binding and retention limits and supplies the existing SignalEventConfiguration initializer with its standard defaults. GatewayContainer retains the structurally single observation scope. |
| FunctionContracts | Add `MobileHarness/Actions/Support/Contracts/Config.swift` for name, argument, snapshot, execution budget and canonical catalog bounds. ActionIdentifier, ActionDeclaration, ActionFunction, ActionArguments, FunctionRequest and ActionExecutionBudget consume those limits. Preserve the public snapshot and budget constants. ActionsContainer, the function registry and Action/Tool binding projections use the same canonical function count. |
| ExecutionRuntime | Add `MobileHarness/Actions/Support/Execution/Config.swift`. ChannelScheduler, ActionExecutionCoordinator, DirectExecutionDispatcher, ResourceCoordinator, ActionResultLedger and the diagnostic and execution ledgers use separate limits for scheduling, resource ownership, results and observation. Compose separate limits for admission work, pending main/group phases and direct work. Keep resource cleanup and successful retention policies in their existing owners. |
| Build and documentation | Retain the current package target paths and dependencies. Add source navigation to the existing Xcode groups. Index the files in the Actions and Gateway READMEs and explain their defaults in the owning Support, Shell, Contracts and Gateway Input READMEs. |

Agents generation counts within a generation, while Shell admits logical scheduled Actions within a scope. Keep these budgets independent. The Actions/Tool typed request descriptor already references the invocation snapshot's advertised maximum. Gateway independently caps generic descriptor size. Its in-process request measurement counts UTF-8 fields, while the snapshot validator counts encoded JSON and the function path. Preserve both checks and their failure points.

## Actions root lifecycle limits

Add `MobileHarness/Actions/Config.swift` to the Actions target and its existing Xcode source group. It owns four per-container caps: 1,024 outstanding preparation credentials, 256 in-flight execution tasks, eight configured long-lived workers and 32 registered shutdown callbacks. `ActionsContainer.swift` continues to enforce them at preparation, execution, configuration and callback registration. Configuration and later registration use the same callback cap.

Shell admission counts work at different points in the flow. Its in-flight admission limit covers admission calls throughout preparation. The root retains each successful preparation until execution consumes it or discard removes it, including credentials reserved for paired closing phases. Shell queue and direct-dispatch limits remain with ExecutionRuntime. The root execution cap applies when either protocol reaches the shared execution port. A rejected execute at capacity still consumes its one-use credential.

Preserve current limits, error precedence, callback order, worker cancellation and joined shutdown. Update the Actions README's lifecycle and configuration sections. Verify existing preparation-capacity, channel admission, and stop/cleanup tests, then run the repository check and iOS simulator build scripts.

## Camera capability boundaries

Within the Camera business capability, maintain the argument ranges beside `CameraCaptureSettings` in `Actions/Tree/Camera/CameraCapabilities.swift`: a 0–30 second photo countdown, a 1–600 second recording duration and 1–6× zoom. The complete settings validator, Capture and Video declarations and argument decoders, coordinator override, countdown and recording session all use those ranges. Complete settings keep a separate 600-second business default. Generate model-facing parameter constraints from the same ranges, including the recording constraint that survives localized descriptions.

Preserve runtime error types, omission and immediate-capture behavior, timeouts, media policy and lifecycle. PlatformKit owns its native recording guard and device-specific zoom limits. UI owns its choices and defaults. Photography Skill guidance and foundation defaults require a separate review if numeric policy changes. Update the Actions Camera and FunctionContracts READMEs. Extend existing Camera tests to cover accepted endpoints, rejection before effects and model-facing range metadata. Run focused Camera coverage, repository checks and the iOS simulator build script.

## Shared framework defaults and capacities

Unify the existing static values below while preserving validation sites, default arguments and overflow handling. Keep each definition with its owner and update the corresponding technical README. No module dependencies change.

| Owner | Existing rule and affected files |
| --- | --- |
| ExecutionRuntime | ActionsContainer and the Shell construction paths use the existing 60-second result delivery timeout in Execution/Config.swift. Keep caller overrides. |
| PlatformKit Core | NativeInputBroadcast.swift uses one 64-value ordered capacity for state and media listener metadata and the actual buffer. NativeSystemState.swift uses one 8 KiB per-source limit for native JSON encoding and resident collection. |
| UI Shared | UIRequests.swift uses the existing ordinary capacity of 64 and control capacity of one for the buffer, listener metadata and outstanding receipt admission. |
| AgentCore Runtime | AgentContext.swift uses independent capacities for records and consumed batches (8,192 each) and work entries (256). Mutation, retention and restored snapshot validation use the appropriate capacity. |
| StorageFiles | DocumentStore.swift provides the 64 KiB default for FilesContainer, FileDocumentStore and MemoryDocumentStore. Per-instance overrides continue to use the existing backend validation. |

Run the existing focused result delivery, native broadcast and state, UI admission, AgentContext, and document storage tests. Run the repository check and iOS simulator build scripts.

## Independent limits with matching values

Restore separate ownership for three existing rules. Retain all numeric values, validation sites and failure behavior.

| Owner | Definition and enforcement |
| --- | --- |
| Gateway | Define the 8 MiB single-envelope limit in `Gateway/Config.swift` under Envelope and use it from shared envelope validation in `Input/SignalTransport.swift`. Addressed admission continues to use the existing 8 MiB aggregate delivery budget and derives the ordinary allowance from the cleanup and control reserve. |
| Camera | Restore the standalone 600-second default in the `CameraCaptureSettings` initializer in `Actions/Tree/Camera/CameraCapabilities.swift`. The argument range and native recording capability retain their existing limits. |
| ExecutionRuntime | Define the existing eight-resource standalone lease request limit under Resources in `Actions/Support/Execution/Config.swift` and use it for `ResourceCoordinator.acquire`. Invocation declaration, composition and resource admission continue to use the existing FunctionContracts invocation limit. |

Update the Gateway transport, Camera contracts and Shell resource documentation. Verify the envelope byte boundary, reserved addressed capacity, Camera default and accepted ranges, and lease acquisition at and above capacity. Run the repository check and iOS simulator build scripts.

## Configuration documentation

Index the current definitions in the source README and link each entry to its owning README. Keep direct source links in the owning READMEs and English purpose comments with each related group of static values. Include Camera as a domain-owned entry. Preserve executable source and policy values.

## Scheduler admission capacity

Remove the separate 128-preparation guard and constant from ChannelScheduler and Execution/Config.swift. Every preparation runs within an enqueue admission task that already counts against the 128-task outer limit until it returns. Keep the preparation count for the runtime snapshot and preserve per-Channel reservation, cancellation and joined cleanup. Update the Actions and Shell READMEs and verify the existing admission, preparation and cancellation tests.

## Acceptance

[Validation evidence](../../validation/Module-Limit-Configuration.md) records the engineering checks and builds.

Run focused boundary tests for exact and over-limit name/payload sizes, plus existing scheduler capacity, release, result retention and Gateway cleanup reserve coverage. Run `scripts/check.sh` and `scripts/build-ios.sh` when the toolchain is present. Record automated checks, builds, research regressions and model runs independently.

## Follow-up

Review remaining framework and root-module static limit values across Agents, ModelKit, PlatformKit, Storage, UI and App. Record actual enforcement sites. Consolidate repeated values only where the sites enforce the same rule, and link to existing authoritative definitions where applicable. Keep model-generation and execution-scope counting separate.

History, Provider and Camera arguments, role-specific business rules, UI Camera choices and Photography Skill guidance follow their own capability contracts and are outside the framework configuration follow-up.
