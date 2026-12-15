# Workspace

[Actions guide](../../AGENTS.md) · [Editor](../Editor/README.md) · [Vim](../Vim/README.md) · [Web](../Web/README.md)

[WorkspaceActionApp](WorkspaceActionApp.swift) coordinates the editing and render services bound by Composition. Each operation requires the authenticated editor grant and a live [assignment](WorkspaceAccess.swift) resolved through `.agent.workspace`. The [localized schemas](Resources/Workspace.xcstrings) expose only business arguments. No nested Node dispatch or private Agent lookup is involved.

- `open(workspaceID)` checks the reservation and resumes the existing session. `create(title, entry?)` validates a relative entry path (default index.html) before reserving the project. An initialization retry reuses the same allocation. Successful source selection establishes history attribution before the render window opens. If the render window fails the receipt retains the source selection and reports the failure.
- `close(workspaceID)` closes an open editing session and releases attribution if selected, then closes the render window. A remaining render window can be closed on retry. A missing workspace fails.
- `render()` checks the live selection against the assignment and returns Web render evidence. Screenshot capture and model image preparation remain separate. The model workflow decides when to request publication.

The Node owns no copy of catalog, source or render State. The authenticated host chooses the backend. Backend admission, cancellation and the 60-second cooperative operation budget apply during service work. The host resamples selection following a failure.
