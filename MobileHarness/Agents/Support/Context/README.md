# Agent-private context and Actions context consumption

[Development guide](../../AGENTS.md) · [Actions context contracts](../../../Actions/Support/Contracts/README.md)

## Responsibilities

Actions Apps declare the State tree and supply read-only values. Agents keeps typed workflow and history data in its role repositories.

AgentActionsContext binds the ActionsContainer once and creates independent mounts from the installed capability tree. Its direct getState(path:) reads any installed State through the container. An explicitly supplied standalone capability tree also supports direct reads through its Actions mount. The registry permits 64 open sessions and 16 role mounts per session, rejecting overflow explicitly. Mount updates validate before commit. The Actions mount owns tree loading, unloading, prompt structure and State sampling.

## Read path and lifecycle

context(session:role:) snapshots the exact role mount, awaits its complete ActionsContext, then rechecks the session generation. Callers consume ActionTextContext.toMarkdown and ActionMultimodalContext.media. Native provider conversion belongs to the Agent message adapter. No source classification, Base64 conversion or App-specific prompt assembly belongs in this registry.

Optional visibleStatePaths, snapshot and multimodalSnapshot provide grouped inspection of loaded States. Explicit selections are limited to 256 unique names. Reads preserve nulls and every source image/audio entry without compression or per-media authorization. A source failure propagates. Closing a session or the root removes mounts and fences pending completions; it does not clear shared App media. App lifecycle owns media cleanup.

## State changes

To change a reflected value, invoke the owning App’s Action. The State read path observes the committed result. Loading or unloading changes context visibility without changing shared native business objects. Diagnostics exposes role activity counts only, not private reasoning variables.

A communication.output record stores the prepared message ID, producing role, contract, content, target and causal parent. Gateway owns the separate delivery record. Execution records store the returned value with the transaction that consumed it.
