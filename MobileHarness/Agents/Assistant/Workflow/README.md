# Assistant workflow

[AssistantChatGeneration](AssistantChatGeneration.swift) reads the display name from the Speech.WakeName profile when building the system prompt. Recognition and file playback remain with the input and Speech owners.

[AssistantConversationPersistence.swift](AssistantConversationPersistence.swift) records canonical paths, aliases and Action routes for the capabilities used by a turn. The history reader can recover settled observations from earlier stored journals. That recovery has no execution authority. Historical snapshots may also carry the optional channel field. Replay never uses that field for scheduling.

The worker tracks distinct Action starts up to the shared logical call limit per round. The worker reserves one cancellable start acknowledgment before emitting roundStarted. A matching persisted start releases the model request. A terminal received first fails opening. During collection the worker owns and joins the provider task and cancels it on a failed execution terminal. A fatal generation error selects roundAborted. The journal preserves actual results received before cancellation, and cleanup failures accompany the original error.

Both duplex modes attach returning calls to the originating round. Active and parked Tool receipts require the original round ID, call ID and causal scope. Missing or foreign round IDs fail before recording the result, leaving the expected call outstanding. The direct Node path preserves the request ID and round correlation while the Shell settles scheduled work. Immediate Action feedback updates playback and records evidence. The terminal receipt carries the Shell collection. The worker merges it by call ID into the mixed transcript, checks path and causal identity, preserves the 64 KiB projection budget and keeps direct Tool returns, local commands and rejected calls in model order. The settlement receipt schedules a continuation only when the result needs model reasoning. New Home and speech inputs retain independent conversation identities. Native results use the provider’s Tool role. Eligible XML Action values and failures appear in invocation order in a separate Observations system message, followed by a new user-role message when the current Actions sample supplies deliverable images. The first system message contains the Assistant instructions followed by the freshly sampled Actions reflection. Void acknowledgements and pure cancellations settle locally. The journal records terminal identities separately. Continuations and restored history keep execution evidence out of user input.

AssistantChatWorker owns a conversation request from admission through model generation, feedback, history updates and the decision to continue. It retains request-specific context across tool and action waits.

Decision/ReACT orchestration, model request construction, history projection, Task communication and lifecycle.

Initial, resumed and continuation requests with the Actions tree carry XML Action declarations in system context and omit native tool definitions. Protected image IDs are local to message trimming. Retirement clears the active catalog, publication and manifest. A parked round retains its frozen catalog for feedback and settlement.

Assistant reads the committed role policy before assembling Chat context and checks it again at provider admission. A publication samples private State through the same worker’s AgentDependencies. A quiet round still commits its execution receipts and task boundaries. A current-dialog Writer report opens a quiet gate through the host wake transition before full-duplex semantic admission or eligible half-duplex playback. An untagged Writer event supplies its ID and sequence for reply captions. A direct notice begins its own caption turn and maps its text to both speech and captions. Only an open speaking gate permits result-driven inference or another provider request.

Each Assistant chat request includes the current confirmed display name as a JSON-quoted value in a localized system instruction. Disabling acoustic detection preserves the name. Deletion removes it from subsequent requests.

