# Writer output

Writer output sends workspace tool calls, projects preview and island updates, publishes task events and formats persisted requests for the records UI.

| File | Responsibility |
| --- | --- |
| [WriterIslandPresentation.swift](WriterIslandPresentation.swift) | Island presentation of Writer activity. |
| [WriterPreview.swift](WriterPreview.swift) | Coalesced script-free refreshes of the selected workspace's Web render window while content streams. |
| [WriterRoundSummary.swift](WriterRoundSummary.swift) | Localized progress text for each settled control round, including unchanged literal replacements. |

[WriterToolDispatch.swift](WriterToolDispatch.swift) calls installed Actions by canonical path through the bound execution port. Task events name the workspace the delegation opened last and its render window from the `Web.workspaces` State. [WriterTaskReports.swift](WriterTaskReports.swift) publishes start, milestones and terminal events. After persisting an interaction, Writer owns one outstanding directed Ask send. A receipt or delivery failure leaves the interaction pending. A subsequent answer or cancellation can proceed while the receipt is outstanding. Pause and stop cancel and join the delivery task. Each progress item leaves the local queue before publication, including when pause interrupts delivery. [WriterRecordQueries.swift](WriterRecordQueries.swift) projects persisted records for UI queries. Its live activity query samples Editor.openWorkspaces for Writer's identity. A running request must have entered the selected workspace for it to appear as working. Idle, Entry, waiting and paused are distinct phases. After terminal persistence, WriterTaskReports records cancellation or failure (including interruption) against the last workspace used, clears the marker on success and leaves a decline unmarked. Delivery retries and UI lifetimes have no role in the outcome. Workspace list time follows committed content changes. [WriterRequestPresentation.swift](WriterRequestPresentation.swift) derives request titles and presentation state from recorded tool activity. A completed open identifies the workspace entered.
