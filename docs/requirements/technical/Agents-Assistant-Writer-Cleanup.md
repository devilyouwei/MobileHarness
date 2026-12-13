# Agents Assistant and Writer structure cleanup

## Goal and constraints

Make the Assistant and Writer role directories (and the few Agents root and Support files that drifted) read as clear, single-purpose units: each file holds one business concern, file names match the main type they declare, names describe their business meaning, and redundant code, configuration and prompts are removed.

Hard constraints:

- No behavior change. Authorization, ordering, bounds, cancellation, persistence formats, prompts shown to a model and Action/Tool contracts stay as they are.
- Agents keeps its current responsibility. No module boundary moves and no new directory or dependency is added; all moves stay inside existing directories.
- Public API changes are limited to symbols with no production or test consumer, plus mechanical renames that are applied to every consumer in the same change.
- Existing ownership rules in [Agents AGENTS.md](../../../MobileHarness/Agents/AGENTS.md) apply; role READMEs are updated to describe the code as it is after each step.

## Findings that drive the work

### Assistant

| Finding | Evidence | Planned change |
| --- | --- | --- |
| Dead declarations | `AssistantContextBuilder`, `AssistantSignalPreprocessor.maximumInputBytes` and `queueWaitSeconds`, `ownsFeedback`, `requireTaskSignal`, `InputPayload.speechActivity` and `ConversationContextBuilder` have no production consumer (the last has one test). | Delete them. The single test that used `ConversationContextBuilder` builds its request from `AssistantContextState.buildChatMessages` instead. |
| File name does not match content | `AssistantSignalSelection.swift` holds the signal preprocessor, the worker's `prepareSignal` and a dead builder. | Name the file after the preprocessor and keep `prepareSignal` with the other worker input code in `Input/`. |
| Duplicated authentication | `receiveSignal` repeats the same source, expiry, version and validation checks for three peer contracts. | One helper authenticates a peer observation for a contract; each contract handler becomes its own function. |
| Always-true role checks | `State.agentID == .assistant` guards in the chat worker are true for every constructed worker; the only state with another ID is a static-only test fixture. | Remove the guards. |
| Vestigial generic seam | `AssistantChatWorker<State>` has one production state; `usesActionTree` and `acceptsDirectedUserInput` select a synthetic native-tool mode used only by test fixtures. | Recorded as a follow-up below; the production path is not changed in this plan. |
| Inconsistent prefixes | `ListeningControl`, `ListeningCoordinator`, `QuietExitJudge` carry no Assistant prefix. | Documented as intentional listening-mode types owned by Assistant `Input/`; no rename, to keep the public test surface stable. |
| Legacy wording | The Input protocol prompt says "associated caption". | Keep: it describes the user-visible subtitle surface that still exists. |

### Writer

| Finding | Evidence | Planned change |
| --- | --- | --- |
| Mixed-purpose files | `WriterWorkflow.swift` declares the control loop plus failure types, budgets, progress, inbox intent and a request counter. `WriterTools.swift` declares tool ports plus tool groups, workspace context, milestones and outcomes. | Split by concern inside `Workflow/` and `Input/`: failures, progress/budget, inbox intent, tool outcome/context. |
| File name does not match type | `WriterArtifactTools.swift` declares `WriterControlDomain`; `WriterRequestHistory.swift` declares `WriterHistory`; `WriterFailureRecording.swift` declares `WriterDiagnostics`. | Rename the files after their main type. |
| Misleading prompt key | `editorContext` is used only for the Vim backend's cursor view. | Rename to `vimContext` in both languages and the single caller. |
| Mixed identifiers | `WriterToolGroup.fileMutations` lists tool aliases and Actions function names together. | Document that the set holds model-visible tool aliases, which equal the Actions function name when no alias is defined. |
| Generic state names | `WriterAgent` keeps per-delegation facts in dictionaries named `updates`, `inputs`, `requests`, `processed`, `sequence`. | Rename the members whose name hides the fact they hold: `updates` to `pendingRevisions`, `models` to `heldModels`, `phases` to `taskPhases`, `processed` to `processedInputs`. Other members keep their names. |
| Stale documentation | Empty localized anchors in `Writer/README.md`. | Remove the anchors that no document links to. Two anchors remain because [Documentation History](../../history/Documentation-History.md) and [Custom WebView Actions](../Custom-WebView-Actions.md) link to them. |

### Agents root and Support