The Speech Action's host binding applies its projected policy within the generating round. Entering quiet updates the listening coordinator and retires the initiating input's speech handles. The Action result and history terminal state use ordinary round settlement. See [listening input](../Input/README.md#speaking-and-quiet).

The foreground task lifecycle anchors Task.begin to the originating input and model request. Task.finish and replacement settle the task interval with its summary and source references. The history projector uses that committed interval when selecting Chat context.

| File | Responsibility |
| --- | --- |
| [AssistantChatWorker.swift](AssistantChatWorker.swift) | Generic actor, retained conversation and round data, and dependency binding. |
| [AssistantChatContext.swift](AssistantChatContext.swift) | AssistantChatState, workflow control intent, transactional history context and recovery/compression. |
| [AssistantChatLifecycle.swift](AssistantChatLifecycle.swift) | Session lifecycle and task initialization. |
| [ForegroundTaskLifecycle.swift](ForegroundTaskLifecycle.swift) | Applies Task transitions, persists foreground history and coordinates deferred completion. |
| [AssistantChatGeneration.swift](AssistantChatGeneration.swift) | Generation per input: language selection, rounds, execution, completion and batch finish. |
| [AssistantChatRoundFeedback.swift](AssistantChatRoundFeedback.swift) | Round Action results, pending feedback acceptance and publication, observation text. |
| [AssistantHistoryProjection.swift](AssistantHistoryProjection.swift) | Durable history reconstruction and private request selection. |
| [AssistantChatTaskCommunication.swift](AssistantChatTaskCommunication.swift) | Directed task communication: receiving tasks and reports, `send` delivery and rejection. A directed Writer question updates the matching task view and returns a receipt. Received terminal publications settle only matching tracked delegations. |
| [AssistantChatPeerEvents.swift](AssistantChatPeerEvents.swift) | Peer events, completion facts and the peer task notice queue. |
| [AssistantSessionControl.swift](AssistantSessionControl.swift) | Direct worker operations for interrupting a reply or closing a session, with stable audit encoding. |

The [speech interruption workflow](../Input/AssistantSpeechInterruption.swift) installs the dispatch barrier. With active listening consent, the worker also records the start of 64 actual VAD windows. ExecutionSession joins the old generation and receives cleanup settlement from the local execution adapter while speech intake keeps running. The worker retains existing onset and ASR as well as onsets starting through window 64. Later onsets use ordinary admission and stay outside the released batch. Cleanup may delay dispatch while the onset boundary stays fixed. A replacement capture restarts the count.

During interruption cleanup the worker holds at most one isolated wake acknowledgment. Confirmed cleanup releases it immediately through an independent playback Tool, even while the speech observation is still collecting a follow-up. The worker discards a pending clip on listening revocation, capture retirement or session teardown.

The worker subscribes to committed listening policy for the interaction session through Gateway. The worker ignores older snapshots. Revocation clears the observation, watchdog and speech batch boundary. A host stop targets the reply current when consent was revoked and skips speech observation even if listening has since restarted. Text released by the stopped observation can continue through the ordinary dispatch barriers. Capture failure with consent enabled is recorded immediately. The watchdog can show one recovery notice per observation after 10 seconds without enough VAD progress. Ending the observation dismisses its notice. See [post-interruption wait](../Input/README.md#post-interruption-wait).

After keyword cleanup resolves, the worker logs its outcome together with the observation's model identity, detection interval and cumulative inference duration. Cleanup time is outside the detection interval. See [keyword input](../Input/README.md#streaming-keyword-interruption).

The worker joins a confirmed keyword decision with the admitted ASR final by capture generation and utterance ID. Either event can arrive first. A final with text receives the decision in its input coordination and the batch preserves it as member evidence. For an empty final the previous reply still carries the result of the interruption.

At interrupt admission, the worker captures the dispatched request's function tokens and their mapped Actions. It accepts matching successful terminal feedback until execution cleanup is confirmed. Keyword and model Decision share the settlement path. After generation and execution cleanup join, the worker persists only tokens whose mapped Actions all completed successfully. It concatenates retained source ranges in their original order, omitting incomplete tokens wherever they occur. The interrupted request also records the original generated text and winning route. The dispatch barrier stays closed until persistence succeeds. Model history places a separate interruption system message immediately after the retained assistant reply. A native tool-call message and its results stay together after that marker. Structured interruption evidence creates this message during request assembly. Assistant history drops reserved marker echoes. SQLite stores the rendered system message only in model request logs.

[AssistantChatRoundFeedback.swift](AssistantChatRoundFeedback.swift) settles calls and advances pending rounds. [AssistantModelContext.swift](AssistantModelContext.swift) assembles history and model requests with returned Actions context. [AssistantConversationPersistence.swift](AssistantConversationPersistence.swift) binds conversation history and projects persisted request metadata.

After generation joins and execution cleanup is confirmed, the worker retires the interruption and publishes one foreground feedback event. Decision, keyword, wake-name and explicit interruption requests share this completion point.
