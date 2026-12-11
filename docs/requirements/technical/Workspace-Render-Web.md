# Workspace Rendering in Web

Writer edits a workspace in two windows: a source window owned by the editing backend (Editor or Vim) and a render window owned by Web. Rendering, preview, page inspection and screenshots leave Editor and Vim and move to the Web App. Actions owns every window, session and State. Writer opens and closes windows, drives the sequence and registers both Apps' Actions as tools. Decision D3 in [Writer Workspace Entry](Writer-Workspace-Entry.md#review-decisions-2026-12-10) introduced this requirement.

## Status

Implemented: Web owns `openWorkspace`, `renderWorkspace`, `previewWorkspace`, `closeWorkspace` and the `workspaces` State through the host-injected `WorkspaceRendering` port, and Editor and Vim no longer render. Engineering results are in [Writer Workspace Entry validation](../../validation/Writer-Workspace-Entry.md); native window and device acceptance have not been run.

## Current behavior

- [EditorPresentation](../../../MobileHarness/Actions/Tree/Editor/Presentation/EditorPresentation.swift) presents one Editor window per workspace. On iOS, [EditorWindow](../../../MobileHarness/Actions/Tree/Editor/Presentation/EditorWindow.swift) combines the source editor with an embedded WebKit preview.
- Editor and Vim both declare `renderWorkspace`, `previewWorkspace` and `publishWorkspace`. Publication requires render evidence for the current draft.
- [WriterPreview](../../../MobileHarness/Agents/Writer/Output/WriterPreview.swift) calls the internal `previewWorkspace` to show checkpoints while content streams.
- Web already resolves Web and Writer windows through WindowState for `inspect`, `snapshot` and `navigate`, and publishes `Web.screenshot`.

## Target ownership

| Owner | Responsibility |
| --- | --- |
| Web | Present a workspace draft in a Web window, render or refresh it when Writer asks, report diagnostics, and serve inspect, snapshot, navigate, tap and `Web.screenshot` for that window. Render evidence records the draft token it observed. Reads drafts through the shared `WorkspaceDraftAccess` port, as Vim does. |
| Editor and Vim | Source editing, files, savepoints, save and publish. No WebKit rendering or preview. EditorWindow shows source only. |
| Writer | Keep both windows aligned with the backend's layer State: open the source and render windows on `workspace.open` and `workspace.create`, and close both on `workspace.close`. `finish` clears the workspace selection and leaves the windows open. Expose backend editing Actions and the Web render Actions in the inner layer. Require render evidence for the current draft before publishing. |
| UI | Generic window hosting for both windows. |

## Proposed Actions changes

| Path | Change |
| --- | --- |
| `Web.openWorkspace(workspaceID)` | New. Opens, restores and raises the render window for a workspace and returns `windowID`. `Web.closeWorkspace(workspaceID)` closes it. |
| `Web.renderWorkspace(workspaceID)` | New. Renders the current draft in its window and returns page observations, diagnostics and the observed draft token. Replaces `Editor.renderWorkspace` and `Vim.renderWorkspace`. |
| `Web.inspect`, `Web.snapshot`, `Web.navigate`, `Web.tap`, `Web.screenshot` | Unchanged. They target the render window by its `windowID`. |
| `Editor.renderWorkspace`, `Editor.previewWorkspace`, `Vim.renderWorkspace`, `Vim.previewWorkspace` | Removed. Writer refreshes the Web render window through `Web.renderWorkspace`. |
| `Editor.publishWorkspace`, `Vim.publishWorkspace` | Keep publication. Remove their internal render gate; Writer enforces render evidence before calling them. |
| `Editor.openWorkspace` | Removed after `Web.openWorkspace` covers read-only presentation for every caller. |

## Decisions

1. **Render gate.** Writer checks render evidence before publishing (Writer-Workspace-Entry D8). Editor, Vim and Web make no cross-App calls.
2. **Preview during streaming.** Writer decides when to call `Web.renderWorkspace` or refresh the window (D9). The Web window does not observe drafts on its own. WriterPreview switches its calls from `previewWorkspace` to Web.
3. **Window layout.** Two independent Home windows. The render window is placed beside the source window when space allows.

## Acceptance

- Editor and Vim backends each open two windows on entry and release both on finish, switch, cancellation and stop.
- Render diagnostics, screenshots and publication gating behave as before for both backends.
- Open-only delegations show the source and render windows without changing content.
- Update the Editor, Vim, Web, UI and Writer READMEs. Run `./scripts/check.sh` and `./scripts/build-ios.sh`, and check both windows on a device.