| Finding | Planned change |
| --- | --- |
| `AgentActivity.swift` declares `AgentRoleActivity`; `AgentInputMetrics.swift` declares `ContainerInputMetrics`. | Rename files after their type and update the Support README file map and Xcode references. |
| Support README root-file table omits `AgentSpeechSynthesis.swift`. | Complete the table. |
| Symbols that only tests consume (for example `ActionResultInbox`, `GenerationTrace`). | Keep: they are exercised contracts for custom Agents and test seams. Tracked by TODO items 13 and 14. |

## Execution order

1. Assistant dead code and naming (behavior-neutral deletions and file renames).
2. Assistant `receiveSignal` authentication helper and branch extraction.
3. Writer file splits and renames, then prompt key rename.
4. Writer member renames, README anchor cleanup.
5. Agents root/Support file renames and README file maps.
6. Documentation reconciliation: role READMEs, [Agents TODO](../../../MobileHarness/Agents/TODO.md) and the validation record.

Each step is committed after `swift build --build-tests` and the affected tests pass.

## Follow-on extractions

After the file splits, the long control functions were reduced by extracting cohesive steps without changing their order:

- `WriterWorkflow.run` delegates revision absorption, context trimming, the editor observation, failed-call unblocking and unsettled-call recording to private helpers.
- `WriterAgent.runInLanguage` delegates the workflow run (`executeWorkflow`, with a `WriterRunTrace` for the failure stage and model) and the terminal subtitle choice (`finalSubtitle`).
- `WriterDiagnostics.make` delegates provider, tool and workflow classification to helpers.
- `AssistantChatWorker.generateInLanguage` delegates generation teardown, parked-round settlement, batch coordination, the resumed and first requests and failure bookkeeping. `executeRound` delegates the Action-tree projection, the settled request and round text collection.
- `recordSignal` no longer takes an ignored disposition (TODO 14) and `settleSettingsOrDeviceCall` moved next to `settleToolReceipt` (TODO 11).

## Direct Assistant interruption (review 07)

This follow-up retires the public local control message API. Assistant decisions and the host call the worker directly. After target admission, AssistantExecutionSession joins worker cancellation and Actions cleanup for the same interruption. AssistantHostSessionControl owns reply interruption and session closure, including the paused/full queue case, task retention, audit records and error propagation. Only cancellation of a delegated task needs an outbound peer request.

Remove control decoding from AssistantChatInput, AssistantContextState, AssistantChatContext, the signal preprocessor and test fixtures. AssistantPeerObservations authenticates external interruption through the same Gateway subscription checks as other peer publications. Update the Assistant, Input and Workflow guides, the boundary checker and Assistant/Core regressions for direct cleanup, rejected local messages and authorized peer delivery.

### Compact interruption feedback

After a completed interruption, AssistantExecutionSession.swift will publish a local IslandContent with only a leading stop symbol and an accessible title. Keep the three-second expiry and omit detail and expansion identity. The existing Island interface and arbitration remain unchanged. Update the Agents and Assistant READMEs and the UI Container test guide. Verify in IslandIntegrationTests.swift that feedback preserves both collapsed and expanded task states and leaves system selection intact.

## Deferred work

- Removing the generic `AssistantChatWorker<State>` seam, `usesActionTree` and `acceptsDirectedUserInput` means migrating the test fixtures that run a synthetic native-tool role (`FixtureNativeChatState`, 90+ references) to the Action-tree path. It changes test architecture, not production behavior, and needs its own plan. Until then the always-true `State.agentID == .assistant` guards are removed and the seam is the only generic point.
- `AssistantInputDecision.classifyInput` stays one function: it is a sequential pipeline whose stages share the request log, selected model name and deadline, and the timing-sensitive Decision tests exercise it. Splitting it needs those tests to be deterministic first.
- `AgentOutputRouter` (one actor, about 1,100 lines) and `IndependentOutputWorkflow` keep their size: their members share private actor state, so splitting them into extensions would widen access to that state for no ownership gain.
- Grouping `WriterAgent`'s per-delegation dictionaries into one state value touches every Writer extension file and is tracked here.
- Agents TODO items 09, 10 and 13 need an owner decision and stay in [TODO.md](../../../MobileHarness/Agents/TODO.md).

## Validation

Run `swift format lint --strict`, the repository boundary checker, `swift test` for the default suites and `./scripts/check.sh`. Record each result separately from real-model, native UI and device acceptance in [validation](../../validation/Agents-Assistant-Writer-Cleanup.md).
