# Action call prompt ownership

Move the description of how Action calls are scheduled from the Assistant's `OutputProtocol.md` to Actions, and expose Actions' three model-facing prompt parts through separate interfaces that the Assistant assembles. Related: [Assistant prompt structure](Assistant-Prompt-Layout.md), [Actions prompt optimization](Actions-Prompt-Optimization.md), [Execution Shell](../../../MobileHarness/Actions/Support/Shell/README.md), [Generation](../../../MobileHarness/Agents/Support/Core/Generation/README.md).

Decisions confirmed by the developer: call semantics belong to Actions and lexical limits to Agents; the neutral word "caller" replaces "Agent" in Actions text; the scheduling guide is separate from the System tree and precedes it.

## Shared workflows and protocol projections

The sixteen bilingual Tree guides teach business scenarios, required evidence, dependencies and recovery. Each top-level heading starts a self-contained scenario. Authors reference declared Actions with `[[canonical.path]]`. A reference may be followed by an illustrative argument list. Render a scenario only when every referenced Action is available. The Action tree renders canonical names and keeps XML signatures; native consumers supply registered tool aliases. The Shell owns executable XML examples, output forms, wait, lexical scopes, result boundaries, invalid forms and cleanup. Source strings such as Vim keys remain literal data.

The capability-tree projection owns name substitution and filtering. Writer consumes the selected Editor, Vim, Files and Web workflows for its current layer, alongside its own entry, generation and verification policies. Preserve existing execution, receipts and State delivery. Update the Actions authoring, Shell, capability-tree and Writer workflow READMEs, source-index checks and parser/request tests. Check bilingual path and argument parity, real Shell examples, rejected examples, scoped native tool names, static prompt budgets and live model calls before delivery.

Camera capture illustrates same-channel scheduling. The Shell guide specifies zero or more calls per response. Once the Camera signatures are visible, a photo request queues preview opening and one timed capture in order, with no intervening user turn. A preview-only request ends after opening. Camera owns the bilingual workflow and the default three-second recommendation. The returned preview ID gates review and saving. Verify the generated schedule with the Assistant prompt fixture.

For serial speech and actions, the bilingual Shell guide shows two consecutive count-then-expression steps. For a request to perform every expression, take each one-shot emotion from the active declaration exactly once. The Assistant regression parses the model output and checks that each number finishes inside its own wait before its expression and that the next count follows that expression. The device case used `deepseek-v4.1-flash-1017`.

## Current state

### Three parts, three positions

| Part | Content | Owner today | Position in the request |
| --- | --- | --- | --- |
| Call protocol | Tag forms, Channel order, paired calls, syntax limits | Assistant `OutputProtocol.md`, repeated in the Actions root `Instructions.md` and the `wait` string catalog | Static section 3 of system message 0 |
| Capability tree | Collapsible Nodes, Actions, States, per-Node Instructions, sampled State | Actions (`mount.context().toMarkdown()`) | Appended to the end of system message 0, followed by State media and peer facts |
| Action result observation | Status, effect, value, error and report of the previous round's calls | Agents (`AgentChatContextBuilder.compactResult`, template `actionObservations`) | A separate `system` message after the latest user input (`AssistantChatGeneration.executeRound`, appended to `stateMessages`). History keeps it attached to the assistant reply it follows. State images, when present, come after it. |

The call protocol has no single owner.

### What the Shell actually does

`ChannelScheduler` routes every phase through one Channel Tree ([Shell Channel Tree scheduling](Shell-Channel-Tree-Scheduling.md)). Terms: a source is one caller incarnation; its root is a private FIFO; a business node is a dotted prefix such as `Speech` or `Speech.Playback`; a call's route is `[source root] + its business prefixes`; its lane is its destination node, or the source root for root commands such as `wait`.

1. **Admission.** Every call, opening and close enters its source root in emission order.
2. **Channel FIFOs.** At each node a phase either executes (the node is its lane) or is forwarded to the next node on its route. Forwarding takes no time and records the call as "forwarded" at that node until the call finishes anywhere downstream. At its lane a call executes when the lane has no running phase and it is at the head of that lane's FIFO. An opening (start) also waits until the lane has no unfinished forwarded call, and a nonempty forwarded set blocks the whole FIFO behind the start. A body call additionally waits at its lane until its enclosing opening has succeeded, and a close until its opening and body have finished. A waiting call holds later calls of the same source at that lane; other sources pass it.
3. **Sharing.** Business nodes are shared by every source. The root is per source. So "previously forwarded" at a business node includes other callers' calls, and at the root only the caller's own calls.
4. **Close.** The close enters the route when emitted and waits at the opening's lane until the body is done. Other callers may use that lane while the body runs. Later calls from the same caller that pass through the close's lane stay behind it; a later parent opening waits for it because it was forwarded earlier.
5. **Failure.** A failed opening skips its body and still runs its close for cleanup. A missing close fails the scope with `invalidSchedule` and unwinds open groups innermost first. Cancellation removes queued work, joins running work, then runs the retained closes innermost first. Executed effects are never rolled back.
6. **Bounds.** 120 Action calls and 32 paired groups per scope, nesting depth 8, 32 unfinished calls per Channel name and 16 live Channel names. Overflow rejects the call; it is never queued silently.

