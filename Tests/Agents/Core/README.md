# Agent core tests

## Lifecycle and inputs

AgentContainerTests covers production lifecycle admission, cold invalidation, startup cancellation, concurrent start/stop, partial rollback, mandatory pause, late resume fencing, terminal rejection and preservation of primary/cleanup failures. AgentSpecialistTests verifies that Assistant foreground changes do not control peer roles. [Production composition acceptance](../../App/Composition/README.md) verifies the identities of all six roles and isolation between iOS application scopes.

AgentArchitectureTests exercises independent peer lifetimes while a device Action runs. AgentTaskSkillTests covers missed terminal reports, an unavailable Writer and a new request to a replacement Writer.

RuntimeTests covers a role binding its execution port, issuing a Tool call from a local processing context and receiving its correlated completion exactly once.

GenerationRoundTests join direct Assistant cleanup with cancellation of the matching Actions work. The suite checks dedicated image messages across initial, XML and native requests, attachment budgets, the standalone Actions result and the adjacency of a retained reply and its system event under history trimming. It uses scripted model output and actual presentation adapters to verify Action/native Tool feedback, continuation, caption replacement and stale/cancelled round rejection. It does not establish real-model adherence or native pixel rendering.

Other core suites cover typed requests/receipts, bounded single-consumer sources, pause/resume, cancellation/join, authenticated generations, private parameter staging, native media sequence/layout/freshness, latest observation replacement, terminal drain, queue failures and original error evidence. Model and device gates must be reported separately. HAPTIC_DEVICE_ACCEPTANCE=1 explicitly opts into native haptics; API admission does not prove physical sensation.

AgentConfigurationTests covers role bundle discovery, missing descriptors, rejection of the retired descriptor field, and a deterministic role with empty peer routes and startup capabilities.

## Actions context consumption

MountedActionDispatchTests verifies that the Actions declaration drives normal XML resolution and that a session command changes only its role's selection. It covers paired-group rejection, isolation across roles, declared scheduling channels and the Task and Speech transition contracts.

AgentTriggerRuntimeTests uses fake time and observable Actions States to verify timed evaluation, bounded busy retries, compound predicates, and occurrence identity. ContainerContextTests checks production Speech and Task notifications and typed Assistant admission while a user goal is open.

ContainerContextTests builds a production Actions capability directory for AgentActionSessions. It checks sampling across load and unload, startup residency per role, direct Task.current reads regardless of selection, unknown roles, session closure and stale publications after reopening.

AgentPromptSelectionTests covers the Agent-owned selection state machine: startup residency, required children, reconfiguration, recursive unload, capacity ranking by actual use, the eight-publication usage window, the promptBytes tie-break and its replay, configuration validation, transactional session commands with GlobalState capacity, role isolation, and usage counting that accepts only calls the publication's manifest verifies and drops credits from an earlier session generation.

Synthetic shared/Qwen fixtures bind app-owned States through Actions trees. Private application-environment and Writer workflow assertions inspect their own role through test access rather than publishing private context globally. Clock formatting and public Diagnostics behavior belong to [Actions authoring tests](../../Actions/Contracts/ActionAuthoringTests.swift); native device mechanisms belong to [PlatformKit](../../PlatformKit/README.md).

The conversation Actions test reads Speech.speaking and Task.current after invoking their owning Actions. It covers rejected parameters, goal replacement and the mounted prompt.

## Execution and device boundaries

CommunicationTests verifies that the bound execution and peer ports reject outputs from each other's route and that the mixed role binding chooses the matching port.

Action declarations, connection fences, unknown arguments and invalid operation refusal belong to Actions contract tests. Arm position tracking, dead zones, bounded targets and cancellation use explicit native substitutes. These tests do not establish physical completion or safe clearance. Native UI, real models and physical-device acceptance require their respective opt-in runs.
