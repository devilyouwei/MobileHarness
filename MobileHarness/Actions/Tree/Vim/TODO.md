# Vim App open items

[Actions open items](../../TODO.md) · [Technical design and naming catalog](../../../../docs/requirements/technical/Vim-Workspace-Editing.md) · [Validation](../../../../docs/validation/Vim-Workspace-Editing.md)

- [x] Implement Vim as an independent App beside Editor, with Vim root tools and States, a Vim.Files child, its own service, resources and native renderer.
- [x] Implement buffers, cursors, bounded viewports, revision checks and Vim command transactions. Compare supported semantics against Vim fixtures.
- [x] Implement file-tree navigation, file and directory operations and cross-file search through shared workspace storage.
- [x] Add buffer switching, windows, splits, tabs, marks, registers and undo within Vim's session owner.
- [x] Add caller-bound State publication for Vim and sample the context before each Writer control request.
- [x] Implement literal insertion streams and Writer's Vim generation adapter. Verify command-like source remains literal and context contains one active source view.
- [x] Add WriterEditingBackend selection with working Editor and Vim adapters. Record the backend in Writer history scope.
- [x] Adapt the Vim native surface to the shared operation path, including edits, file switches, layout, generation progress and manual input.
- [ ] Run the native Vim window on a simulator or device and record UI acceptance: synchronization during generation, manual takeover and hidden-window catch-up.
- [ ] Verify cross-backend handoff on a saved workspace with Editor tools after a Vim execution, and interrupted directory moves in Storage tests once IntegrationTests compiles again.
- [ ] Run paired Editor/Vim real-model experiments on independent copies of the same starting files. Report correctness, failures, calls, tokens and elapsed time with reproducible inputs. Requires model credentials.
- [ ] Review maturity and comparison evidence before choosing a default change. Track eventual Editor retirement as a separate migration after that decision.