### Worked examples

Times assume a 5-second Action `A`. Rows marked "test" are asserted in [ChannelSchedulerTests](../../../Tests/Actions/Execution/ChannelSchedulerTests.swift); the others follow from the rules above.

| # | Calls | Outcome and reason |
| --- | --- | --- |
| 1 | `A` `<wait time="3"/>` `B`, B on another idle node | B starts at 3 s. The timer runs on the source root; B waits behind it in the root FIFO, not behind A. Test. |
| 2 | Same, B on A's node | B starts at 5 s: released at 3 s but queued behind A in that node's FIFO. Test. |
| 3 | `<wait>A</wait>` `<wait time="3"/>` `B` | B starts at 8 s. The close waits for A and is held on the root, so the timer behind it cannot start until 5 s. Test. |
| 4 | `A` `<wait></wait>` `B` | B starts at 5 s. The empty opening waits for the root's forwarded A and adds no delay of its own. |
| 5 | `A` `<wait time="3">B</wait>` | B starts at 8 s. The opening waits for A, then holds its timer; the body depends on the opening. Test. `A` `<wait>` `<wait time="3"/>` `B` `</wait>` also gives 8 s. Test. |
| 6 | After `</Expression.express>`: `Caption.print`, then `Expression.clear` | `Caption.print` runs at once, even while the group body is unfinished (disjoint route). `Expression.clear` waits for the close because it crosses the close's lane. Test. |
| 7 | Another caller has a call in flight under `Speech.Playback`; this caller sends an ordinary `Speech.x`, then `<Speech.group>` … `</Speech.group>`, then `Speech.Playback.y` | `Speech.x` runs at once. The opening waits for the peer's forwarded call, and everything behind it in the `Speech` FIFO, including `Speech.Playback.y`, waits too. An unrelated `Caption` call still runs. Test. |
| 8 | `<Speech.Playback.g>` `<Speech.p>` `</Speech.p>` `</Speech.Playback.g>` | `g.start`, `p.start`, `p.end`, `g.end`. A completed child opening no longer counts as forwarded work at the parent. Test. |
| 9 | `<Expression.e>` `<wait>` `Expression.b` `</wait>` `</Expression.e>` | The inner root opening does not wait for the outer business close, so the body runs. Test. |
| 10 | Opening fails | The body is skipped and the close runs once for cleanup. Test. |
| 11 | Response ends with an unclosed pair | The scope fails with `invalidSchedule`, and open groups unwind innermost first. Test. |
| 12 | A call needs a value produced by an earlier call in the same response | Impossible: all calls are admitted before any result. The model must wait for the next request. Not a scheduler rule, but the most common mistake, so the guide states it with an example. |
| 13 | The 33rd unfinished call to one Channel name | Rejected with `channelCapacityExceeded`; the call is reported as rejected, not delayed. Test, with capacity 2. |

The guide describes outcomes for the model; it uses examples 1, 3, 6, 7 and 12 and states the rules in caller-visible terms, not the actor internals.

## Target ownership

| Content | Owner | Resource or interface |
| --- | --- | --- |
| Tag forms (single, paired), advertised-only pairs, Channel and FIFO semantics, opening/close waiting, `wait` forms, root commands outside groups, rejection and capacity behavior, the "result needed, next request" rule, the numeric bounds | Actions Shell | `ActionShellPrompt`, source `Support/Shell/ShellPrompt.{en,zh-Hans}.md` |
| Tree headings, collapsed Nodes, Actions, States, Node Instructions, sampled State | Actions capability tree | `ActionTreePrompt` |
| Escaping, forbidden constructs (comments, DOCTYPE, CDATA, parallel/serial tags), per-response call maximum, calls rejected before execution (`unknownAlias`, `invalidArguments`, call inside a group) | Agents (parser and `ExecutionFeedback.json`) | `OutputProtocol.md`, reduced to those rules |
| Observation message construction, placement, history attachment, round correlation | Agents | Unchanged |
| Observation data and its fields | Agents and the Assistant | No separate guide; the model reads the JSON entries directly. `InputProtocol.json` names the Observations message. |

