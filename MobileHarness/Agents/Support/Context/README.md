# Agent-private context and Actions context consumption

[Development guide](../../AGENTS.md) · [Actions context contracts](../../../Actions/Support/Contracts/README.md)

## Responsibilities

Agents keeps typed workflow and history data in its role repositories. AgentActionSessions adapts caller configuration and language to the injected Actions service and forwards session lifecycle, tree requests and function calls.

## Context consumption

treePrompt(session:role:) returns the sampled ActionTreePrompt: complete text through `markdown`, described media through `media` and the State paths read through `states`. The Agent message adapter converts the returned media into provider inputs and applies provider limits. A request uses the corresponding returned declarations for call parsing.

`treeSnapshot(session:role:)` returns the Actions-owned frozen tree, typed Tool inputs and sampled prompt when a role needs structured input.

getState(path:) forwards an individual observation request. visibleStatePaths, snapshot and multimodalSnapshot support grouped observations. Calls return the service's values or errors. Session open and close follow the calling role's lifecycle.

## Private evidence

A communication.output record stores the prepared message ID, producing role, contract, content, target and causal parent. Gateway owns the separate delivery record. Execution records store the returned value with the transaction that consumed it.
