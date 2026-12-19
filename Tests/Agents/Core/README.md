# Agent core tests

AgentSpecialistTests checks that deterministic role snapshots omit Assistant receipts and that Assistant rejects foreign scopes and retires interrupted receipts on recovery.

AgentArchitectureTests compares the installed catalog against projected grants across roles without adding local paths.

## Lifecycle and inputs

PromptTreeTests covers exact Action path access, recency, overlapping Nodes, admission rollback and stale publications. GenerationRoundTests verifies argument rejection and explicit unload ordering. A live Round with a rejecting prompt validator checks that a failed load produces one failure, leaves the owner summary unchanged and emits no observation. PromptTreeTests exercises direct and scheduled edits of System.prompt without a provider and checks private observations, owner rejection, frozen views, ordered System commands, shared dictionary visibility, failed mutations and cleanup after session replacement. Diagnostics checks installation-wide GlobalState, JSON fragments and empty collections, failure isolation, ordered JPEG bytes and removal of unloaded paths without another read. RuntimeTests exercises the same scheduled workflow under two independently authorized producer identities.

GenerationRoundTests checks the full 512-envelope scheduled output lane and its overflow before dispatch. It exercises Shell result projection alongside direct Tool and local outcomes, a single Action batch per generation, failed opening before model dispatch, Tool completion during suspended Action admission, validation failure isolation and malformed XML after a running effect starts. The production session exercises failed Action settlement in both duplex modes. The transport fixture verifies that abort fences queued work and preserves another round. RuntimeTests and AgentSpecialistTests acknowledge opening before testing output overflow and pause. GenerationRoundTests runs the production AssistantGenerationTransport. Peer child fixtures use IndependentOutputWorkflow.consumeOutputs. Tests distinguish Node ownership from the Channel actually selected at execution.

AgentContainerTests covers production lifecycle admission, cold invalidation, startup cancellation, concurrent start/stop, partial rollback, mandatory pause, late resume fencing, terminal rejection and preservation of primary/cleanup failures. AgentSpecialistTests verifies that Assistant foreground changes do not control peer roles. [Production composition acceptance](../../App/Composition/README.md) verifies the identities of all six roles and isolation between iOS application scopes.

AgentArchitectureTests exercises independent peer lifetimes while a synthetic device Tool runs. The child consumes the result directly and cancellation joins the in-flight Tool. AgentTaskSkillTests checks that current camera images share the user message with follow-up text and their manifest stays in Latest State. It also covers missed terminal reports, an unavailable Writer and a new request to a replacement Writer.

RuntimeTests covers a role binding its execution port, issuing a Tool call from a local processing context and receiving its correlated completion exactly once.

GenerationRoundTests supplies the native chat fixture’s continuation handler. Only RoundModel can supply a synthetic photo observation. The tests join direct Assistant cleanup with cancellation of the matching Actions work. The suite checks unified user media across initial, XML and native requests, media-only requests, metadata-only audio references, attachment budgets, the settled continuation with queued speech, interruption after one of two Actions completes, native call pairing, observation replay and atomic removal of older replies and observations under history trimming. It uses scripted model output and actual presentation adapters to verify Action/native Tool feedback, continuation, caption replacement and stale/cancelled round rejection. It does not establish real-model adherence or native pixel rendering.

Other core suites cover typed requests/receipts, bounded single-consumer sources, pause/resume, cancellation/join, authenticated generations, private parameter staging, native media sequence/layout/freshness, latest observation replacement, terminal drain, queue failures and original error evidence. Model and device gates must be reported separately. HAPTIC_DEVICE_ACCEPTANCE=1 explicitly opts into native haptics; API admission does not prove physical sensation.

AgentConfigurationTests covers role bundle discovery, missing descriptors, rejection of the retired descriptor field, and a deterministic role with empty peer routes and startup capabilities.

## Actions context consumption

