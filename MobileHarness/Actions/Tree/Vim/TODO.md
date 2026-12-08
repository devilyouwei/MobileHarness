# Vim App open items

[Actions open items](../../TODO.md) · [Technical design and naming catalog](../../../../docs/requirements/technical/Vim-Workspace-Editing.md)

- [ ] Implement Vim as an independent App beside Editor, with Vim root tools and States, a Vim.Files child, its own service, resources and native renderer.
- [ ] Implement persistent buffers, cursors, bounded viewports, revision checks and Vim command transactions. Compare supported semantics against Vim fixtures.
- [ ] Implement file-tree navigation, file/directory operations and cross-file search through shared workspace storage. Verify Editor compatibility, binary assets, cross-backend leases and interrupted persistence.
- [ ] Add buffer switching, windows, splits, tabs, marks, registers and undo within Vim's session owner.
- [ ] Add request-bound State publication for Vim. Capture workspace, tree and context from one snapshot and sample before each Writer control request.
- [ ] Implement explicit literal insertion streams and Writer's Vim generation adapter. Verify command-like source remains literal, calls retain terminal pairing and context contains one active source view.
- [ ] Add WriterEditingBackend selection with working Editor and Vim adapters. Record backend identity, support saved-workspace handoff and verify independent recovery/history.
- [ ] Adapt the Vim native surface to shared operation names and snapshots, including edits, file switches, jumps, searches, layout, generation and manual input.
- [ ] Design and run paired Editor/Vim experiments on independent copies of the same starting files. Report correctness, failures, calls, tokens and elapsed time with reproducible inputs.
- [ ] Review maturity and comparison evidence before choosing a default change. Track eventual Editor retirement as a separate migration after that decision.
