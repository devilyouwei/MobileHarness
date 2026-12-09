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
| Dead declarations | `AssistantContextBuilder`, `AssistantSignalPreprocessor.maximumInputBytes` and `queueWaitSeconds`, `ownsFeedback`, `requireTaskSignal`, `InputPayload.speechActivity` and `ConversationContextBuilder` have no production consumer (the last has one test). | Delete them and re-point the single test at the production message builder. |
| File name does not match content | `AssistantSignalSelection.swift` holds the signal preprocessor, the worker's `prepareSignal` and a dead builder. | Name the file after the preprocessor and keep `prepareSignal` with the other worker input code in `Input/`. |
| Duplicated authentication | `receiveSignal` repeats the same source, expiry, version and validation checks for three peer contracts. | One helper authenticates a peer observation for a contract; each contract handler becomes its own function. |
| Always-true role checks | `State.agentID == .assistant` guards in the chat worker are true for every conforming state. | Remove the guards. |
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
| Generic state names | `WriterAgent` keeps per-delegation facts in dictionaries named `updates`, `inputs`, `requests`, `processed`, `sequence`. | Rename the unclear members to describe the fact they hold. |
| Stale documentation | Empty localized anchors in `Writer/README.md`. | Remove. |

### Agents root and Support

| Finding | Planned change |
| --- | --- |
| `AgentActivity.swift` declares `AgentRoleActivity`; `AgentInputMetrics.swift` declares `ContainerInputMetrics`. | Rename files after their type and update the Support README file map and Xcode references. |
| Support README root-file table omits several root files. | Complete the table. |
| Symbols that only tests consume (for example `ActionResultInbox`, `GenerationTrace`). | Keep: they are exercised contracts for custom Agents and test seams. Tracked by TODO items 13 and 14. |

## Execution order

1. Assistant dead code and naming (behavior-neutral deletions and file renames).
2. Assistant `receiveSignal` authentication helper and branch extraction.
3. Writer file splits and renames, then prompt key rename.
4. Writer member renames, README anchor cleanup.
5. Agents root/Support file renames and README file maps.
6. Documentation reconciliation: role READMEs, [Agents TODO](../../../MobileHarness/Agents/TODO.md), Tests README links and the validation record.

Each step is committed separately after `swift build --build-tests` and the Agents-related tests pass.

## Follow-up (not in this plan)

Removing the generic `AssistantChatWorker<State>` seam means migrating the test fixtures that run a synthetic native-tool role (`FixtureNativeChatState`, 90+ references) to the Action-tree path. It changes test architecture, not production behavior, and needs its own plan.

## Validation

Run `swift format lint --strict`, the repository boundary checker, `swift test` for the default suites and `./scripts/check.sh`. Record each result separately from real-model, native UI and device acceptance in [validation](../../validation/Agents-Assistant-Writer-Cleanup.md).
