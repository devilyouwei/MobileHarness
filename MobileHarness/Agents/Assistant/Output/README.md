# Assistant output

Assistant output turns generation events into captions, speech, actions and native tool calls. Receipts return to the issuing role and are matched to the request that produced them.

Assistant emits Actions, native Tools, speech and captions. Scheduled Action terminals return through the bound Actions feedback callbacks, and Tools return through the direct execution interface. The execution session consumes each Tool result through its original pending request. Calls with a round contribute to that round's history. Calls without a round settle independently. The Action result adapter delivers the projected terminal to the role's feedback handler.

Rejected calls with missing required inputs identify a missing parameter in the model-facing result. Mounted argument failures preserve the Actions invalidArguments report and description.

The request-wait Tool goes to the root expression port before model dispatch. Text fragments and native tool calls leave it active. The provider finish event releases waiting. Stream failure and cancellation also join the matching end update independently of scheduled captions, speech playback and round settlement.

Assistant emits the caption begin Action for a tagged request at provider dispatch, before forwarding generated output. For providers without a dispatch callback, the first generation event supplies that boundary. Preparation failures preserve the previous reply. A direct reply emits its begin Action when the reply starts. The caption renderer preserves text across requests for the same user turn.

While the speaking policy is disabled, output skips new playback and reply captions. On model entry to quiet, Assistant cancels audio for the initiating input through Speech.Playback, which joins audio cleanup independently of the generation worker. Normal round settlement records the Speech Action outcome and other admitted calls.

An isolated wake name issues `Speech.Playback.speak` with the saved reply fileID in its own input scope, outside any model round. Settings synthesizes default and custom replies when saving. Once interrupted playback settles, an internal Tool attempts to claim speech output immediately. A busy result returns only to the caller and ends the attempt. Scheduled reply audio waits for an accepted clip to drain while the Assistant can admit the next utterance and generate a reply.

[SpeechOutputActions](../../../Actions/Tree/Speech/Synthesis/SpeechSynthesisNode.swift) binds the role identity and the presentation callback. Before scheduling PCM, native playback directly registers the execution ID, optional audio handle, session and input with the Speech queue. Speech rejects a handle from a different session or input. The registration keeps the reply input and session identity through cache revocation and reports audible intervals for perception. Interruption cancels synthesis and revokes handles. Native stop is joined by the scheduled playback Action and confirmed in the execution scope terminal. Playback that exits before the first PCM adds no audible interval.

Emission registers each function token's source range and expected Action count before the first asynchronous operation. It binds each admitted Action using its call ID. Text tokens share one source range across speech and caption Actions. A paired token requires both source boundaries and the scheduler's combined terminal on its opening call. The worker keeps tokens whose mapped Actions all report success.

Assistant confirms both call lanes have opened before submitting a round. Scheduled Action Calls enter admission in generation order. Calls follow the route supplied by their declarations and preserve their call and round identifiers. The Action lane seals after its last admission. The Tool lane seals after Assistant joins its directly returned results and applies them to the round. It can seal while Action admission is suspended. Assistant publishes one round terminal after both settlements. Assistant submits Agent publications in channel order and uses Gateway for directed peer messages. Actions receives native Tools and execution controls through direct interfaces. [Gateway ordering](../../../Gateway/README.md#signal-channel-ordering)

Action terminal feedback is routed through one entry. It matches the owning round and call before updating the journal. A round that has received its completion receipt enters the dedicated settlement queue by round ID. Action results requiring inference enter the semantic input queue under their derived input ID and can join the next batch. The round ID identifies the model request in history, and the waiting indicator uses its own presentation ID.

| File | Responsibility |
| --- | --- |
| [AssistantChatEmission.swift](AssistantChatEmission.swift) | Output collection, Action and native Tool emission, playback, failures and runtime events. |
| [AssistantActionContext.swift](AssistantActionContext.swift) | Adapts published callable declarations, applies root session commands through AgentActionSessions and records correlated outcomes. |
| [AssistantGenerationTransport.swift](AssistantGenerationTransport.swift) | Ordered output reader, bounded native execution slots and per-round seals. |
| [AssistantSpeechOutput.swift](AssistantSpeechOutput.swift) | `AssistantSpeechProducing`, text submission, input-scoped cancellation and synthesis/playback presentation. |

The output reader admits all Tools into one pool of up to 128 concurrent calls and rejects overflow. Each Tool returns as soon as it completes. Round seals join only calls carrying that round ID. Independent calls participate in output-session shutdown and cancellation.

Assistant sends pause and resume through `ActionControl` using the active `speak` execution ID from start feedback. It sends volume-only `Speech.Playback.setVolume` Tool Calls in emission order, including while idle. When voice suppression needs to resume playback, Assistant waits for the matching successful Tool completion before sending resume. Superseded completions cannot release the pause. Each newly registered playback instance applies the current speech energy from its session, including energy received before a reply starts. State changes and control receipts are separate from Action completion. Paused playback remains active for Decision and cancellation until the native terminal callback.
| [SpeechPlaybackFailure.swift](SpeechPlaybackFailure.swift) | Playback failure value and its presentation. |

[AssistantGenerationTransport.swift](AssistantGenerationTransport.swift) admits ordered generation output and seals round delivery. [AssistantToolReceipts.swift](AssistantToolReceipts.swift) correlates direct Tool replies with the source call.

Matching terminal feedback immediately retires the instance used for pause and any pending resume, including when the generation is parked or the playback was independently scheduled.