The three are independent types. Actions does not decide where they appear.

### Interface names

Each name states which part it returns. Types with the same purpose are merged.

| Before | After |
| --- | --- |
| `ActionCapabilityPrompt` (`text`, `toMarkdown()`), `ActionsContext`, `ActionTextContext`, `ActionMultimodalContext`, `context()`, `ActionMultimodalState`, `multimodalStates` | `ActionTreePrompt` with `markdown` and `media` |
| `ActionContextMedia` | `ActionTreeMedia` |
| `ActionCapabilityMount.toMarkdown(...)`, `.context(...)`, `.snapshot(...)` | `.treeMarkdown(...)` (no State reads), `.treePrompt(...)` (samples State), `.treeSnapshot(...)` |
| `PromptSnapshot` (`full`, `prompt()`, `prompt(_:)`), `PromptSelection`, `PromptSize` | `TreeSnapshot` (`tree`, `markdown()`, `markdown(_:)`), `TreeSelection`, `TreeSize` |
| `ActionCapabilitySessions.context(...)`, `.sampledContext(...)`, `.promptSnapshot(...)` | `.treePrompt(...)`, `.treeSnapshot(...)`; State paths come from `treePrompt.states` |
| `ActionsContainer.context(language:)` | `.treePrompt(language:)` |
| — | `ActionShellPrompt(language:).markdown` |
| Literal `120` in Shell and four Agents sites | `ActionCallLimits.callsPerScope` (FunctionContracts) |
| `AgentActionsContext` (`context`, `sampledContext`, `promptSnapshot`), properties named `stateContext` | `AgentPromptRegistry` (`tree`, `snapshot(of:)`), properties named `promptRegistry` |
| `AgentChatContextBuilder.actionsPromptContext(...)` → `ActionsPromptContext` (`paths`, `prompt`) | `.actionTreeProjection(...)` → `ActionTreeProjection` (`statePaths`, `markdown`) |
| `actionObservation`, `nativeObservation`, `compactResult` | `observationEntry`, `nativeToolObservation`, `observationFields` |

## Assembly order in the Assistant

System message 0: role (with name) → input format → output format (lexical rules) → **Actions Shell guide** → **Actions tree** → delegatable agents → State media and peer facts. The Shell guide ends by saying the tree below follows it, and the tree comes directly after it. The observation data stays the last `system` message after the latest user input.

## Changes

1. **Actions**
   - Add `Support/Shell/ShellPrompt.{en,zh-Hans}.md` in the existing directory. `ActionAppIndexPlugin` and `index-action-apps.py` compile it into the generated index with the Node Instructions.
   - Remove the call mechanics from the root `Instructions.*` so it only teaches `load`, `unload`, `set`, `unset` and `send`; shorten the `wait` catalog entries to parameters plus one sentence.
   - Replace "Agent" with "caller" in these texts.
   - Rename the tree interfaces as listed above and add `ActionShellPrompt`.
   - Render the numeric bounds from `ExecutionLimits` through `{{name}}` placeholders so text and enforcement cannot drift. Publish the call maximum as `ActionCallLimits.callsPerScope`.
2. **Agents**
   - `OutputProtocol.*` shrinks to the lexical rules. `AgentGenerator`, `AssistantChatInput` and `AssistantChatEmission` read one call maximum, supplied from `ActionCallLimits` at the Agents root; `AgentCore` still does not import Actions.
   - `AssistantModelContext.systemPrompt` and `actionsPromptContext` place the three parts in the order above.
3. **Contract tests** (`Tests/Agents`): every XML example in the call guide and root Instructions parses with the real `FunctionTokenParser` and resolves against the frozen catalog. A mismatch between Actions' described syntax and Agents' parser fails the test.
4. **Scripts, experiments and tests**: update `check-modelkit-boundaries.py` (the Context file allowlist names `AgentPromptRegistry.swift`), the Xcode navigator references, the index generator test and the prompt tests. The `experiments/assistant` snapshots are frozen historical inputs and stay unchanged; a new real-model regression freezes the current prompt when it runs.
5. **Documentation**: update `Actions/README.md`, `Actions/Tree/README.md`, `Actions/Support/Contracts/CapabilityTree/README.md`, `Agents/Assistant/README.md`, `Agents/Support/Core/Generation/README.md` and `Assistant-Prompt-Layout.md`.

