# Actions and Agents source audit

This inventory records the 2026-12-13 working tree against the [typed Node and Shell requirement](../requirements/technical/Typed-Node-Client.md). See the [validation record](Typed-Node-Client.md) for execution results. It covers every Swift source under the two module roots, including extensions, conditional implementations and support contracts. Generated build products, macro implementations in other targets and tests are outside the file count.

[Actions inventory](#actions-inventory) · [Agents inventory](#agents-inventory)

This is a historical snapshot. Plain filenames in the inventory identify sources subsequently moved or retired by the [Vision migration](../requirements/technical/Vision-Action-Ownership.md).

## Follow-up audit on 2026-12-14

The following inventory preserves the earlier file names and measurements. The interface audit counted 359 Swift files under Actions and 220 under Agents. See the [interface audit](Typed-Node-Client.md#actions-and-agents-interface-audit-on-2026-12-14) for the scope, substitutions and checks. The live paths for role ownership and Channel binding are [AgentPromptRegistry](../../MobileHarness/Agents/Support/Context/AgentPromptRegistry.swift) and [AssistantPromptBinding](../../MobileHarness/Agents/Assistant/Output/AssistantPromptBinding.swift).

### Actions root cleanup on 2026-12-14

The [root layout review](../requirements/technical/Actions-Directory-Cleanup.md#actions-root-and-channel-cleanup) counted 357 Swift sources. The six root files cover ActionsContainer, ActionsFailure, Config, ActionMacros, CapabilityTree and PromptTree. Composition contains 10 sources, Support 69 and Tree 272. All 85 explicit Swift file references outside Tree matched the Xcode navigator with no duplicates or stale paths. Tree uses a folder reference. No empty Actions directories were found. The module backlog remains independent of this source cleanup.

[ChannelBindings](../../MobileHarness/Actions/Support/Contracts/ChannelBindings.swift) owns the neutral lease and transaction contracts. [ChannelState](../../MobileHarness/Actions/Support/Injection/ChannelState.swift) owns private State sampling and Channel observers. The scan found no retired ActionSession, ActionContext, registerTrusted or untyped businessOwner in Actions sources. The installed Tool and Action descriptors remain separate because they select distinct execution policies. Both refer to the same registered handler.

The 11 focused Swift tests passed, including [container lifetime and Channel cancellation](../../Tests/Actions/Execution/ActionsContainerTests.swift). Weak-reference probes checked release after both successful and failed cleanup. A local speaking policy fixture checked that a reused Channel still delivered State and Event updates after cancellation and ended both subscriptions at close.

The first engineering run recorded one 90.233-second timeout in `assistantPhotographyForegroundTasksPersistThroughSQLite`. The queued timing phase of that run was superseded by a fresh full run. The same SQLite fixture passed five isolated runs and then passed in 0.245 seconds in the full rerun. The timeout remains unexplained. No Agent behavior or deadlines changed in this cleanup.

The final `./scripts/check.sh` passed with 28 Python engineering tests, 20 Swift runs, 2,298 named passes and 51 explicit skips. Both test phases and plist checks passed. `./scripts/build-ios.sh` passed all five simulator schemes. Research-tool regressions, real-model experiments, manual native UI and physical-device acceptance were not run.

### Composition cleanup on 2026-12-14

The [Composition review](../requirements/technical/Actions-Directory-Cleanup.md#composition-cleanup) covered all ten original Swift files. The [current directory](../../MobileHarness/Actions/Composition/README.md) has seven Swift files. Two implementations merged into their owners and one moved to Support. Historical inventory labels below link to the current owners.

| Original file | Decision and boundary |
| --- | --- |
| ActionEndpoints.swift | Keep the root session and atomic voice attachment across Speech and presentation. |
| ActionPrompts.swift | Move the single Shell guide renderer to [Support](../../MobileHarness/Actions/Support/ActionShellPrompt.swift). The generated index belongs to Actions. |
| ActionsBusinessAssembly.swift | Consume typed host dependencies once, pair controls with shutdown and guard callbacks after owner release. |
| ActionsBusinessBindings.swift | Keep the host input and output contracts separate from iOS construction. |
| ActionsUIFacades.swift | Merge the factory into ActionsBusinessAssembly. Remove the mutable placeholder cleanup. |
| AppSurfaceInstallation.swift | Centralize ordered registration, duplicate contributor detection and reverse rollback with failure details. |
| BehaviorAssembly.swift | Keep catalog validation, scheduled Action and direct Tool projection, State, Event and App lifetime collection together. |
| BehaviorProtocolBindings.swift | Merge into BehaviorAssembly. Keep the public binder and index App receipt policies by domain. |
| CapabilityModules.swift | Reuse Node definitions and declarations within each installed App projection. |
| RuntimePresentation.swift | Keep live presentation forwarding and weak attachment state separate from endpoint construction. |

The ownership scan counted 355 Swift files in Actions. The 272 Tree sources use a folder reference. The remaining 83 have one Xcode navigation entry each. The SwiftPM ownership checks and all five simulator builds passed.

The first engineering run had one failure. The SQLite photography workflow timed out after 90.195 seconds in a shared wait used at several stages. The other stages of the engineering checks passed, including the isolated runtime phase. A focused run passed all six tests, including the SQLite workflow in 0.331 seconds, guide fallback, binding validation, route separation, Tool policy and photo feedback. The full rerun of ./scripts/check.sh passed with 28 Python tests, 20 Swift runs, 2,299 named passes and 51 explicit skips. The SQLite test passed in 0.249 seconds in that run. These results do not identify the cause of the intermittent timeout.

A simulator type check exposed a package-only request initializer in the [acceptance entry](../../Tests/App/Composition/ProductionCompositionAcceptance.swift). Verification now uses the generated request and scope. The [production composition runner](../../scripts/simulator/test-composition.sh) passed on a fresh simulator, including duplicate surface rejection, rollback and retry, Provider persistence, foreground transitions and repeated shutdown. Its inventory contained 30 Nodes, 177 Actions, 65 States and 17 execution-only addresses. Research-tool regressions, real-model inference, separate UI automation and physical-device acceptance were outside this run.

### Support review on 2026-12-14

The [review](../requirements/technical/Actions-Directory-Cleanup.md#support-source-and-lifetime-review) covered 70 Swift files, six guides and two localized scheduling prompts. The final inventory contains 68 Swift files in the same four compilation targets. The original ActionUIFacades.swift, ActionSchedulingError.swift and ActionsAdmission.swift now live in ActionAssemblyPorts.swift, ScheduledAction.swift and ActionExecutionCoordinator.swift respectively. Round.swift separates per-round work from root registration. Historical inventory links below point to the current owners.

The [Support guide](../../MobileHarness/Actions/Support/README.md) maps compilation owners. The [Contracts](../../MobileHarness/Actions/Support/Contracts/README.md), [capability directory](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md), [Execution](../../MobileHarness/Actions/Support/Execution/README.md) and [Shell](../../MobileHarness/Actions/Support/Shell/README.md) guides document the lifetime and lookup changes. The [injection guide](../../MobileHarness/Actions/Support/Injection/README.md) still describes the four supported paths. The [English](../../MobileHarness/Actions/Support/Shell/ShellPrompt.en.md) and [Simplified Chinese](../../MobileHarness/Actions/Support/Shell/ShellPrompt.zh-Hans.md) templates both use pairs, depth, channelCalls and channels. Their wording is unchanged.

The source scan counted 353 Swift files under Actions. The Tree group represents 272 sources. All 81 remaining sources have one Xcode navigation entry each. The review compared declaration references and module ownership across sources and tests. The cost changes follow from the lookup and iteration paths. They were not benchmarked.

The 16 focused Swift tests passed. The engineering script exited successfully, including 28 Python tests, strict lint, the 1,338-test integration group, 224 isolated live runtime tests and plist checks. The log recorded 51 explicit skips. All five iOS simulator schemes and the production composition acceptance passed. No research-tool regressions, real-model experiments, separate UI automation or physical-device tests were run.

The native presentation suite lacked a final summary despite the successful process exit. The full log confirmed ten passing cases, including Metal. All four remaining WebKit tests passed in individual runs. Together these cover all 14 listed cases. Subsequent group runs and a separate Metal attempt stopped logging at the Metal test start with no terminal result. The reason is unknown. This evidence confirms individual passes, not a complete uninterrupted run of that suite.

<details>
<summary>Support file decisions by current path</summary>

| Source | Responsibility or change |
| --- | --- |
| [ActionLocalization.swift](../../MobileHarness/Actions/Support/ActionLocalization.swift) | Keep bundle lookup and declaration localization in Actions. |
| [ActionShellPrompt.swift](../../MobileHarness/Actions/Support/ActionShellPrompt.swift) | Keep generated Shell text selection and scheduler limit substitution in Actions. |
| [Call/ActionBinding.swift](../../MobileHarness/Actions/Support/Call/ActionBinding.swift) | Keep disjoint protocol validation and immutable descriptors in CallRuntime. |
| [Contracts/ActionArguments.swift](../../MobileHarness/Actions/Support/Contracts/ActionArguments.swift) | Keep domain-facing argument conversion and validation. |
| [Contracts/ActionAssemblyPorts.swift](../../MobileHarness/Actions/Support/Contracts/ActionAssemblyPorts.swift) | Group the typed assembly request and host UI controls. |
| [Contracts/ActionCompletion.swift](../../MobileHarness/Actions/Support/Contracts/ActionCompletion.swift) | Keep effect results and producer-owned failure identities. |
| [Contracts/ActionControl.swift](../../MobileHarness/Actions/Support/Contracts/ActionControl.swift) | Keep control commands, receipts and callback contracts together. |
| [Contracts/ActionDeclaration.swift](../../MobileHarness/Actions/Support/Contracts/ActionDeclaration.swift) | Keep parameter schemas, tag forms, translations and Tool metadata together. |
| [Contracts/ActionExecutionBudget.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionBudget.swift) | Keep fixed, sequential and parallel budget bounds independent of the timer. |
| [Contracts/ActionExecutionContext.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionContext.swift) | Keep invocation identity and projected workspace grants separate from service injection. |
| [Contracts/ActionExecutionEngine.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionEngine.swift) | Keep scheduling and direct execution protocols distinct at the host boundary. |
| [Contracts/ActionExecutionFailure.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionFailure.swift) | Keep failure codes and native cleanup evidence together. |
| [Contracts/ActionExecutionState.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionState.swift) | Keep passive execution records and bounded argument previews. |
| [Contracts/ActionFunction.swift](../../MobileHarness/Actions/Support/Contracts/ActionFunction.swift) | Keep one handler definition with intrinsic budgets, resource claims and injection slots. |
| [Contracts/ActionIdentifier.swift](../../MobileHarness/Actions/Support/Contracts/ActionIdentifier.swift) | Keep canonical path grammar and byte validation. |
| [Contracts/ActionOutputObservation.swift](../../MobileHarness/Actions/Support/Contracts/ActionOutputObservation.swift) | Keep presentation observations and deferred failures outside the scheduler. |
| [Contracts/ActionReport.swift](../../MobileHarness/Actions/Support/Contracts/ActionReport.swift) | Keep per-effect evidence and its single-assignment store. |
| [Contracts/ActionRequestSlot.swift](../../MobileHarness/Actions/Support/Contracts/ActionRequestSlot.swift) | Keep request-scoped typed replies used by History and Album. |
| [Contracts/ActionShell.swift](../../MobileHarness/Actions/Support/Contracts/ActionShell.swift) | Limit to root Channel registration, lifetime and round creation. Release the directory at shutdown. |
| [Contracts/ActionStateObservation.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateObservation.swift) | Resolve requested States by directory index and deduplicate their sources before attaching. |
| [Contracts/ActionStateSchema.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateSchema.swift) | Keep State metadata and bound typed readers together. |
| [Contracts/ActionStateSnapshot.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateSnapshot.swift) | Keep JSON facts and raw media separate from prompt serialization. |
| [Contracts/ActionsExecutionPort.swift](../../MobileHarness/Actions/Support/Contracts/ActionsExecutionPort.swift) | Keep catalog lookup, single-use preparation and execution adapters. |
| [Contracts/CapabilityModule.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityModule.swift) | Keep App event aggregation distinct from a single Node’s generated event list. |
| [Contracts/CapabilityTree/ActionCallManifest.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCallManifest.swift) | Keep resolution and argument verification scoped to a published view. |
| [Contracts/CapabilityTree/ActionCapabilityDirectory.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityDirectory.swift) | Reuse parent and required-child indexes and expand into one footprint per selection. |
| [Contracts/CapabilityTree/ActionCapabilityNode.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityNode.swift) | Keep immutable descriptors and bound module construction. |
| [Contracts/CapabilityTree/ActionCapabilitySnapshot.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilitySnapshot.swift) | Keep frozen samples, subtree rendering and measurement. |
| [Contracts/CapabilityTree/ActionTreePrompt.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionTreePrompt.swift) | Keep Markdown, media and manifest generation aligned. |
| [Contracts/CapabilityTree/PromptSelection/PromptSelection.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/PromptSelection/PromptSelection.swift) | Reuse loaded footprints, drop redundant work at unload and reuse the selection during eviction. |
| [Contracts/ChannelBindings.swift](../../MobileHarness/Actions/Support/Contracts/ChannelBindings.swift) | Revoke directory and injected ports together. |
| [Contracts/Config.swift](../../MobileHarness/Actions/Support/Contracts/Config.swift) | Name the existing Channel, round and waiter bounds. |
| [Contracts/ExecutionOwner.swift](../../MobileHarness/Actions/Support/Contracts/ExecutionOwner.swift) | Keep endpoint incarnation and session identity for routing and revocation. |
| [Contracts/ExecutionResult.swift](../../MobileHarness/Actions/Support/Contracts/ExecutionResult.swift) | Keep execution status, actual effect and failure evidence distinct. |
| [Contracts/FunctionInput.swift](../../MobileHarness/Actions/Support/Contracts/FunctionInput.swift) | Carry round identity into scheduled FunctionInvocation without adding a handler parameter. |
| [Contracts/FunctionRequest.swift](../../MobileHarness/Actions/Support/Contracts/FunctionRequest.swift) | Keep scalar argument types and bounded invocation snapshots. |
| [Contracts/NodeClient.swift](../../MobileHarness/Actions/Support/Contracts/NodeClient.swift) | Use the named waiter limit. Preserve typed and authenticated member-only clients. |
| [Contracts/NodeEvent.swift](../../MobileHarness/Actions/Support/Contracts/NodeEvent.swift) | Use typed identifiers without a text round trip. Preserve bounded independent streams. |
| [Contracts/ResourceDefinition.swift](../../MobileHarness/Actions/Support/Contracts/ResourceDefinition.swift) | Keep resource permissions and native error mapping. |
| [Contracts/ResourceLease.swift](../../MobileHarness/Actions/Support/Contracts/ResourceLease.swift) | Keep lease, control and permit values separate from arbitration. |
| [Contracts/Round.swift](../../MobileHarness/Actions/Support/Contracts/Round.swift) | Extract admission, native handles, close and cancellation from ActionShell. |
| [Contracts/RoundResult.swift](../../MobileHarness/Actions/Support/Contracts/RoundResult.swift) | Index reservations by execution ID and retain ordered evidence after settlement. |
| [Contracts/ScheduledAction.swift](../../MobileHarness/Actions/Support/Contracts/ScheduledAction.swift) | Keep scheduling errors alongside envelopes. Attach tickets without rebuilding the invocation. |
| [Contracts/ToolResponse.swift](../../MobileHarness/Actions/Support/Contracts/ToolResponse.swift) | Keep Tool receipt and delivery failure independent of round settlement. |
| [Execution/ActionExecutionCoordinator.swift](../../MobileHarness/Actions/Support/Execution/ActionExecutionCoordinator.swift) | Own the shared admission gate and delegate direct identity validation to the dispatcher. |
| [Execution/Config.swift](../../MobileHarness/Actions/Support/Execution/Config.swift) | Use the same default root limit as the contract. |
| [Execution/DirectExecutionDispatcher.swift](../../MobileHarness/Actions/Support/Execution/DirectExecutionDispatcher.swift) | Reject conflicting authenticated owners before preparation. Preserve the ownerless route. |
| [Execution/ResourceCoordinator.swift](../../MobileHarness/Actions/Support/Execution/ResourceCoordinator.swift) | Keep one arbiter for leases, transient writers, handoffs and joined cleanup. |
| [Function/ActionComposition.swift](../../MobileHarness/Actions/Support/Function/ActionComposition.swift) | Keep composition planning, bounded budgets and leaf reports. |
| [Function/ActionDeadline.swift](../../MobileHarness/Actions/Support/Function/ActionDeadline.swift) | Keep Action-specific timeout reporting outside the generic timer. |
| [Function/CooperativeExecution.swift](../../MobileHarness/Actions/Support/Function/CooperativeExecution.swift) | Cancel the losing task once and join the handler through one path. |
| [Function/FunctionExecutor.swift](../../MobileHarness/Actions/Support/Function/FunctionExecutor.swift) | Keep validation and completion rules common to both routes. |
| [Function/FunctionRegistry.swift](../../MobileHarness/Actions/Support/Function/FunctionRegistry.swift) | Keep canonical definition indexing and duplicate rejection. |
| [Injection/ChannelState.swift](../../MobileHarness/Actions/Support/Injection/ChannelState.swift) | Keep private speaking and task readers scoped to one live Channel. |
| [Injection/Dependencies.swift](../../MobileHarness/Actions/Support/Injection/Dependencies.swift) | Keep optional providers and reference snapshots at registration. |
| [Injection/DependencyResolver.swift](../../MobileHarness/Actions/Support/Injection/DependencyResolver.swift) | Keep typed paths and expiring invocation adapters. |
| [Injection/Inject.swift](../../MobileHarness/Actions/Support/Injection/Inject.swift) | Keep the property wrapper and narrow handler protocols. |
| [Shell/ExecutionBatches.swift](../../MobileHarness/Actions/Support/Shell/ExecutionBatches.swift) | Keep owner-specific batch opening, admission and settlement. |
| [Shell/Results/ActionResultLedger.swift](../../MobileHarness/Actions/Support/Shell/Results/ActionResultLedger.swift) | Keep reliable feedback reservations, retry and retention separate from round replay. |
| [Shell/Results/ScheduledResultDelivery.swift](../../MobileHarness/Actions/Support/Shell/Results/ScheduledResultDelivery.swift) | Keep delivery joins and wakeups with the scheduler. |
| [Shell/Scheduling/ActionControlRuntime.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ActionControlRuntime.swift) | Keep instance-scoped control sequencing and feedback. |
| [Shell/Scheduling/ActionDiagnostics.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ActionDiagnostics.swift) | Keep bounded scheduling diagnostics separate from terminal evidence. |
| [Shell/Scheduling/ActionExecutionLedger.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ActionExecutionLedger.swift) | Keep passive execution snapshots separate from feedback delivery. |
| [Shell/Scheduling/ChannelScheduler.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelScheduler.swift) | Keep scheduled admission, resource checks and retirement on the scheduler actor. |
| [Shell/Scheduling/ChannelTree.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelTree.swift) | Keep FIFO forwarding and prefix reservations in the Channel tree. |
| [Shell/Scheduling/PhaseExecution.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/PhaseExecution.swift) | Keep phase effects, instance controls, discard and cleanup joins. |
| [Shell/Scheduling/PhaseTerminal.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/PhaseTerminal.swift) | Keep one terminal projection for diagnostics, observation and delivery. |
| [Shell/Scheduling/SchedulingScope.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/SchedulingScope.swift) | Keep scheduling identities, paired frames and scope state together. |

</details>

### Agents consumer review on 2026-12-14

The [consumer review](../requirements/technical/Typed-Node-Client.md#agents-consumer-cleanup) scanned 220 Swift files and parsed all 37 JSON resources. The six Agent.json configurations use version 17. Assistant starts with Expression, Device, UI, Speech and Task. Writer starts with Editor. ApplicationControl, Memory, SpeechPerception and VisionPerception declare no startup prompt paths. These selections govern the initial prompt, independently of internal Tool grants.

| Scope | Swift files | Contracts checked |
| --- | ---: | --- |
| Root | 8 | The installed tree and business directory must have the same identity. A single installation supplies Shell and direct execution. |
| Support | 75 | The manager validates root acquisition. Scheduled calls use the round handle. Direct calls use a bound Node client with the original FunctionRequest. Observation scopes have no executor. |
| Assistant | 38 | Generation freezes the selected capabilities, binds per-session dependencies, admits XML calls and retains ordered round receipts. Terminal cleanup uses generic Agent controls. |
| Writer | 37 | The fixed Tool projection and typed State reads remain independent of Assistant prompt loads. |
| ApplicationControl | 21 | Authorized direct Tools preserve local attachments and correlated receipts. |
| Memory | 10 | History requests submit identified Node requests and consume direct results. |
| SpeechPerception | 16 | Resident detection uses the installed Node. Isolated diagnostics only publish observations and controls. |
| VisionPerception | 15 | Vision services own processing. The role coordinates semantic events and camera requests. |

No production Agent imports CallRuntime or ExecutionRuntime, implements ActionExecutionEngine or invokes the low-level scheduler queue. The [assembly](../../MobileHarness/Agents/Support/AgentRuntimeAssembly.swift) captures one installation. The [router](../../MobileHarness/Agents/Support/AgentOutputRouter.swift) dispatches AgentOutput without translating it to a duplicate enum. The audit retained ActionShellPrompt for rendering the current Shell guide, historical journal recovery for persisted conversations, platform speech error classification, and the bounded XML normalization described in the [generation guide](../../MobileHarness/Agents/Support/Core/Generation/README.md).

The five [focused execution tests](../../Tests/Actions/Execution/AgentExecutionBoundaryTests.swift) passed. They cover absent execution ports, input termination, combined lease acquisition and cleanup failures, same-name round isolation and correlated delivery. The final ./scripts/check.sh exited successfully. The boundary checks, strict formatting, 28 Python tests, the 1,341-test integration group, 224 LiveRuntimeTests and plist checks passed. The full log contained 2,305 named passes and 51 explicit skips.

NativePresentationTests did not report a final summary. The full log and individual reruns confirmed 13 of 14 listed tests, including all four WebKit cases. cameraNativeMetalDrawStopAndLayerHandoff logged its start without a terminal result even in isolated and serial runs. The process exit code was zero. Its outcome remains unconfirmed.

All five ./scripts/build-ios.sh schemes passed. The app resource check verified 58 assets across six roles. The [production composition test](../../scripts/simulator/test-composition.sh) passed on an isolated simulator. The installation inventory contained 30 Nodes, 177 Actions, 65 States and 17 host addresses. The test exercised prompt expansion, request validation, settings readback, lifecycle transitions and rejection after shutdown. Research-tool regressions, real-model experiments and physical-device testing were outside this run.

## Findings

| Boundary | Evidence and decision |
| --- | --- |
| Declaration and installation | The scan found 28 Node declarations, 192 Action annotations, 61 named State annotations and 31 Event annotations. Counts describe source occurrences, including conditional code. The installed catalog depends on the host. [ActionsBusinessAssembly](../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) uses validated bindings. [BehaviorAssembly](../../MobileHarness/Actions/Composition/BehaviorAssembly.swift) derives two routes from one registry. Removed the compatibility initializer and builtIn catalog that could skip an unbound App. The [fixture](../../Tests/Actions/Execution/BehaviorAssemblyTests.swift) uses the same installer. |
| Model generation | Both scheduled emissions occur in [AssistantChatEmission](../../MobileHarness/Agents/Assistant/Output/AssistantChatEmission.swift). The Assistant maps model text to synthesis and Avatar caption work. Playback carries the prepared audio ID. Explicit XML and generated presentation keep distinct provenance. System session commands mutate the mapped view locally. [AgentOutputRouter](../../MobileHarness/Agents/Support/AgentOutputRouter.swift) is the only Agents source constructing the Shell and pushing scheduled work. It checks producer incarnation, session, input and active round. |
| Direct Tools | [CapabilityRegistry](../../MobileHarness/Agents/Support/Core/Capability/CapabilityRegistry.swift) is the only Agents source with explicit full-path ActionCall or ToolCall constructors. It resolves dynamic aliases against granted schemas. Native workflows use request factories. [AgentExecutionPort](../../MobileHarness/Agents/Support/Execution/AgentExecutionPort.swift) separates ordinary protocol feedback, caller completion and private grants. Removed the duplicate returning-feedback mode. |
| State and Event | Typed reads use generated keys. `AgentActionSessions` also supports dynamic model projection and explicit host inspection. [NodeEvent](../../MobileHarness/Actions/Support/Contracts/NodeEvent.swift) owns typed keys and dynamic inspection. [SpeechInputSession](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechInputSession.swift) acknowledges semantic input. A public observation stream cannot replace that acknowledgement. |
| Delivery | [AssistantGenerationTransport](../../MobileHarness/Agents/Assistant/Output/AssistantGenerationTransport.swift) owns generation ordering, independent branch seals, early transport failure and joining work on cancellation. Empty peer configuration uses the same reader. [IndependentOutputWorkflow](../../MobileHarness/Agents/Support/IndependentOutputWorkflow.swift) owns independent deliveries, latest-state replacement, media and ordered publication. Removed its second generation pump, subscriber-only overload and duplicate pool. |
| Dependency direction | No direct imports of Agents, AgentCore or Gateway were found under Actions. No CallRuntime or ExecutionRuntime imports were found under Agents. The repository boundary checker additionally verifies target dependencies. Signal transport, execution feedback, resource leases and Action controls retain separate responsibilities. |
| Data compatibility | The 37 JSON files and 28 string catalogs parsed successfully. Six role manifests declare version 17. New capability snapshots omit the inferred channel. Historical UI records accept an optional channel. Actual execution records retain the selected Channel. Persisted model preferences, historical observations and device firmware compatibility are separate from the Node protocol. |

## File moves and removals

The opening and closing inventories both contain 345 Actions and 230 Agents Swift files. Two files were renamed, one production file was removed and one responsibility was extracted.

| Previous source | Current owner |
| --- | --- |
| Agents/AgentGatewayPorts.swift | [AgentRuntimePorts](../../MobileHarness/Agents/AgentRuntimePorts.swift) defines runtime composition inputs and capabilities for both peer transport and local execution. |
| Agents/Support/AgentGatewayAssembly.swift | [AgentRuntimeAssembly](../../MobileHarness/Agents/Support/AgentRuntimeAssembly.swift) binds both facilities to the same admission authority. Detached observation sessions retain an empty execution catalog. |
| Agents/Support/Core/Runtime/ActionResultInbox.swift | [ContainerExecutionFixtures](../../Tests/Agents/Support/ContainerExecutionFixtures.swift) owns bounded receipt deduplication for synthetic Agents. No production constructor reference was found. |
| Island publication inside IndependentOutputWorkflow | [AgentIslandPublication](../../MobileHarness/Agents/Support/AgentIslandPublication.swift) owns revision fences, retries, shutdown and direct UI Tools. |

### Support consolidation after the interface audit

The [Support layout change](../requirements/technical/Actions-Directory-Cleanup.md#support-layout-and-target-boundaries) reduced the Support inventory from 71 to 65 Swift files. The historical rows below retain the original paths and line counts. Links for moved or consolidated declarations point to the current files.

## Retained uses and review limits

- The use scan found three named types whose explicit construction or use outside their declarations was limited to tests. GenerationTrace provides parser diagnostics. AgentTriggerRuntime implements foreground rule observation, timing and retry. NexArmForearmLeveler is co-located device calibration math. They have independent behavior and tests. This audit found no evidence that the app currently instantiates them.
- Six files exceed 1,000 lines. AgentOutputRouter combines admission, evidence and settlement. VoiceSessionCoordinator and NexArmControlService coordinate long-lived device sessions. ArtifactService owns workspace operations. ConversationHistoryView and WriterRecordsView contain several private detail views. Their owners are identifiable. Moving related state or cancellation across new boundaries would require separate regression coverage.
- This is a static per-file inventory with targeted inspection of call sites, assembly, lifecycle and tests. Searches checked for retired dispatcher, gateway assembly, untyped EventKey, channel mirrors, old generation consumer, duplicate feedback and compatibility catalog symbols. A missing text match cannot prove all possible runtime behavior. Standard engineering tests do not establish physical-device or real-model acceptance.
- The tables give the owning directory, up to three representative declarations, and lexical protocol signals. A Tool or Action token match can be a consumer, validator or projection. Only “scheduled emit” identifies an emission site. “Supporting code” means none of the selected markers were found. “Revised” highlights specific cleanup in this audit. The linked source is authoritative.


## Actions inventory

345 Swift sources. Paths below are relative to MobileHarness.

### Actions

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionMacros.swift](../../MobileHarness/Actions/ActionMacros.swift) | 40 | Action, State, Event | engine, bound Event | In scope |
| [ActionsContainer.swift](../../MobileHarness/Actions/ActionsContainer.swift) | 386 | ActionsContainer, State, Preparation | engine, bound State, mapping | In scope |
| [ActionsFailure.swift](../../MobileHarness/Actions/ActionsFailure.swift) | 24 | ActionsFailure, Code, ActionsContainerError | — | Supporting code |
| [Config.swift](../../MobileHarness/Actions/Config.swift) | 14 | ActionsContainerLimits | — | Supporting code |

### Actions/Composition

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionEndpoints.swift](../../MobileHarness/Actions/Composition/ActionEndpoints.swift) | 35 | ActionEndpoints | — | Supporting code |
| [ActionPrompts.swift](../../MobileHarness/Actions/Support/ActionShellPrompt.swift) | 38 | ActionPromptError, ActionShellPrompt, ActionPromptSource | — | Supporting code |
| [ActionsBusinessAssembly.swift](../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) | 305 | ActionsBusinessAssembly, ActionsContainer | — | Supporting code |
| [ActionsBusinessBindings.swift](../../MobileHarness/Actions/Composition/ActionsBusinessBindings.swift) | 157 | ActionsHostCapabilities, ActionsDependencies, ActionsUIFacades | mapping | In scope |
| [ActionsUIFacades.swift](../../MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift) | 27 | ActionsBusinessAssembly | — | Supporting code |
| [AppSurfaceInstallation.swift](../../MobileHarness/Actions/Composition/AppSurfaceInstallation.swift) | 85 | FeatureViewState, AppSurfaceProviding, AppSurfaceInstallation | — | Supporting code |
| [BehaviorAssembly.swift](../../MobileHarness/Actions/Composition/BehaviorAssembly.swift) | 36 | BehaviorAssembly | engine, bound State, bound Event | Revised |
| [BehaviorProtocolBindings.swift](../../MobileHarness/Actions/Composition/BehaviorAssembly.swift) | 34 | BehaviorProtocolBindings, ReturningTools | — | Supporting code |
| [CapabilityModules.swift](../../MobileHarness/Actions/Composition/CapabilityModules.swift) | 167 | CompiledActionApp, SelfContainedActionApp, ActionAppLifetime | mapping | Revised |
| [RuntimePresentation.swift](../../MobileHarness/Actions/Composition/RuntimePresentation.swift) | 125 | RuntimePresentation, PresentationConnections | — | Supporting code |

### Actions/Support/Call

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionBinding.swift](../../MobileHarness/Actions/Support/Call/ActionBinding.swift) | 63 | ActionBinding, ExecutionPolicy, CallProtocol | engine | In scope |

### Actions/Support/Contracts

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionArguments.swift](../../MobileHarness/Actions/Support/Contracts/ActionArguments.swift) | 80 | ActionArguments, ValidationError | engine | In scope |
| [ActionAssemblyPorts.swift](../../MobileHarness/Actions/Support/Contracts/ActionAssemblyPorts.swift) | 34 | ActionAssemblyRequest | — | Supporting code |
| [ActionCompletion.swift](../../MobileHarness/Actions/Support/Contracts/ActionCompletion.swift) | 48 | ActionStatus, ActionCompletion, ActionFailure | — | Supporting code |
| [ActionControl.swift](../../MobileHarness/Actions/Support/Contracts/ActionControl.swift) | 87 | ActionControl, Command, ActionExecutionStateChange | — | Supporting code |
| [ActionDeclaration.swift](../../MobileHarness/Actions/Support/Contracts/ActionDeclaration.swift) | 244 | ActionParameter, ValueType, ActionTagForm | — | Supporting code |
| [ActionExecutionBudget.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionBudget.swift) | 33 | ActionExecutionBudget, InvalidBudget | — | Supporting code |
| [ActionExecutionContext.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionContext.swift) | 45 | WorkspaceAccess, ActionExecutionContext, ConversationTurn | — | Supporting code |
| [ActionExecutionEngine.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionEngine.swift) | 121 | CallLane, ExecutionBoundary, ExecutionSettlement | engine | In scope |
| [ActionExecutionError.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionFailure.swift) | 8 | ActionExecutionError | — | Supporting code |
| [ActionExecutionFailure.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionFailure.swift) | 33 | ActionExecutionFailureCode, ActionExecutionFailureProviding, ActionExecutionFailure | — | Supporting code |
| [ActionExecutionState.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionState.swift) | 95 | ActionExecutionRecord, Phase, Semantics | — | Supporting code |
| [ActionFunction.swift](../../MobileHarness/Actions/Support/Contracts/ActionFunction.swift) | 177 | ActionTagPhases, ActionFunction, Kind | engine | In scope |
| [ActionIdentifier.swift](../../MobileHarness/Actions/Support/Contracts/ActionIdentifier.swift) | 58 | ActionIdentifier | — | Supporting code |
| [ActionOutputObservation.swift](../../MobileHarness/Actions/Support/Contracts/ActionOutputObservation.swift) | 34 | ActionOutputObservation, Kind, DeferredActionFailure | — | Supporting code |
| [ActionReport.swift](../../MobileHarness/Actions/Support/Contracts/ActionReport.swift) | 123 | ActionReport, Entry, Status | — | Supporting code |
| [ActionReportStore.swift](../../MobileHarness/Actions/Support/Contracts/ActionReport.swift) | 9 | ActionReportStore | — | Supporting code |
| [ActionRequestSlot.swift](../../MobileHarness/Actions/Support/Contracts/ActionRequestSlot.swift) | 45 | ActionRequestSlotError, ActionRequestSlot | — | Supporting code |
| [ActionResource.swift](../../MobileHarness/Actions/Support/Contracts/ResourceDefinition.swift) | 4 | ActionResource | — | Supporting code |
| [ActionSchedulingError.swift](../../MobileHarness/Actions/Support/Contracts/ScheduledAction.swift) | 20 | ActionSchedulingError | — | Supporting code |
| [ActionShell.swift](../../MobileHarness/Actions/Support/Contracts/ActionShell.swift) | 252 | NodeExecution, RoundHandle, RoundSettlement | generated, Shell, engine | In scope |
| [ActionStateObservation.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateObservation.swift) | 101 | ActionStateObservationError, ActionStateChanges, ActionStateObservation | bound State, mapping | In scope |
| [ActionStateSchema.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateSchema.swift) | 212 | ActionStateSchema, CodingKeys, Limits | State key, bound State | In scope |
| [ActionStateSnapshot.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateSnapshot.swift) | 60 | ContextImage, ContextAudio, MultimodalContextSnapshot | bound State | In scope |
| [ActionUIFacades.swift](../../MobileHarness/Actions/Support/Contracts/ActionAssemblyPorts.swift) | 25 | ActionUIFacades | — | Supporting code |
| [ActionsExecutionPort.swift](../../MobileHarness/Actions/Support/Contracts/ActionsExecutionPort.swift) | 97 | ActionExecutionDescriptor, ExecutionPolicy, CallProtocol | engine | In scope |
| [CapabilityModule.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityModule.swift) | 77 | CapabilityModule, CapabilityCatalog | bound State, bound Event | In scope |
| [Config.swift](../../MobileHarness/Actions/Support/Contracts/Config.swift) | 36 | ActionCallLimits, FunctionContractLimits | — | Supporting code |
| [ContainerContextValue.swift](../../MobileHarness/Actions/Support/Contracts/ActionStateSnapshot.swift) | 9 | ContainerContextValue | — | Supporting code |
| [ExecutionOwner.swift](../../MobileHarness/Actions/Support/Contracts/ExecutionOwner.swift) | 35 | ExecutionOwner, ActionFeedback, ActionResultDelivery | — | Supporting code |
| [ExecutionResult.swift](../../MobileHarness/Actions/Support/Contracts/ExecutionResult.swift) | 62 | ExecutionStart, ExecutionResult, Status | — | Supporting code |
| [ExecutionRuntimeFacts.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionState.swift) | 15 | ExecutionRuntimeFacts, Value | — | Supporting code |
| [FunctionInput.swift](../../MobileHarness/Actions/Support/Contracts/FunctionInput.swift) | 45 | FunctionInput, FunctionReporting, FunctionInvocation | engine | In scope |
| [FunctionRequest.swift](../../MobileHarness/Actions/Support/Contracts/FunctionRequest.swift) | 175 | ActionArgumentValue, FunctionRequest, ActionInvocationSnapshot | engine | In scope |
| [NativeCleanupFailure.swift](../../MobileHarness/Actions/Support/Contracts/ActionExecutionFailure.swift) | 5 | NativeCleanupFailure | — | Supporting code |
| [NodeClient.swift](../../MobileHarness/Actions/Support/Contracts/NodeClient.swift) | 210 | NodeNamespace, NodeRequest, StateKey | generated, State key, Event key, engine, bound State, bound Event, mapping | In scope |
| [NodeEvent.swift](../../MobileHarness/Actions/Support/Contracts/NodeEvent.swift) | 258 | EventDelivery, NodeEventError, NodeEventKey | Event key, bound Event, mapping | In scope |
| [ResourceDefinition.swift](../../MobileHarness/Actions/Support/Contracts/ResourceDefinition.swift) | 57 | ResourceError, ResourceDefinition, ResourcePolicy | — | Supporting code |
| [ResourceLease.swift](../../MobileHarness/Actions/Support/Contracts/ResourceLease.swift) | 54 | ResourceID, ResourceLease, ResourceControl | — | Supporting code |
| [ScheduledAction.swift](../../MobileHarness/Actions/Support/Contracts/ScheduledAction.swift) | 121 | CallScope, ExecutionScope, ExecutionEnvelope | engine | In scope |
| [ToolResponse.swift](../../MobileHarness/Actions/Support/Contracts/ToolResponse.swift) | 77 | ToolResponse, FailureCode, ActionExecutionFailureCode | — | Supporting code |

### Actions/Support/Contracts/CapabilityTree

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionCallManifest.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCallManifest.swift) | 125 | ActionCallManifest, Node, Action | engine, mapping | In scope |
| [ActionCapabilityDirectory.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityDirectory.swift) | 397 | ActionCapabilitySelection, ActionCapabilityFootprint, ActionCapabilityView | State key, bound State, mapping | In scope |
| [ActionCapabilityNode.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilityNode.swift) | 163 | ActionCapabilityNode, LeafKind, ActionCapabilityError | bound State, bound Event, mapping | In scope |
| [ActionCapabilitySnapshot.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionCapabilitySnapshot.swift) | 119 | ActionCapabilitySnapshot, Scope, ActionCapabilityDirectory | mapping | In scope |
| [ActionTreePrompt.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/ActionTreePrompt.swift) | 343 | ActionTreeMedia, Content, ActionTreePrompt | bound State, mapping | In scope |

### Actions/Support/Function

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionComposition.swift](../../MobileHarness/Actions/Support/Function/ActionComposition.swift) | 274 | ActionComposition, FailurePolicy, Node | engine | In scope |
| [ActionDeadline.swift](../../MobileHarness/Actions/Support/Function/ActionDeadline.swift) | 29 | ActionDeadline | — | Supporting code |
| [CooperativeExecution.swift](../../MobileHarness/Actions/Support/Function/CooperativeExecution.swift) | 68 | CooperativeExecution, ConfigurationError, Outcome | — | Supporting code |
| [FunctionExecutor.swift](../../MobileHarness/Actions/Support/Function/FunctionExecutor.swift) | 71 | FunctionExecutor | engine | In scope |
| [FunctionRegistry.swift](../../MobileHarness/Actions/Support/Function/FunctionRegistry.swift) | 25 | FunctionRegistry | engine | In scope |

### Actions/Support/Localization

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionLocalization.swift](../../MobileHarness/Actions/Support/ActionLocalization.swift) | 169 | ActionLocalizationError, ActionDocTable, ActionNodeDefinition | — | Supporting code |

