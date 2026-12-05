# ModelKit development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and each affected capability README. Independent model inference and artifact lifecycle.

## Ownership

| Area | Responsibility |
| --- | --- |
| Root and [Support/Core](Support/Core/README.md) | Neutral values, errors, sessions, streams, leases and cancellation. |
| [Language](Language/README.md), [Speech](Speech/README.md), [Vision](Vision/README.md) | Capability ports and providers; each model owns tokenizers, wire protocols, tensor layouts and algorithm state. |
| [Support/Backends](Support/Backends/README.md) | Reusable native inference execution and tensor mechanisms. |
| [Support/Management](Support/Management/README.md), [Support/Config](Support/Config/README.md) | Artifact catalog/download verification, registration, residency and default provider assembly. |
| [Support/Speech](Support/Speech/README.md) | Reusable SDK speech conversion. |

## Development boundaries

- Depend only on this module's targets, system frameworks and approved dependencies. Never reference other project modules; use neutral injected values and narrow protocols.
- Own inference/artifact lifecycle. Do not choose Agent tasks, business prompts/history, recording/playback, device behavior or UI state. Model-specific protocols belong to providers, shared graph execution to backends.
- Expose native usage/accounting values without public State schemas, model paths, reader registries or prompt serialization. Actions owns diagnostic State projection.
- Preserve request/session/scope ownership. Specify stream bounds, overflow, cancellation and completion. Missing/incompatible artifacts, load failures and inference failures must remain explicit; never fabricate results or silently switch active providers.
- Use the pinned artifact/install pipeline. Keep weights, credentials and samples out of source. Host configuration selects capabilities through public interfaces.
- Engineering wiring belongs to [Swift tests](../../Tests/ModelKit/README.md). Model quality, prompt matrices and performance follow [experiment rules](../../experiments/AGENTS.md).

## Example

A language backend implements its provider under Language/LLM and reuses neutral request/stream contracts. Register artifacts/default bindings through existing owners and cover missing artifacts, cancellation and successful output before opt-in real-model acceptance.
