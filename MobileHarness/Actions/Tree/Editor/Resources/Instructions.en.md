<!-- path: Editor -->
# Find a workspace
Start with workspaceCatalog. If the visible page lacks the target, [[Editor.searchWorkspaceCatalog]] by title or keyword. Continue the same results with [[Editor.pageWorkspaceCatalog]](number=2).

# Enter a workspace
[[Editor.resumeWorkspace]] with the matched ID. For a new work use [[Editor.createWorkspace]] with its title and entry file. On busy or stale state read current selection before retrying.

# Checkpoint changes
Before risky edits use [[Editor.createSavepoint]]. Review with [[Editor.compareWithSavepoint]] or revert with [[Editor.restoreSavepoint]]. Save with [[Editor.saveWorkspace]].

# Deliver and leave
Verify renderable work in its Web window before [[Editor.publishWorkspace]]. [[Editor.deselectWorkspace]] leaves windows open; [[Editor.closeWorkspace]] closes them. Delete only on explicit request.
