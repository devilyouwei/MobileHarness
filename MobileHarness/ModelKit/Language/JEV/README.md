# Text decisions and candidate selection

DecisionCapability accepts candidate-choice, Boolean and grouped decision requests. It returns a selected candidate, abstention or a Boolean result with optional score. Invalid inputs, unavailable models and inference failures propagate to the caller.

D3Decision validates the installed manifest, tokenization and graph inputs. It left-pads short inputs and retains the final 512 tokens for a longer input. Graph variants with visual inputs receive neutral tensors for a text-only request. Candidate scoring and Boolean decoding follow the selected provider's protocol.

VelaDecision, Vela31Decision and LayaDecision implement their artifact-specific tokenization, marker handling and output scoring. ChatDecision adapts a chat model to the same public interface. The model registry selects the requested ID. Callers own the meaning of a decision and the action taken after it.

D3 manifests may declare compiled_models mapping the native architecture to decision.<architecture>.aimodelc. Compiled manifests require an exact architecture match; missing or malformed entries fail explicitly. Source manifests without compiled_models load decision.aimodel as before. The provider exposes the iOS physical-device architecture to default artifact assembly; Mac benchmark and simulator assembly return no iOS architecture. Tokenization, graph inputs, readout and compute placement are identical for source and compiled graphs.

The language registry resolves dedicated Decision bindings by public ID. Native Decision sessions provide their bound model identity and execution timing. Chat-backed Decision forwards the source session metadata, including internally consumed Chat usage, through result decoding and cleanup.

## Request validation

[DecisionRequest](DecisionCapability.swift) accepts up to 20,480 UTF-8 bytes of text, 4,096 bytes of instructions and 255 unique, nonempty candidates. A selected label must be one of the supplied candidates. When a provider supplies a score, it must be finite and within 0 to 1. A valid abstention and a failed request are distinct outcomes.
