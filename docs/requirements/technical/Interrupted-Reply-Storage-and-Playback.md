# Interrupted reply storage and playback completion

## Behavior

Assistant message rows store the retained reply and structured interruption evidence. Assistant reconstructs a separate system message when it assembles model context. The model request log retains the actual request, including that system message. Conversation details show the stored reply and the separate interruption decision.

Treat every Action-backed function token as one completion unit. A text token is a segmented span mapped to both `Speech.Playback.speak` and `UI.Caption.print`. Retain a token only after all its mapped Actions report successful completion. On interruption, omit incomplete tokens anywhere in the reply and concatenate the completed ranges in source order. Action results remain recorded independently of whether the source token survives.

## Implementation and acceptance

- `AgentGenerator.swift` provides original UTF-8 token ranges, including paired tag boundaries, and the mapped Action count before emission. `AssistantChatEmission.swift` registers the expected count before asynchronous work and binds admitted call IDs. The Assistant worker checks existing terminal receipts against the originating round, token and Action path. A paired token uses the existing opening call's group terminal and requires both source boundaries. If it remains incomplete, both tags are omitted. Independently completed nested tokens remain eligible. Agent-local controls and native Tools keep their existing result paths.
- The worker stores structured evidence and still constructs a system message for queued tool results. History projection reconstructs the same message and removes reserved marker echoes from Assistant text. The existing Actions scheduling and completion contracts remain in place.
- Storage removes the rendered marker from its DTO and scrubs the canonical reserved marker from Assistant response text and original generation text at the SQLite write boundary. Upgrade the immediately preceding schema in place to remove the obsolete metadata and reserved echoes. Preserve user input, logs and the existing reply text otherwise. Historical completed-call evidence lacks source spans, so existing reply text cannot be retroactively re-cut.
- UI Settings displays the stored reply and retains the dedicated interruption evidence and prompt log views. Update the Assistant output, workflow and prompt contracts, the storage schema and message contracts, and the application architecture.
- Verify caption-only and playback-only success, interruption before every mapped Action is emitted, out-of-order receipts, paired boundaries and incomplete middle tokens. Verify the SQLite reply, model request projection and preserved Action results separately from physical-device playback.

See the [validation record](../../validation/Interrupted-Reply-Storage-and-Playback.md).
