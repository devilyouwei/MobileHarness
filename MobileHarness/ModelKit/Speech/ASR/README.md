# Streaming Recognition Contract

SpeechRecognitionCapability opens a recognition session that accepts ordered audio frames and produces transcript events. The caller signals end of input or cancels the session.

## Ownership and boundaries

SpeechRecognitionCapability opens request-local recognition; caller owns native capture, resampling and utterance endpoint policy. Providers own locale/admission/output bounds and joined native cleanup.

## External relationships and data flow

The diagram shows runtime calls and data flow, not compilation dependencies.

```mermaid
flowchart LR
 Caller --> Request[SpeechRecognitionRequest]
 Request --> Session[SpeechRecognitionSession]
 Caller -->|Ordered AudioFrame and finishInput| Session
 Session -->|Transcript revisions and final event| Caller
```

## Session semantics

Recognition input retains AudioFormat/InferenceContext and requested locale. Send preserves sequence/format and provider limits; finishInput closes input and drains final result; cancel stops/join-cleans without inventing a final transcript. Events carry segment/revision/context for consumers to reject stale updates. One provider operation rejects overlap; there is no shared request backlog here.

Defaults selects enabled installed available Nemotron, otherwise modern Apple. Apple includes its native detector but external Silero/Energy supplies acoustic scores for caller-owned endpoint timing. No active-failure system/cloud fallback exists. TranscriptionEvent carries text, segment identity, revision and finality; it exposes no noise-label field. Consumers do not treat literal strings such as `[noise]` as provider control tokens.

## Related design

[Parent design](../README.md) · [Apple](Apple/README.md) · [Nemotron](Nemotron/README.md)
