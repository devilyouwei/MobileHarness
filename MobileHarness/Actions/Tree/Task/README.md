# Agent tasks

[Actions](../../README.md) mounts Task once. [TaskActionApp.swift](TaskActionApp.swift) declares the following interface.

| Member | Contract |
| --- | --- |
| Task.update(text) | Start the caller’s task or append a requirement. |
| Task.finish(summary) | Finish the active task with a verified result. Missing active work fails the call. |
| Task.cancel(reason) | Cancel the caller’s active task. Missing work fails the call. The host owns execution cleanup. |
| Task.list | Read active entries in the bound session, each containing id, agent and ordered requirements. |

Each argument must contain non-whitespace text within 4,096 UTF-8 bytes. [AgentTaskAccess](AgentTaskAccess.swift) supplies the authenticated agent and session. Model arguments cannot select an owner. A missing dependency fails the call. Scheduled invocations use the Channel binding. A direct Tool supplies explicit dependencies. Observe list through a registered Channel or sample it with the loaded prompt.

The host persists a mutation before publishing the change. Both terminal Actions remove the task from list. A peer receives a stop request through send and settles its own work. A reply interruption alone never cancels it. [TaskPresentation.swift](TaskPresentation.swift) carries active records to the display. Runtime interruption recovery and terminal failures are outside the model schema. Workspace publication, closing and peer delivery are explicit separate operations.
