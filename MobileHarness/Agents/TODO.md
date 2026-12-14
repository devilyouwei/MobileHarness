# Agents architecture review

Review one numbered item at a time with the user. Each item is a proposal awaiting a decision. Keep its number stable while other items are removed. Remove an item once its agreed change has been implemented and verified, or once the user explicitly discards it. Delete this file when the last item is removed. Deletion of the file marks completion of the review.

## Writer editing context

- **14. Review context compression and catalog visibility separately.** The [control prompt](../../docs/requirements/technical/Writer-Context-History.md) uses a bounded rolling window. Future work may summarize evicted history while preserving the current assignment, evidence provenance and complete native call groups. Decide separately whether to [narrow D11 catalog visibility](../../docs/requirements/technical/Writer-Workspace-Editing-Prompts.md#live-state-versus-historical-evidence) during editing. Entry still requires the full catalog view.
