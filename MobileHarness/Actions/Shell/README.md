# Shell Actions

ShellModule registers the Wait action in the production catalog. Its handler implements the requested delay, while the execution runtime owns channel ordering and cancellation.

The [Scheduler](Scheduler/) capability owns the Wait signature, argument validation and cancellable sleep.

`Shell.Scheduler.wait` has the display title `Wait` and the BasicInteraction alias `wait`. A self-closing call sleeps for the requested interval when its handler begins. BasicInteraction omits the business channel, so later calls on that source main remain queued. A paired opening first joins earlier work from its source and then runs its optional delay. The generic [execution Shell](../Support/Shell/README.md#scheduling) joins the group's body before running the closing phase. Wait returns immediately on end. Each invocation has its own execution identity and participates in ordinary admission, cancellation and settlement.

[Actions development guide](../AGENTS.md)
