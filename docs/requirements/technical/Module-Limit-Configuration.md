# Module-owned limit configuration

## Intended behavior

Make capacity, byte, identity and deadline limits easy to find and change at their owning boundary. The first migration preserves existing values, public construction, admission order, rejection errors, cancellation, cleanup and result retention. Instance overrides keep their existing validation and lifetimes.

## First migration

| Owner | Files and responsibilities |
| --- | --- |
| Gateway | Add `MobileHarness/Gateway/Config.swift`. SignalTransport and SignalRequest use the configuration for registration, envelope validation, addressed capacity and deadlines. Ordinary delivery derives its allowance from total capacity less the control and cleanup reserve. SignalEvents uses separate event schema, binding and retention limits and supplies the existing SignalEventConfiguration initializer with its standard defaults. GatewayContainer retains the structurally single observation scope. |
| FunctionContracts | Add `MobileHarness/Actions/Support/Contracts/Config.swift` for name, argument, snapshot, execution budget and canonical catalog bounds. ActionIdentifier, ActionDeclaration, ActionFunction, ActionArguments, FunctionRequest and ActionExecutionBudget consume those limits. Preserve the public snapshot and budget constants. ActionsContainer, the function registry and Action/Tool binding projections use the same canonical function count. |
| ExecutionRuntime | Add `MobileHarness/Actions/Support/Shell/Config.swift`. ChannelScheduler, ActionExecutionCoordinator, DirectExecutionDispatcher, ResourceCoordinator, ActionResultLedger and the diagnostic and execution ledgers use separate limits for scheduling, resource ownership, results and observation. Compose separate limits for admission work, preparation, pending main/group phases and direct work. Keep resource cleanup and successful retention policies in their existing owners. |
| Build and documentation | Retain the current package target paths and dependencies. Add source navigation to the existing Xcode groups. Index the files in the Actions and Gateway READMEs and explain their defaults in the owning Support, Shell, Contracts and Gateway Input READMEs. |

Agents generation counts within a generation, while Shell admits logical scheduled Actions within a scope. Keep these budgets independent. The Actions/Tool typed request descriptor already references the invocation snapshot's advertised maximum. Gateway independently caps generic descriptor size. Its in-process request measurement counts UTF-8 fields, while the snapshot validator counts encoded JSON and the function path. Preserve both checks and their failure points.

## Acceptance

[Validation evidence](../../validation/Module-Limit-Configuration.md) records the engineering checks and builds.

Run focused boundary tests for exact and over-limit name/payload sizes, plus existing scheduler capacity, release, result retention and Gateway cleanup reserve coverage. Run `scripts/check.sh` and `scripts/build-ios.sh` when the toolchain is present. Record automated checks, builds, research regressions and model runs independently.

## Follow-up

1. Inventory the remaining Actions root lifecycle bounds, such as prepared invocations, active executions, workers and cleanup callbacks. Compare each with the Shell bound at its actual admission point.
2. Audit the camera argument ranges across declarations, validators and capture sessions. Then inventory the remaining Action capability and Agent role limits. Keep model-generation and execution-scope counting separate.
3. Add limit indexes to the PlatformKit, Storage, ModelKit, UI and App module guides. Consolidate rules with multiple authoritative definitions and link to single-owner constants. Handle changes to numerical bounds as separate behavior changes.
