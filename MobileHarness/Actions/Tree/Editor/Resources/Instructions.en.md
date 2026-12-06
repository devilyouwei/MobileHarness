<!-- path: Editor -->
# Open an editable source workspace
Use Editor.searchWorkspaces to locate existing projects. Open a known ID with Editor.openWorkspace. Create a new workspace with a title and relative entry path, for example:
```xml
<Editor.createWorkspace title="Example" entry="main.swift"/>
<load path="Editor.Files"/>
```
Use Files queries for content. Opening a workspace for inspection allows other callers to keep writing. Resolve busy or stale results before retrying a mutation.

# Save and publish
Editor.saveWorkspace persists source independently of a preview. Use Editor.createSavepoint before a group of edits and retain its result for Editor.compareWithSavepoint or Editor.restoreSavepoint. For a renderable work, call Editor.renderWorkspace and inspect the result before Editor.publishWorkspace. Editor.closeWorkspace releases the edit session. Unloading changes capability visibility only.
