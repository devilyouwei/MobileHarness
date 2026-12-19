# Assistant input

Admission reads the saved interaction policy independently of the role’s prompt selection.

Directed interaction routing checks the Assistant peer receipt for the same session and scope. Assistant input admission groups eligible signals into batches and decides when to start, continue or interrupt a reply. Listening consent and quiet-mode exit have dedicated gates. Chat and signal admission open the role’s prompt handles in Agents. The worker reads Speech.States.speaking from that session before generation. The sessionless provider fixture uses its listening controller when present. A received terminal task publication closes its matched delegation. A send-time admission error returns to the calling workflow, as do local execution callbacks.

While an execution round is parked, ordinary inputs accumulate. After settlement and in-flight admission, a ready continuation takes precedence and groups eligible same-session, same-task inputs without waiting for additional speech. Only new members contribute timeline text. Interruption cleanup and the speech window still gate dispatch.

A listening stop fences in-flight admissions for the interaction session, retires its capture, closes its speech wait, cancels pending interruption and quiet judgments, and discards queued text, final transcripts, peer inputs and retained retry batches. Each discarded member has its own terminal Work and history state. A user stop also interrupts the current reply through execution cleanup. A model stop can finish its originating reply. A fresh typed input remains eligible after stop. Reopening by user command restores speaking. Automatic microphone recovery preserves the prior speaking policy. Late transcripts must belong to the current capture.

## Retrying input before dispatch

Admission counts the original members of queued batches and reserves capacity during preparation. The status and home counters expose queued member counts. Ordinary overflow rejects. One same-session, same-task user message can join a failed batch at its 32-member limit. The temporary member may contribute up to another 16 KiB. Peer messages and other sessions cannot borrow the slot. Admission preserves the live-work and source bounds.

On a retry, AssistantInputBatch renders the retained and new timelines separately. The localized divider explains that earlier requests failed before submission and the latest correction takes precedence. Adjacent ASR fragments cannot merge across it. It appears only in the current user message. Provider errors stay in diagnostics.

Dispatch releases the reservation. Preparation failure reports the error, retains up to 32 original members and fails only the temporary member, if present. The worker then waits for user input, without automatic replay. Closing listening removes the retained batch and its retry block. Dispatched requests cannot take this retry path.

Assistant owns input admission, batch text, quiet wake and interruption policy. Prompt resources are under [Resources/Assistant.bundle/Input](../Resources/Assistant.bundle/Input/).

The localized input protocol shows the reply interruption marker from Assistant's prompt resources. It describes retained reply text as function tokens whose mapped Actions all completed and identifies the separate system message carrying execution observations.

| File | Responsibility |
| --- | --- |
| [AssistantChatInput.swift](AssistantChatInput.swift) | Authenticated entry points, `receiveSignal` routing, input admission, queue drain and reply-turn start. |
| [AssistantPeerObservations.swift](AssistantPeerObservations.swift) | Authentication of subscribed peer publications (interruption, speech activity, keyword) before their handlers run. |
| [AssistantSpeechFinalInput.swift](AssistantSpeechFinalInput.swift) | Final-transcript handling: wake names, interruption keywords, empty results and quiet-mode intake. |
| [AssistantHostSessionControl.swift](AssistantHostSessionControl.swift) | Direct reply interruption and session closure. Both join cancellation cleanup outside input admission. Only session closure closes the scheduled scope. Listening stop separately retires undispatched inputs. |
| [AssistantSignalPreprocessor.swift](AssistantSignalPreprocessor.swift) and [AssistantSignalAdmission.swift](AssistantSignalAdmission.swift) | Signal classification, then recording of each admitted signal and start of its work. |
| [AssistantInputBatch.swift](AssistantInputBatch.swift) | Trusted source timeline, batch text, source-line markers and input prompt access. |
| [AssistantInputDecision.swift](AssistantInputDecision.swift) | Settings-selected Decision provider, bounded inference and interruption queue. |
| [AssistantSpeakingPolicy.swift](AssistantSpeakingPolicy.swift) | Reads the shared Speech gate and coordinates wake behavior and restart persistence. |
| [AssistantSpeechInterruption.swift](AssistantSpeechInterruption.swift) | Holds the worker's private speech-interruption data and handles VAD progress, playback feedback, watchdogs and cleanup settlement. |
| [AssistantInterrupt.swift](AssistantInterrupt.swift) | Application and runtime interruption target, Signal and result. |
| [ListeningControl.swift](ListeningControl.swift) and [ListeningCoordinator.swift](ListeningCoordinator.swift) | Private conversation gate, quiet episodes, judgment scheduling and release. |
| [QuietExitJudge.swift](QuietExitJudge.swift) | Builds the quiet wake question from the latest utterance and optional wake agreement. |

