# Agents architecture review

Review one numbered item at a time with the user. Each item is a proposal awaiting a decision. Keep its number stable while other items are removed. Remove an item once its agreed change has been implemented and verified, or once the user explicitly discards it. Delete this file when the last item is removed. Deletion of the file marks completion of the review.

## Writer editing context

- **14. Separate Writer editing prompts, live State and delegation history.** Work through E01–E08 first, including the D11 catalog decision and tests for switching, terminal outcomes and paired tool receipts. Track presentation and content generation separately in E09–E11. [Writer workspace editing prompts](../../docs/requirements/technical/Writer-Workspace-Editing-Prompts.md)