## Risks and open points

- The call protocol moves from before the tree to just before it, and the static part now ends with the Actions guides. Whether the model follows the protocol equally well is a real-model question; validate with `experiments/assistant` before accepting, including the wait-timing cases in `evaluate_wait.py`.
- Observation field names stay as they are. Renaming fields is a separate change because history and experiments contain them.
- The observation projection (`compactResult`) stays in Agents in this change, because it consumes Agents' `ActionResult`, `ToolResult` and parser rejections. Moving it to Actions needs a type-mapping review and is a later step.
- The guide's length must stay within the Actions prompt budget; examples 1, 3, 6, 7 and 12 are the candidates, the rest stay in this document.

## Implementation and validation (2026-12-08)

Implemented as designed. Interfaces and files:

- Actions: `ActionTreePrompt` (`CapabilityTree/ActionTreePrompt.swift`, with `ActionTreeMedia`), `ActionShellPrompt` ([current renderer](../../../MobileHarness/Actions/Support/ActionShellPrompt.swift)), `ActionCallLimits` (`Support/Contracts/Config.swift`). State reader values moved to `Support/Contracts/ActionStateSnapshot.swift`. The prompt source is `Support/Shell/ShellPrompt.*.md`, compiled by the existing index plugin.
- Agents: `AgentPromptRegistry` (`Support/Context/AgentPromptRegistry.swift`), `AgentChatContextBuilder.actionTreeProjection`, the observation helpers, and the four call-bound sites using `ActionCallLimits.callsPerScope`. `AssistantModelContext.systemPrompt` ends with the Shell guide; `executeRound` appends the tree directly after it.
- Text: the System Instructions keep `load`, `set`, `unset`, `send` and `unload`; `wait` and call syntax moved to the Shell guide; the `wait` catalog entries point to it. `OutputProtocol.*` keeps only lexical rules.

Static text that describes calls (output protocol, System Instructions, Shell guide) grew from 4,069 to 4,896 UTF-8 bytes in English and from 3,811 to 4,865 in Simplified Chinese. The growth is the scheduling rules and examples, which the model did not see before.

Validation:

- New tests: the Assistant system message order and the Shell guide as its final section; every XML example in the Shell guide and the System Instructions parses with the production parser, text mapping and Assistant catalog in both languages; the index generator compiles prompts and rejects empty or duplicate ones. The parse test first caught a fixture that lacked text mapping, not a prompt defect.
- `./scripts/check.sh`: boundaries, Python checks (25), strict `swift format` and the runtime phase (223 tests) passed. The parallel phase ran 1,280 tests with one issue, `cancellationPersistsReceivedTextBeforeStoppingProducer`, which fails the same way on the unchanged baseline under parallel load and passes alone.
- `./scripts/build-ios.sh`: all five schemes built; bilingual and Agent resource verification passed.
- Real-model regression and device acceptance were not run.

## Revision: no observation guide (2026-12-08)

The first implementation also added `ActionObservationPrompt`, a static legend for the Observations fields placed after the input protocol. The developer decided that Actions provides only two parts, the Shell guide and the tree, and that the model reads the Observations JSON without a legend. The type, its `Support/Shell/Results/ObservationPrompt.*.md` sources, the Assistant section and its coverage test were removed. The Observations message itself is unchanged: Agents builds it and sends it as the last system message after the round that produced it.

After the removal, `./scripts/check.sh` passed its static, boundary, Python, format and runtime phases (223 runtime tests). The parallel phase ran 1,279 tests with failures only in four timing-sensitive interruption and cancellation tests (`cancellationPersistsReceivedTextBeforeStoppingProducer`, `interruptedReplyIsRecordedAsInterruptedAndTheInterruptingInputKeepsItsDecision`, `spokenStopUsesTheDecisionResult`, `twoInterruptSignalsForOneReplyCancelOnlyOnceAndKeepBothInputs`); all four passed with `--no-parallel`. `./scripts/build-ios.sh` built all five schemes. Real-model regression was not run.

## Revision: section order (2026-12-08)

The developer fixed the order to role, input, output, Shell guide, tree, peer Agents, then State media and peer facts. `AssistantContextState.systemPrompt` now takes the tree Markdown and assembles sections 1–6 itself; `executeRound` appends section 7. `ActionTreeProjection` returns the tree `markdown` and the `stateMedia` manifests separately so the peer list can sit between them. Affected Assistant suites passed; `cancellationPersistsReceivedTextBeforeStoppingProducer` failed once under parallel load and passed alone.