### Actions/Support/Shell

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionExecutionCoordinator.swift](../../MobileHarness/Actions/Support/Execution/ActionExecutionCoordinator.swift) | 182 | ActionExecutionCoordinator, Binding, ResourceCoordinator | engine | In scope |
| [ActionsAdmission.swift](../../MobileHarness/Actions/Support/Execution/ActionExecutionCoordinator.swift) | 12 | ActionsAdmission | — | Supporting code |
| [Config.swift](../../MobileHarness/Actions/Support/Execution/Config.swift) | 82 | ExecutionLimits, Scheduling, Resources | — | Supporting code |
| [DirectExecutionDispatcher.swift](../../MobileHarness/Actions/Support/Execution/DirectExecutionDispatcher.swift) | 87 | DirectExecutionDispatcher, AdmissionKey | engine | In scope |
| [ExecutionBatches.swift](../../MobileHarness/Actions/Support/Shell/ExecutionBatches.swift) | 136 | ExecutionBatches, Key, State | — | Supporting code |

### Actions/Support/Shell/Resources

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ResourceCoordinator.swift](../../MobileHarness/Actions/Support/Execution/ResourceCoordinator.swift) | 605 | ResourceCoordinator, State, HoldingKind | — | Supporting code |

### Actions/Support/Shell/Results

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionResultLedger.swift](../../MobileHarness/Actions/Support/Shell/Results/ActionResultLedger.swift) | 281 | ActionResultLedger, DeliveryState, Record | engine | In scope |
| [ScheduledResultDelivery.swift](../../MobileHarness/Actions/Support/Shell/Results/ScheduledResultDelivery.swift) | 113 | ChannelScheduler, ResultDelivery | engine | In scope |

