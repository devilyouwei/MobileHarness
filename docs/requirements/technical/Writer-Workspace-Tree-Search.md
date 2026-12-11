# Writer Workspace Tree and Search

## Status

Implemented for the Vim backend overview and for filename search in both backends; see the [validation report](../../validation/Writer-Workspace-Tree-Search.md). Not done: merging `list` and `showTree`, an Editor tree State, and unified pagination parameters.

## Problem

Entering a workspace gave the model no project structure, so a small three-file project cost one `list` round and a large one needed repeated `list` calls. Content search covers the whole workspace, a directory or one file, but nothing finds a file by name, so the model walked directories to find `game*.js`.

## Changes

| Area | Change |
| --- | --- |
| Vim inspect | `Vim.inspect` adds a `tree` overview: the Explorer rows (`Vim.Files.tree` semantics, so root entries plus expanded directories) limited to 20 rows and 1 KiB, with `truncated` and `treeRevision`. Writer already appends this observation to every request, so the overview is part of the dynamic State and reflects the current expanded directories. Detailed listings stay in `list` and `showTree` results (Tool history). |
| Filename search | `findText` (Writer `search`) gains `type`: `content` (default) or `filename`. With `filename`, `query` is a case-insensitive glob (`*`, `?`) matched against the file name, or against the full path when it contains `/`, within `path`. Matches return `path`, `kind` and `bytes`, and use the same pagination field as content search. Vim and Editor implement it independently. |
| Writer prompts | Writer owns its editing guide (`editingGuide.vim`, `editingGuide.editor`), written for its native tool names and without XML. It no longer injects the Actions-level Instructions, which stay unchanged for Assistant. The guide covers the tree overview and filename search. |

Search results remain Tool history; the overview and the Vim search pattern remain State.

## Acceptance

- Vim tests cover the overview limits and expanded directories, and filename search in both backends (glob, directory scope, no match).
- Action declaration budgets still pass.
