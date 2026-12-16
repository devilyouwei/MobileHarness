# Chat Requests and Provider Events


Provider-neutral caller-owned conversation, image/native-call data and optional model-interface timing.

## Ownership and boundaries

ChatCapability generates data through cancellable sessions and advertises native/image support. Adapters own wire/token format and model bounds; Consumers own context selection, function resolution and task continuation.

## External relationships and data flow

The diagram shows runtime calls and data flow, not compilation dependencies.

```mermaid
flowchart LR
 Caller --> Request[ChatRequest and messages]
 Request --> Capability[ChatCapability]
 Capability --> Adapter[Apple, Gemma4 or OpenAI]
 Adapter --> Events[ChatEvent session]
 Events --> Caller
```

## Public interfaces

ChatRequest retains InferenceContext, caller messages, optional output token budget, temperature, Tools and timing sampler. ChatMessage supports text, assistant native calls, tool results and JPEG/PNG ChatImage and ChatAudio attachments as capability input. Providers declare audio support separately. Image budget is at most five attachments/16 MiB total, four MiB each. Invalid pairing/images fail before execution.

ChatToolDefinition is a neutral function-envelope declaration; Responses flattens it. ChatToolCall identity/name/arguments is data, never execution authority. Native transcripts require complete original call/result pairing; unsupported local requests reject rather than pretending to execute/see images.

ChatTiming aliases ModelKit’s mutex-protected per-request inference sampler. Providers sample monotonic request start and the first nonempty public text or validated native argument delta, whichever arrives first; consumers persist supplied evidence. Private reasoning, item creation and tool execution/completion are not first-token samples. Unsupported providers or streams without either delta retain absent timing. There is no automatic provider retry or application task loop in these values.

## Related design

[Parent design](../README.md) · [Apple](Apple/README.md) · [Gemma4](Gemma4/README.md) · [OpenAI](OpenAI/README.md)

## Consecutive user message boundaries

Cloud serialization preserves every original message boundary. For no-tool text, Gemma fits an inference-only subset to its local window, preserving selected message boundaries and the complete current input; ChatRequest.messages remains unchanged. Providers retain their existing wire/token representation, input bounds and explicit unsupported-input failures. Role-order compatibility remains provider/model-specific.

## Request validation bounds

| Field | Validation |
| --- | --- |
| Messages | One to 256 messages (`maximumMessages`), with up to 262,144 UTF-8 bytes of content and native names and IDs (`maximumTranscriptBytes`). The provider checks its token budget. |
| Native history | Assistant calls have unique IDs and paired results. Call IDs and names allow 512 and 64 bytes respectively. |
| Images | User JPEG or PNG attachments, at most 4 MiB each and five images totaling at most 16 MiB. |
| Audio | User audio attachments, at most sixteen clips totaling at most 16 MiB. |
| Tools | Up to 128 unique names. Encoded definitions together fit in 65,536 bytes. |
| Generation | Finite temperature from 0 to 2 and a positive explicit output-token budget. |

Invalid construction throws invalidRequest. The request retains the caller's message order and boundaries.

`ChatImage.maximumBytes` and the `ChatRequest` media limits let request adapters budget attachments before construction.

ChatToolCall retains scalar types in argumentsJSON. The provider transports the original values for validation by the consumer. [Responses](OpenAI/README.md)

Optional cached-input and cache-write counts must be nonnegative and within the input token count.

## Failure diagnostics

ChatFailureDiagnostic reports provider-neutral reasons for invalid tools, event ordering, completion, usage, streams and transport. It carries bounded protocol identifiers and fields.

ChatFailureProviding exposes the diagnostic value. Consumers handle the underlying exception separately.

Tool codes distinguish undeclared names, invalid identity or arguments, argument mismatch and sequence mismatch. Response codes distinguish malformed events, invalid items, unsupported output and invalid completion, usage or reasoning. Stream and transport codes cover truncation, limits, invalid HTTP responses and provider errors.

Diagnostics include the validation stage. Event name, field and output index are present when known. Payload text and credentials stay outside these records.

ChatModel holds a configuration-bound capability and optional model name. The SDK root manages the resource lifetime.

ChatFailureDiagnostic carries safe provider HTTP fields and network classification/code as capability evidence. Adapters sanitize messages and preserve received HTTP status, request ID and protocol-stage evidence; consumers own user-facing explanations and retry policy. See [Responses adapter](OpenAI/README.md).

The Responses adapter retains each active SSE frame without a cumulative stream/line/frame output-size ceiling. Large text deltas use Unicode-safe event chunks and the existing bounded backpressured queue. Provider output defaults remain unchanged; recovery belongs to the consuming Agent.

The default tool choice is automatic. A required name must be declared. Providers encode the required tool and validate its completion according to their native protocol.

onDispatch runs immediately before provider execution. A callback failure prevents dispatch. The caller owns any durable history written at that boundary.

The optional [Apple system provider](Apple/README.md) exposes the same ChatCapability through ModelKitAppleLLM. It preserves native text history and rejects tools/images explicitly; it does not participate in default provider selection.

## Request metadata

Managed Chat binds the actual adapter identity into the request before enqueuing or dispatch. The model-aware dispatch callback delivers identity before execution so history can commit the corresponding request. Streaming text, tools, usage and finish events keep the existing contract. `InferenceSession.metadata` exposes the same usage and finish reason with the sampled times and optional provider-reported model ID. Use the final snapshot after consuming the stream and joining cleanup.
