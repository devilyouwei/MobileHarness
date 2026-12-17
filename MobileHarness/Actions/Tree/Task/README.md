# Agent tasks

[Actions](../../README.md) mounts Task once. [TaskActionApp.swift](TaskActionApp.swift) declares the following interface.

| Member | Contract |
| --- | --- |
| Task.update(text) | Start the caller’s task or append a requirement. |
| Task.finish(summary) | Finish the active task with a verified result. Missing active work fails the call. |
| Task.cancel(reason) | Cancel the caller’s active task. Missing work fails the call. The host owns execution cleanup. |
| Task.list | Read only the current owner’s active entries, with id, agent and ordered requirements. |

Each argument must contain non-whitespace text within 4,096 UTF-8 bytes. [TaskTypes](TaskTypes.swift) defines records and mutations. Task.list is an owner StateField. Each Action uses the generated ActionStateContext. The Shell verifies the credential and installation for both scheduled and direct calls. Read or observe the list on a registered Channel, or sample it in a loaded prompt.

The durable reader queries the authenticated session and filters by owner endpoint. A Writer mutation also requires its scoped operation. An owner without durable storage starts with an empty list and can append up to 128 requirements. Overflow fails explicitly. Closing a lease preserves that list until the credential is retired.

The host persists a mutation before publishing the change. Both terminal Actions remove the task from list. A peer receives a stop request through send and settles its own work. A reply interruption alone never cancels it. [TaskPresentation.swift](TaskPresentation.swift) carries active records to the display. Runtime interruption recovery and terminal failures are outside the model schema. Workspace publication, closing and peer delivery are explicit separate operations.
