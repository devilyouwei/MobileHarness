# Task

[Actions development guide](../../AGENTS.md)

This directory owns [ForegroundTaskAccess](ForegroundTaskAccess.swift). These public contracts compile in FunctionContracts.

Task owns the foreground goal and its visible lifecycle. `TaskActionApp` reflects the current task and routes begin/finish through the host task owner. [ForegroundTaskTransition.swift](ForegroundTaskTransition.swift) decides whether to begin, replace, complete or request deferred completion. The host applies the transition in its originating conversation transaction. The same journal supplies recovery, input association and task progress presentation. UI renders the supplied presentation; it does not own task state. Loading or unloading this Node changes prompt visibility only.

## Public interface

Actions: `Task.begin`, `Task.finish`.

State: `Task.current` (`id`, `goal`, `status`).

`begin` starts a goal. Provide `previousSummary` when replacing an unfinished goal. `finish` records the completed goal's summary. Read `current` before beginning or finishing and use the Action receipt to distinguish accepted mutations from completed task work. Task execution itself remains owned by the caller.

## State and presentation

The task access port supplies a change source for Task.current. The journal owner publishes it after committing task updates. The Channel reads the current goal on demand with `channel.read(TaskActionApp.Requests.States.current)`. Both Actions require `@Inject(.agent.tasks)`. The adapter forwards the original invocation to the journal owner. The shared Node retains no journal.

The journal retains bounded task history and input-to-task associations, recovers unfinished entries as interrupted, and derives Live Activity content from the active task record. The Task presentation service keeps one pending update and retries the latest state. It uses a stable UI slot and joins dismissal on Actions shutdown. Beginning, finishing, interruption and recovery update this same record. The State reader is observational and does not create a task or alter presentation.

[Resources](Resources/) owns the bilingual Node catalog and task workflow guide.