### Actions/Support/Shell/Scheduling

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionControlRuntime.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ActionControlRuntime.swift) | 186 | ActionControlRuntime | — | Supporting code |
| [ActionDiagnostics.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ActionDiagnostics.swift) | 65 | ActionDiagnostics, Phase, Effect | engine | In scope |
| [ActionExecutionLedger.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ActionExecutionLedger.swift) | 72 | ActionExecutionLedger | engine | In scope |
| [ChannelScheduler.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelScheduler.swift) | 624 | ChannelScheduler, CancellationSelection, Execution | engine | In scope |
| [ChannelTree.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/ChannelTree.swift) | 214 | ChannelID, ChannelTree, Readiness | — | Supporting code |
| [PhaseExecution.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/PhaseExecution.swift) | 285 | ChannelScheduler | engine | In scope |
| [PhaseTerminal.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/PhaseTerminal.swift) | 91 | PhaseTerminal | — | Supporting code |
| [SchedulingScope.swift](../../MobileHarness/Actions/Support/Shell/Scheduling/SchedulingScope.swift) | 186 | SourceIdentity, SchedulingKey, PhaseOutcome | engine | In scope |

### Actions/Tree

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [PeerMessageSending.swift](../../MobileHarness/Actions/Tree/PeerMessageSending.swift) | 3 | PeerMessageSending | — | Supporting code |
| [SystemActionApp.swift](../../MobileHarness/Actions/Tree/SystemActionApp.swift) | 73 | SystemActionApp, GlobalStateValues | — | Supporting code |
| [SystemActions.swift](../../MobileHarness/Actions/Tree/SystemActions.swift) | 111 | SystemActions, SystemSession | Node, Action ×6, State | In scope |

### Actions/Tree/Album

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AlbumActionApp.swift](../../MobileHarness/Actions/Tree/Album/AlbumActionApp.swift) | 118 | AlbumActionApp | Node, Action ×8, State ×2, bound State | In scope |
| [AlbumAssembly.swift](../../MobileHarness/Actions/Tree/Album/AlbumAssembly.swift) | 23 | AlbumActionApp | — | Supporting code |
| [AlbumCatalogReadings.swift](../../MobileHarness/Actions/Tree/Album/AlbumCatalogReadings.swift) | 36 | AlbumCatalog, AlbumCatalogFacts | bound State | In scope |
| [AlbumLibraryCommands.swift](../../MobileHarness/Actions/Tree/Album/AlbumLibraryCommands.swift) | 18 | AlbumLibrary | — | Supporting code |
| [AlbumWindowCommands.swift](../../MobileHarness/Actions/Tree/Album/AlbumWindowCommands.swift) | 62 | AlbumWindow, AlbumSelection | — | Supporting code |
| [AlbumWindowService.swift](../../MobileHarness/Actions/Tree/Album/AlbumWindowService.swift) | 172 | AlbumQuery, Kind, Order | — | Supporting code |

### Actions/Tree/Album/Presentation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AlbumBrowser.swift](../../MobileHarness/Actions/Tree/Album/Presentation/AlbumBrowser.swift) | 154 | AlbumBrowser, Media | — | Supporting code |
| [AlbumView.swift](../../MobileHarness/Actions/Tree/Album/Presentation/AlbumView.swift) | 261 | AlbumPickedFile, AlbumSelectionError, AlbumView | — | Supporting code |
| [AlbumWindowView.swift](../../MobileHarness/Actions/Tree/Album/Presentation/AlbumWindowView.swift) | 96 | AlbumWindowView | — | Supporting code |

### Actions/Tree/Avatar

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AvatarActionApp.swift](../../MobileHarness/Actions/Tree/Avatar/AvatarActionApp.swift) | 132 | AvatarActionApp | Node, Action ×8, State, bound State | In scope |
| [AvatarConversationReadings.swift](../../MobileHarness/Actions/Tree/Avatar/AvatarConversationReadings.swift) | 36 | AvatarConversation, AvatarConversationFacts | bound State | In scope |
| [AvatarPresentationCapabilities.swift](../../MobileHarness/Actions/Tree/Avatar/AvatarPresentationCapabilities.swift) | 12 | AvatarPresentationCapability | — | Supporting code |
| [CaptionControlCommands.swift](../../MobileHarness/Actions/Tree/Avatar/CaptionControlCommands.swift) | 49 | CaptionControl | — | Supporting code |
| [FeedbackControlCommands.swift](../../MobileHarness/Actions/Tree/Avatar/FeedbackControlCommands.swift) | 43 | FeedbackControl | — | Supporting code |
| [GazeControlCommands.swift](../../MobileHarness/Actions/Tree/Avatar/GazeControlCommands.swift) | 25 | GazeControl | — | Supporting code |
| [UIFeedbackTypes.swift](../../MobileHarness/Actions/Tree/Avatar/UIFeedbackTypes.swift) | 38 | UIActions, Cue, HapticStyle | — | Supporting code |
| [UIPresentationTypes.swift](../../MobileHarness/Actions/Tree/Avatar/UIPresentationTypes.swift) | 19 | UIActions, VoiceState, Gaze | — | Supporting code |
| [VoiceIndicatorCommands.swift](../../MobileHarness/Actions/Tree/Avatar/VoiceIndicatorCommands.swift) | 23 | VoiceIndicator | — | Supporting code |

### Actions/Tree/Avatar/Presentation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AvatarPresentation.swift](../../MobileHarness/Actions/Tree/Avatar/Presentation/AvatarPresentation.swift) | 59 | AvatarPresentation | — | Supporting code |
| [ConversationPresentation.swift](../../MobileHarness/Actions/Tree/Avatar/Presentation/ConversationPresentation.swift) | 98 | ConversationPresentation, Update | — | Supporting code |
| [ConversationPresentationController.swift](../../MobileHarness/Actions/Tree/Avatar/Presentation/ConversationPresentationController.swift) | 163 | ConversationPresentationController | — | Supporting code |
| [FeedbackTone.swift](../../MobileHarness/Actions/Tree/Avatar/Presentation/FeedbackTone.swift) | 83 | FeedbackTone, Voice | — | Supporting code |
| [MicrophoneSpectrumPresentation.swift](../../MobileHarness/Actions/Tree/Avatar/Presentation/MicrophoneSpectrumPresentation.swift) | 38 | MicrophoneSpectrumPresentation, Handle, Failure | — | Supporting code |

### Actions/Tree/Camera

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraActionApp.swift](../../MobileHarness/Actions/Tree/Camera/CameraActionApp.swift) | 260 | CameraActionApp | Node, Action ×20, State ×4, bound State | In scope |
| [CameraActivityState.swift](../../MobileHarness/Actions/Tree/Camera/CameraActivityState.swift) | 94 | CameraActivityState | — | Supporting code |
| [CameraAssembly.swift](../../MobileHarness/Actions/Tree/Camera/CameraAssembly.swift) | 47 | ActionsCameraAccess, CameraCoordinator, CameraAssembly | — | Supporting code |
| [CameraCapabilities.swift](../../MobileHarness/Actions/Tree/Camera/CameraCapabilities.swift) | 285 | CameraActions, UIActions, PoseError | — | Supporting code |
| [CameraCoordinator.swift](../../MobileHarness/Actions/Tree/Camera/CameraCoordinator.swift) | 817 | CameraCoordinator, PreviewIntent | — | Supporting code |
| [CameraExecutionEndpoint.swift](../../MobileHarness/Actions/Tree/Camera/CameraExecutionEndpoint.swift) | 86 | CameraExecutionEndpoint | — | Supporting code |
| [CameraExecutionReadings.swift](../../MobileHarness/Actions/Tree/Camera/CameraExecutionReadings.swift) | 30 | CameraExecution, CameraExecutionFacts | bound State | In scope |
| [CameraHardwareReadings.swift](../../MobileHarness/Actions/Tree/Camera/CameraHardwareReadings.swift) | 35 | CameraHardware, CameraHardwareFacts | bound State | In scope |
| [CameraResourceBinding.swift](../../MobileHarness/Actions/Tree/Camera/CameraResourceBinding.swift) | 33 | CameraResourceBinding | — | Supporting code |
| [CameraRuntimePorts.swift](../../MobileHarness/Actions/Tree/Camera/CameraRuntimePorts.swift) | 26 | CameraResourceAccess, CameraResourceFailure, CameraRuntimeDependencies | — | Supporting code |
| [CaptureActivityEvent.swift](../../MobileHarness/Actions/Tree/Camera/CaptureActivityEvent.swift) | 19 | CaptureActivityEvent, State | — | Supporting code |

### Actions/Tree/Camera/Capture

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraCaptureCommands.swift](../../MobileHarness/Actions/Tree/Camera/Capture/CameraCaptureCommands.swift) | 128 | CameraCapture | — | Supporting code |
| [CameraCaptureWorkflow.swift](../../MobileHarness/Actions/Tree/Camera/Capture/CameraCaptureWorkflow.swift) | 34 | CameraCaptureWorkflow, PhotoDispositionWorkflow | engine | In scope |
| [CameraInteractionWorkflow.swift](../../MobileHarness/Actions/Tree/Camera/Capture/CameraInteractionWorkflow.swift) | 123 | CameraInteractionWorkflow, CameraCoordinator | — | Supporting code |
| [CameraPhotoSession.swift](../../MobileHarness/Actions/Tree/Camera/Capture/CameraPhotoSession.swift) | 243 | CameraCountdown, CameraPhotoSession, PhotoCueFailure | engine | In scope |
| [CameraRecordingSession.swift](../../MobileHarness/Actions/Tree/Camera/Capture/CameraRecordingSession.swift) | 323 | CameraRecordingSession, Clip, CameraRecordingCleanupFailure | — | Supporting code |
| [CameraVideoCommands.swift](../../MobileHarness/Actions/Tree/Camera/Capture/CameraVideoCommands.swift) | 60 | CameraVideo | — | Supporting code |

### Actions/Tree/Camera/Media

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraOutputHandling.swift](../../MobileHarness/Actions/Tree/Camera/Media/CameraOutputHandling.swift) | 9 | CameraOutputHandling | — | Supporting code |
| [CameraStorageFactory.swift](../../MobileHarness/Actions/Tree/Camera/Media/CameraStorageFactory.swift) | 19 | CameraStorageFactory | — | Supporting code |
| [PhotoAlbumService.swift](../../MobileHarness/Actions/Tree/Camera/Media/PhotoAlbumService.swift) | 139 | PhotoAlbumError, PhotoAlbumCapability, PhotoAlbumService | — | Supporting code |

