# Recursive external subtrees in the Action Capability Tree

A developer can extend any Node by declaring a local child under `Actions/Tree/` or by mounting the root of an external Action Call tree as a child. That child can extend its own tree in either way. A caller addresses an Action by its full path and uses the same call forms at every depth. Moving a subtree to another host must preserve the ordering and completion guarantees visible to the caller.

## Current implementation and extension point

The local capability directory builds nested Nodes from declared paths. The Shell routes a phase through the Channel for each prefix of its owning Node path. The current execution port prepares and executes host-bound declarations. The missing pieces are publication of an external subtree at a local path and an execution handoff between the two Shells. The existing caller-local mount controls directory visibility. An external mount additionally binds a path to an execution destination. Each hop leases its forwarded calls a root Channel under the [prompt selection ownership proposal](Actions-Prompt-Selection-Ownership.md#root-channels). See the [capability directory](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md), [execution port](../../../MobileHarness/Actions/Support/Contracts/ActionsExecutionPort.swift) and [local scheduling design](Shell-Channel-Tree-Scheduling.md).

## Scheduling across a mount

| Phase | Required behavior |
| --- | --- |
| Self-closing call | Once the call reaches the head of an idle parent Channel, forward it to its next child in FIFO order. A running phase on the parent holds later dispatch. An earlier call already forwarded to another child may continue concurrently. |
| Opening tag | At its destination Channel, wait for every phase previously forwarded through that Channel to settle, including phases on external descendants. A shared business Channel includes earlier phases from other sources. Run the opening once this barrier clears. |
| Scope body | Calls may travel to their destination queues before the opening completes. Their effects can start only after the enclosing opening succeeds. The body may use local siblings, external descendants or both. |
| Closing tag | Run the close at the opening's destination once the opening has finished and every body unit has settled. A nested pair counts as one body unit until its own close finishes, wherever its body executes. |

Each receiving Shell applies these rules again if the next child is another external mount. Each ancestor tracks a forwarded phase until its execution outcome is known or a failure is explicitly settled. A receipt acknowledging remote admission leaves the phase outstanding. In particular, a successful remote opening releases its body while the pair itself remains open until its close settles.

## Cross-host contract to design

- Publish the external root and its descendants beneath one canonical mount path. Define path translation, collision and cycle handling, and how a changed or disconnected mount affects an already admitted call.
- Preserve source identity, FIFO position, phase identity and lexical scope across the handoff. Assign ownership for each Channel queue and pair frame so a call crossing the mount executes once and its completion releases the correct waiters. Keep admission and pending completions bounded and report rejection to the caller.
- Correlate admission, phase completion, cancellation and cleanup across hops. A failed opening suppresses its body. Cancellation must reach outstanding descendants. If a connection drops after dispatch, report uncertainty about the effect and settle according to a defined disconnect policy. Duplicate or late receipts must never release a newer invocation. Transport and wire representation remain open design choices.

## Acceptance criteria

Use the same logical tree and call sequence in an all-local configuration and with two successive external mounts. Control phase completion explicitly and compare required ordering and terminal outcomes. Independent siblings may finish in either order. Extend the [scheduler regression cases](../../../Tests/Actions/Execution/ChannelSchedulerTests.swift) with these observations.

1. Hold a parent phase and verify that neither child receives a later call. Release it, hold one external child after admission, and verify that the independent sibling can progress.
2. While an earlier grandchild call is admitted but unfinished, submit an opening at its ancestor. Verify that only grandchild settlement releases the opening, and only a successful opening allows body effects.
3. Put a local call and a nested external pair in the same body. Complete the local call first and hold the inner close. The outer close must remain queued until the inner close settles.
4. Fail an opening, cancel an active subtree, and disconnect after admission in separate cases. Verify body suppression, cancellation and cleanup propagation, and an explicit terminal outcome for the original invocation. Deliver a duplicate or late receipt and verify that no barrier is released twice.
