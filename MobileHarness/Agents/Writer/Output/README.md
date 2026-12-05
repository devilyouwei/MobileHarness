# Writer output

Writer output sends workspace tool calls, projects preview and island updates, publishes task events and formats persisted requests for the records UI.

| File | Responsibility |
| --- | --- |
| [WriterIslandPresentation.swift](WriterIslandPresentation.swift) | Island presentation of Writer activity. |
| [WriterPreview.swift](WriterPreview.swift) | Artifact preview projection. |

[WriterToolDispatch.swift](WriterToolDispatch.swift) sends workspace calls through the bound consumer. [WriterTaskReports.swift](WriterTaskReports.swift) publishes start, milestones and terminal events. After persisting an interaction, Writer owns one outstanding directed Ask send. A receipt or delivery failure leaves the interaction pending. A subsequent answer or cancellation can proceed while the receipt is outstanding. Pause and stop cancel and join the delivery task. Each progress item leaves the local queue before publication, including when pause interrupts delivery. [WriterRecordQueries.swift](WriterRecordQueries.swift) projects persisted records for UI queries. [WriterRequestPresentation.swift](WriterRequestPresentation.swift) derives request titles and presentation state from recorded tool activity.