### Actions/Tree/Camera/Preview

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraPerceptionCommands.swift](../../MobileHarness/Actions/Tree/Camera/Preview/CameraPerceptionCommands.swift) | 34 | CameraPerception | — | Supporting code |
| [CameraPosePresenter.swift](../../MobileHarness/Actions/Tree/Camera/Preview/CameraPosePresenter.swift) | 21 | CameraPosePresenter | — | Supporting code |
| [CameraPreviewStore.swift](../../MobileHarness/Actions/Tree/Camera/Preview/CameraPreviewStore.swift) | 210 | CameraPreviewStore, Metadata, Failure | — | Supporting code |
| [CameraViewReadings.swift](../../MobileHarness/Actions/Tree/Camera/Preview/CameraViewReadings.swift) | 66 | CameraView, CameraViewFacts | bound State | In scope |
| [CameraWindowContent.swift](../../MobileHarness/Actions/Tree/Camera/Preview/CameraWindowContent.swift) | 209 | CameraCoordinator, CameraWindowContent | — | Supporting code |
| [PoseCapabilities.swift](../../MobileHarness/Actions/Tree/Camera/Preview/PoseCapabilities.swift) | 12 | PosePresentationCapability | — | Supporting code |
| [PoseDisplayCommands.swift](../../MobileHarness/Actions/Tree/Camera/Preview/PoseDisplayCommands.swift) | 31 | PoseDisplay | — | Supporting code |
| [PoseOverlay.swift](../../MobileHarness/Actions/Tree/Camera/Preview/PoseOverlay.swift) | 86 | PoseOverlay, Statistics, Joint | — | Supporting code |

### Actions/Tree/Device

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [DeviceAccessibilityReadings.swift](../../MobileHarness/Actions/Tree/Device/DeviceAccessibilityReadings.swift) | 26 | DeviceAccessibility, AccessibilityFacts | bound State | In scope |
| [DeviceActionApp.swift](../../MobileHarness/Actions/Tree/Device/DeviceActionApp.swift) | 123 | DeviceActionApp | Node, State ×9, bound State | In scope |
| [DeviceAudioReadings.swift](../../MobileHarness/Actions/Tree/Device/DeviceAudioReadings.swift) | 26 | DeviceAudio, AudioFacts | bound State | In scope |
| [DeviceClockReadings.swift](../../MobileHarness/Actions/Tree/Device/DeviceClockReadings.swift) | 22 | DeviceClock, ClockFacts | bound State | In scope |
| [DeviceLocaleReadings.swift](../../MobileHarness/Actions/Tree/Device/DeviceLocaleReadings.swift) | 29 | DeviceLocale, LocaleFacts | bound State | In scope |
| [DeviceNativeProjection.swift](../../MobileHarness/Actions/Tree/Device/DeviceNativeProjection.swift) | 20 | DeviceNativeProjection | — | Supporting code |
| [DeviceNetworkReadings.swift](../../MobileHarness/Actions/Tree/Device/DeviceNetworkReadings.swift) | 28 | DeviceNetwork, NetworkFacts | bound State | In scope |
| [DevicePermissionsReadings.swift](../../MobileHarness/Actions/Tree/Device/DevicePermissionsReadings.swift) | 27 | DevicePermissions, PermissionFacts | bound State | In scope |
| [DevicePowerReadings.swift](../../MobileHarness/Actions/Tree/Device/DevicePowerReadings.swift) | 38 | DevicePower, BatteryFacts, ThermalFacts | bound State | In scope |

### Actions/Tree/Diagnostics

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [DiagnosticsActionApp.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsActionApp.swift) | 85 | DiagnosticsActionApp | Node, State ×5, bound State | In scope |
| [DiagnosticsAgentsReadings.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsAgentsReadings.swift) | 45 | DiagnosticsAgents, DiagnosticsAgentsFacts, DiagnosticAgentRole | bound State | In scope |
| [DiagnosticsApplicationReadings.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsApplicationReadings.swift) | 54 | DiagnosticsApplication, DiagnosticsApplicationFacts | bound State | In scope |
| [DiagnosticsGatewayReadings.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsGatewayReadings.swift) | 51 | DiagnosticsGateway, DiagnosticsGatewayFacts | bound State | In scope |
| [DiagnosticsModelReadings.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsModelReadings.swift) | 73 | DiagnosticsModel, DiagnosticsModelFacts, DiagnosticModelResource | bound State | In scope |
| [DiagnosticsSources.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsSources.swift) | 25 | DiagnosticsReadError, DiagnosticsSources | — | Supporting code |
| [DiagnosticsStorageReadings.swift](../../MobileHarness/Actions/Tree/Diagnostics/DiagnosticsStorageReadings.swift) | 34 | DiagnosticsStorage, DiagnosticsStorageFacts | bound State | In scope |

### Actions/Tree/Editor

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ArtifactService.swift](../../MobileHarness/Actions/Tree/Editor/ArtifactService.swift) | 1174 | ArtifactText, ArtifactCapability, ArtifactService | — | Review size |
| [ArtifactStreaming.swift](../../MobileHarness/Actions/Tree/Editor/ArtifactStreaming.swift) | 123 | ArtifactStreaming, ArtifactEditPreparation, Selection | — | Supporting code |
| [EditorActionApp.swift](../../MobileHarness/Actions/Tree/Editor/EditorActionApp.swift) | 205 | EditorStatePublication, EditorActionApp | Node, Action ×15, State ×4, bound State | In scope |
| [EditorAssembly.swift](../../MobileHarness/Actions/Tree/Editor/EditorAssembly.swift) | 62 | EditorAssembly | — | Supporting code |
| [WorkspaceDraftAccess.swift](../../MobileHarness/Actions/Tree/Editor/WorkspaceDraftAccess.swift) | 55 | WorkspaceDraftAccess, WorkspaceDraftSnapshot, WorkspaceDraftConflict | — | Supporting code |

### Actions/Tree/Editor/Files

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ArtifactContentParser.swift](../../MobileHarness/Actions/Tree/Editor/Files/ArtifactContentParser.swift) | 71 | ArtifactContentParser, Format | — | Supporting code |
| [ArtifactEditing.swift](../../MobileHarness/Actions/Tree/Editor/Files/ArtifactEditing.swift) | 292 | ArtifactCheckpoint, ArtifactEditing, Read | — | Supporting code |
| [ArtifactFiles.swift](../../MobileHarness/Actions/Tree/Editor/Files/ArtifactFiles.swift) | 92 | ArtifactFiles | Node, Action ×12, bound State | In scope |

### Actions/Tree/Editor/Presentation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [EditorPresentation.swift](../../MobileHarness/Actions/Tree/Editor/Presentation/EditorPresentation.swift) | 153 | EditorPresentation | — | Supporting code |
| [EditorWindow.swift](../../MobileHarness/Actions/Tree/Editor/Presentation/EditorWindow.swift) | 590 | EditorDocument, Replacement, EditorFileMenu | — | Supporting code |

### Actions/Tree/Editor/Workspace

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ArtifactExport.swift](../../MobileHarness/Actions/Tree/Editor/Workspace/ArtifactExport.swift) | 284 | ArtifactArchive, ArtifactExportService | — | Supporting code |
| [ArtifactWorkspace.swift](../../MobileHarness/Actions/Tree/Editor/Workspace/ArtifactWorkspace.swift) | 216 | ArtifactWorkspaceError, ArtifactDraft, ArtifactProject | — | Supporting code |
| [EditorRecovery.swift](../../MobileHarness/Actions/Tree/Editor/Workspace/EditorRecovery.swift) | 25 | EditorRecovery | — | Supporting code |
| [WorkspaceCatalog.swift](../../MobileHarness/Actions/Tree/Editor/Workspace/WorkspaceCatalog.swift) | 222 | WorkspaceCatalogView, WorkspaceCatalogError, WorkspaceCatalogReceipt | — | Supporting code |

### Actions/Tree/Expression

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ExpressionActionApp.swift](../../MobileHarness/Actions/Tree/Expression/ExpressionActionApp.swift) | 162 | ExpressionActionApp, ExpressionFacts | Node, Action ×4, State, bound State | In scope |
| [ExpressionCapabilities.swift](../../MobileHarness/Actions/Tree/Expression/ExpressionCapabilities.swift) | 14 | ExpressionPresentationCapability, LoadingExpressionPresentationCapability | — | Supporting code |
| [ExpressionPresentation.swift](../../MobileHarness/Actions/Tree/Expression/ExpressionPresentation.swift) | 58 | ExpressionPresentation | — | Supporting code |
| [ExpressionTypes.swift](../../MobileHarness/Actions/Tree/Expression/ExpressionTypes.swift) | 20 | UIActions, Emotion, ExpressionCleanupFailure | — | Supporting code |
| [EyeExpression.swift](../../MobileHarness/Actions/Tree/Expression/EyeExpression.swift) | 24 | EyeExpression | — | Supporting code |

### Actions/Tree/History

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [HistoryActionApp.swift](../../MobileHarness/Actions/Tree/History/HistoryActionApp.swift) | 103 | HistoryActionApp, UnavailableHistoryRead | Node, Action ×7, State, bound State | In scope |
| [HistoryAssembly.swift](../../MobileHarness/Actions/Tree/History/HistoryAssembly.swift) | 88 | HistoryAssembly, HistoryArchiveChanges | — | Supporting code |
| [HistoryCapabilities.swift](../../MobileHarness/Actions/Tree/History/HistoryCapabilities.swift) | 30 | HistoryConversationReference, HistoryQueryCapability, HistoryMutationCapability | — | Supporting code |
| [HistoryConversationCommands.swift](../../MobileHarness/Actions/Tree/History/HistoryConversationCommands.swift) | 92 | HistoryConversationCommands | — | Supporting code |
| [HistoryMutationService.swift](../../MobileHarness/Actions/Tree/History/HistoryMutationService.swift) | 133 | HistoryMutationService, HistoryTitleJobs | — | Supporting code |
| [HistoryPages.swift](../../MobileHarness/Actions/Tree/History/HistoryPages.swift) | 42 | HistoryPages, HistoryPage | — | Supporting code |
| [HistoryPresentationAdapter.swift](../../MobileHarness/Actions/Tree/History/HistoryPresentationAdapter.swift) | 37 | HistoryPresentationAdapter | — | Supporting code |
| [HistoryWorkflowBinding.swift](../../MobileHarness/Actions/Tree/History/HistoryWorkflowBinding.swift) | 35 | ConversationHistoryWorkflow | — | Supporting code |

### Actions/Tree/History/Presentation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ConversationHistoryView.swift](../../MobileHarness/Actions/Tree/History/Presentation/ConversationHistoryView.swift) | 1247 | AgentRecordDestination, ConversationHistoryView, AgentConversationHistoryList | — | Review size |
| [WriterRecordsView.swift](../../MobileHarness/Actions/Tree/History/Presentation/WriterRecordsView.swift) | 1099 | WriterRecordsView, WriterRecordPagingFooter, WriterDelegationsView | — | Review size |

### Actions/Tree/History/Reading

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [HistoryFullReadService.swift](../../MobileHarness/Actions/Tree/History/Reading/HistoryFullReadService.swift) | 22 | HistoryFullReadService | — | Supporting code |
| [HistoryQueryService.swift](../../MobileHarness/Actions/Tree/History/Reading/HistoryQueryService.swift) | 119 | HistoryQueryError, HistoryQueryService, Text | — | Supporting code |
| [HistoryReadAdapter.swift](../../MobileHarness/Actions/Tree/History/Reading/HistoryReadAdapter.swift) | 40 | HistoryReadAdapter | — | Supporting code |
| [HistoryReadRequest.swift](../../MobileHarness/Actions/Tree/History/Reading/HistoryReadRequest.swift) | 52 | HistoryReadQuery, HistoryReadResult, HistoryReadInvocation | — | Supporting code |
| [HistoryViewReadings.swift](../../MobileHarness/Actions/Tree/History/Reading/HistoryViewReadings.swift) | 30 | HistoryView, HistoryViewFacts | bound State | In scope |

### Actions/Tree/NexArm

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [NexArmActionApp.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmActionApp.swift) | 259 | NexArmActionApp | Node, Action ×14, State, bound State | In scope |
| [NexArmActionController.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmActionController.swift) | 573 | NexArmCompatibilityPolicy, NexArmCompatibility, NexArmMotionFailure | bound State | In scope |
| [NexArmActions.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmActions.swift) | 11 | NexArmActions | — | Supporting code |
| [NexArmBehaviorAdapter.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmBehaviorAdapter.swift) | 105 | NexArmBehaviorAdapter | — | Supporting code |
| [NexArmControlService.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmControlService.swift) | 1531 | NexArmControlOrigin, NexArmControlFailure, NexArmScanOwner | — | Review size |
| [NexArmRegistration.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmRegistration.swift) | 102 | NexArmRegistration | engine | In scope |
| [NexArmTypes.swift](../../MobileHarness/Actions/Tree/NexArm/NexArmTypes.swift) | 102 | NexArmActions, Gesture, GestureRequest | — | Supporting code |

### Actions/Tree/NexArm/Connection

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ArmConnectionReadings.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/ArmConnectionReadings.swift) | 55 | ArmConnection, ArmConnectionFacts, ArmMotionFacts | bound State | In scope |
| [BluetoothPresentation.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/BluetoothPresentation.swift) | 65 | BluetoothPresentation | — | Supporting code |
| [BluetoothRecovery.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/BluetoothRecovery.swift) | 36 | BluetoothRecoveryPolicy, BluetoothRecoveryCause, BluetoothRecoveryPresentation | — | Supporting code |
| [BluetoothWorkflow.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/BluetoothWorkflow.swift) | 173 | ActionsDeviceAccess, BluetoothWorkflow | — | Supporting code |
| [DeviceConnectionFacts.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/DeviceConnectionFacts.swift) | 99 | NexArmDeviceReference, NexArmManualAction, NexArmAvailability | — | Supporting code |
| [NexArmConnectionState.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/NexArmConnectionState.swift) | 26 | NexArmConnectionState | — | Supporting code |
| [NexArmDeviceAdapter.swift](../../MobileHarness/Actions/Tree/NexArm/Connection/NexArmDeviceAdapter.swift) | 98 | NexArmDeviceAdapter | — | Supporting code |

### Actions/Tree/NexArm/Motion

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ArmGesturesCommands.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/ArmGesturesCommands.swift) | 143 | ArmGestures | — | Supporting code |
| [NexArmAimCommand.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmAimCommand.swift) | 244 | NexArmAimCommand, Parameters, Proposal | — | Supporting code |
| [NexArmCompositeActions.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmCompositeActions.swift) | 201 | NexArmGesture, TestFrame, NexArmArmPlan | — | Supporting code |
| [NexArmJogPlanner.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmJogPlanner.swift) | 175 | NexArmJogPlanner, State, Proposal | — | Supporting code |
| [NexArmJogSession.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmJogSession.swift) | 11 | NexArmJogSession | — | Supporting code |
| [NexArmJointCommand.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmJointCommand.swift) | 122 | NexArmJointCommand, NexArmControlError, NexArmForearmLeveler | — | See retained uses |
| [NexArmManualCommands.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmManualCommands.swift) | 43 | NexArmManual | — | Supporting code |
| [NexArmMotionCommands.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmMotionCommands.swift) | 75 | NexArmMotion | — | Supporting code |
| [NexArmMotionPlan.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmMotionPlan.swift) | 56 | NexArmMotionPlan, Step | — | Supporting code |
| [NexArmMotorExecution.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmMotorExecution.swift) | 93 | NexArmMotorResult, Failure, Outcome | — | Supporting code |
| [NexArmMotorProfiles.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmMotorProfiles.swift) | 18 | NexArmMotionPlan.Step | — | Supporting code |
| [NexArmSimpleActions.swift](../../MobileHarness/Actions/Tree/NexArm/Motion/NexArmSimpleActions.swift) | 24 | NexArmSimpleActions | — | Supporting code |

### Actions/Tree/NexArm/Tracking

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [NexArmTrackingCommands.swift](../../MobileHarness/Actions/Tree/NexArm/Tracking/NexArmTrackingCommands.swift) | 39 | NexArmTracking, NexArmTrackingTargetError | — | Supporting code |
| [NexArmTrackingSession.swift](../../MobileHarness/Actions/Tree/NexArm/Tracking/NexArmTrackingSession.swift) | 17 | NexArmTrackingSession, Goal | — | Supporting code |
| `PoseObservation.swift` | 52 | VisionValidationError, PoseObservation, Joint | — | Supporting code |
| [PoseTrackingPolicy.swift](../../MobileHarness/Actions/Tree/NexArm/Tracking/PoseTrackingPolicy.swift) | 98 | PoseTrackingPolicy | — | Supporting code |

