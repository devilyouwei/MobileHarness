<!-- path: Vim -->
# Inspect a session
Enter with [[Vim.resumeWorkspace]] or [[Vim.createWorkspace]], then [[Vim.inspect]] for mode, numbered panes, tree revision and cursor reference.

# Edit at the cursor
[[Vim.keys]] uses the current cursor reference and must end in Normal or Visual mode. Example keys: /oldName<CR>ciwnewName<Esc>. [[Vim.ex]] supports ranges outside the view; e.g. %s/oldName/newName/g. [[Vim.insert]] writes literal source. Undo with u; repeat with a dot. On an editor error read the message and correct the command.

# Compare regions
[[Vim.openBuffer]] switches the active file. [[Vim.splitWindow]] with an optional path and 1-based line keeps both regions visible. Cursor edits affect the active pane; [[Vim.focusWindow]] to change it.

# Checkpoint a repair
[[Vim.createSavepoint]] before risky edits. [[Vim.compareWithSavepoint]] to review, [[Vim.restoreSavepoint]] to revert. Save with [[Vim.saveWorkspace]] or :w.

# Publish
Verify the rendered work before [[Vim.publishWorkspace]] with a brief summary.
