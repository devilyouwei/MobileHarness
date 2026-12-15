# Delegation

[Actions guide](../../AGENTS.md) · [Dependency injection](../../Support/Injection/README.md)

[DelegationActionApp](DelegationActionApp.swift) owns the native functions and their [localized schemas](Resources/Delegation.xcstrings). [DelegationAccess](DelegationAccess.swift) defines the handler protocol and the host control port in FunctionContracts. The shared Node holds no task, message, model or caller state.

- `ask(question)` accepts nonblank text up to 2,048 UTF-8 bytes. The authenticated host supplies a question ID. Returning a DelegationQuestion releases execution capacity. The workflow persists its Tool receipt, pauses and sends that same ID to the requester. Only the matching reply resumes the task.
- `finish(summary, outcome?, description?)` validates a nonblank summary and one of artifact (default), explanation, declined or cancelled. The last two summaries are limited to 2,048 UTF-8 bytes. DelegationCompletion acknowledges the authorized request. The workflow settles required work before recording the final model receipt and terminal report.

The required `.agent.delegation` adapter is valid only during the invocation. Missing authority fails before effects. Revisions and cancellation can prevent settlement. This Node has no access to the foreground Task journal.
