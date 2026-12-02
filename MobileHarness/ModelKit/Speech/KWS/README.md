# Zipformer keyword spotting

ZipformerKeywordSpotter opens a streaming session over a resident model. Each session owns filterbank overlap, encoder state and keyword decoding history.

`KeywordSpottingCapability.swift` is part of ModelKit. The provider target owns
the CPU Core ML graphs, streaming Kaldi-compatible log-mel extraction, and the
four-path phrase-biased transducer decoder. Management loads the pinned
Zipformer artifact and owns residency. Opening an utterance leases a resident
model immediately or returns nil. The caller closes the session after the first
hit, cancellation, or endpoint.

The model consumes mono 16 kHz Float32 PCM in packets of up to 4,096 samples.
The frontend retains only overlap samples, supplies 29 filterbank frames per
encoder call and advances 16. Each session owns 38 encoder caches, its own
beam, and a bounded cache of decoder projections. The first hit returns the
keyword label and metadata with the bound `InferenceModelIdentity` and cumulative
encoder and keyword decoding time through that hit. A monotonic clock measures each
encoder window and its decoder, joiner and beam search work. Audio arrival, filterbank
extraction, session preparation and warmup are outside this interval. A standalone keyword must match from the first emitted token
and have at least two trailing blank frames. Longer phrases use the ordinary
one-blank rule. The consumer owns voice onset, speech timing,
and the decision to act on a detected keyword.

Each keyword supplies a minimum mean token confidence, defaulting to 0.25. The decoder compares each complete candidate to its configured value.

See [Speech](../README.md) and [artifact management](../../Support/Management/README.md).

The managed keyword provider also opens a streaming acoustic session. Each PCM
packet yields the complete new 320-dimensional encoder frames at a 40 ms stride.
An empty phrase list selects encoder-only processing. Supplying keywords shares
the encoder pass with token spotting. The acoustic stream continues producing
frames after a token hit and closes on cancellation.
