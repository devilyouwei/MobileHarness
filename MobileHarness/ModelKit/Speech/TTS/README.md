# Text-to-PCM Synthesis Contract

SpeechSynthesisCapability accepts text and locale and returns a stream of audio and completion events. Each provider declares its own PCM format and output limits.

## Ownership and boundaries

SpeechSynthesisCapability produces InferenceSession<SynthesisEvent>. Provider owns output format/bounds; consumer owns speech segmentation, storage, playback and execution timeout.

## External relationships and data flow

The diagram shows runtime calls and data flow, not compilation dependencies.

```mermaid
flowchart LR
 Caller --> Request[SpeechSynthesisRequest]
 Request --> Provider[Synthesis capability]
 Provider --> Events[AudioFrame and finished]
 Events --> Consumer[PCM consumer]
```

## Input and completion

Request rejects blank text/locale and retains InferenceContext. audio events carry independently validated AudioFrame with continuous provider sequencing; finished marks synthesis only. No speaker/permission/microphone is opened. Consumer explicitly cancels on early stop.

The synthesis facade resolves selected, installed and available MOSS or Kokoro before admission and uses Apple for the default or unavailable selection. For Kokoro it passes the voice chosen in Settings with the request. Output admission, language conversion and native cleanup are provider-specific and documented below.

## Related design

[Parent design](../README.md) · [Apple](Apple/README.md) · [Kokoro](Kokoro/README.md) · [MossNano](MossNano/README.md)
