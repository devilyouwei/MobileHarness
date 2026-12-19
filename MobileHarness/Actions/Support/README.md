# Actions Support — Contracts and execution mechanisms

Support supplies the contracts, declaration adapters and runtime used by every Actions domain. The package manifest assigns these mechanisms to distinct compilation targets.

## Ownership and compilation

Package.swift selects sources explicitly. Domain-specific contracts compile from their owning [Tree directories](../Tree/README.md) into FunctionContracts. Function, Execution and Shell compile into ExecutionRuntime. Call supplies the CallRuntime binding metadata. The module root declares the authoring macros.

| Source | Target | Responsibility and dependencies |
| --- | --- | --- |
| [Contracts](Contracts/README.md) | FunctionContracts | Neutral catalog, invocation, preparation/execution, resource, host and direct call contracts (ExecutionEnvelope, ScheduledAction, ExecutionResult, ActionExecutionEngine); Foundation/Synchronization only. |
| [Injection](Injection/README.md) | Actions | Host provider protocols, typed dependency paths, scoped State readers and call adapters. |
| [Function](Function/) | ExecutionRuntime | FunctionRegistry and FunctionExecutor validate and execute functions. ActionDeadline, CooperativeExecution and ActionComposition handle deadlines, composition and report preservation. |
| [Execution](Execution/README.md) | ExecutionRuntime | The coordinator provides common admission, [resource arbitration](Execution/ResourceCoordinator.swift) and cleanup, plus direct dispatch for Node calls. |
| [Shell](Shell/README.md) | ExecutionRuntime | ExecutionBatches tracks scheduled Actions. [Scheduling](Shell/Scheduling/) owns Channel ordering and [Results](Shell/Results/) owns the ledger and delivery. |
| [Call](Call/) | CallRuntime | [ActionBinding](Call/ActionBinding.swift) projects an installed function into its supported call protocols and receipt policy. |
| [ActionShellPrompt](ActionShellPrompt.swift) | Actions | Renders the [Shell guide](Shell/README.md) from the generated App index using the requested language or English and the scheduler’s limits. Missing text and unresolved placeholders throw ActionPromptError. |
| [ActionLocalization](ActionLocalization.swift) | Actions | Resolves Action, parameter and typed State text from Node catalogs through the Actions target’s `Bundle.module`. |
| [ActionMacros](../ActionMacros.swift) | Actions | @Node, @Action, @State and @Event authoring API. The [macro implementation](../../../Macros/BehaviorDefinitions/README.md) emits node definitions, bound methods, state readers and metadata factories for bound instance methods. |

Scheduled Actions and direct calls use the same ActionsContainer preparation and execution port. Callers invoke the container in process. Business-specific services remain in their owning domains.

[FunctionContractLimits](Contracts/Config.swift) supplies shared catalog and execution bounds to the registry and call projections. [ExecutionLimits](Execution/Config.swift) supplies direct call, scheduling, resource and result defaults within ExecutionRuntime.

A direct call can explicitly supply business services for one invocation. The [injection resolver](Injection/README.md) reads either this binding or the owning scheduled lease. Direct calls have no implicit Channel access.

## Validation and preparation

ActionFunction carries one declaration, handler, resources, budget and optional pure input validator. The macro does not extract input validators. Each lifecycle method validates the arguments it consumes before effects. Explicit hand-authored pure validators remain available for existing low-level adapters. Dynamic resource/budget failures propagate before scheduling.

FunctionExecutor checks invocation/definition consistency, input, deadline and output. Values, bounded reports and nonempty bounded activity IDs retain their distinct contracts. Real report/cleanup failures survive concurrent cancellation rather than becoming fabricated cancellation-only results. Reports preserve successful leaves, failed/not-started leaves and independent execution failure.

## Runtime, cancellation and composition

Execution budgets are cooperative: timeout requests cancellation and joins actual work, rather than claiming a noncooperative dependency has stopped. Serial/parallel composition records each leaf and preserves partial effects and cleanup evidence. A composed leaf executes as one call with its own effect owner and its lexical ancestors. An enclosing XML start or end belongs to the enclosing handler. Each sequence selects continueOnFailure (default, including child deadlines) or stopOnFailure; the latter reports unexecuted dependent leaves as notStarted/dependencyFailed. Nested sequences choose independently. Root cancellation/deadline still cancels and joins work. The typed run(returning:budget:results:operation:) appends a result-producing leaf after successful preparation, retaining the report on the invocation and returning the actual value. FunctionExecutor preserves a finite value alongside successful child evidence; any failed/cancelled child report remains authoritative. FunctionReporting storage and composition depth/leaf bounds are defined by the contracts and algorithms, without role/Task policy.

NativeCleanupFailure, neutral outcomes and resource permits live in FunctionContracts. The actual lifecycle owner performs cleanup and preserves errors; these values do not perform retry or device stop. See [ActionsContainer](../README.md) for root bounds/lifetime and [Contracts](Contracts/README.md) for value constraints.

Function value completions are not rejected by a generic byte ceiling. Activity identities, completion kinds and report validity remain checked; consumers select bounded model context separately from actual execution results.

## How the public entry points use Support

- [System root](../CapabilityTree.swift) uses the [capability directory](Contracts/CapabilityTree/README.md) for path lookup and caches one Node per installed path. [NodeClient](Contracts/NodeClient.swift) connects typed requests, State keys and Event keys to installed handlers. Native `node.call` uses direct dispatch. Trusted adapters retain member-level authority and receipt policy.
- [PromptTree](../PromptTree.swift) is a handle to the owner’s [selection and use history](Contracts/CapabilityTree/PromptSelection/README.md). The caller decides which uses to credit. The directory shares its immutable indexes across live clients and projects each selection into a view. A [snapshot](Contracts/CapabilityTree/ActionCapabilitySnapshot.swift) freezes the State samples, Markdown, media and call manifest for a publication.
- [ActionShell](Contracts/ActionShell.swift) registers RootChannel handles. A [Round](Contracts/Round.swift) routes context commands to the [System handler](../Tree/SystemActionApp.swift) with the verified lease and business work to the [execution Shell](Shell/README.md). The scheduler feeds the bounded [round collector](Contracts/RoundResult.swift) from the same execution lifecycle that drives reliable feedback.

[ActionBinding](Call/ActionBinding.swift) validates that bindings for a shared path have disjoint call protocols and projects immutable descriptors. [FunctionRegistry](Function/FunctionRegistry.swift) checks uniqueness and validity of the underlying definitions. Consumers receive catalog metadata and select the model context separately from execution results.