## Decision scheduling and cleanup

InputDecisionSnapshot freezes the last 128 Unicode scalars of the current reply and the complete latest user input. This bounds background text to 512 UTF-8 bytes even when generation runs ahead of playback. An empty reply is valid. The two fields have separate localized labels. A direct or repeated request to stop, pause or let the user speak applies immediately, including after a correction without punctuation. Corrections alone, quotations, requests to continue and pauses of other actions do not request interruption.

AssistantInputDecision resolves the selected provider before building the request. Dedicated Decision providers receive the compact `nativeQuestion`. Local and cloud Chat receive `question` with examples and a bare Boolean output constraint. Both use the same context and ModelKit `noul` interface. Quiet wake uses its own templates with the same Settings-selected provider.

AssistantDecisionQueue retains at most 32 unsettled jobs, including the current job. Overflow rejects classification while the ordinary input stays queued. New admission cancels the current classification and replaces the waiting candidate. Assistant checks the reply identity and interruption barrier before submitting a job and again before the job starts inference. An accepted interruption retires the active classification for that reply. Superseded jobs keep request evidence and ordinary input admission. If inference completed before its result became obsolete, the log retains the boolean and reports that the interrupt was skipped. Session close removes matching work, and pause and stop join the queue.

AssistantInputDecision owns at most one inference worker and one waiting attempt per local or cloud lane. A replacement waits for complete ModelKit cleanup within its deadline. Attempt IDs fence cancellation, timeout and late results. Model switching and root shutdown join the retained worker.

## Speech activity and listening Signals

Wake matches must agree with the Speech.WakeName profile revision, live session, utterance and capture generation. A pending acknowledgement retains the revision across interruption cleanup. Before publishing independent playback the worker samples the profile again and verifies the revision, file ID and listening policy. The quiet timeout comes from a separate State so VAD progress does not load the stored templates.

SpeechPerception publishes capture, recognition and keyword observations and committed listening policy through Gateway within the interaction session. Their contracts are defined in [Support/Communication](../../Support/Communication/README.md).

| Contract | Assistant handling |
| --- | --- |
| `speech.listening.policy.v1` | Apply the newest policy by commit time. A UI stop interrupts a still-active reply that started by the policy commit or includes an ASR final admitted before stop delivery. A listening Action preserves the reply. |
| `perception.speech.activity.v1` | Track capture generation, onset candidate, confirmed utterance and progress through the VAD windows. |
| `user.input.speech.v1` | Subscribe to final ASR results. Nonempty text enters ordinary admission or quiet wake. Empty and failed results settle the utterance. |
| `perception.speech.keyword.v1` | Check keyword label, capture generation, utterance and arrival relative to the current reply. |

`energyChanged` carries the capture and utterance identity and is processed independently of onset or progress messages. The worker retains the current speech energy even while no reply is active. A matching low-energy update, capture stop or capture replacement releases the energy state. ASR final settles input admission independently of playback energy. The interruption window uses the capture time in received VAD snapshots.

The Assistant retains up to 128 terminal utterance receipts. Final ASR enters normal admission immediately. A keyword from that utterance can still win against the same active reply while a Decision is pending. A settled utterance stays settled when the keyword arrives. If the keyword is accepted first, the utterance stays open until final ASR settles. Its text enters the queue once and skips the interruption Decision.

### Post-interruption wait

An idle ASR final joins the ordinary queue and can dispatch as soon as the queue is ready. An accepted interruption opens the post-interruption buffer when listening consent is active. The buffer waits for at least 64 complete 512-sample VAD windows from interruption admission. It retains candidates and confirmed utterances active at admission and accepts new candidates through window 64 inclusive. A qualifying candidate can confirm after window 64. Its utterance stays pending through ASR terminal admission, including empty and failed results. Cleanup can continue in parallel with both steps.