### Actions/Tree/Settings

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ChatDiagnosticWorkflow.swift](../../MobileHarness/Actions/Tree/Settings/ChatDiagnosticWorkflow.swift) | 30 | ChatDiagnosticWorkflow | — | Supporting code |
| [ModelMaintenancePorts.swift](../../MobileHarness/Actions/Tree/Settings/ModelMaintenancePorts.swift) | 46 | ModelSettingsChange, Role, ActionMaintenancePorts | — | Supporting code |
| [SettingsActionApp.swift](../../MobileHarness/Actions/Tree/Settings/SettingsActionApp.swift) | 76 | SettingsActionApp | Node, State ×2, bound State | In scope |
| [SettingsAssembly.swift](../../MobileHarness/Actions/Tree/Settings/SettingsAssembly.swift) | 131 | SettingsAssembly | — | Supporting code |
| [SettingsControls.swift](../../MobileHarness/Actions/Tree/Settings/SettingsControls.swift) | 52 | SettingsControls | — | Supporting code |
| [SettingsMenuView.swift](../../MobileHarness/Actions/Tree/Settings/SettingsMenuView.swift) | 103 | SettingsMenuView, BluetoothSymbol | — | Supporting code |
| [SettingsPages.swift](../../MobileHarness/Actions/Tree/Settings/SettingsPages.swift) | 120 | SettingsPageProviding, SettingsPages, SettingsPage | — | Supporting code |
| [SettingsSpeechCheckReadings.swift](../../MobileHarness/Actions/Tree/Settings/SettingsSpeechCheckReadings.swift) | 28 | SettingsSpeechCheck, SettingsSpeechCheckFacts | bound State | In scope |
| [SettingsViewReadings.swift](../../MobileHarness/Actions/Tree/Settings/SettingsViewReadings.swift) | 32 | SettingsView, SettingsViewFacts | bound State | In scope |

### Actions/Tree/Settings/Bluetooth

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [BluetoothConnectionCommands.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothConnectionCommands.swift) | 51 | BluetoothConnection, ScanResult | — | Supporting code |
| [BluetoothIndicatorCommands.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothIndicatorCommands.swift) | 23 | BluetoothIndicator | — | Supporting code |
| [BluetoothPresentationCapabilities.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothPresentationCapabilities.swift) | 8 | BluetoothPresentationPhase, BluetoothStatusPresentationCapability | — | Supporting code |
| [BluetoothSettingsView.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothSettingsView.swift) | 333 | BluetoothSettingsView, BluetoothArmDetailView, BluetoothMotorSlider | — | Supporting code |
| [BluetoothStatusPresenter.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothStatusPresenter.swift) | 28 | BluetoothStatusPresenter | — | Supporting code |
| [BluetoothViewReadings.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothViewReadings.swift) | 24 | BluetoothView, BluetoothViewFacts | bound State | In scope |
| [SettingsBluetooth.swift](../../MobileHarness/Actions/Tree/Settings/Bluetooth/SettingsBluetooth.swift) | 70 | SettingsBluetooth | Node, Action ×3, State, bound State | In scope |

### Actions/Tree/Settings/Models

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentBrainSettingsView.swift](../../MobileHarness/Actions/Tree/Settings/Models/AgentBrainSettingsView.swift) | 315 | AgentBrainSettingsView, Selection, ProviderModelPicker | — | Supporting code |
| [ModelResourceCapability.swift](../../MobileHarness/Actions/Tree/Settings/Models/ModelResourceCapability.swift) | 22 | ModelResourceCapability | — | Supporting code |
| [ModelResourceInventory.swift](../../MobileHarness/Actions/Tree/Settings/Models/ModelResourceInventory.swift) | 202 | ResourceModelGroup, ModelResourceFact, Phase | — | Supporting code |
| [ModelResourcePreferencesService.swift](../../MobileHarness/Actions/Tree/Settings/Models/ModelResourcePreferencesService.swift) | 274 | ModelResourcePreferences, CodingKeys, ModelResourcePreferenceError | — | Supporting code |
| [ModelResourcesView.swift](../../MobileHarness/Actions/Tree/Settings/Models/ModelResourcesView.swift) | 503 | ModelResourcesView, KeywordDetectionSettings, SpeechDetectionSettings | — | Supporting code |
| [ResourceModelsCommands.swift](../../MobileHarness/Actions/Tree/Settings/Models/ResourceModelsCommands.swift) | 149 | ResourceModels | — | Supporting code |
| [SettingsModelResourcesAdapter.swift](../../MobileHarness/Actions/Tree/Settings/Models/SettingsModelResourcesAdapter.swift) | 206 | SettingsModelResourcesAdapter, ModelResourceCapabilityAdapter | — | Supporting code |
| [SettingsModels.swift](../../MobileHarness/Actions/Tree/Settings/Models/SettingsModels.swift) | 100 | SettingsModels | Node, Action ×7, State ×2, bound State | In scope |
| [SettingsResourcesViewReadings.swift](../../MobileHarness/Actions/Tree/Settings/Models/SettingsResourcesViewReadings.swift) | 30 | SettingsResourcesView, SettingsResourcesViewFacts | bound State | In scope |
| [WakeNameSettings.swift](../../MobileHarness/Actions/Tree/Settings/Models/WakeNameSettings.swift) | 349 | WakeNameSettings, WakeNameEditor | — | Supporting code |

### Actions/Tree/Settings/Provider

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [LanguageModelSettingsView.swift](../../MobileHarness/Actions/Tree/Settings/Provider/LanguageModelSettingsView.swift) | 271 | LanguageModelSettingsView, ProviderEditorView | — | Supporting code |
| [ProviderConfigurationCommands.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderConfigurationCommands.swift) | 54 | ProviderConfiguration | — | Supporting code |
| [ProviderDiscovery.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderDiscovery.swift) | 42 | ProviderDiscoveryError, ProviderDiscoveryCapability, ProviderModelList | — | Supporting code |
| [ProviderDiscoveryRequests.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderDiscoveryRequests.swift) | 65 | ProviderDiscoveryRequests, Entry | — | Supporting code |
| [ProviderHostPorts.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderHostPorts.swift) | 69 | ProviderSettings, ProviderDiscoveryConfiguration, ProviderSettingsStaging | — | Supporting code |
| [ProviderSettingsRequests.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderSettingsRequests.swift) | 128 | ConfirmedProvider, ProviderSettingsCapability, ProviderSettingsRequests | — | Supporting code |
| [ProviderSettingsService.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderSettingsService.swift) | 273 | ProviderSettingsError, ProviderSettingsPersistence, ProviderSettingsRuntime | — | Supporting code |
| [ProviderSettingsStore.swift](../../MobileHarness/Actions/Tree/Settings/Provider/ProviderSettingsStore.swift) | 153 | ProviderCredentialStorage, UserSettingsDocument, CloudRecord | — | Supporting code |
| [SettingsCredentialAdapter.swift](../../MobileHarness/Actions/Tree/Settings/Provider/SettingsCredentialAdapter.swift) | 39 | SettingsCredentialAdapter | — | Supporting code |
| [SettingsProvider.swift](../../MobileHarness/Actions/Tree/Settings/Provider/SettingsProvider.swift) | 38 | SettingsProvider | Node, Action ×3, State, bound State | In scope |
| [SettingsProviderAdapter.swift](../../MobileHarness/Actions/Tree/Settings/Provider/SettingsProviderAdapter.swift) | 62 | SettingsProviderAdapter | — | Supporting code |
| [WelcomeProviderView.swift](../../MobileHarness/Actions/Tree/Settings/Provider/WelcomeProviderView.swift) | 151 | SettingsWelcomeOverlay, WelcomeProviderView | — | Supporting code |

### Actions/Tree/Speech

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ListeningActivationFeedback.swift](../../MobileHarness/Actions/Tree/Speech/ListeningActivationFeedback.swift) | 112 | ListeningActivationFeedback, Failure, ListeningFeedbackStart | engine | In scope |
| [SpeakingPolicyTransition.swift](../../MobileHarness/Actions/Tree/Speech/SpeakingPolicyTransition.swift) | 22 | SpeakingPolicyTransition | — | Supporting code |
| [SpeechActionApp.swift](../../MobileHarness/Actions/Tree/Speech/SpeechActionApp.swift) | 252 | SpeechStatus, SpeechEventNodes, SpeechRuntime | Node, Action ×5, State ×3, Event ×3, publish, engine, bound State, bound Event, speech input | In scope |
| [SpeechAssembly.swift](../../MobileHarness/Actions/Tree/Speech/SpeechAssembly.swift) | 108 | ActionsVoiceHost, ActionsVoiceExecution, SpeechAssembly | — | Supporting code |
| [SpeechCapabilities.swift](../../MobileHarness/Actions/Tree/Speech/SpeechCapabilities.swift) | 24 | SpeechListeningCapability, SpeechListeningGestureCapability | — | Supporting code |
| [SpeechDiagnosticWorkflow.swift](../../MobileHarness/Actions/Tree/Speech/SpeechDiagnosticWorkflow.swift) | 160 | SpeechDiagnosticWorkflow | — | Supporting code |
| [SpeechExecutionEndpoint.swift](../../MobileHarness/Actions/Tree/Speech/SpeechExecutionEndpoint.swift) | 76 | SpeechExecutionEndpoint | speech input | In scope |
| [SpeechListenerCommands.swift](../../MobileHarness/Actions/Tree/Speech/SpeechListenerCommands.swift) | 77 | SpeechListener, SpeechListeningOperation | — | Supporting code |
| [SpeechTypes.swift](../../MobileHarness/Actions/Tree/Speech/SpeechTypes.swift) | 48 | SpeechActions, ListeningPolicy, ListeningFeedback | — | Supporting code |
| [VoiceNativeEffects.swift](../../MobileHarness/Actions/Tree/Speech/VoiceNativeEffects.swift) | 139 | VoiceNativeEffects | — | Supporting code |
| [VoiceOutputHandling.swift](../../MobileHarness/Actions/Tree/Speech/VoiceOutputHandling.swift) | 35 | SpeechPlaybackSource, VoiceOutputHandling | — | Supporting code |
| [VoicePerceptionHandling.swift](../../MobileHarness/Actions/Tree/Speech/VoicePerceptionHandling.swift) | 23 | VoicePerceptionHandling | — | Supporting code |
| [VoicePresentationHandling.swift](../../MobileHarness/Actions/Tree/Speech/VoicePresentationHandling.swift) | 13 | VoicePresentationHandling | — | Supporting code |
| [VoiceSessionConnections.swift](../../MobileHarness/Actions/Tree/Speech/VoiceSessionConnections.swift) | 26 | VoiceSessionConnections | — | Supporting code |
| [VoiceSessionCoordinator.swift](../../MobileHarness/Actions/Tree/Speech/VoiceSessionCoordinator.swift) | 1067 | VoiceCaptureRecovery, Failure, VoiceRecordingAudioHandoff | — | Review size |

### Actions/Tree/Speech/Detection

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AudioDetectionCapabilities.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionCapabilities.swift) | 13 | AudioDetectionCapability, AudioDetectionObservation, AudioDetectionConnections | — | Supporting code |
| [AudioDetectionError.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionError.swift) | 19 | AudioDetectionError | — | Supporting code |
| [AudioDetectionExecution.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionExecution.swift) | 220 | AudioDetectionExecution, AudioDetectionPrepared, AudioDetectionScope | — | Supporting code |
| [AudioDetectionPresentation.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionPresentation.swift) | 127 | AudioDetectionPresentation | — | Supporting code |
| [AudioDetectionReadiness.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionReadiness.swift) | 45 | AudioDetectionReadiness, State | — | Supporting code |
| [AudioDetectionSection.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionSection.swift) | 289 | AudioDetectionSection, KeywordDetectionControls, InterruptionKeywordEditor | — | Supporting code |
| [AudioDetectionSession.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioDetectionSession.swift) | 48 | AudioDetectionSession | — | Supporting code |
| [AudioFrameFloat32.swift](../../MobileHarness/Actions/Tree/Speech/Detection/AudioFrameFloat32.swift) | 25 | AudioFrame | — | Supporting code |
| [DetectionConnections.swift](../../MobileHarness/Actions/Tree/Speech/Detection/DetectionConnections.swift) | 40 | AudioDetectionPerception, DetectionObservation, DetectionConnections | — | Supporting code |
| [SoundSourceEstimator.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SoundSourceEstimator.swift) | 75 | SoundSourceEstimator | — | Supporting code |
| [SpeechBoundaryPolicy.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechBoundaryPolicy.swift) | 238 | SpeechLevelAdmission, Gates, SpeechBoundaryPolicy | — | Supporting code |
| [SpeechCapture.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechCapture.swift) | 259 | MicrophoneObservation, SpeechInputSession | speech input | In scope |
| [SpeechDetectionReadings.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechDetectionReadings.swift) | 226 | SpeechDetection, SpeechDetectionFacts, SpeechActivityReading | Node, Action ×3, State ×5, Event ×9, publish, bound State | In scope |
| [SpeechEnergyBands.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechEnergyBands.swift) | 48 | SpeechEnergyBands | — | Supporting code |
| [SpeechInput.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechInput.swift) | 171 | SpeechPhase, SpeechVocabulary, Keyword | speech input | In scope |
| [SpeechInputProcessing.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechInputProcessing.swift) | 429 | SpeechInputSession | publish, speech input | In scope |
| [SpeechInputSession.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechInputSession.swift) | 550 | SpeechInputSession, Lifecycle, Mode | publish, speech input | In scope |
| [SpeechKeywordDetection.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechKeywordDetection.swift) | 185 | SpeechInputSession | publish, speech input | In scope |
| [SpeechKeywordProbe.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechKeywordProbe.swift) | 228 | SpeechKeywordProbe, Hit, Packet | — | Supporting code |
| [SpeechObservations.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechObservations.swift) | 142 | SpeechSignalClock, SpeechActivity, Kind | — | Supporting code |
| [SpeechPCMPreparation.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechPCMPreparation.swift) | 94 | SpeechPCMPreparation | — | Supporting code |
| [SpeechRecognitionPipeline.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechRecognitionPipeline.swift) | 123 | SpeechRecognitionPipeline, Observation, Endpoint | — | Supporting code |
| [SpeechRecognitionTurn.swift](../../MobileHarness/Actions/Tree/Speech/Detection/SpeechRecognitionTurn.swift) | 239 | SpeechRecognitionTurn, TranscriptAccumulator | — | Supporting code |
| [VoiceActivitySegmenter.swift](../../MobileHarness/Actions/Tree/Speech/Detection/VoiceActivitySegmenter.swift) | 209 | VoiceSegmentation, Window, VoiceActivitySegmenter | — | Supporting code |
| [WakeNameProfile.swift](../../MobileHarness/Actions/Tree/Speech/Detection/WakeNameProfile.swift) | 480 | WakeNameAlignment, WakeNameFailure, WakeNameProfile | — | Supporting code |

### Actions/Tree/Speech/Playback

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AudioCache.swift](../../MobileHarness/Actions/Tree/Speech/Playback/AudioCache.swift) | 134 | SpeechFailureSink, AudioCache, Owner | — | Supporting code |
| [AudioFrame.swift](../../MobileHarness/Actions/Tree/Speech/Playback/AudioFrame.swift) | 38 | SpeechPCMFormat, Encoding, SpeechPCMFrame | — | Supporting code |
| [AudioStream.swift](../../MobileHarness/Actions/Tree/Speech/Playback/AudioStream.swift) | 113 | AudioCacheError, AudioStream | — | Supporting code |
| [SpeechFrameProducer.swift](../../MobileHarness/Actions/Tree/Speech/Playback/SpeechFrameProducer.swift) | 66 | SpeechFrameProducer | — | Supporting code |
| [SpeechPlayback.swift](../../MobileHarness/Actions/Tree/Speech/Playback/SpeechPlayback.swift) | 68 | SpeechPlaybackCapability, SpeechPlayback | — | Supporting code |
| [SpeechPlayerCommands.swift](../../MobileHarness/Actions/Tree/Speech/Playback/SpeechPlayerCommands.swift) | 209 | SpeechPlayer, SpeechPlaybackOperation, SpeechPlaybackExecution | Node, Action ×2, State ×2, Event ×6, publish | In scope |
| [SpeechSynthesisQueue.swift](../../MobileHarness/Actions/Tree/Speech/Playback/SpeechSynthesisQueue.swift) | 330 | SpeechReplySession, SpeechQueueError, SpeechSynthesisQueue | speech input | In scope |

### Actions/Tree/Speech/Recognition

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [SpeechRecognitionNode.swift](../../MobileHarness/Actions/Tree/Speech/Recognition/SpeechRecognitionNode.swift) | 139 | RecognitionIdentity, RecognitionText, RecognitionFailure | Node, Action ×3, State ×2, Event ×6, publish | In scope |

### Actions/Tree/Speech/Synthesis

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [SpeechSynthesisNode.swift](../../MobileHarness/Actions/Tree/Speech/Synthesis/SpeechSynthesisNode.swift) | 118 | SynthesisIdentity, SynthesisProgress, SynthesisFailure | Node, Action ×4, State, Event ×7, publish | In scope |

### Actions/Tree/Task

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ForegroundTaskAccess.swift](../../MobileHarness/Actions/Tree/Task/ForegroundTaskAccess.swift) | 23 | ForegroundTaskSnapshot, ForegroundTaskAccess | — | Supporting code |
| [ForegroundTaskJournal.swift](../../MobileHarness/Actions/Tree/Task/ForegroundTaskJournal.swift) | 208 | ForegroundTaskError, ForegroundTaskJournal, TaskRecord | — | Supporting code |
| [ForegroundTaskTransition.swift](../../MobileHarness/Actions/Tree/Task/ForegroundTaskTransition.swift) | 25 | ForegroundTaskTransition, Failure | — | Supporting code |
| [TaskActionApp.swift](../../MobileHarness/Actions/Tree/Task/TaskActionApp.swift) | 56 | TaskActionApp | Node, Action ×2, State, bound State | In scope |

