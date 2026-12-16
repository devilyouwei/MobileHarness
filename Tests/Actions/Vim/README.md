# Vim tests

Service tests cover atomic split positioning and all visible panes under the shared UTF-8 budget.

[Vim capability](../../../MobileHarness/Actions/Tree/Vim/README.md) · [Technical design](../../../docs/requirements/technical/Vim-Workspace-Editing.md)

These tests compile in the separate `VimTests` target. Run them with `swift test --filter VimTests`.

| File | Layer | Responsibility |
| --- | --- | --- |
| [VimDifferentialTests.swift](VimDifferentialTests.swift) | Unit Tests | Run each case through the Swift interpreter and through a local `vim -u NONE -N -es` with the profile options, then compare the final text and cursor. The suite is disabled when no Vim executable is installed. |
| [VimServiceTests.swift](VimServiceTests.swift) | Integration Tests | Shared drafts, published files, surface notifications, pane and status markers after publication and revision conflicts. |
| [VimEngineTests.swift](VimEngineTests.swift) | Unit Tests | Key notation, incomplete and unsupported commands, literal insertion, layout, cross-file search, write effects and undo units. |

The differential cases avoid commands that depend on terminal size, such as `H`, `M`, `L` and page scrolling. Engineering fixtures stay in these files.

Literal replacements check read scope, exact matching, truncation, eviction, focus, no-op and one-step undo.
