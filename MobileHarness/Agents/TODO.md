# Agents architecture review

Review one numbered item at a time with the user. Each item is a proposal awaiting a decision. Keep its number stable while other items are removed. Remove an item once its agreed change has been implemented and verified, or once the user explicitly discards it. Delete this file when the last item is removed. Deletion of the file marks completion of the review.

## Writer editing context

- **14. Review context compression and catalog visibility separately.** The [control prompt](../../docs/requirements/technical/Writer-Context-History.md) uses a bounded rolling window. Future work may summarize evicted history while preserving the current assignment, evidence provenance and complete native call groups. Decide separately whether to [narrow D11 catalog visibility](../../docs/requirements/technical/Writer-Workspace-Editing-Prompts.md#live-state-versus-historical-evidence) during editing. Entry still requires the full catalog view.

## Writer prompts and tools

- **15. Improve Writer prompt structure and content.** Review [request layout and wording](../../docs/requirements/technical/Writer-Context-History.md#prompt-structure-and-content) across layers and both languages. Clarify how Writer uses evidence, fills information gaps and verifies the result.
- **16. Let Writer load and unload tools through its own System.prompt State.** Replace fixed tool selection with [dynamic tools and live State](../../docs/requirements/technical/Writer-Context-History.md#dynamic-tools-and-live-state). Support future web search so Writer can research facts directly. Use native Tool Calls for both model input and output. Exclude XML Action Calls.

## Actions ownership

Follow the [shared migration order](../../docs/requirements/technical/Actions-Owner-State-and-Visibility.md#delivery-and-acceptance). Replace the injected prompt with a handle to hidden owner State. Keep per-request publication identity and authorization. Use the same credential for scheduled Actions and direct Tools. Migrate each remaining dependency according to its owner.

- **17. Move task business logic into AgentTask.** Follow the [task ownership plan](../../docs/requirements/technical/AgentTask-Ownership.md) for initialization, storage, recovery, mutations, publication and shutdown. Remove task storage and mutation dependencies from Agents.
- **18. Move automatic Island presentation to the owning Actions Nodes.** The [producer inventory and migration proposal](../../docs/requirements/technical/Agent-Island-Ownership.md) covers seven Agent activities plus Camera and AgentTask. Keep workflow facts with their producers. Let Nodes own content, priority and expiry, and let IslandState select status and detail. Verify capacity, lifecycle and failure isolation before retiring Agent presentation Tools.