### Actions/Tree/UI

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [HomeWindowsCommands.swift](../../MobileHarness/Actions/Tree/UI/HomeWindowsCommands.swift) | 118 | HomeWindows | — | Supporting code |
| [PresentationInteraction.swift](../../MobileHarness/Actions/Tree/UI/PresentationInteraction.swift) | 264 | PresentationInteractionFailure, PresentationInteraction, Receipt | — | Supporting code |
| [PresentationSnapshotsReadings.swift](../../MobileHarness/Actions/Tree/UI/PresentationSnapshotsReadings.swift) | 105 | UIObservation, PresentationSnapshots, WindowInfo | bound State | In scope |
| [UIActionApp.swift](../../MobileHarness/Actions/Tree/UI/UIActionApp.swift) | 152 | UIActionApp | Node, Action ×8, State ×3, bound State | In scope |
| [WindowCapabilities.swift](../../MobileHarness/Actions/Tree/UI/WindowCapabilities.swift) | 17 | UIActions, PresentationError, WindowOperation | — | Supporting code |
| [WindowExecutionService.swift](../../MobileHarness/Actions/Tree/UI/WindowExecutionService.swift) | 142 | WindowContentLifecycle, WindowExecutionService, Operation | — | Supporting code |

### Actions/Tree/UI/Island

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [IslandActivitiesCommands.swift](../../MobileHarness/Actions/Tree/UI/Island/IslandActivitiesCommands.swift) | 262 | IslandActivities, IslandSize, IslandCommand | bound State | In scope |
| [UIIsland.swift](../../MobileHarness/Actions/Tree/UI/Island/UIIsland.swift) | 42 | UIIsland | Node, Action ×3, State, bound State | In scope |

### Actions/Tree/UI/Navigation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [UINavigationObservation.swift](../../MobileHarness/Actions/Tree/UI/Navigation/UINavigationObservation.swift) | 39 | UINavigationObservation, NavigationFacts | Node, State, bound State | In scope |

### Actions/Tree/UI/Toast

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [HomeNoticesCommands.swift](../../MobileHarness/Actions/Tree/UI/Toast/HomeNoticesCommands.swift) | 58 | HomeNotices, ToastInfo | — | Supporting code |
| [UIToast.swift](../../MobileHarness/Actions/Tree/UI/Toast/UIToast.swift) | 30 | UIToast | Node, Action ×3, State, bound State | In scope |

### Actions/Tree/Vim

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [VimActionApp.swift](../../MobileHarness/Actions/Tree/Vim/VimActionApp.swift) | 238 | VimStatePublication, VimActionApp | Node, Action ×30, State ×2, bound State | In scope |
| [VimAssembly.swift](../../MobileHarness/Actions/Tree/Vim/VimAssembly.swift) | 27 | VimAssembly | — | Supporting code |
| [VimObservation.swift](../../MobileHarness/Actions/Tree/Vim/VimObservation.swift) | 392 | VimPositionFacts, VimBufferFacts, VimSelectionFacts | — | Supporting code |
| [VimService.swift](../../MobileHarness/Actions/Tree/Vim/VimService.swift) | 737 | VimSurfaceKey, VimSurfaceChange, VimService | — | Supporting code |
| [VimSession.swift](../../MobileHarness/Actions/Tree/Vim/VimSession.swift) | 179 | VimReferenceTarget, VimInsertTransaction, VimReadReference | — | Supporting code |

### Actions/Tree/Vim/Engine

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [VimEditing.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimEditing.swift) | 825 | VimOperator, VimMachine | — | Supporting code |
| [VimExCommands.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimExCommands.swift) | 875 | VimMachine, VimExParser | — | Supporting code |
| [VimInsert.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimInsert.swift) | 259 | VimInsertSession, VimMachine | — | Supporting code |
| [VimKeys.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimKeys.swift) | 249 | VimKey, VimKeyNotation, VimError | — | Supporting code |
| [VimLayout.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimLayout.swift) | 428 | VimPaths, VimMachine, Frame | — | Supporting code |
| [VimMachine.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimMachine.swift) | 589 | VimMachine | — | Supporting code |
| [VimModels.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimModels.swift) | 158 | VimMode, VimSplitOrientation, VimLayoutNode | — | Supporting code |
| [VimNavigation.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimNavigation.swift) | 793 | VimMotion, Kind, VimRange | — | Supporting code |
| [VimPattern.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimPattern.swift) | 418 | VimPattern, Match, VimPatternTranslator | — | Supporting code |
| [VimText.swift](../../MobileHarness/Actions/Tree/Vim/Engine/VimText.swift) | 215 | VimPosition, VimMark, VimRegisterKind | — | Supporting code |

### Actions/Tree/Vim/Files

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [VimFileSearch.swift](../../MobileHarness/Actions/Tree/Vim/Files/VimFileSearch.swift) | 101 | VimFileSearch, Result | — | Supporting code |
| [VimFileTree.swift](../../MobileHarness/Actions/Tree/Vim/Files/VimFileTree.swift) | 441 | VimService, AnyEncodable | — | Supporting code |
| [VimFiles.swift](../../MobileHarness/Actions/Tree/Vim/Files/VimFiles.swift) | 114 | VimFiles | Node, Action ×13, State, bound State | In scope |

### Actions/Tree/Vim/Presentation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [VimPresentation.swift](../../MobileHarness/Actions/Tree/Vim/Presentation/VimPresentation.swift) | 144 | VimWindowDirectory, VimPresentation | — | Supporting code |
| [VimSurfaceModel.swift](../../MobileHarness/Actions/Tree/Vim/Presentation/VimSurfaceModel.swift) | 215 | VimHighlight, VimPaneSnapshot, VimTabSnapshot | — | Supporting code |
| [VimWindow.swift](../../MobileHarness/Actions/Tree/Vim/Presentation/VimWindow.swift) | 212 | VimWindow, VimLayoutView, VimTextView | — | Supporting code |

### Actions/Tree/Web

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [BrowserPageCommands.swift](../../MobileHarness/Actions/Tree/Web/BrowserPageCommands.swift) | 34 | WebCapability, BrowserPage | — | Supporting code |
| [WebActionApp.swift](../../MobileHarness/Actions/Tree/Web/WebActionApp.swift) | 159 | WebActionApp | Node, Action ×9, State ×3, bound State | In scope |
| [WebAssembly.swift](../../MobileHarness/Actions/Tree/Web/WebAssembly.swift) | 53 | WebAssembly, WebExecutionService | — | Supporting code |
| [WebExecutionService.swift](../../MobileHarness/Actions/Tree/Web/WebExecutionService.swift) | 302 | WebScreenshotImage, WebExecutionService, Screenshot | bound State | In scope |
| [WebViewReadings.swift](../../MobileHarness/Actions/Tree/Web/WebViewReadings.swift) | 47 | WebView, WebViewFacts, WebViewPage | bound State | In scope |
| [WorkspaceRenderCommands.swift](../../MobileHarness/Actions/Tree/Web/WorkspaceRenderCommands.swift) | 596 | WebWorkspaceFacts, WorkspaceRendering, WorkspaceRenderSource | — | Supporting code |

## Agents inventory

230 Swift sources. Paths below are relative to MobileHarness.

### Agents

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentContainer.swift](../../MobileHarness/Agents/AgentContainer.swift) | 535 | AgentContainer | mapping | In scope |
| [AgentContracts.swift](../../MobileHarness/Agents/AgentContracts.swift) | 389 | AgentID, UserTextInput, NewConversationRequest | — | Supporting code |
| [AgentFailure.swift](../../MobileHarness/Agents/AgentFailure.swift) | 63 | AgentFailure, Code, Source | — | Supporting code |
| [AgentHostBindings.swift](../../MobileHarness/Agents/AgentHostBindings.swift) | 149 | AgentCameraAccess, AgentDeviceAccess, AgentVoiceLifecycle | mapping | In scope |
| [AgentRepositories.swift](../../MobileHarness/Agents/AgentRepositories.swift) | 38 | AgentRepositories | — | Supporting code |
| [AgentRoleActivity.swift](../../MobileHarness/Agents/AgentRoleActivity.swift) | 9 | AgentRoleActivity | — | Supporting code |
| [AgentRuntime.swift](../../MobileHarness/Agents/AgentRuntime.swift) | 483 | AgentExecutionPreparation, AgentExecutionBinding, AgentRuntime | engine, peer, mapping | In scope |
| [AgentRuntimePorts.swift](../../MobileHarness/Agents/AgentRuntimePorts.swift) | 60 | AgentRuntimeConfiguration, AgentRuntimePorts, AgentObservationSession | engine, peer | Revised |

### Agents/ApplicationControl

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ApplicationControlAgent.swift](../../MobileHarness/Agents/ApplicationControl/ApplicationControlAgent.swift) | 376 | ApplicationControlAgent | generated, Tool, mapping | In scope |
| [ApplicationControlContainer.swift](../../MobileHarness/Agents/ApplicationControl/ApplicationControlContainer.swift) | 116 | ApplicationControlContainer | — | Supporting code |
| [ApplicationControlContextState.swift](../../MobileHarness/Agents/ApplicationControl/ApplicationControlContextState.swift) | 28 | ApplicationControlContextState | — | Supporting code |
| [ApplicationControlExecutionSession.swift](../../MobileHarness/Agents/ApplicationControl/ApplicationControlExecutionSession.swift) | 131 | ApplicationControlExecutionSession, ApplicationControlIntentFailure, ProviderIntentFailure | Tool | In scope |

### Agents/ApplicationControl/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ApplicationControlAdmission.swift](../../MobileHarness/Agents/ApplicationControl/Input/ApplicationControlAdmission.swift) | 56 | ApplicationControlAgent | — | Supporting code |
| [ApplicationControlInputs.swift](../../MobileHarness/Agents/ApplicationControl/Input/ApplicationControlInputs.swift) | 80 | ApplicationEnvironmentSnapshot, AppEnvironmentFact, Category | — | Supporting code |
| [ApplicationControlSignalSelection.swift](../../MobileHarness/Agents/ApplicationControl/Input/ApplicationControlSignalSelection.swift) | 34 | ApplicationControlSignalPreprocessor, ApplicationControlContextBuilder, Request | — | Supporting code |
| [ApplicationControlUI.swift](../../MobileHarness/Agents/ApplicationControl/Input/ApplicationControlUI.swift) | 259 | ApplicationControlAgent, HistoryReadWork, DeviceScanResult | generated, Tool | In scope |
| [ApplicationEnvironmentInputs.swift](../../MobileHarness/Agents/ApplicationControl/Input/ApplicationEnvironmentInputs.swift) | 52 | ApplicationEnvironmentInputs | — | Supporting code |
| [ModelResourceInputs.swift](../../MobileHarness/Agents/ApplicationControl/Input/ModelResourceInputs.swift) | 64 | ModelResourceIntent, AgentMessage | — | Supporting code |
| [ProviderInputs.swift](../../MobileHarness/Agents/ApplicationControl/Input/ProviderInputs.swift) | 45 | ProviderDiscoveryIntent, AgentMessage, ProviderSettingsIntent | — | Supporting code |
| [ResourceObservationSession.swift](../../MobileHarness/Agents/ApplicationControl/Input/ResourceObservationSession.swift) | 62 | ResourceObservationSession | — | Supporting code |

### Agents/ApplicationControl/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ApplicationControlDispatch.swift](../../MobileHarness/Agents/ApplicationControl/Output/ApplicationControlDispatch.swift) | 55 | ApplicationControlAgent | Tool | In scope |
| [ApplicationControlFunctions.swift](../../MobileHarness/Agents/ApplicationControl/Output/ApplicationControlFunctions.swift) | 30 | ApplicationControlFunctions | generated | In scope |

### Agents/ApplicationControl/Workflow

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ApplicationCommandExecution.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationCommandExecution.swift) | 101 | ApplicationControlAgent, UICommandFailure | Tool | In scope |
| [ApplicationControlPolicy.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationControlPolicy.swift) | 111 | ApplicationControlResourcePolicy, PreferenceValue, ApplicationControlFailurePolicy | — | Supporting code |
| [ApplicationControlRequests.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationControlRequests.swift) | 179 | ApplicationControlAgent | generated, Tool | In scope |
| [ApplicationDeviceWorkflow.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationDeviceWorkflow.swift) | 104 | ApplicationControlAgent | generated, Tool | In scope |
| [ApplicationDiagnosticPresentation.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationDiagnosticPresentation.swift) | 72 | ApplicationControlAgent | — | Supporting code |
| [ApplicationSettingsRequests.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationSettingsRequests.swift) | 172 | ApplicationControlAgent | generated, Tool | In scope |
| [ApplicationSettingsSignals.swift](../../MobileHarness/Agents/ApplicationControl/Workflow/ApplicationSettingsSignals.swift) | 114 | ApplicationControlAgent | generated, Tool | In scope |

### Agents/Assistant

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AssistantActionBindings.swift](../../MobileHarness/Agents/Assistant/AssistantActionBindings.swift) | 110 | AssistantActionBindings, AssistantChatWorker | — | Supporting code |
| [AssistantAgent.swift](../../MobileHarness/Agents/Assistant/AssistantAgent.swift) | 6 | AssistantAgent | — | Supporting code |
| [AssistantContainer.swift](../../MobileHarness/Agents/Assistant/AssistantContainer.swift) | 44 | AssistantContainer | — | Supporting code |
| [AssistantContextState.swift](../../MobileHarness/Agents/Assistant/AssistantContextState.swift) | 47 | AssistantContextState, CodingKeys | mapping | In scope |
| [AssistantExecutionSession.swift](../../MobileHarness/Agents/Assistant/AssistantExecutionSession.swift) | 268 | AssistantExecutionSession | Tool | In scope |

### Agents/Assistant/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AssistantChatInput.swift](../../MobileHarness/Agents/Assistant/Input/AssistantChatInput.swift) | 678 | InterruptionKeywordPolicy, AssistantChatWorker, InputArrival | generated, Action token | In scope |
| [AssistantHostSessionControl.swift](../../MobileHarness/Agents/Assistant/Input/AssistantHostSessionControl.swift) | 139 | AssistantChatWorker | — | Supporting code |
| [AssistantInputBatch.swift](../../MobileHarness/Agents/Assistant/Input/AssistantInputBatch.swift) | 128 | AssistantInputMessage, Role, CodingKeys | — | Supporting code |
| [AssistantInputDecision.swift](../../MobileHarness/Agents/Assistant/Input/AssistantInputDecision.swift) | 663 | InputDecisionOutcome, Route, Failure | — | Supporting code |
| [AssistantInterrupt.swift](../../MobileHarness/Agents/Assistant/Input/AssistantInterrupt.swift) | 28 | AssistantInterrupt, Target, AssistantInterruptResult | — | Supporting code |
| [AssistantPeerObservations.swift](../../MobileHarness/Agents/Assistant/Input/AssistantPeerObservations.swift) | 52 | AssistantChatWorker | — | Supporting code |
| [AssistantSignalAdmission.swift](../../MobileHarness/Agents/Assistant/Input/AssistantSignalAdmission.swift) | 51 | AssistantChatWorker | — | Supporting code |
| [AssistantSignalPreprocessor.swift](../../MobileHarness/Agents/Assistant/Input/AssistantSignalPreprocessor.swift) | 20 | AssistantSignalPreprocessor, AssistantContextState | — | Supporting code |
| [AssistantSpeakingPolicy.swift](../../MobileHarness/Agents/Assistant/Input/AssistantSpeakingPolicy.swift) | 56 | AssistantChatWorker | State key | In scope |
| [AssistantSpeechFinalInput.swift](../../MobileHarness/Agents/Assistant/Input/AssistantSpeechFinalInput.swift) | 98 | AssistantChatWorker | — | Supporting code |
| [AssistantSpeechInterruption.swift](../../MobileHarness/Agents/Assistant/Input/AssistantSpeechInterruption.swift) | 758 | AssistantChatWorker, WakeAcknowledgement, SpeechInterruptionHistory | Tool | In scope |
| [ListeningControl.swift](../../MobileHarness/Agents/Assistant/Input/ListeningControl.swift) | 21 | AssistantSpeakingSource, ListeningControlling | — | Supporting code |
| [ListeningCoordinator.swift](../../MobileHarness/Agents/Assistant/Input/ListeningCoordinator.swift) | 169 | ListeningCoordinator, State, Enable | — | Supporting code |
| [QuietExitJudge.swift](../../MobileHarness/Agents/Assistant/Input/QuietExitJudge.swift) | 72 | QuietJudgement, Decision, QuietExitJudge | — | Supporting code |

### Agents/Assistant/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| `AssistantActionContext.swift` | 77 | AssistantChatWorker | Action token, mapping | In scope |
| [AssistantChatEmission.swift](../../MobileHarness/Agents/Assistant/Output/AssistantChatEmission.swift) | 576 | AssistantChatWorker | generated, Tool, Action token, scheduled emit ×2 | In scope |
| [AssistantGenerationTransport.swift](../../MobileHarness/Agents/Assistant/Output/AssistantGenerationTransport.swift) | 279 | AssistantGenerationTransport, Input | Tool, Action token, peer | Revised |
| [AssistantSpeechOutput.swift](../../MobileHarness/Agents/Assistant/Output/AssistantSpeechOutput.swift) | 89 | AssistantSpeechOutput, Snapshot, AssistantSpeechProducing | — | Supporting code |
| [AssistantToolReceipts.swift](../../MobileHarness/Agents/Assistant/Output/AssistantToolReceipts.swift) | 48 | AssistantChatWorker | Tool | In scope |
| [SpeechPlaybackFailure.swift](../../MobileHarness/Agents/Assistant/Output/SpeechPlaybackFailure.swift) | 34 | SpeechPlaybackFailure, Failure | — | Supporting code |