```mermaid
flowchart TD
    Open["Interruption accepted at T0"] --> Consent{"Listening enabled?"}
    Consent -->|Yes| Observe["Retain existing onset and count actual VAD windows"]
    Consent -->|No| Stop["Speech observation skipped or cancelled"]
    Open --> Cleanup["Join previous generation and Action cleanup"]
    Observe -->|Consent revoked| Clear["Discard queued inputs"] --> Stop
    Observe --> Cut["Close onset admission after window 64"]
    Observe --> Settle["Qualifying onset clears or its ASR settles"]
    Cut --> Queue["Later onset leads to an ordinary queue entry"]
    Cut --> Join{"Speech observation and cleanup settled?"}
    Settle --> Join
    Stop --> Join
    Cleanup --> Join
    Join -->|Yes| Head["Dispatch any remaining eligible input"]
    Join -->|Pending| Wait["Keep waiting"]
```

For each onset, the VAD and ASR Signals carry the oldest capture time of its preceding 64 complete windows when available. Assistant compares that time with T0 to classify the onset even when the ASR final arrives on its channel first. The first released batch keeps late speech separate from retained input. Its user message contains the timestamped inputs admitted to that batch. The system marker in conversation history identifies the preceding interrupted reply. A capture replacement clears observation state and restarts counting. Revoking consent ends the observation and cancels its watchdog. Revocation clears queued inputs. New text received after revocation can run once outstanding reply cleanup settles. See [the worker's recovery policy](../Workflow/README.md).

<a id="listening-and-quiet"></a>

### `speaking` and `quiet`

Assistant reads the shared `Speech.speaking` State for normal Chat admission. The role repository stores a restart snapshot. On startup, Assistant restores a saved quiet episode only when the installation has no explicit policy yet. The host and model both call `Speech.setSpeaking`. The Assistant binds quiet-mode effects at startup and releases the binding on stop. Microphone consent remains independent. PlatformKit and SpeechPerception own the physical duplex policy.

While the gate is false, the selected Decision handles nonempty final ASR and local text. The default prompt considers an invitation to speak. An explicit condition uses a JSON request with the condition and latest sentence. The exact phrase following `literal:` becomes a requirement in that request. A newer utterance or changed condition retires the previous judgment. A current positive result writes `true`, clears the condition and admits the same input once. Negative results and failures preserve quiet. Three consecutive failures are reported once. Judgment evidence goes to [listening_dialogs](../../../Storage/Database/ListeningDialogs/README.md).

After validating the session, capture generation, utterance and saved revision, the Assistant applies the two name-match permissions independently. Wake permission opens a quiet listening gate. Interrupt permission lets the existing interruption barrier drain a reply active at onset. The final ASR repeats the match, and up to 128 utterance receipts prevent duplicate actions. For an eligible isolated call, Input looks up the persistent file ID for the matched profile revision and submits the saved reply independently of generation. A final that contains the name and a command goes through ordinary admission. Speech after a separate name endpoint also receives ordinary admission, including when it falls inside the post-interruption window. A wake-only isolated call during an active reply leaves playback alone. An interrupt-only isolated call stops an eligible reply silently. The written name remains available to prompt construction with both switches off.

A host write entering quiet joins interruption cleanup. A model write settles in its originating round and retires the audio handles owned by that input. Microphone recovery preserves the gate.

<a id="流式关键词快停"></a>

## Streaming keyword interruption

The composed Assistant validates each interruption label and phrase against the saved shared lexicon. A removed or renamed entry cannot interrupt a reply using a stale detection. Valid hits must belong to the active speech session and start after the current reply. Keyword and Decision hits use the same interruption barrier as ApplicationControl. The Assistant records the phrase, model, onset-to-match latency, model inference time and cleanup outcome in the Decision log.

[AssistantChatRoundFeedback.swift](../Workflow/AssistantChatRoundFeedback.swift) verifies feedback origin, session and turn.

For a VAD utterance that triggered an interruption keyword, Assistant consumes the final transcript when it contains only the matched phrase, ignoring case, whitespace and punctuation. A longer transcript enters admission in full. The final carries the acoustic match so its processing can precede delivery of the standalone keyword event.

Continuous capture progress measures elapsed audio in 512-sample windows at 16 kHz. Recognizable partials and finals restart the silence interval, as does a speaking gate change. Empty transcripts keep the interval running. A new capture starts a fresh interval.
