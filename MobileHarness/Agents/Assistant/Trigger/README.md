# Assistant Trigger admission

[Development guide](../../AGENTS.md) · [Assistant](../README.md) · [Shared Trigger runtime](../../Support/README.md)

Assistant exposes typed admission for a role-owned foreground workflow. Admission checks the AgentTask owner domain for active work and pending commits before yielding to the trigger. The application currently starts no Trigger subscriptions. Engineering fixtures exercise admission and the shared runtime with synthetic State and time.

```swift
let speaking = Speech.States.speaking.path
let currentTask = AgentTask.States.list.path

AgentTriggerRule(
    id: "taskReady",
    observedPaths: [speaking, currentTask],
    matches: { sample in
        let policy = try sample.value(SpeakingPolicySnapshot.self, at: speaking)
        let task = try sample.value([ActiveAgentTask].self, at: currentTask)
        return policy.enabled && !task.contains { $0.agent == "assistant" }
    },
    run: { invocation in
        try await workflow.recordReadiness(invocation.occurrenceID)
    })
```

The workflow in this example is a role-local dependency. Use the task callback to perform the typed work and handle cancellation. Recheck cancellation and the invocation's foreground gate before starting a new effect after a suspension. Provide a stable rule ID, describe its predicate, and give it a deadline that fits the conditions. Clock-based rules can compute the current or next half-open window. A window's start identifies the schedule occurrence. Measured inputs can have an additional freshness bound in the predicate.

The Assistant worker checks its foreground permission, input admissions, active rounds and open user goal before reserving the workflow. A goal waiting for confirmation counts as occupied even when the current round is idle. The admission reservation is released when the callback settles. Existing user input drains next. Trigger work enters through the typed admission method and carries an occurrence ID.