### Agents/Assistant/Trigger

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AssistantTriggerAdmission.swift](../../MobileHarness/Agents/Assistant/Trigger/AssistantTriggerAdmission.swift) | 31 | AssistantChatWorker | — | Supporting code |

### Agents/Assistant/Workflow

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AssistantChatContext.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatContext.swift) | 180 | AssistantChatState, AssistantHistoryContext, AssistantChatObservation | mapping | In scope |
| [AssistantChatGeneration.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatGeneration.swift) | 633 | AssistantChatWorker | mapping | In scope |
| [AssistantChatLifecycle.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatLifecycle.swift) | 234 | AssistantChatWorker | — | Supporting code |
| [AssistantChatPeerEvents.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatPeerEvents.swift) | 216 | AssistantChatWorker | — | Supporting code |
| [AssistantChatRoundFeedback.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatRoundFeedback.swift) | 411 | AssistantChatWorker, HistoryImageReference, HistoryRequestMessage | mapping | In scope |
| [AssistantChatTaskCommunication.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatTaskCommunication.swift) | 364 | AssistantChatWorker | — | Supporting code |
| [AssistantChatWorker.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatWorker.swift) | 615 | AssistantChatRoundFailure, AssistantChatWorker, TrackedTask | generated, Tool, Action token, mapping | Revised |
| [AssistantConversationPersistence.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantConversationPersistence.swift) | 127 | AssistantConversationStorage, AssistantChatWorker | — | Revised |
| [AssistantHistoryProjection.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantHistoryProjection.swift) | 174 | AssistantHistoryProjection, AssistantChatRequestBuilder, Request | — | Supporting code |
| [AssistantModelContext.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantModelContext.swift) | 87 | AssistantContextState | mapping | In scope |
| [AssistantSessionControl.swift](../../MobileHarness/Agents/Assistant/Workflow/AssistantSessionControl.swift) | 5 | AssistantSessionControl | — | Supporting code |
| [ForegroundTaskLifecycle.swift](../../MobileHarness/Agents/Assistant/Workflow/ForegroundTaskLifecycle.swift) | 121 | AssistantChatWorker | — | Supporting code |

### Agents/Memory

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [MemoryAgent.swift](../../MobileHarness/Agents/Memory/MemoryAgent.swift) | 188 | MemoryAgent, MemoryContextState | Tool, mapping | In scope |
| [MemoryContainer.swift](../../MobileHarness/Agents/Memory/MemoryContainer.swift) | 51 | MemoryContainer | — | Supporting code |
| [MemoryExecutionSession.swift](../../MobileHarness/Agents/Memory/MemoryExecutionSession.swift) | 116 | MemoryExecutionSession, HistoryIntentFailure | Tool | In scope |

### Agents/Memory/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [HistoryInputAdmission.swift](../../MobileHarness/Agents/Memory/Input/HistoryInputAdmission.swift) | 54 | MemoryContextState, MemorySignalPreprocessor, MemoryContextBuilder | — | Supporting code |
| [MemoryHistoryIntent.swift](../../MobileHarness/Agents/Memory/Input/MemoryHistoryIntent.swift) | 56 | MemoryHistoryIntent, AgentMessage | — | Supporting code |

### Agents/Memory/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [HistoryOutputDispatch.swift](../../MobileHarness/Agents/Memory/Output/HistoryOutputDispatch.swift) | 35 | MemoryAgent | Tool | In scope |

### Agents/Memory/Workflow

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ConversationTitleGenerator.swift](../../MobileHarness/Agents/Memory/Workflow/ConversationTitleGenerator.swift) | 160 | ConversationTitleGenerator, TitleRequestJournal, AgentPrompts | Tool | In scope |
| [HistoryRequestExecution.swift](../../MobileHarness/Agents/Memory/Workflow/HistoryRequestExecution.swift) | 43 | MemoryAgent | — | Supporting code |
| [MemoryHistoryWorkflow.swift](../../MobileHarness/Agents/Memory/Workflow/MemoryHistoryWorkflow.swift) | 136 | MemoryHistoryWorkflow, StepOutput, Step | generated, Tool, mapping | In scope |
| [MemoryRequestWorkflow.swift](../../MobileHarness/Agents/Memory/Workflow/MemoryRequestWorkflow.swift) | 100 | MemoryAgent | — | Supporting code |

### Agents/SpeechPerception

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AudioDetectionAgentSession.swift](../../MobileHarness/Agents/SpeechPerception/AudioDetectionAgentSession.swift) | 164 | AudioDetectionObservation, AudioDetectionConnections, AudioDetectionAgentSession | — | Supporting code |
| [SpeechPerceptionAgent.swift](../../MobileHarness/Agents/SpeechPerception/SpeechPerceptionAgent.swift) | 343 | SpeechPerceptionAgent, Mode | generated, Tool, speech input, mapping | In scope |
| [SpeechPerceptionContainer.swift](../../MobileHarness/Agents/SpeechPerception/SpeechPerceptionContainer.swift) | 152 | SpeechPerceptionContainer, SpeechSessionPresentation | Tool, speech input | In scope |
| [SpeechPerceptionContextState.swift](../../MobileHarness/Agents/SpeechPerception/SpeechPerceptionContextState.swift) | 14 | SpeechPerceptionContextState | — | Supporting code |
| [VoiceInteractionBindings.swift](../../MobileHarness/Agents/SpeechPerception/VoiceInteractionBindings.swift) | 60 | VoiceRuntimeDependencies, VoiceInteractionBindings | speech input | In scope |
| [VoiceInteractionSession.swift](../../MobileHarness/Agents/SpeechPerception/VoiceInteractionSession.swift) | 142 | VoiceInteractionSession | — | Supporting code |

### Agents/SpeechPerception/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [SpeechEventInput.swift](../../MobileHarness/Agents/SpeechPerception/Input/SpeechEventInput.swift) | 30 | SpeechPerceptionAgent | — | Supporting code |
| [SpeechInputAdmission.swift](../../MobileHarness/Agents/SpeechPerception/Input/SpeechInputAdmission.swift) | 40 | SpeechPerceptionAgent | publish, Tool | In scope |
| [SpeechListeningInputs.swift](../../MobileHarness/Agents/SpeechPerception/Input/SpeechListeningInputs.swift) | 29 | ListeningIntent, SpeechCaptureEnded | — | Supporting code |
| [SpeechSignalSelection.swift](../../MobileHarness/Agents/SpeechPerception/Input/SpeechSignalSelection.swift) | 21 | SpeechPerceptionSignalPreprocessor | — | Supporting code |

### Agents/SpeechPerception/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [SpeechPerceptionSoundSource.swift](../../MobileHarness/Agents/SpeechPerception/Output/SpeechPerceptionSoundSource.swift) | 52 | SpeechPerceptionAgent | — | Supporting code |
| [SpeechSignalPublication.swift](../../MobileHarness/Agents/SpeechPerception/Output/SpeechSignalPublication.swift) | 105 | SpeechPerceptionAgent, PublicationEvidence | generated, Tool, peer | In scope |

### Agents/SpeechPerception/Workflow

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [SpeechKeywordLexicon.swift](../../MobileHarness/Agents/SpeechPerception/Workflow/SpeechKeywordLexicon.swift) | 183 | SpeechKeywordLexicon, Entry, KeywordEditError | — | Supporting code |
| [SpeechListeningPolicy.swift](../../MobileHarness/Agents/SpeechPerception/Workflow/SpeechListeningPolicy.swift) | 15 | SpeechPhase, WakeNameProfile, WakeNameEnrollment | — | Supporting code |
| [SpeechRecognitionNotice.swift](../../MobileHarness/Agents/SpeechPerception/Workflow/SpeechRecognitionNotice.swift) | 38 | SpeechRecognitionNotice | — | Supporting code |
| [SpeechRecognitionWorkflow.swift](../../MobileHarness/Agents/SpeechPerception/Workflow/SpeechRecognitionWorkflow.swift) | 87 | SpeechPerceptionAgent | generated, Tool, speech input | In scope |

### Agents/Support

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentConfigurations.swift](../../MobileHarness/Agents/Support/AgentConfigurations.swift) | 290 | AgentLocalTool, AgentFunctionCatalog, AgentConfigurations | mapping | In scope |
| [AgentContainerLifecycle.swift](../../MobileHarness/Agents/Support/AgentContainerLifecycle.swift) | 171 | AgentContainerLifecycle | — | Supporting code |
| [AgentIslandPublication.swift](../../MobileHarness/Agents/Support/AgentIslandPublication.swift) | 115 | AgentIslandPublication, Sender | generated, Tool | Revised |
| [AgentModelImage.swift](../../MobileHarness/Agents/Support/AgentModelImage.swift) | 26 | AgentModelImage | — | Supporting code |
| [AgentOutputRouter.swift](../../MobileHarness/Agents/Support/AgentOutputRouter.swift) | 1069 | AgentOutputBinding, OutputProducerBinding, Identity | Tool, Action token, Shell, engine, peer | Review size |
| [AgentRuntimeAssembly.swift](../../MobileHarness/Agents/Support/AgentRuntimeAssembly.swift) | 131 | AgentObservationAccess, AgentRuntimeAssembly, DetachedActionExecution | engine, peer | Revised |
| [AgentRuntimeLogWorkflow.swift](../../MobileHarness/Agents/Support/AgentRuntimeLogWorkflow.swift) | 167 | AgentRuntimeLogWorkflow | bound State, mapping | In scope |
| [AgentTriggerRuntime.swift](../../MobileHarness/Agents/Support/AgentTriggerRuntime.swift) | 264 | AgentTriggerAdmission, AgentTriggerSample, AgentTriggerInvocation | bound State | See retained uses |
| [AgentUIRequests.swift](../../MobileHarness/Agents/Support/AgentUIRequests.swift) | 208 | AgentUIInputs, AgentUISubscription, Agent | Tool | In scope |
| [CapabilityCoverage.swift](../../MobileHarness/Agents/Support/CapabilityCoverage.swift) | 22 | CapabilityCoverage | mapping | In scope |
| [ContainerFailureChannel.swift](../../MobileHarness/Agents/Support/ContainerFailureChannel.swift) | 293 | ContainerFailureDetails, ContainerFailureRecord, Delivery | — | Supporting code |
| [ContainerInputMetrics.swift](../../MobileHarness/Agents/Support/ContainerInputMetrics.swift) | 19 | ContainerInputMetrics | — | Supporting code |
| [IndependentOutputWorkflow.swift](../../MobileHarness/Agents/Support/IndependentOutputWorkflow.swift) | 296 | IndependentOutputWorkflow, ToolCompletion, QueueFailure | Tool, Action token, peer | Revised |
| [RuntimeLogProjection.swift](../../MobileHarness/Agents/Support/RuntimeLogProjection.swift) | 184 | ActionActivityMapping, ActionActivityItem, ActionExecutionRecord.Phase | — | Supporting code |

### Agents/Support/Chat

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentChatContextBuilder.swift](../../MobileHarness/Agents/Support/Chat/AgentChatContextBuilder.swift) | 320 | AgentChatContextBuilder, ActionTreeProjection, StateImageProjection | mapping | In scope |
| [AgentChatDriver.swift](../../MobileHarness/Agents/Support/Chat/AgentChatDriver.swift) | 138 | AgentChatDriver, Consumers, ChatEvidenceFailure | Tool | In scope |
| [AgentModelRequestRecording.swift](../../MobileHarness/Agents/Support/Chat/AgentModelRequestRecording.swift) | 107 | AgentModelRequestRecording, Snapshot, Event | Tool | In scope |
| [AgentPrompts.swift](../../MobileHarness/Agents/Support/Chat/AgentPrompts.swift) | 87 | AgentPrompts | — | Supporting code |

### Agents/Support/Communication

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentImplementations.swift](../../MobileHarness/Agents/Support/Communication/AgentImplementations.swift) | 41 | AgentRequestImplementation, AgentEventImplementation | — | Supporting code |
| [AgentPeerOutput.swift](../../MobileHarness/Agents/Support/Communication/AgentPeerOutput.swift) | 197 | AgentPeerOutputPort, AgentOutputRouter | publish, peer | In scope |
| [AgentPeerTransport.swift](../../MobileHarness/Agents/Support/Communication/AgentPeerTransport.swift) | 537 | AgentPeerTransport | peer | In scope |
| [AgentTasks.swift](../../MobileHarness/Agents/Support/Communication/AgentTasks.swift) | 294 | AgentTaskFailure, AgentTaskEvent, Kind | — | Supporting code |
| [PerceptionMessage.swift](../../MobileHarness/Agents/Support/Communication/PerceptionMessage.swift) | 61 | PoseObservation, PerceptionMessage, AgentMessage | — | Supporting code |
| [SoundSourceObservation.swift](../../MobileHarness/Agents/Support/Communication/SoundSourceObservation.swift) | 4 | SoundSourceObservation, SoundSourceValidationError | — | Supporting code |
| [SpeechActivityMessage.swift](../../MobileHarness/Agents/Support/Communication/SpeechActivityMessage.swift) | 26 | SpeechActivity, SpeechSignalClock | — | Supporting code |
| [SpeechKeywordMessage.swift](../../MobileHarness/Agents/Support/Communication/SpeechKeywordMessage.swift) | 27 | SpeechKeywordMatch | — | Supporting code |
| [SpeechRecognitionMessage.swift](../../MobileHarness/Agents/Support/Communication/SpeechRecognitionMessage.swift) | 62 | SpeechRecognition, Kind, InputPayload | — | Supporting code |

### Agents/Support/Context

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| `AgentActionSessions.swift` | 388 | AgentActionSessions, Configuration, SessionError | generated, State key, Action token, bound State, mapping | In scope |
| [AgentContextRepository.swift](../../MobileHarness/Agents/Support/Context/AgentContextRepository.swift) | 188 | AgentContextRepository, OutgoingMessageEvidence, SignalEvidence | — | Supporting code |
| [AgentFixedTaskCoordinator.swift](../../MobileHarness/Agents/Support/Context/AgentFixedTaskCoordinator.swift) | 74 | AgentFixedTaskCoordinator, AgentTaskContextState | — | Supporting code |
| AgentPromptSelection.swift (now [PromptSelection.swift](../../MobileHarness/Actions/Support/Contracts/CapabilityTree/PromptSelection/PromptSelection.swift)) | 260 | AgentPromptSelection, PressureTieBreak, SelectionError | mapping | In scope |

### Agents/Support/Core

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [Agent.swift](../../MobileHarness/Agents/Support/Core/Agent.swift) | 31 | AgentReportingOnStop, Agent | mapping | In scope |
| [AgentDescriptor.swift](../../MobileHarness/Agents/Support/Core/AgentDescriptor.swift) | 40 | AgentCategory, AgentDescriptor, AgentID | mapping | In scope |
| [AgentInput.swift](../../MobileHarness/Agents/Support/Core/AgentInput.swift) | 205 | ContainerFailureEvent, Phase, RuntimeFailureEvent | — | Supporting code |
| [ContainerContext.swift](../../MobileHarness/Agents/Support/Core/ContainerContext.swift) | 8 | ContainerContextError, MultimodalContextSnapshot, ContextImage | — | Supporting code |
| [HarnessError.swift](../../MobileHarness/Agents/Support/Core/HarnessError.swift) | 6 | HarnessError | — | Supporting code |

### Agents/Support/Core/Capability

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionRegistration.swift](../../MobileHarness/Agents/Support/Core/Capability/ActionRegistration.swift) | 58 | ActionRegistration, InternalAction | — | Revised |
| [AgentConfiguration.swift](../../MobileHarness/Agents/Support/Core/Capability/AgentConfiguration.swift) | 65 | AgentConfigurationError, AgentConfiguration, AgentProtocolStartupError | mapping | In scope |
| [CapabilityDocumentation.swift](../../MobileHarness/Agents/Support/Core/Capability/CapabilityDocumentation.swift) | 19 | CapabilityDocumentation, Parameter, ValueType | — | Supporting code |
| [CapabilityRegistry.swift](../../MobileHarness/Agents/Support/Core/Capability/CapabilityRegistry.swift) | 154 | CapabilityRegistry | Tool, Action token, mapping | Revised |
| [ToolRegistration.swift](../../MobileHarness/Agents/Support/Core/Capability/ToolRegistration.swift) | 78 | NativeToolDefinition, Function, ToolRegistration | — | Supporting code |

### Agents/Support/Core/Communication

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentMessaging.swift](../../MobileHarness/Agents/Support/Core/Communication/AgentMessaging.swift) | 272 | AgentMessage, AgentRequestOperation, AgentProtocolRequest | — | Supporting code |
| [AgentTaskSignal.swift](../../MobileHarness/Agents/Support/Core/Communication/AgentTaskSignal.swift) | 234 | AgentTaskExecution, AgentTaskScope, CodingKeys | mapping | In scope |
| [CommunicationPolicy.swift](../../MobileHarness/Agents/Support/Core/Communication/CommunicationPolicy.swift) | 350 | CommunicationError, SignalIdentifier, CommunicationContract | mapping | In scope |
| [DeliveryHistory.swift](../../MobileHarness/Agents/Support/Core/Communication/DeliveryHistory.swift) | 20 | DeliveryHistory, Entry | — | Supporting code |
| [OutgoingAgentMessage.swift](../../MobileHarness/Agents/Support/Core/Communication/OutgoingAgentMessage.swift) | 22 | OutgoingAgentMessage | — | Supporting code |
| [SignalObservation.swift](../../MobileHarness/Agents/Support/Core/Communication/SignalObservation.swift) | 73 | SignalTraceRecord, Mode, Phase | — | Supporting code |