ContainerContextTests checks that a recreated Assistant inherits the same selection. PromptTreeTests checks replacement of a bound prompt, cross-session commands, owner replacement, expiry, stale model access, reconfiguration, reset and shutdown. It also covers typed System commands, shared references across independent roles, static inspection, publication stability and expired handles.

ContextCommandTests verifies that the Actions declaration drives normal XML resolution and that a context command changes only its role's selection. It covers paired-group rejection, isolation across roles, declared scheduling channels and the AgentTask and Speech transition contracts.

AgentTriggerRuntimeTests uses fake time and observable States resolved by an Actions directory to verify timed evaluation, bounded busy retries, compound predicates, and occurrence identity. ContainerContextTests checks shared Speech and private AgentTask reads, Channel observations, observer cleanup on suspension and close, and typed Assistant admission while a user goal is open.

ContainerContextTests opens successive Assistant rounds around two direct Island Tools, repeated registration and another scheduled conversation. It verifies reuse of the original Channel, isolation of the other session and release of the peer sender on revocation.

ContainerContextTests builds a production Actions capability directory for AgentPromptRegistry. It checks sampling across load and unload, startup residency per role, credential-scoped AgentTask.list reads regardless of selection, unknown roles, session closure and stale publications after reopening.

PromptTreeTests covers the Actions selection state machine under role configuration: startup residency, required children, reconfiguration, recursive unload, capacity ranking by actual use, the eight-publication usage window, the promptBytes tie-break and its replay, configuration validation, transactional load and unload, role isolation, and usage counting that credits only verified, presented calls and drops credits from an earlier session generation. Unloaded XML cases cover paired calls, rejected arguments, native Tool isolation and mismatched installations. AgentTaskSkillTests sends a scripted Camera.takePhoto through the Assistant and Shell without explicitly loading Camera and checks that the next request includes the documentation and preview without a synthetic load receipt.

Synthetic shared/Qwen fixtures bind app-owned States through Actions trees. Private application-environment and Writer workflow assertions inspect their own role through test access rather than publishing private context globally. Clock formatting and public Diagnostics behavior belong to [Actions authoring tests](../../Actions/Contracts/ActionAuthoringTests.swift); native device mechanisms belong to [PlatformKit](../../PlatformKit/README.md).

Task installation tests cover SQLite reopening, repeated startup, shared task identity across sessions, first-prompt recovery, aggregate byte-limit rejection, credential replacement and shutdown with unfinished work. A memory repository verifies unknown types, stale delegations and presentation across roles. A suspended receipt tests a second caller during commit, grant revocation and publication to a replacement instance. The conversation Actions test reads Speech.speaking and AgentTask.list after invoking their owning Actions. It covers rejected parameters, ordered amendments, explicit model cancellation, idempotent conversation replacement, Writer isolation, native policy changes, shared speaking across sessions, type-private tasks shared across execution sessions, shared activity publication, the mounted prompt and runtime log values before and after task completion.

## Execution and device boundaries

[ContainerFailureTests](ContainerFailureTests.swift) checks model preparation through the ApplicationControl role and Island Tools in both languages. Its fixture binds no expression handler. It covers new model names, compact loading, stale observations and idle cleanup.

CommunicationTests verifies that the bound execution and peer ports reject outputs from each other's route and that the mixed role binding chooses the matching port.

Action declarations, connection fences, unknown arguments and invalid operation refusal belong to Actions contract tests. Arm position tracking, dead zones, bounded targets and cancellation use explicit native substitutes. These tests do not establish physical completion or safe clearance. Native UI, real models and physical-device acceptance require their respective opt-in runs.

BehaviorTranslationTests opens a real local workspace under one Assistant interaction and reads it under a second. It compares the exact workspace ID and decoded file entries, checks independent Writer identity and verifies the loss of open selections at Actions service shutdown.

ContainerFailureTests checks Bluetooth Home presentation with an expired call, a live call from another interaction and a stale presentation revision. The revision belongs to the presentation service.
