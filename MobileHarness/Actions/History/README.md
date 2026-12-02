# Conversation history actions

History exposes bounded conversation previews, full reads and mutations over the injected Assistant history store. [Conversation](Conversation/) owns repository queries and writes. [Presentation](Presentation/) converts the resulting records to versioned UI values.

<a id="preview-references-in-history"></a>

## History reads and images

List queries read conversation headers. Detail queries page through indexed messages. Full reads return typed results through a request-private slot that validates the caller and session. Diagnostic images come from the selected invocation log. Clearing that log removes its images while keeping the business record.

[HistoryQueryService](Conversation/HistoryQueryService.swift) returns at most five conversation headers per call. A detail page holds up to two request or task entries. Header previews retain up to 40 UTF-8 bytes. Detail input and response previews retain up to 80 and 160 bytes respectively, stopping on character boundaries. The next offset advances by the number of returned items.

Starting a new conversation returns the ID actually archived, if any. Deletion and title updates report the committed outcome. Automatic titles and explicit retries share one worker slot. Shutdown joins that worker, and cancellation preserves any write that already committed.

## Execution ownership and lifecycle

HistoryReadInvocation is ActionRequestSlot<UI.HistoryInput, UI.HistoryReply>. HistoryActions converts the typed request, executes the same HistoryFullReadCapability and returns a typed private result. Session/input and duplicate checks remain local; role/Task authorization stays in Memory. ConversationHistoryWorkflow belongs to Actions and joins mutation/paging workers at shutdown. ActionsContainer retains title jobs and business services.