### Agents/Support/Core/Generation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentGenerator.swift](../../MobileHarness/Agents/Support/Core/Generation/AgentGenerator.swift) | 151 | AgentGenerator, LocatedEvent, TextMapping | Action token, mapping | In scope |
| [FunctionToken.swift](../../MobileHarness/Agents/Support/Core/Generation/FunctionToken.swift) | 59 | FunctionToken, GenerationError, CallRejection | Tool, Action token | In scope |
| [FunctionTokenParser.swift](../../MobileHarness/Agents/Support/Core/Generation/FunctionTokenParser.swift) | 245 | FunctionTokenParser, LocatedToken | mapping | In scope |
| [GenerationTrace.swift](../../MobileHarness/Agents/Support/Core/Generation/GenerationTrace.swift) | 51 | GenerationTrace | Action token, mapping | See retained uses |
| [PromptTemplates.swift](../../MobileHarness/Agents/Support/Core/Generation/PromptTemplates.swift) | 124 | PromptTemplateError, PromptTemplates, Format | — | Supporting code |
| [SentenceFunctionBuffer.swift](../../MobileHarness/Agents/Support/Core/Generation/SentenceFunctionBuffer.swift) | 154 | TextSegmentationPolicy, SentenceFunctionBuffer | — | Supporting code |
| [ToolCallParser.swift](../../MobileHarness/Agents/Support/Core/Generation/ToolCallParser.swift) | 17 | ToolCallParser | Tool, mapping | In scope |

### Agents/Support/Core/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AudioInput.swift](../../MobileHarness/Agents/Support/Core/Input/AudioInput.swift) | 39 | AudioValidationError, AudioChannelLayout, AudioInput | — | Supporting code |
| [ImageInput.swift](../../MobileHarness/Agents/Support/Core/Input/ImageInput.swift) | 30 | ImageInput, ImageInputError | — | Supporting code |

### Agents/Support/Core/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [ActionReport.swift](../../MobileHarness/Agents/Support/Core/Output/ActionReport.swift) | 83 | AgentActionReport, Entry, Status | — | Supporting code |
| [ActionResult.swift](../../MobileHarness/Agents/Support/Core/Output/ActionResult.swift) | 139 | AgentActionCompletion, ExecutionCausality, ExecutionReceipt | — | Supporting code |
| [AgentOutput.swift](../../MobileHarness/Agents/Support/Core/Output/AgentOutput.swift) | 147 | AgentFailureDiagnostic, Category, AgentOutput | generated, Tool, Action token, mapping | Revised |
| [AgentOutputMailbox.swift](../../MobileHarness/Agents/Support/Core/Output/AgentOutputMailbox.swift) | 79 | AgentOutputMailbox, Entry, State | — | Supporting code |
| [OutputEnvelope.swift](../../MobileHarness/Agents/Support/Core/Output/OutputEnvelope.swift) | 69 | OutputEnvelope, ExecutionOwner | — | Supporting code |
| [OutputFailureState.swift](../../MobileHarness/Agents/Support/Core/Output/OutputFailureState.swift) | 43 | OutputFailureRecord, OutputFailureSnapshot | — | Supporting code |
| [ToolResult.swift](../../MobileHarness/Agents/Support/Core/Output/ToolResult.swift) | 42 | ToolResult | — | Supporting code |

### Agents/Support/Core/Runtime

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentContext.swift](../../MobileHarness/Agents/Support/Core/Runtime/AgentContext.swift) | 183 | AgentContextState, AgentContextCapacity, AgentContext | — | Supporting code |
| [AgentDecisionContext.swift](../../MobileHarness/Agents/Support/Core/Runtime/AgentDecisionContext.swift) | 26 | AgentDecisionContext | — | Supporting code |
| [AgentManager.swift](../../MobileHarness/Agents/Support/Core/Runtime/AgentManager.swift) | 247 | AgentManager, TaskGrant, AgentRegistry | engine | In scope |
| `AgentRoundCoordinator.swift` (retired by [Shell result ownership](../requirements/technical/Typed-Node-Client.md#shell-owned-round-results)) | 43 | AgentRoundCoordinator, Call | — | Supporting code |
| [AgentStatus.swift](../../MobileHarness/Agents/Support/Core/Runtime/AgentStatus.swift) | 14 | AgentStatus, AgentLifecycle | — | Supporting code |
| [AgentTaskBudget.swift](../../MobileHarness/Agents/Support/Core/Runtime/AgentTaskBudget.swift) | 31 | AgentTaskBudget | — | Supporting code |
| [ProcessingContext.swift](../../MobileHarness/Agents/Support/Core/Runtime/ProcessingContext.swift) | 70 | ProcessingContext, AgentInput | — | Supporting code |
| [SignalProcessing.swift](../../MobileHarness/Agents/Support/Core/Runtime/SignalProcessing.swift) | 181 | SignalDisposition, SignalPreprocessor, ContextBuilder | — | Supporting code |

### Agents/Support/Execution

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [AgentExecutionFeedbackDelivery.swift](../../MobileHarness/Agents/Support/Execution/AgentExecutionFeedbackDelivery.swift) | 148 | AgentExecutionFeedbackDelivery | — | Supporting code |
| [AgentExecutionPort.swift](../../MobileHarness/Agents/Support/Execution/AgentExecutionPort.swift) | 50 | AgentExecutionMode, AgentExecutionPort, AdmissionError | — | Revised |
| [ExecutionProjections.swift](../../MobileHarness/Agents/Support/Execution/ExecutionProjections.swift) | 235 | ExecutionScope, AgentTaskScope, AgentExecutionCorrelation | Tool, Action token, engine | In scope |
| [ExecutionRouter.swift](../../MobileHarness/Agents/Support/Execution/ExecutionRouter.swift) | 56 | ExecutionRouter, Route, OutputRecordingError | Tool, Action token, peer | In scope |
| [OutputExecutionResult.swift](../../MobileHarness/Agents/Support/Execution/OutputExecutionResult.swift) | 68 | OutputExecutionResult, OutputExecutionSnapshot | Tool | In scope |
| [ToolDispatcher.swift](../../MobileHarness/Agents/Support/Execution/ToolDispatcher.swift) | 82 | AgentToolFeedbackDelivery, ToolDispatcher | Tool, engine | In scope |

### Agents/VisionPerception

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [VisionAgentSession.swift](../../MobileHarness/Agents/VisionPerception/VisionAgentSession.swift) | 164 | VisionPipelineWorkflow, Failure, Branch | Tool | In scope |
| [VisionPerceptionAgent.swift](../../MobileHarness/Agents/VisionPerception/VisionPerceptionAgent.swift) | 169 | VisionPerceptionAgent | generated, Tool, mapping | In scope |
| [VisionPerceptionContainer.swift](../../MobileHarness/Agents/VisionPerception/VisionPerceptionContainer.swift) | 54 | VisionPerceptionContainer | — | Supporting code |
| [VisionPerceptionExecutionSession.swift](../../MobileHarness/Agents/VisionPerception/VisionPerceptionExecutionSession.swift) | 142 | VisionPerceptionExecutionSession, CameraIntentFailure | Tool | In scope |

### Agents/VisionPerception/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraCaptureInputs.swift](../../MobileHarness/Agents/VisionPerception/Input/CameraCaptureInputs.swift) | 67 | CameraCaptureIntent, Operation, Facing | — | Supporting code |
| [CameraSignalSelection.swift](../../MobileHarness/Agents/VisionPerception/Input/CameraSignalSelection.swift) | 30 | CameraTransactionSignalPreprocessor, CameraTransactionContextBuilder, Request | — | Supporting code |
| `PoseFrameSelection.swift` | 38 | VisionPerceptionContextBuilder, Request | — | Supporting code |
| `VisionPerceptionCamera.swift` | 31 | PoseInferenceWorkflow | — | Supporting code |
| [VisionPerceptionUI.swift](../../MobileHarness/Agents/VisionPerception/Input/VisionPerceptionUI.swift) | 26 | VisionPerceptionAgent | — | Supporting code |
| [VisionSignalAdmission.swift](../../MobileHarness/Agents/VisionPerception/Input/VisionSignalAdmission.swift) | 20 | VisionPerceptionAgent | — | Supporting code |

### Agents/VisionPerception/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraAlbumDispatch.swift](../../MobileHarness/Agents/VisionPerception/Output/CameraAlbumDispatch.swift) | 33 | VisionPerceptionAgent | generated, Tool | In scope |
| `PoseOverlayPayload.swift` | 56 | PoseOverlayPayload, Statistics, Joint | — | Supporting code |
| [VisionToolDispatch.swift](../../MobileHarness/Agents/VisionPerception/Output/VisionToolDispatch.swift) | 34 | VisionPerceptionAgent | Tool | In scope |

### Agents/VisionPerception/Workflow

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [CameraCaptureWorkflow.swift](../../MobileHarness/Agents/VisionPerception/Workflow/CameraCaptureWorkflow.swift) | 109 | CameraCaptureWorkflow, Pending, Camera | generated, Tool, mapping | In scope |
| [CameraRequestContext.swift](../../MobileHarness/Agents/VisionPerception/Workflow/CameraRequestContext.swift) | 64 | CameraRequestContext, Phase | — | Supporting code |
| [CameraRequestExecution.swift](../../MobileHarness/Agents/VisionPerception/Workflow/CameraRequestExecution.swift) | 58 | VisionPerceptionAgent | Tool | In scope |
| `FaceGazeTracker.swift` | 95 | FaceGazeTracker, Target, Face | — | Supporting code |
| `FrameCadence.swift` | 262 | FrameSamplingConfiguration, FrameCadence, Point | — | Supporting code |
| `FrameMotionAnalyzer.swift` | 102 | FrameMotionAnalyzer | — | Supporting code |
| `PoseInferenceContext.swift` | 10 | PoseInferenceContext | — | Supporting code |
| `PoseInferenceWorkflow.swift` | 475 | VisionPerceptionHealth, PoseInferenceWorkflow, Publication | generated, Tool, peer, mapping | In scope |
| `VisionCaptureSessionHost.swift` | 60 | VisionCaptureSessionHost | — | Supporting code |
| [VisionRequestWorkflow.swift](../../MobileHarness/Agents/VisionPerception/Workflow/VisionRequestWorkflow.swift) | 86 | VisionPerceptionAgent | Tool | In scope |

### Agents/Writer

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterAgent.swift](../../MobileHarness/Agents/Writer/WriterAgent.swift) | 242 | WriterAgent, PendingReport, Request | Tool, peer, mapping | In scope |
| [WriterContainer.swift](../../MobileHarness/Agents/Writer/WriterContainer.swift) | 120 | WriterBackgroundExecution, Start, WriterContainer | mapping | In scope |

### Agents/Writer/Input

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterInboxIntent.swift](../../MobileHarness/Agents/Writer/Input/WriterInboxIntent.swift) | 46 | WriterInboxIntent | — | Supporting code |
| [WriterTaskAdmission.swift](../../MobileHarness/Agents/Writer/Input/WriterTaskAdmission.swift) | 158 | WriterAgent | — | Supporting code |
| [WriterTaskInbox.swift](../../MobileHarness/Agents/Writer/Input/WriterTaskInbox.swift) | 96 | WriterAgent | — | Supporting code |

### Agents/Writer/Output

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterIslandPresentation.swift](../../MobileHarness/Agents/Writer/Output/WriterIslandPresentation.swift) | 97 | WriterIslandPresentation, Phase, Sender | — | Supporting code |
| [WriterPreview.swift](../../MobileHarness/Agents/Writer/Output/WriterPreview.swift) | 93 | WriterPreview | — | Supporting code |
| [WriterRecordQueries.swift](../../MobileHarness/Agents/Writer/Output/WriterRecordQueries.swift) | 260 | WriterAgent, OpenState, WriterRecords | generated, State key | In scope |
| [WriterRequestPresentation.swift](../../MobileHarness/Agents/Writer/Output/WriterRequestPresentation.swift) | 77 | WriterRequestNaming | — | Supporting code |
| [WriterRoundSummary.swift](../../MobileHarness/Agents/Writer/Output/WriterRoundSummary.swift) | 45 | WriterRoundSummary | — | Supporting code |
| [WriterTaskReports.swift](../../MobileHarness/Agents/Writer/Output/WriterTaskReports.swift) | 297 | WriterAgent | generated, State key, Tool | In scope |
| [WriterToolDispatch.swift](../../MobileHarness/Agents/Writer/Output/WriterToolDispatch.swift) | 32 | WriterAgent | Tool | In scope |

### Agents/Writer/Workflow

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterLocalTools.swift](../../MobileHarness/Agents/Writer/Workflow/WriterLocalTools.swift) | 78 | WriterLocalTools | — | Supporting code |
| [WriterToolProjection.swift](../../MobileHarness/Agents/Writer/Workflow/WriterToolProjection.swift) | 84 | WriterToolProjection | mapping | In scope |
| [WriterToolRouting.swift](../../MobileHarness/Agents/Writer/Workflow/WriterToolRouting.swift) | 98 | WriterAgent | generated, Tool, mapping | In scope |
| [WriterWorkspaceState.swift](../../MobileHarness/Agents/Writer/Workflow/WriterWorkspaceState.swift) | 109 | WriterSelectedWorkspace, WriterRenderWindow, WriterWorkspaceSample | generated, State key | In scope |

### Agents/Writer/Workflow/ControlLoop

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterContextWindow.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterContextWindow.swift) | 135 | WriterBudget, WriterParkedContexts, Saved | — | Supporting code |
| [WriterControlLoop.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterControlLoop.swift) | 529 | WriterMilestone, WriterControlLoop | — | Supporting code |
| [WriterDiagnostics.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterDiagnostics.swift) | 229 | WriterDiagnosticCapture, WriterDiagnostics, AgentTaskFailure | — | Supporting code |
| [WriterFailures.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterFailures.swift) | 44 | WriterFailure, WriterCleanupFailure, WriterToolFailure | — | Supporting code |
| [WriterHistory.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterHistory.swift) | 253 | WriterRestoredContext, WriterHistory | Tool | In scope |
| [WriterLayer.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterLayer.swift) | 90 | WriterLayer, WriterStateObservation, WriterTools | — | Supporting code |
| [WriterModelRequest.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterModelRequest.swift) | 190 | WriterRequestProgress, WriterControlLoop, Response | Tool | In scope |
| [WriterRecovery.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterRecovery.swift) | 73 | WriterRecoveryFailure, WriterRecovery | — | Supporting code |
| [WriterRuntimeState.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterRuntimeState.swift) | 146 | WriterRuntimeState, Kind, WriterEditCycles | — | Supporting code |
| [WriterToolOutcome.swift](../../MobileHarness/Agents/Writer/Workflow/ControlLoop/WriterToolOutcome.swift) | 52 | WriterToolGroup, WriterNeedsInput, WriterToolOutcome | — | Supporting code |

### Agents/Writer/Workflow/Delegation

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterDelegationCancellation.swift](../../MobileHarness/Agents/Writer/Workflow/Delegation/WriterDelegationCancellation.swift) | 85 | WriterAgent | — | Supporting code |
| [WriterDelegationRun.swift](../../MobileHarness/Agents/Writer/Workflow/Delegation/WriterDelegationRun.swift) | 280 | WriterAgent, WriterRunTrace | — | Supporting code |
| [WriterDelegationState.swift](../../MobileHarness/Agents/Writer/Workflow/Delegation/WriterDelegationState.swift) | 20 | WriterDelegationState, CreationKey | — | Supporting code |
| [WriterWorkspaceHistory.swift](../../MobileHarness/Agents/Writer/Workflow/Delegation/WriterWorkspaceHistory.swift) | 80 | WriterAgent | — | Supporting code |

### Agents/Writer/Workflow/Editing

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterContentGeneration.swift](../../MobileHarness/Agents/Writer/Workflow/Editing/WriterContentGeneration.swift) | 199 | WriterControlLoop, WriterContentPrefix, WriterContentFormatFailure | Tool | In scope |
| [WriterEditingBackend.swift](../../MobileHarness/Agents/Writer/Workflow/Editing/WriterEditingBackend.swift) | 124 | WriterEditingBackend, WriterWorkspaceActions | generated, Tool | In scope |
| [WriterEditingOperations.swift](../../MobileHarness/Agents/Writer/Workflow/Editing/WriterEditingOperations.swift) | 209 | WriterAgent | generated, State key, Tool | In scope |
| [WriterEditingTools.swift](../../MobileHarness/Agents/Writer/Workflow/Editing/WriterEditingTools.swift) | 16 | WriterEditingPrompt | — | Supporting code |

### Agents/Writer/Workflow/WorkspaceEntry

| Source | Lines | Representative declarations | Protocol evidence | Review |
| --- | ---: | --- | --- | --- |
| [WriterWorkspaceEntryOperations.swift](../../MobileHarness/Agents/Writer/Workflow/WorkspaceEntry/WriterWorkspaceEntryOperations.swift) | 29 | WriterAgent | Tool | In scope |
| [WriterWorkspaceEntryPrompt.swift](../../MobileHarness/Agents/Writer/Workflow/WorkspaceEntry/WriterWorkspaceEntryPrompt.swift) | 19 | WriterWorkspaceEntryPrompt | — | Supporting code |
| [WriterWorkspaceTransitions.swift](../../MobileHarness/Agents/Writer/Workflow/WorkspaceEntry/WriterWorkspaceTransitions.swift) | 196 | WriterAgent | generated, Tool | In scope |
