# Agents architecture review

Review one numbered item at a time with the user. Each item is a proposal awaiting a decision. Keep its number stable while other items are removed. Remove an item once its agreed change has been implemented and verified, or once the user explicitly discards it. Delete this file when the last item is removed. Deletion of the file marks completion of the review.

## Writer editing context

- **14. Review context compression and catalog visibility separately.** The [control prompt](../../docs/requirements/technical/Writer-Context-History.md) uses a bounded rolling window. Future work may summarize evicted history while preserving the current assignment, evidence provenance and complete native call groups. Decide separately whether to [narrow D11 catalog visibility](../../docs/requirements/technical/Writer-Workspace-Editing-Prompts.md#live-state-versus-historical-evidence) during editing. Entry still requires the full catalog view.

## Writer prompts and tools

- **15. Improve Writer prompt structure and content.** Review [request layout and wording](../../docs/requirements/technical/Writer-Context-History.md#prompt-structure-and-content) across layers and both languages. Clarify how Writer uses evidence, fills information gaps and verifies the result.
- **16. Let Writer load and unload tools on its own PromptTree.** Replace fixed tool selection with [dynamic tools and live State](../../docs/requirements/technical/Writer-Context-History.md#dynamic-tools-and-live-state). Support future web search so Writer can research facts directly. Use native Tool Calls for both model input and output. Exclude XML Action Calls.
