# Writer input

WriterTaskInbox authenticates each addressed message and records receipt. One admission decision may run at a time. A concurrent request receives a capacity error. The direct reply identifies the accepted delegation or the assignment updated by a follow-up. A refusal or unavailable Writer fails the same request.

While an assignment is active, WriterInboxIntent classifies each message from its requester as a follow-up, a stop request or new work with a bounded tool-free model request. The message is data and is never executed during classification.

[WriterTaskAdmission.swift](WriterTaskAdmission.swift) initializes independent Entry and editing history for each accepted delegation and applies follow-ups: an answer to the open question is stored as its own requirement and relaunches the run; a revision waits for the next control round; a stop request enters cancellation.

See [WriterTaskInbox.swift](WriterTaskInbox.swift) and [WriterInboxIntent.swift](WriterInboxIntent.swift).
