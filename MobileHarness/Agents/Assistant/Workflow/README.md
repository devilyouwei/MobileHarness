# Assistant workflow

AssistantChatWorker owns a conversation request from admission through model generation, feedback, history updates and the decision to continue. It retains request-specific context across tool and action waits.

Decision/ReACT orchestration, model request construction, history projection, Task communication and lifecycle.

Initial, resumed and continuation requests with Skills carry XML Action declarations in system context and omit native tool definitions.

Each Assistant chat request includes the current confirmed display name as a JSON-quoted value in a localized system instruction. Disabling acoustic detection preserves the name. Deletion removes it from subsequent requests.

The worker executes a model's `speaking` write within the generating round. Entering quiet updates the listening coordinator and retires the initiating input's speech handles. The control result and history terminal state use ordinary round settlement. See [listening input](../Input/README.md#speaking-and-quiet).

| File | Responsibility |
| --- | --- |
| [AssistantChatWorker.swift](AssistantChatWorker.swift) | Worker actor, conversation orchestration and bounded post-interruption speech wait. |
| [AssistantChatContext.swift](AssistantChatContext.swift) | AssistantChatState, workflow control intent, transactional history context and recovery/compression. |
| [AssistantChatLifecycle.swift](AssistantChatLifecycle.swift) | Session lifecycle and Task/Skill initialization. |
| [AssistantChatGeneration.swift](AssistantChatGeneration.swift) | Generation per input: language selection, rounds, execution, completion and batch finish. |
| [AssistantChatRoundFeedback.swift](AssistantChatRoundFeedback.swift) | Round Action results, pending feedback acceptance and publication, observation text. |
| [AssistantHistoryProjection.swift](AssistantHistoryProjection.swift) | Durable history reconstruction and private request selection. |
| [AssistantChatTaskCommunication.swift](AssistantChatTaskCommunication.swift) | Directed task communication: receiving tasks and reports, `send` delivery and rejection. |
| [AssistantChatPeerEvents.swift](AssistantChatPeerEvents.swift) | Peer events, completion facts and the peer task notice queue. |
| [AssistantSessionControl.swift](AssistantSessionControl.swift) | Runtime cleanup/close message and typed decoding. |

Interrupt admission installs the dispatch barrier. With active listening consent, the worker also records the start of 64 actual VAD windows. ExecutionSession joins the old generation and receives cleanup settlement from the local execution adapter while speech intake keeps running. The worker retains existing onset and ASR as well as onsets starting through window 64. Later onsets use ordinary admission and stay outside the released batch. Cleanup may delay dispatch while the onset boundary stays fixed. A replacement capture restarts the count.

During interruption cleanup the worker holds at most one isolated wake acknowledgment. Confirmed cleanup releases it immediately through an independent playback Tool, even while the speech observation is still collecting a follow-up. The worker discards a pending clip on listening revocation, capture retirement or session teardown.

The runtime passes committed listening consent for the interaction session to the worker. The worker ignores older snapshots. Revocation clears the observation, watchdog and speech batch boundary. A host stop targets the reply current when consent was revoked and skips speech observation even if listening has since restarted. Text released by the stopped observation can continue through the ordinary dispatch barriers. Capture failure with consent enabled is recorded immediately. The watchdog can show one recovery notice per observation after 10 seconds without enough VAD progress. Ending the observation dismisses its notice. See [post-interruption wait](../Input/README.md#post-interruption-wait).

After keyword cleanup resolves, the worker logs its outcome together with the observation's model identity, detection interval and cumulative inference duration. Cleanup time is outside the detection interval. See [keyword input](../Input/README.md#streaming-keyword-interruption).

The worker joins a confirmed keyword decision with the admitted ASR final by capture generation and utterance ID. Either event can arrive first. A final with text receives the decision in its input coordination and the batch preserves it as member evidence. For an empty final the previous reply still carries the result of the interruption.

At interrupt admission, the worker captures the dispatched request's function tokens and their mapped Actions. It accepts matching successful terminal feedback until execution cleanup is confirmed. Keyword and model Decision share the settlement path. After generation and execution cleanup join, the worker persists only tokens whose mapped Actions all completed successfully. It concatenates retained source ranges in their original order, omitting incomplete tokens wherever they occur. The interrupted request also records the original generated text and winning route. The dispatch barrier stays closed until persistence succeeds. Model history and queued native tool results carry a separate system message after the retained reply and its tool results. Structured interruption evidence creates this message during request assembly. Assistant history drops reserved marker echoes. SQLite stores the rendered system message only in model request logs.

[AssistantChatRoundFeedback.swift](AssistantChatRoundFeedback.swift) settles calls and advances pending rounds. [AssistantModelContext.swift](AssistantModelContext.swift) assembles history and Skill-aware model requests. [AssistantConversationPersistence.swift](AssistantConversationPersistence.swift) binds conversation history and projects persisted request metadata.

After generation joins and execution cleanup is confirmed, the worker retires the interruption and publishes one foreground feedback event. Decision, keyword, wake-name and explicit interruption requests share this completion point.
