# Actions Support — Contracts and execution mechanisms

Support supplies the contracts, declaration adapters and runtime used by every Actions domain. The package manifest assigns these mechanisms to distinct compilation targets.

## Ownership and compilation

Package.swift selects sources explicitly. Domain-specific contracts compile from their owning [Tree directories](../Tree/README.md) into FunctionContracts. Function and Shell compile into ExecutionRuntime. Call supplies the CallRuntime adapters. The module root declares the authoring macros.

| Directory | Target | Responsibility and dependencies |
| --- | --- | --- |
| [Contracts](Contracts/README.md) | FunctionContracts | Neutral catalog, invocation, preparation/execution, resource, host and direct call contracts (ExecutionEnvelope, ScheduledAction, ExecutionResult, ActionExecutionEngine); Foundation/Synchronization only. |
| Function: FunctionRegistry, FunctionExecutor, ActionDeadline, CooperativeExecution, ActionComposition | ExecutionRuntime | Canonical function table, validation, cooperative deadlines, composition and report preservation; FunctionContracts only. |
| [Shell](Shell/README.md): ActionExecutionCoordinator, DirectExecutionDispatcher; Scheduling, Resources and Results subdirectories | ExecutionRuntime | The execution Shell behind ActionExecutionEngine: Channel scheduling, direct Tool calls, resource arbitration, execution ledgers and result feedback; FunctionContracts only. |
| Call: ActionBindingModule, ActionBinding, ActionRegistry, ToolModule, ToolRegistry, ActionExecutor, ToolExecutor | CallRuntime | Action/Tool projections over common functions and protocol metadata; FunctionContracts/ExecutionRuntime only. |
| [Localization](Localization/): ActionLocalization | Actions | Resolves Action, parameter and typed State field prose from app-owned string catalogs packaged through `Bundle.module`; depends on FunctionContracts. |
| [ActionMacros](../ActionMacros.swift) | Actions | @Node, @Action and @State authoring API. The [macro implementation](../../../Macros/BehaviorDefinitions/README.md) emits node definitions, bound methods, state readers and metadata factories for bound instance methods. |

Actual App execution uses ActionsContainer's port and the [execution Shell](Shell/README.md) built over it. Callers invoke the container in process. Business-specific services remain in their owning domains.

[FunctionContractLimits](Contracts/Config.swift) supplies shared catalog and execution bounds to the registry and call projections. [ExecutionLimits](Shell/Config.swift) supplies the Shell's scheduling, resource and result defaults within ExecutionRuntime.

## Validation and preparation

ActionFunction carries one declaration, handler, resources, budget and optional pure input validator. The macro does not extract input validators. Each lifecycle method validates the arguments it consumes before effects. Explicit hand-authored pure validators remain available for existing low-level adapters. Dynamic resource/budget failures propagate before scheduling.

FunctionExecutor checks invocation/definition consistency, input, deadline and output. Values, bounded reports and nonempty bounded activity IDs retain their distinct contracts. Real report/cleanup failures survive concurrent cancellation rather than becoming fabricated cancellation-only results. Reports preserve successful leaves, failed/not-started leaves and independent execution failure.

## Runtime, cancellation and composition

Execution budgets are cooperative: timeout requests cancellation and joins actual work, rather than claiming a noncooperative dependency has stopped. Serial/parallel composition records each leaf and preserves partial effects and cleanup evidence. A composed leaf executes as one call with its own effect owner and its lexical ancestors. An enclosing XML start or end belongs to the enclosing handler. Each sequence selects continueOnFailure (default, including child deadlines) or stopOnFailure; the latter reports unexecuted dependent leaves as notStarted/dependencyFailed. Nested sequences choose independently. Root cancellation/deadline still cancels and joins work. The typed run(returning:budget:results:operation:) appends a result-producing leaf after successful preparation, retaining the report on the invocation and returning the actual value. FunctionExecutor preserves a finite value alongside successful child evidence; any failed/cancelled child report remains authoritative. FunctionReporting storage and composition depth/leaf bounds are defined by the contracts and algorithms, without role/Task policy.

Call adapters project Action/Tool syntax into the same canonical function implementation. The application projects each canonical function into both call adapters. The submitted request type selects Channel scheduling or direct dispatch. Tool feedback policy governs delivery of successful completions independently of admission and routing. Prompt visibility follows the selection each caller passes to the capability directory. FunctionRegistry rejects duplicate/invalid definitions. Registry mutation is retained only inside assembly/support author APIs; public module catalogs expose descriptors only.

NativeCleanupFailure, neutral outcomes and resource permits live in FunctionContracts. The actual lifecycle owner performs cleanup and preserves errors; these values do not perform retry or device stop. See [ActionsContainer](../README.md) for root bounds/lifetime and [Contracts](Contracts/README.md) for value constraints.

Function value completions are not rejected by a generic byte ceiling. Activity identities, completion kinds and report validity remain checked; consumers select bounded model context separately from actual execution results.

## Function and call mechanisms

[`Function/`](Function/) holds the canonical function table and executor, cooperative deadlines and composition. [`Call/`](Call/) holds the Action/Tool registries, bindings and executors that project common functions into call protocols. Neither owns scheduling, resources or feedback.

## Execution Shell

[Shell](Shell/README.md) is the Actions-owned Shell that runs admitted Agent → Action calls and returns execution feedback. It owns Channel scheduling, direct Tool calls, resource arbitration and result feedback. [Contracts](Contracts/README.md) defines the call types and separate management capabilities.

ActionBinding.grouped validates bindings and permits the same path only for disjoint call protocols. ActionBinding.descriptor projects immutable execution metadata without resolving business policy. ActionsContainer delegates these algorithms to CallRuntime. The installed tree, stateless projection, Markdown rendering and the call manifest remain in [Contracts](Contracts/README.md), independent of native business composition. Caller selections, usage counting and replacement belong to Agents; the Shell reports no admissions to them.

FunctionContracts also owns the consumer tree boundary: ActionTreePrompt carries the tree Markdown and its State media. Actions assembles the full text and described raw attachments; consumers append them to their own prompt without reflecting the Actions tree. Existing individual readers and metadata remain available.
