# Shell Channel Tree scheduling

Rework the Actions Shell scheduler so that the Channel Tree alone carries ordering, the lexical pair structure is an explicit frame stack, and the Shell sources are split by responsibility. Scope: `MobileHarness/Actions/Support/Shell` and its tests only; public Shell interfaces used by other modules stay unchanged. Related: [Execution Shell](../../../MobileHarness/Actions/Support/Shell/README.md), [Action call prompt ownership](Action-Call-Prompt-Ownership.md), [Action multi-channel wait](Action-Multi-Channel-Wait.md). The [external subtree requirements](Actions-External-Subtrees.md) cover these rules across host boundaries.

## Target semantics

- Each registered fixed source or leased execution owner (endpoint, incarnation and session) owns one root Channel. See [root admission and retirement](Actions-Prompt-Selection-Ownership.md#root-channels). Business Channels are the dotted prefixes of a Node path and are shared by every source.
- Each Channel is a FIFO with at most one running local phase. When the head is local it runs once the Channel is idle; when the head belongs to a descendant it is forwarded to the next Channel on its path at once. A Channel does not wait for forwarded work, but nothing behind a running local phase leaves the Channel until that phase finishes.
- A paired opening waits until every phase previously forwarded through its Channel has finished. A root Channel only ever forwards its own source.
- A paired close waits until its opening and its whole lexical body have finished.
- Calls inside a pair follow the same rules once their opening has succeeded.

## Defects in the previous implementation

The previous scheduler held lexically blocked phases in a per-source queue before they entered the tree, and released later phases of the same source unless their path crossed the held phase's destination. A later phase whose destination was an ancestor of the held destination therefore overtook it at that ancestor. Two probes confirmed this:

| Calls | Observed | Required |
| --- | --- | --- |
| `<g@Speech.Playback> body@Caption </g>` then `later@Speech`, with `later` blocking | `g.end` waits for `later` | `g.end` runs after `body`; it does not depend on the later parent call |
| `<outer@Caption> P@Speech.Playback </outer>` then `<S@Speech></S>`, with the outer opening blocking | `S.start`, `S.end` run before `P` | `S.start` waits for `P`, which passed through `Speech` earlier |

## Algorithm

1. **Admission** appends every phase to its source root at once, in emission order. A close is appended when the model emits it; an opening that fails releases its close immediately.
2. **Forwarding** is not gated by lexical readiness. A phase reaches its destination in FIFO order and is recorded as forwarded on every ancestor until it finishes, so a later parent opening waits for it.
3. **Lexical readiness** is evaluated only at the destination. A body phase is ready when its enclosing frame's opening has succeeded. A close is ready when its opening has finished and the frame has no outstanding body unit. A phase that is not ready stays in place and holds only later phases of its own source at that Channel; other sources pass it.
4. **Frames.** Each paired call owns a frame with its opening state, a count of unfinished body units (ordinary calls and nested frames) and its reserved close. A nested frame counts as one unit of its parent until its close finishes, so closes run innermost first without a separate unwinding algorithm.
5. **Failure.** A failed or discarded opening discards every queued phase inside it. Scope cancellation removes queued phases, cancels running ones and releases the closes of every opened frame deepest first; readiness then orders the cleanup.

Per-source order is preserved at every Channel, lexical dependencies point only to earlier phases of the same source, and a waiting phase never blocks another source, so the dependency graph stays acyclic.

## Code structure

| File in `Shell/` | Responsibility |
| --- | --- |
| `Scheduling/ChannelScheduler.swift` | Actor state, admission, close matching, finish and cancellation |
| `Scheduling/ChannelTree.swift` | `ChannelID`, per-Channel FIFOs, forwarding, forwarded sets and per-prefix reservations, as a value type |
| `Scheduling/SchedulingScope.swift` | `ScheduledPhase`, `PairFrame` and per-scope state |
| `Scheduling/PhaseExecution.swift` | Running a phase, instance controls, pair terminal composition |
| `Scheduling/PhaseTerminal.swift` | One mapping from a phase outcome to the execution ledger, result ledger and diagnostics |
| `Results/ScheduledResultDelivery.swift` | Event-driven delivery worker and batch waiters, without polling |
| `../Execution/ActionExecutionCoordinator.swift`, `ExecutionBatches.swift` | Shared execution admission and Shell-only Action batch state |

Naming: the source "main" becomes the root Channel; lanes become Channels; `markerCost` and the main/group phase counters become boundary phases (`ExecutionLimits.Scheduling.bufferedBoundaryPhases`, runtime fact `pendingBoundaryPhases`). Root Channels are typed instead of string-prefixed.

The [shared execution layer](Typed-Node-Client.md#direct-calls-and-scheduled-actions) owns direct calls and resource arbitration. Diagnostics, the execution ledger and the result ledger keep their public interfaces because UI and Agents consume them.

## Validation

- Regression tests for both probes in `Tests/Actions/Execution/ChannelSchedulerTests.swift`.
- A seeded randomized schedule test checking that every scope settles and that close, opening and same-Channel order hold.
- Existing Shell, Actions and Agents integration tests, `./scripts/check.sh`, and `./scripts/build-ios.sh` when full Xcode is available.
